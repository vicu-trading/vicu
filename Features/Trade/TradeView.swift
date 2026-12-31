import Observation
import SwiftUI
import UIKit

struct TradeView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss

    @State private var store: TradeStore

    private let showsCloseButton: Bool
    private let submittedOrderHandler: ((AlpacaOrder) -> Void)?

    init(
        symbol: String? = nil,
        side: OrderSide = .buy,
        seed: TradeSeedContext? = nil,
        showsCloseButton: Bool = false,
        onSubmittedOrder: ((AlpacaOrder) -> Void)? = nil
    ) {
        _store = State(initialValue: TradeStore(
            symbol: symbol,
            side: side,
            orderType: .market,
            sizingMode: .shares,
            seed: seed
        ))
        self.showsCloseButton = showsCloseButton
        submittedOrderHandler = onSubmittedOrder
    }

    init(presentedStore: TradeStore) {
        _store = State(initialValue: presentedStore)
        showsCloseButton = true
        submittedOrderHandler = nil
    }

    var body: some View {
        let limitsRequest = store.orderLimitsRequest
        let supportsExtendedHours = app.isBrokerFeatureEnabled(.extendedHoursTrading) && !store.isCryptoAsset
        TradeSimpleView(
            store: store,
            canUseAPI: app.canUseAlpacaAPI,
            environment: app.environment,
            showsExtendedHours: supportsExtendedHours,
            showsCloseButton: showsCloseButton,
            close: { dismiss() },
            review: reviewOrder
        )
        .environment(\.noticeSourceDismiss, showsCloseButton ? dismiss : nil)
        .task(id: store.normalizedSymbol) {
            guard !store.normalizedSymbol.isEmpty else { return }
            store.loadContext(app: app, force: true)
        }
        .task(id: TradeOrderLimitsTaskID(
            request: limitsRequest,
            accountID: app.activeAccountContext?.identityID,
            refreshToken: store.orderLimitsRefreshToken
        )) {
            await store.loadOrderLimits(for: limitsRequest, app: app)
        }
        .onChange(of: store.draft.orderType) { _, orderType in
            store.normalizeForOrderType(orderType)
        }
        .onChange(of: store.draft.timeInForce) { _, timeInForce in
            store.normalizeForTimeInForce(timeInForce)
        }
        .onChange(of: store.contextErrorMessage) { _, message in
            showErrorMessage(message)
        }
        .onAppear {
            store.updateLocale(app.appLanguage.locale)
            store.setPrecision(app.activeBrokerPrecision)
            store.setAllowsFractionalShares(app.allowsFractionalShares)
            applyBrokerFeatures()
            store.setActiveAccountID(app.activeAccountContext?.identityID)
        }
        .onChange(of: supportsExtendedHours, initial: true) { _, supported in
            store.setSupportsExtendedHoursTrading(supported)
        }
        .onChange(of: app.appLanguage) { _, language in
            store.updateLocale(language.locale)
        }
        .onChange(of: app.allowsFractionalShares) { _, enabled in
            store.setAllowsFractionalShares(enabled)
        }
        .onChange(of: app.activeAccountContext) { _, nextContext in
            store.setPrecision(app.activeBrokerPrecision)
            applyBrokerFeatures()
            store.setActiveAccountID(nextContext?.identityID)
        }
        .onChange(of: app.activeAccountContext?.cacheScopeID) { oldScope, newScope in
            guard oldScope != newScope else { return }
            store.review.snapshot = nil
            store.stopQuotes()
            dismiss()
        }
        .onChange(of: app.brokerPrecisions) { _, _ in
            store.setPrecision(app.activeBrokerPrecision)
        }
        .onDisappear {
            guard store.review.snapshot == nil else {
                return
            }

            store.stopQuotes()
        }
        .modifier(TradeConfirmation(
            state: store.review,
            submit: { snapshot in
                guard snapshot.marginEnabled == store.isMarginEnabled,
                      snapshot.submissionOrder.positionKey == store.resolvedSubmissionDraft(for: snapshot.order).positionKey else {
                    return .failure(L10n.Trade.contextNotLoaded(locale: app.appLanguage.locale))
                }
                return await store.submit(
                    snapshot.order,
                    submissionOrder: snapshot.submissionOrder,
                    clientOrderID: snapshot.clientOrderID,
                    confirmedEnvironment: snapshot.environment,
                    app: app
                )
            },
            onSubmitted: showSubmittedOrder,
            review: TradeOrderConfirmationSheet.init
        ))
    }

    private func applyBrokerFeatures() {
        store.setSupportsBracketOrders(app.isBrokerFeatureEnabled(.bracketOrders))
        store.setSupportsDollarSizing(app.isBrokerFeatureEnabled(.dollarSizing))
        store.setSupportsExtendedHoursFractionalShares(app.isBrokerFeatureEnabled(.extendedHoursFractionalShares))
        store.setSendsStockSellIntent(app.isBrokerFeatureEnabled(.stockSellIntent))
        store.setRequiresCashBuyingPower(app.isBrokerFeatureEnabled(.requiresCashBuyingPower))
        store.setLimitsFractionalOrders(app.isBrokerFeatureEnabled(.fractionalOrderLimits))
    }

    private func reviewOrder() {
        let validation = store.validation
        if validation.canSubmit {
            AppFeedback.play(.review)
            store.review.present(
                TradeOrderConfirmationSnapshot(store: store, environment: app.environment),
                scope: app.activeAccountContext?.cacheScopeID,
                session: app.pushAlerts.sessionGeneration
            ) { previous in
                previous.order == store.draft && previous.environment == app.environment
                    && previous.marginEnabled == store.isMarginEnabled
            }
        } else {
            AppFeedback.play(.warning)
            store.message = validation.errors.first
        }
    }

    private func showSubmittedOrder(_ order: AlpacaOrder) {
        if let submittedOrderHandler {
            store.stopQuotes()
            submittedOrderHandler(order)
            return
        }

        store.stopQuotes()
        dismiss()
    }

    private func showErrorMessage(_ message: String?) {
        guard let message else {
            return
        }

        toastCenter.showErrorMessage(message)
    }
}

private struct TradeSimpleView: View {
    let store: TradeStore
    let canUseAPI: Bool
    let environment: TradeEnvironment
    let showsExtendedHours: Bool
    let showsCloseButton: Bool
    let close: () -> Void
    let review: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.prefersStackedMetrics) private var prefersStackedMetrics

    var body: some View {
        TradeOrderModeHost(
            store: store,
            canUseAPI: canUseAPI,
            environment: environment,
            showsExtendedHours: showsExtendedHours,
            review: review
        )
        .pagePadding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .hidesTabBarWhenCompact()
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(action: close)
                }
            }

            ToolbarItem(placement: .principal) {
                TradeSimpleNavTitle(store: store)
            }

            ToolbarItem(placement: .topBarTrailing) {
                TradeOrderTypeMenu(store: store, usesShortTitle: sizeClass == .compact || prefersStackedMetrics)
            }
        }
    }
}

private struct TradeOrderModeHost: View {
    let store: TradeStore
    let canUseAPI: Bool
    let environment: TradeEnvironment
    let showsExtendedHours: Bool
    let review: () -> Void

    var body: some View {
        Group {
            switch store.draft.orderType {
            case .market:
                TradeMarketContentLayout(
                    store: store,
                    canUseAPI: canUseAPI,
                    environment: environment,
                    showsExtendedHours: showsExtendedHours,
                    review: review
                )
                .transition(.opacity)
            case .limit:
                TradeLimitContentLayout(
                    store: store,
                    canUseAPI: canUseAPI,
                    showsExtendedHours: showsExtendedHours,
                    review: review
                )
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.18), value: store.draft.orderType)
    }
}

private struct TradeSimpleNavTitle: View {
    let store: TradeStore

    @Environment(\.locale) private var locale

    var body: some View {
        if !store.normalizedSymbol.isEmpty {
            VStack(spacing: 1) {
                let side = Text(store.draft.side.titleText(locale: locale))
                    .foregroundStyle(store.draft.side.tradeActionTint)
                Text("\(side) \(store.normalizedSymbol)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let subtitle = headerPriceSubtitle {
                    Text(subtitle)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.16), value: subtitle)
                }
            }
        }
    }

    private var headerPriceSubtitle: String? {
        let price = store.draft.orderType == .market
            ? store.estimatedExecutionPrice
            : store.marketReferencePrice
        guard let price else {
            return nil
        }
        return TradeFormat.price(price, currency: store.currencyCode)
    }
}

private struct TradeOrderTypeMenu: View {
    let store: TradeStore
    let usesShortTitle: Bool

    @Environment(\.locale) private var locale

    var body: some View {
        Menu {
            Button {
                if store.draft.orderType != .market { AppFeedback.play(.selection) }
                store.prepareMarketOrder()
            } label: {
                if store.draft.orderType == .market {
                    Label(L10n.Trade.simpleMarketOrder(locale: locale), systemImage: "checkmark")
                } else {
                    Text(L10n.Trade.simpleMarketOrder(locale: locale))
                }
            }

            Button {
                if store.draft.orderType != .limit { AppFeedback.play(.selection) }
                store.prepareLimitOrder()
            } label: {
                let limitTitle = L10n.Trade.simpleOrderTypeTitle(
                    orderType: OrderType.limit.titleText(locale: locale),
                    locale: locale
                )
                if store.draft.orderType == .limit {
                    Label(limitTitle, systemImage: "checkmark")
                } else {
                    Text(limitTitle)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(usesShortTitle ? store.draft.orderType.titleText(locale: locale) : orderTypeTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
        .accessibilityLabel(orderTypeTitle)
    }

    private var orderTypeTitle: String {
        if store.draft.orderType == .market {
            return L10n.Trade.simpleMarketOrder(locale: locale)
        }

        return L10n.Trade.simpleOrderTypeTitle(
            orderType: store.draft.orderType.titleText(locale: locale),
            locale: locale
        )
    }
}

private enum TradeDensity {
    case regular
    case compact

    var heroHeight: CGFloat { self == .regular ? 84 : 58 }
    var heroSpacing: CGFloat { self == .regular ? 10 : 2 }
    var heroTopSpacing: CGFloat { self == .regular ? 12 : 0 }
    var heroBottomSpacing: CGFloat { self == .regular ? 16 : 2 }
    var fontScale: CGFloat { self == .regular ? 1 : 0.78 }
    var rowInset: CGFloat { self == .regular ? 10 : 4 }
    var sectionSpacing: CGFloat { self == .regular ? 12 : 4 }
    var actionSpacing: CGFloat { self == .regular ? 8 : 4 }
    var keyHeight: CGFloat { self == .regular ? 55 : 44 }
}

private struct TradeMarketContentLayout: View {
    @Environment(\.tabBarPlacement) private var tabBarPlacement
    let store: TradeStore
    let canUseAPI: Bool
    let environment: TradeEnvironment
    let showsExtendedHours: Bool
    let review: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.adaptiveProfile) private var adaptiveProfile
    @Environment(\.locale) private var locale

    var body: some View {
        GeometryReader { proxy in
            let split = adaptiveProfile.columns.split(in: proxy.adaptiveWindow)
            let height = tabBarPlacement == .topBar
                ? adaptiveProfile.orderEntryHeight(in: proxy.size, split: split)
                : proxy.size.height
            let layout = split.map { AnyLayout(HStackLayout(alignment: .bottom, spacing: $0.spacing)) }
                ?? AnyLayout(VStackLayout(spacing: 0))

            ViewThatFits(in: .vertical) {
                if !adaptiveProfile.usesCompactOrderEntry(height: height, split: split) {
                    orderEntry(layout: layout, split: split, density: .regular)
                }
                if let split {
                    orderEntry(layout: layout, split: split, density: .compact)
                }
                compactOrderEntry
            }
            .frame(width: proxy.size.width, height: height)
            .frame(maxHeight: .infinity)
        }
    }

    private func orderEntry(layout: AnyLayout, split: AdaptiveSplit?, density: TradeDensity) -> some View {
        layout {
            orderColumn(density: density)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(width: split?.leadingWidth)

            keypadColumn(density: density)
                .frame(maxWidth: .infinity)
                .frame(width: split?.trailingWidth)
        }
    }

    private var compactOrderEntry: some View {
        VStack(spacing: TradeDensity.compact.sectionSpacing) {
            TradeSimpleHeroInput(store: store, canUseAPI: canUseAPI, density: .compact)
            GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 0) {
                        GlobalNoticeStrip()
                        TradeSimpleOrderCard(store: store, showsExtendedHours: showsExtendedHours, density: .compact)
                            .padding(.bottom, TradeDensity.compact.sectionSpacing)
                        keypadColumn(density: .compact)
                    }
                    .frame(minHeight: viewport.size.height, alignment: .bottom)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.top, for: .sizeChanges)
            }
        }
    }

    private func orderColumn(density: TradeDensity) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                GlobalNoticeStrip()
                    .pageBleed()
                    .fixedSize(horizontal: false, vertical: true)
                Color.clear.frame(height: 0)
            }
            .layoutPriority(-1)

            Spacer(minLength: density.heroTopSpacing).layoutPriority(-2)

            TradeSimpleHeroInput(store: store, canUseAPI: canUseAPI, density: density)

            Spacer(minLength: density.heroBottomSpacing).layoutPriority(-2)

            TradeSimpleOrderCard(store: store, showsExtendedHours: showsExtendedHours, density: density)
                .padding(.bottom, density.sectionSpacing)
        }
    }

    private func keypadColumn(density: TradeDensity) -> some View {
        VStack(spacing: 0) {
            TradeSimpleQuickFillSection(store: store)
                .padding(.bottom, density.sectionSpacing)

            TradeSimpleActionSection(
                store: store,
                canUseAPI: canUseAPI,
                review: review
            )
            .padding(.bottom, density.actionSpacing)

            TradeNumberPad(rowHeight: density.keyHeight, action: handleMarketKey(_:))
                .onAppear { AppFeedback.shared.prepareHaptics() }
                .padding(.bottom, density.actionSpacing)
        }
    }

    private func handleMarketKey(_ key: TradeNumberPadKey) {
        let current = store.activeInputText
        if key == .backspace, TradeSellMaxPreview(store) != nil {
            store.setSimpleInputText(current)
            AppFeedback.play(.keypadDelete)
            return
        }
        let updated: String
        switch store.sizingMode {
        case .notional:
            updated = TradeInputFormat.applyKey(
                key,
                to: current,
                maxIntegerDigits: TradeInputLimit.notionalMaxIntegerDigits,
                maxFractionDigits: 2,
                maxTotalDigits: TradeInputLimit.notionalMaxTotalDigits
            )
        case .shares:
            updated = TradeInputFormat.applyKey(
                key,
                to: current,
                maxIntegerDigits: TradeInputLimit.sharesMaxIntegerDigits,
                maxFractionDigits: key == .decimal ? store.manualShareInputScale : store.maxShareInputScale,
                maxTotalDigits: TradeInputLimit.sharesMaxTotalDigits
            )
        }
        guard updated != current else { return }
        if key == .decimal, store.sizingMode == .shares, store.canEnableFractionalSharesByInput {
            enableFractionalShares(store: store, app: app, toastCenter: toastCenter, locale: locale)
        }
        store.setSimpleInputText(updated)
        switch key {
        case .backspace: AppFeedback.play(.keypadDelete)
        case .clear: AppFeedback.play(.keypadClear)
        case .decimal, .digit: AppFeedback.play(.keypadTap)
        }
    }
}

private struct TradeSellMaxPreview {
    let quantityText: String
    let estimatedNotional: Decimal?

    @MainActor
    init?(_ store: TradeStore) {
        guard let percent = store.activeQuickFillPercent, percent >= 1,
              store.draft.side == .sell, store.sizingMode == .shares else { return nil }
        let submission = store.resolvedSubmissionDraft(for: store.draft)
        guard submission.allowsLedgerDustSweep,
              let quantity = NumberParser.decimal(from: submission.quantityText), quantity > 0 else { return nil }
        quantityText = submission.quantityText
        estimatedNotional = store.estimatedExecutionPrice.flatMap { $0 > 0 ? quantity * $0 : nil }
    }
}

private extension TradeStore {
    var availableSellDisplayText: String {
        guard hasResolvedPosition else { return AppFormatter.placeholder }
        let quantity = canLiquidateFractionalPositionOnSellMax ? ledgerAvailableSellQuantity : availableSellQuantity
        let text = AppPrecision.plainDecimalString(quantity, scale: BrokerPrecision.maxShareQuantityDecimals)
        return normalizedSymbol.isEmpty ? text : "\(text) \(normalizedSymbol)"
    }

    var availableSellDisplayValue: Decimal {
        guard canLiquidateFractionalPositionOnSellMax, ledgerAvailableSellQuantity > availableSellQuantity else {
            return availableSellMarketValue
        }
        if let price = estimatedExecutionPrice, price > 0 {
            return ledgerAvailableSellQuantity * price
        }
        guard ledgerPositionQuantity > 0, positionMarketValue > 0 else { return 0 }
        return positionMarketValue * (ledgerAvailableSellQuantity / ledgerPositionQuantity)
    }
}

private struct TradeSimpleHeroInput: View {
    let store: TradeStore
    let canUseAPI: Bool
    let density: TradeDensity

    @Environment(\.locale) private var locale

    var body: some View {
        let preview = TradeSellMaxPreview(store)
        let formattedPrimaryText = TradeInputFormat.formattedDisplay(preview?.quantityText ?? store.activeInputText)
        let sizes = fontSizes(for: formattedPrimaryText.count)
        let primaryFontSize = density.fontScale * sizes.primary
        let unitFontSize = density.fontScale * sizes.unit
        let secondaryEstimateText = estimateText(notional: preview?.estimatedNotional ?? store.estimatedNotional)
        VStack(alignment: .center, spacing: density.heroSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(formattedPrimaryText)
                    .font(.system(size: primaryFontSize, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(showsSizeError ? AppTheme.ColorToken.error : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(preview == nil ? 0.68 : 0.45)
                    .overlay(alignment: .trailing) {
                        TradeBlinkingCursor(
                            color: store.draft.side.tradeActionTint,
                            width: 2.5,
                            height: round(primaryFontSize * 0.80)
                        )
                        .offset(x: 5)
                    }
                    .padding(.trailing, 6)

                Text(primaryUnitLabel)
                    .font(.system(size: unitFontSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity)
            .frame(height: density.heroHeight, alignment: .center)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(formattedPrimaryText) \(primaryUnitLabel)")

            Button {
                guard canToggleSizingMode else { return }
                AppFeedback.play(.selection)
                withAnimation(.easeOut(duration: 0.15)) {
                    store.toggleSizingMode()
                }
            } label: {
                HStack(spacing: 7) {
                    if canToggleSizingMode {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }

                    Text(secondaryEstimateText)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(estimateColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 16)
                .frame(minWidth: 160, minHeight: 36, maxHeight: 36)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: Capsule()
                )
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(TradeFlatPressButtonStyle())
            .disabled(!canToggleSizingMode)
            .accessibilityLabel(L10n.Trade.simpleSwitchUnit(locale: locale))
            .accessibilityValue(secondaryEstimateText)

            TradeInlineStatusStrip(status: status, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 4)
    }

    private var rawInputText: String {
        store.activeInputText
    }

    private var estimateColor: Color {
        if showsSizeError {
            return AppTheme.ColorToken.error
        }
        return canToggleSizingMode ? .primary : .secondary
    }

    private var showsSizeError: Bool {
        store.showsSizeError(canUseAPI: canUseAPI)
    }

    private func fontSizes(for length: Int) -> (primary: CGFloat, unit: CGFloat) {
        switch length {
        case 0...5:
            return (68, 32)
        case 6...7:
            return (56, 28)
        case 8...10:
            return (44, 24)
        default:
            return (34, 20)
        }
    }

    private var primaryUnitLabel: String {
        switch store.sizingMode {
        case .notional:
            return store.currencyCode
        case .shares:
            let symbol = store.normalizedSymbol
            return symbol.isEmpty ? L10n.Trade.simpleShares(locale: locale) : symbol
        }
    }

    private var canToggleSizingMode: Bool {
        switch store.sizingMode {
        case .notional:
            return true
        case .shares:
            guard store.canUseNotionalSizing else { return false }
            if store.draft.side == .sell, store.availableSellQuantity <= 0 {
                return false
            }
            return true
        }
    }

    private func estimateText(notional: Decimal?) -> String {
        let symbol = store.normalizedSymbol.isEmpty
            ? L10n.Trade.simpleShares(locale: locale)
            : store.normalizedSymbol

        switch store.sizingMode {
        case .notional:
            guard TradeInputFormat.hasPositiveValue(rawInputText) else {
                return "≈ 0 \(symbol)"
            }
            guard let estimatedQty = store.estimatedQuantity else {
                return "≈ \(AppFormatter.placeholder) \(symbol)"
            }
            return "≈ \(TradeFormat.quantity(estimatedQty, scale: store.quantityScale)) \(symbol)"
        case .shares:
            guard TradeInputFormat.hasPositiveValue(rawInputText) else {
                return "≈ \(AppFormatter.money(Decimal.zero, currencyCode: store.currencyCode))"
            }
            guard let estimatedNotional = notional, estimatedNotional > 0 else {
                return "≈ \(AppFormatter.placeholder)"
            }
            return "≈ \(AppFormatter.money(estimatedNotional, currencyCode: store.currencyCode))"
        }
    }

    private var status: TradeSimpleStatus? {
        if store.isLoadingContext {
            return nil
        }

        if !canUseAPI {
            return TradeSimpleStatus(
                systemImage: "key",
                text: L10n.Trade.addCredentialsBeforeOrder(locale: locale),
                tint: AppTheme.ColorToken.warning
            )
        }

        if TradeInputFormat.hasPositiveValue(rawInputText) {
            if let error = store.validation.errors.first {
                return TradeSimpleStatus(
                    systemImage: "exclamationmark.triangle.fill",
                    text: error,
                    tint: AppTheme.ColorToken.error
                )
            }

            if let warning = store.validation.warnings.first {
                return TradeSimpleStatus(
                    systemImage: "exclamationmark.circle",
                    text: warning,
                    tint: AppTheme.ColorToken.warning
                )
            }
        }

        if let message = store.message {
            return TradeSimpleStatus(
                systemImage: "info.circle",
                text: message,
                tint: AppTheme.ColorToken.icon
            )
        }

        return nil
    }
}

private struct TradeSimpleOrderCard: View {
    let store: TradeStore
    let showsExtendedHours: Bool
    let density: TradeDensity

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            TradeFundingSummary(store: store, showsDetails: true)
                .padding(.horizontal, 16)
                .padding(.vertical, density.rowInset + 3)

            if showsExtendedHours && store.supportsExtendedHoursTrading {
                AppSheetDivider()
                    .padding(.horizontal, 16)

                extendedHoursRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, density.rowInset)
            }

            if store.canToggleMarginMode {
                AppSheetDivider()
                    .padding(.horizontal, 16)

                marginRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, density.rowInset)
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private var extendedHoursRow: some View {
        Toggle(isOn: extendedHoursBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.Trade.limitExtendedHours(locale: locale))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)

                if store.draft.extendedHours {
                    Text(L10n.Trade.simpleExtendedHoursProtectiveHint(locale: locale))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44)
        .tint(.green)
    }

    private var marginRow: some View {
        TradeMarginToggle(store: store, isOn: marginBinding)
    }

    private var extendedHoursBinding: Binding<Bool> {
        Binding(
            get: { store.draft.extendedHours },
            set: { newValue in
                withAnimation(.easeOut(duration: 0.18)) {
                    store.setExtendedHours(newValue)
                }
            }
        )
    }

    private var marginBinding: Binding<Bool> {
        Binding(
            get: { store.isMarginEnabled },
            set: { newValue in
                if newValue { AppFeedback.play(.warning) }
                withAnimation(.easeOut(duration: 0.18)) {
                    store.setMarginEnabled(newValue)
                }
            }
        )
    }
}

@MainActor
private func enableFractionalShares(
    store: TradeStore,
    app: AppModel,
    toastCenter: AppToastCenter,
    locale: Locale
) {
    store.setAllowsFractionalShares(true)
    app.allowsFractionalShares = true
    toastCenter.show(L10n.Trade.fractionalEnabledByInput(locale: locale), duration: .seconds(2.4))
}

private struct TradeSimpleQuickFillSection: View {
    let store: TradeStore

    @Environment(\.locale) private var locale

    var body: some View {
        TradeSimpleQuickFillRow(
            items: quickFillItems,
            selectedPercent: store.activeQuickFillPercent,
            isDisabled: !store.quickFillAvailable
        ) { percent in
            AppFeedback.play(.selection)
            store.fillQuickAmount(percent: percent)
        }
    }

    private var quickFillItems: [TradeSimpleQuickFillItem] {
        [
            TradeSimpleQuickFillItem(title: "25%", percent: Decimal(string: "0.25")!),
            TradeSimpleQuickFillItem(title: "50%", percent: Decimal(string: "0.50")!),
            TradeSimpleQuickFillItem(title: "75%", percent: Decimal(string: "0.75")!),
            TradeSimpleQuickFillItem(title: L10n.Trade.simpleMax(locale: locale), percent: Decimal(string: "1.0")!)
        ]
    }
}

private struct TradeSimpleActionSection: View {
    let store: TradeStore
    let canUseAPI: Bool
    let review: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        TradeSimpleActionButton(state: buttonState, action: review)
    }

    private var reviewActionTitle: String {
        L10n.Trade.simpleReviewSide(
            side: store.draft.side.titleText(locale: locale),
            locale: locale
        )
    }

    private var buttonState: TradeSimpleActionButtonState {
        let actionTint = store.draft.side.tradeActionTint

        if store.isLoadingContext {
            return TradeSimpleActionButtonState(
                title: reviewActionTitle,
                tint: actionTint,
                isEnabled: false
            )
        }

        if store.isSubmitting {
            return TradeSimpleActionButtonState(
                title: L10n.Trade.simpleSubmitting(locale: locale),
                tint: actionTint,
                isEnabled: false,
                showsProgress: true
            )
        }

        return TradeSimpleActionButtonState(
            title: reviewActionTitle,
            tint: actionTint,
            isEnabled: canUseAPI && store.validation.canSubmit,
            accessibilityHint: disabledReasonHint
        )
    }

    private var disabledReasonHint: String? {
        if !canUseAPI {
            return L10n.Trade.addCredentialsBeforeOrder(locale: locale)
        }
        return store.validation.firstIssue?.message
    }
}

private enum TradeLimitFocusedField: Hashable {
    case limitPrice
    case quantity
    case takeProfitPrice
    case stopLossPrice
}

private struct TradeLimitContentLayout: View {
    let store: TradeStore
    let canUseAPI: Bool
    let showsExtendedHours: Bool
    let review: () -> Void

    @FocusState private var focusedField: TradeLimitFocusedField?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                AdaptiveColumns(spacing: 14) {
                    TradeLimitAssetHeader(store: store)
                        .padding(.bottom, 2)
                        .adaptiveColumn(.leading)

                    TradeLimitPriceCard(store: store, focusedField: $focusedField)
                        .id("limitPriceCard")
                        .adaptiveColumn(.leading)

                    TradeLimitQuantityCard(store: store, canUseAPI: canUseAPI, focusedField: $focusedField)
                        .id("limitQuantityCard")
                        .adaptiveColumn(.trailing)

                    TradeLimitTakeProfitStopLossCard(store: store, focusedField: $focusedField)
                        .id("limitBracketCard")
                        .adaptiveColumn(.trailing)

                    TradeLimitOptionsBar(store: store, showsExtendedHours: showsExtendedHours)
                        .adaptiveColumn(.leading)
                }
                .padding(.top, 10)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    if focusedField != nil {
                        focusedField = nil
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(focusedField == nil ? .basedOnSize : .always)
            .onChange(of: focusedField) { _, field in
                guard let field else { return }
                let targetID: String
                switch field {
                case .limitPrice:
                    targetID = "limitPriceCard"
                case .quantity:
                    targetID = "limitQuantityCard"
                case .takeProfitPrice, .stopLossPrice:
                    targetID = "limitBracketCard"
                }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
            }
            .onChange(of: store.draft.takeProfitStopLossEnabled) { _, enabled in
                if enabled {
                    focusedField = nil
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("limitBracketCard", anchor: .center)
                    }
                } else if focusedField == .takeProfitPrice || focusedField == .stopLossPrice {
                    focusedField = nil
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlobalNoticeStrip().pageBleed()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TrailingColumn {
                VStack(spacing: 6) {
                    TradeLimitStatusSection(store: store, canUseAPI: canUseAPI)

                    TradeLimitActionSection(
                        store: store,
                        canUseAPI: canUseAPI,
                        review: {
                            focusedField = nil
                            review()
                        }
                    )
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 8)
            .background(
                AppTheme.ColorToken.pageBackground
                    .ignoresSafeArea(edges: .bottom)
            )
        }
    }
}

private struct TradeValueRow<Title: View, Value: View>: View {
    @ViewBuilder let title: Title
    @ViewBuilder let value: Value

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title
                Spacer(minLength: 0)
                value
            }

            VStack(alignment: .leading, spacing: 4) {
                title
                value
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct TradeFundingSummary: View {
    let store: TradeStore
    let showsDetails: Bool

    @Environment(\.locale) private var locale

    var body: some View {
        TradeValueRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(fundingTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                if showsDetails, let fundingSubtitle {
                    Text(fundingSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } value: {
            VStack(alignment: .trailing, spacing: 2) {
                Text(fundingPrimaryValue)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.16), value: fundingPrimaryValue)

                if showsDetails, let fundingSecondaryValue {
                    Text(fundingSecondaryValue)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fundingTitle: String {
        switch store.draft.side {
        case .buy:
            return store.isMarginEnabled
                ? L10n.Trade.simpleMarginBuyingPower(locale: locale)
                : L10n.Trade.simpleCashBuyingPower(locale: locale)
        case .sell:
            return store.isShortSellModeActive
                ? L10n.Trade.simpleShortBuyingPower(locale: locale)
                : L10n.Trade.simpleAvailablePosition(locale: locale)
        }
    }

    private var fundingSubtitle: String? {
        if !store.assetSupportsFractionalShares {
            return L10n.Trade.simpleWholeSharesOnly(locale: locale)
        }
        return nil
    }

    private var fundingPrimaryValue: String {
        switch store.draft.side {
        case .buy:
            return AppFormatter.money(store.effectiveBuyingPower, currencyCode: store.currencyCode)
        case .sell:
            if store.isShortSellModeActive {
                return AppFormatter.money(store.accountBuyingPower, currencyCode: store.currencyCode)
            }
            return store.availableSellDisplayText
        }
    }

    private var fundingSecondaryValue: String? {
        if store.draft.side == .sell, store.availableSellQuantity > 0 {
            return "≈ \(AppFormatter.money(store.availableSellDisplayValue, currencyCode: store.currencyCode))"
        }
        return nil
    }
}

private struct TradeLimitAssetHeader: View {
    let store: TradeStore

    var body: some View {
        TradeFundingSummary(store: store, showsDetails: false)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
    }
}

private struct TradeLimitPriceCard: View {
    @Environment(\.marketColors) private var market
    let store: TradeStore
    let focusedField: FocusState<TradeLimitFocusedField?>.Binding

    @Environment(\.locale) private var locale
    @State private var selectedBookChip: OrderPriceBookSelection?

    var body: some View {
        OrderPriceEditorCard(
            title: L10n.Trade.limitPrice(locale: locale),
            value: store.draft.limitPriceText,
            accentTint: store.draft.side.tradeActionTint,
            focusedField: focusedField,
            focusValue: .limitPrice,
            deltaDisplay: priceDeltaDisplay,
            canStep: canStepPrice,
            bidPrice: store.bidPrice,
            midPrice: store.defaultLimitReferencePrice,
            askPrice: store.askPrice,
            currencyCode: store.currencyCode,
            selectedBookChip: $selectedBookChip,
            sanitize: TradeInputFormat.sanitizePrice,
            onCommitText: { store.setLimitPriceText($0) },
            onStep: { store.stepLimitPrice(steps: $0) },
            onSelectBookChip: { selection in
                switch selection {
                case .bid:
                    store.fillLimitFromBid()
                case .mid:
                    store.fillLimitFromMid()
                case .ask:
                    store.fillLimitFromAsk()
                }
            }
        )
        .onChange(of: store.normalizedSymbol) { _, _ in
            selectedBookChip = nil
        }
    }

    private var canStepPrice: Bool {
        !store.draft.limitPriceText.isEmpty || store.defaultLimitReferencePrice != nil || store.marketReferencePrice != nil
    }

    private var priceDeltaDisplay: (text: String, tint: Color)? {
        guard let fraction = store.limitPriceDeltaFraction, abs(fraction) >= 0.0001 else {
            return nil
        }

        let isPositive = fraction > 0
        let sign = isPositive ? "+" : ""
        let percentText = "\(sign)\(AppFormatter.percent(fraction, fractionLength: 2))"
        let label = L10n.Trade.limitVsMarket(percentText, locale: locale)
        let tint: Color = isPositive ? market.up : market.down
        return (label, tint)
    }
}

private struct TradeLimitQuantityCard: View {
    let store: TradeStore
    let canUseAPI: Bool
    let focusedField: FocusState<TradeLimitFocusedField?>.Binding

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    var body: some View {
        let preview = TradeSellMaxPreview(store)
        let displayQuantity = isFocused || store.draft.quantityText.isEmpty
            ? nil : preview?.quantityText ?? store.draft.quantityText
        let quantityColor: Color = showsSizeError ? AppTheme.ColorToken.error : .primary
        VStack(spacing: 14) {
            TradeValueRow {
                (store.isCryptoAsset
                    ? Text(L10n.PositionDetail.quantity)
                    : Text(L10n.Trade.limitNumberOfShares(locale: locale)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isFocused ? .primary : .secondary)
            } value: {
                let label = Text(
                    store.draft.side == .buy
                        ? L10n.Trade.simpleEstimatedDebit(locale: locale)
                        : L10n.Trade.simpleEstimatedCredit(locale: locale)
                )
                .foregroundStyle(.secondary)
                let amount = Text(AppFormatter.money(preview?.estimatedNotional ?? store.estimatedNotional, currencyCode: store.currencyCode))
                    .foregroundStyle(estimatedNotionalColor)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        label
                        amount
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        label
                        amount
                    }
                }
                .font(.subheadline.weight(.semibold).monospacedDigit())
            }

            ZStack {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TradeSanitizedTextField(
                        "0",
                        value: store.draft.quantityText,
                        sanitize: sanitizeQuantity
                    ) { sanitized in
                        if sanitized.contains("."),
                           !store.draft.quantityText.contains("."),
                           store.canEnableFractionalSharesByInput {
                            enableFractionalShares(store: store, app: app, toastCenter: toastCenter, locale: locale)
                        }
                        store.setLimitQuantityText(sanitized)
                    }
                        .keyboardType(store.manualShareInputScale > 0 ? .decimalPad : .numberPad)
                        .focused(focusedField, equals: .quantity)
                        .multilineTextAlignment(.center)
                        .font(.system(size: store.isCryptoAsset ? 22 : 34, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(displayQuantity == nil ? quantityColor : .clear)
                        .tint(store.draft.side.tradeActionTint)
                        .frame(maxWidth: store.isCryptoAsset ? 240 : 180)
                        .overlay {
                            if let displayQuantity {
                                Text(displayQuantity)
                                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(quantityColor)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.4)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .accessibilityValue(displayQuantity ?? store.draft.quantityText)

                    Text(unitLabel)
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.leading, store.isCryptoAsset ? 0 : 44)
                .padding(.trailing, 44)
                .frame(maxWidth: .infinity)
                .frame(height: 50, alignment: .center)

                if !store.draft.quantityText.isEmpty {
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            AppFeedback.play(.keypadClear)
                            store.setLimitQuantityText("")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(Color(.tertiaryLabel))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.Trade.simpleDelete(locale: locale))
                    }
                }
            }
            .frame(height: 50)

            TradeSimpleQuickFillRow(
                items: quickFillItems,
                selectedPercent: store.activeQuickFillPercent,
                style: .embedded,
                isDisabled: !store.quickFillAvailable
            ) { percent in
                AppFeedback.play(.selection)
                store.fillQuickAmount(percent: percent)
                focusedField.wrappedValue = nil
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(store.draft.side.tradeActionTint.opacity(0.55), lineWidth: 1.5)
            }
        }
    }

    private var estimatedNotionalColor: Color {
        if showsSizeError {
            return AppTheme.ColorToken.error
        }
        return store.estimatedNotional != nil ? .primary : .secondary
    }

    private var showsSizeError: Bool {
        store.showsSizeError(canUseAPI: canUseAPI)
    }

    private func sanitizeQuantity(_ rawValue: String) -> String {
        TradeInputFormat.sanitize(
            rawValue,
            maxIntegerDigits: TradeInputLimit.sharesMaxIntegerDigits,
            maxFractionDigits: store.manualShareInputScale
        )
    }

    private var isFocused: Bool {
        focusedField.wrappedValue == .quantity
    }

    private var unitLabel: String {
        let symbol = store.normalizedSymbol
        return symbol.isEmpty ? L10n.Trade.simpleShares(locale: locale) : symbol
    }

    private var quickFillItems: [TradeSimpleQuickFillItem] {
        [
            TradeSimpleQuickFillItem(title: "25%", percent: Decimal(string: "0.25")!),
            TradeSimpleQuickFillItem(title: "50%", percent: Decimal(string: "0.50")!),
            TradeSimpleQuickFillItem(title: "75%", percent: Decimal(string: "0.75")!),
            TradeSimpleQuickFillItem(title: L10n.Trade.simpleMax(locale: locale), percent: Decimal(string: "1.0")!)
        ]
    }
}

private struct TradeLimitTakeProfitStopLossCard: View {
    @Environment(\.marketColors) private var market
    let store: TradeStore
    let focusedField: FocusState<TradeLimitFocusedField?>.Binding

    @Environment(\.locale) private var locale

    private let bracketPresets: [Decimal] = [
        Decimal(string: "0.03")!,
        Decimal(string: "0.05")!,
        Decimal(string: "0.10")!,
        Decimal(string: "0.15")!
    ]

    var body: some View {
        if store.canUseTakeProfitStopLoss {
            VStack(spacing: 0) {
                headerRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                if store.draft.takeProfitStopLossEnabled {
                    AppSheetDivider()
                        .padding(.horizontal, 16)

                    takeProfitSection
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)

                    AppSheetDivider()
                        .padding(.horizontal, 16)

                    stopLossSection
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)

                    if let ratio = store.takeProfitStopLossRiskRewardRatio {
                        AppSheetDivider()
                            .padding(.horizontal, 16)

                        riskRewardFooter(ratio: ratio)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                    }
                }
            }
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
        }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.Trade.limitTakeProfitStopLoss(locale: locale))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if store.draft.takeProfitStopLossEnabled,
                   !store.draft.hasTakeProfitPrice,
                   !store.draft.hasStopLossPrice {
                    Text(L10n.Trade.limitTakeProfitStopLossHint(locale: locale))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            Toggle("", isOn: enabledBinding)
                .labelsHidden()
                .controlSize(.small)
                .tint(.green)
                .accessibilityLabel(L10n.Trade.limitTakeProfitStopLoss(locale: locale))
        }
    }

    private var takeProfitSection: some View {
        TradeLimitBracketPriceRow(
            title: L10n.Trade.limitTakeProfitPrice(locale: locale),
            text: takeProfitBinding,
            placeholder: L10n.Trade.limitOptionalPricePlaceholder(locale: locale),
            field: .takeProfitPrice,
            focusedField: focusedField,
            metricText: takeProfitMetric?.text,
            metricTint: takeProfitMetric?.tint ?? .secondary,
            canStep: canStepPrices,
            presets: bracketPresets.map { pct in
                let sign = store.draft.side == .buy ? "+" : "-"
                return TradeBracketPresetItem(
                    title: "\(sign)\(AppFormatter.percent(NSDecimalNumber(decimal: pct).doubleValue, fractionLength: 0))",
                    percent: pct,
                    isSelected: store.isTakeProfitPresetSelected(pct)
                )
            },
            presetsEnabled: store.limitPriceDecimal != nil,
            onStep: { steps in
                store.stepTakeProfitPrice(steps: steps)
            },
            onClear: {
                AppFeedback.play(.keypadClear)
                store.setTakeProfitPriceText("")
            },
            onPreset: { percent in
                AppFeedback.play(.selection)
                store.applyTakeProfitPreset(percent: percent)
                focusedField.wrappedValue = nil
            }
        )
    }

    private var stopLossSection: some View {
        TradeLimitBracketPriceRow(
            title: L10n.Trade.limitStopLossPrice(locale: locale),
            text: stopLossBinding,
            placeholder: L10n.Trade.limitOptionalPricePlaceholder(locale: locale),
            field: .stopLossPrice,
            focusedField: focusedField,
            metricText: stopLossMetric?.text,
            metricTint: stopLossMetric?.tint ?? .secondary,
            canStep: canStepPrices,
            presets: bracketPresets.map { pct in
                let sign = store.draft.side == .buy ? "-" : "+"
                return TradeBracketPresetItem(
                    title: "\(sign)\(AppFormatter.percent(NSDecimalNumber(decimal: pct).doubleValue, fractionLength: 0))",
                    percent: pct,
                    isSelected: store.isStopLossPresetSelected(pct)
                )
            },
            presetsEnabled: store.limitPriceDecimal != nil,
            onStep: { steps in
                store.stepStopLossPrice(steps: steps)
            },
            onClear: {
                AppFeedback.play(.keypadClear)
                store.setStopLossPriceText("")
            },
            onPreset: { percent in
                AppFeedback.play(.selection)
                store.applyStopLossPreset(percent: percent)
                focusedField.wrappedValue = nil
            }
        )
    }

    private var takeProfitBinding: Binding<String> {
        Binding(
            get: { store.draft.takeProfitPriceText },
            set: { store.setTakeProfitPriceText(TradeInputFormat.sanitizePrice($0)) }
        )
    }

    private var stopLossBinding: Binding<String> {
        Binding(
            get: { store.draft.stopLossPriceText },
            set: { store.setStopLossPriceText(TradeInputFormat.sanitizePrice($0)) }
        )
    }

    private func riskRewardFooter(ratio: Decimal) -> some View {
        HStack(spacing: 8) {
            Text(L10n.Trade.limitRiskRewardRatio(locale: locale))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Text(formattedRiskReward(ratio))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { store.draft.takeProfitStopLossEnabled },
            set: { newValue in
                withAnimation(.easeOut(duration: 0.18)) {
                    store.setTakeProfitStopLossEnabled(newValue)
                }
            }
        )
    }

    private var canStepPrices: Bool {
        store.limitPriceDecimal != nil || store.defaultLimitReferencePrice != nil || store.marketReferencePrice != nil
    }

    private var takeProfitMetric: (text: String, tint: Color)? {
        returnMetric(fraction: store.takeProfitReturnFraction, profitLoss: store.estimatedTakeProfitPnL)
    }

    private var stopLossMetric: (text: String, tint: Color)? {
        returnMetric(fraction: store.stopLossReturnFraction, profitLoss: store.estimatedStopLossPnL)
    }

    private func returnMetric(fraction: Double?, profitLoss: Decimal?) -> (text: String, tint: Color)? {
        guard let fraction = AppPrecision.decimal(from: fraction) else { return nil }
        let direction = MarketDirection.priceChange(amount: profitLoss, ratio: fraction, fractionLength: 2)
        let percentText = AppFormatter.signedPercent(fraction, fractionLength: 2)
        guard let profitLoss else { return (percentText, market.color(for: direction)) }
        let moneyText = AppFormatter.signedMoney(profitLoss, currencyCode: store.currencyCode)
        return ("\(moneyText) (\(percentText))", market.color(for: direction))
    }

    private func formattedRiskReward(_ ratio: Decimal) -> String {
        let doubleValue = NSDecimalNumber(decimal: ratio).doubleValue
        return String(format: "%.2f : 1", doubleValue)
    }
}

private struct TradeBracketPresetItem: Identifiable {
    let title: String
    let percent: Decimal
    let isSelected: Bool

    var id: String { "\(title)-\(percent)" }
}

private struct TradeLimitBracketPriceRow: View {
    let title: String
    let text: Binding<String>
    let placeholder: String
    let field: TradeLimitFocusedField
    let focusedField: FocusState<TradeLimitFocusedField?>.Binding
    let metricText: String?
    let metricTint: Color
    let canStep: Bool
    let presets: [TradeBracketPresetItem]
    let presetsEnabled: Bool
    let onStep: (Int) -> Void
    let onClear: () -> Void
    let onPreset: (Decimal) -> Void

    @Environment(\.locale) private var locale

    private var isFocused: Bool {
        focusedField.wrappedValue == field
    }

    private var hasValue: Bool {
        !text.wrappedValue.isEmpty
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isFocused ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let metricText {
                    Text(metricText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(metricTint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(minHeight: 18)

            HStack(spacing: 10) {
                TradeLimitStepperButton(
                    systemImage: "minus",
                    accessibilityLabel: L10n.Trade.limitDecreasePrice(locale: locale)
                ) {
                    onStep(-1)
                }
                .disabled(!canStep)

                ZStack {
                    HStack(alignment: .center, spacing: 2) {
                        if hasValue || isFocused {
                            Text(verbatim: "$")
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundStyle(hasValue ? .secondary : Color(.tertiaryLabel))
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        TradeSanitizedTextField(
                            placeholder,
                            value: text.wrappedValue,
                            sanitize: TradeInputFormat.sanitizePrice
                        ) { sanitized in
                            text.wrappedValue = sanitized
                        }
                            .keyboardType(.decimalPad)
                            .focused(focusedField, equals: field)
                            .multilineTextAlignment(.center)
                            .font(
                                hasValue || isFocused
                                    ? .system(size: 22, weight: .bold, design: .rounded).monospacedDigit()
                                    : .subheadline.weight(.medium)
                            )
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, hasValue ? 44 : 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44, alignment: .center)
                    .background(
                        Color(.tertiarySystemFill).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay {
                        if isFocused {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.32), lineWidth: 1.5)
                        }
                    }

                    if hasValue {
                        HStack {
                            Spacer(minLength: 0)
                            Button(action: onClear) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Color(.tertiaryLabel))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.Trade.simpleDelete(locale: locale))
                            .padding(.trailing, 4)
                        }
                    }
                }

                TradeLimitStepperButton(
                    systemImage: "plus",
                    accessibilityLabel: L10n.Trade.limitIncreasePrice(locale: locale)
                ) {
                    onStep(1)
                }
                .disabled(!canStep)
            }

            HStack(spacing: 8) {
                ForEach(presets) { preset in
                    Button {
                        onPreset(preset.percent)
                    } label: {
                        Text(preset.title)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(presetTextColor(isSelected: preset.isSelected))
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(
                                presetFillColor(isSelected: preset.isSelected),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(TradeFlatPressButtonStyle())
                    .disabled(!presetsEnabled)
                    .accessibilityAddTraits(preset.isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func presetTextColor(isSelected: Bool) -> Color {
        if !presetsEnabled {
            return Color(.tertiaryLabel)
        }
        return isSelected ? Color(.systemBackground) : .primary
    }

    private func presetFillColor(isSelected: Bool) -> Color {
        if !presetsEnabled {
            return Color(.tertiarySystemFill).opacity(0.35)
        }
        if isSelected {
            return Color.primary
        }
        return Color(.tertiarySystemFill).opacity(0.68)
    }
}

private struct TradeLimitOptionsBar: View {
    let store: TradeStore
    let showsExtendedHours: Bool

    @Environment(\.locale) private var locale

    private let options: [TimeInForce] = [.day, .gtc]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(L10n.Trade.limitTimeInForce(locale: locale))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Picker(L10n.Trade.limitTimeInForce(locale: locale), selection: timeInForceBinding) {
                    ForEach(options) { tif in
                        Text(tif.title).tag(tif)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 126)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if showsExtendedHours && store.supportsExtendedHoursTrading {
                AppSheetDivider()
                    .padding(.horizontal, 16)

                Toggle(isOn: extendedHoursBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.Trade.limitExtendedHours(locale: locale))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)

                        if store.draft.takeProfitStopLossEnabled {
                            Text(L10n.Trade.limitTakeProfitStopLossRegularHoursOnly(locale: locale))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
                .tint(.green)
                .disabled(store.draft.takeProfitStopLossEnabled)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if store.canToggleMarginMode {
                AppSheetDivider()
                    .padding(.horizontal, 16)

                TradeMarginToggle(store: store, isOn: marginBinding)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private var timeInForceBinding: Binding<TimeInForce> {
        Binding(
            get: { store.draft.timeInForce == .gtc ? .gtc : .day },
            set: { newValue in
                AppFeedback.play(.selection)
                store.setTimeInForce(newValue)
            }
        )
    }

    private var extendedHoursBinding: Binding<Bool> {
        Binding(
            get: { store.draft.extendedHours },
            set: { newValue in
                store.setExtendedHours(newValue)
            }
        )
    }

    private var marginBinding: Binding<Bool> {
        Binding(
            get: { store.isMarginEnabled },
            set: { newValue in
                if newValue { AppFeedback.play(.warning) }
                withAnimation(.easeOut(duration: 0.18)) {
                    store.setMarginEnabled(newValue)
                }
            }
        )
    }
}

private struct TradeLimitStatusSection: View {
    let store: TradeStore
    let canUseAPI: Bool

    @Environment(\.locale) private var locale

    var body: some View {
        TradeInlineStatusStrip(status: status, reservesSpace: false)
            .padding(.horizontal, 4)
    }

    private var status: TradeSimpleStatus? {
        if store.isLoadingContext {
            return nil
        }

        if !canUseAPI {
            return TradeSimpleStatus(
                systemImage: "key",
                text: L10n.Trade.addCredentialsBeforeOrder(locale: locale),
                tint: AppTheme.ColorToken.warning
            )
        }

        if store.hasRequiredInputs {
            if let issue = store.validation.issues.first(where: { $0.kind != .missingTakeProfitOrStopLoss }) {
                return TradeSimpleStatus(
                    systemImage: "exclamationmark.triangle.fill",
                    text: issue.message,
                    tint: AppTheme.ColorToken.error
                )
            }

            if let warning = store.validation.warnings.first {
                return TradeSimpleStatus(
                    systemImage: "exclamationmark.circle",
                    text: warning,
                    tint: AppTheme.ColorToken.warning
                )
            }
        }

        if let message = store.message, store.hasRequiredInputs {
            return TradeSimpleStatus(
                systemImage: "info.circle",
                text: message,
                tint: AppTheme.ColorToken.icon
            )
        }

        return nil
    }
}

private struct TradeLimitActionSection: View {
    let store: TradeStore
    let canUseAPI: Bool
    let review: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        TradeSimpleActionButton(state: buttonState, action: review)
    }

    private var reviewActionTitle: String {
        L10n.Trade.simpleReviewSide(
            side: store.draft.side.titleText(locale: locale),
            locale: locale
        )
    }

    private var buttonState: TradeSimpleActionButtonState {
        let tint = store.draft.side.tradeActionTint

        if store.isLoadingContext {
            return TradeSimpleActionButtonState(
                title: reviewActionTitle,
                tint: tint,
                isEnabled: false
            )
        }

        if store.isSubmitting {
            return TradeSimpleActionButtonState(
                title: L10n.Trade.simpleSubmitting(locale: locale),
                tint: tint,
                isEnabled: false,
                showsProgress: true
            )
        }

        if canUseAPI, store.hasRequiredInputs, store.validation.firstIssue?.kind == .missingTakeProfitOrStopLoss {
            return TradeSimpleActionButtonState(
                title: L10n.Trade.limitSetTakeProfitOrStopLoss(locale: locale),
                tint: tint,
                isEnabled: false,
                accessibilityHint: store.validation.firstIssue?.message
            )
        }

        return TradeSimpleActionButtonState(
            title: reviewActionTitle,
            tint: tint,
            isEnabled: canUseAPI && store.validation.canSubmit,
            accessibilityHint: disabledReasonHint
        )
    }

    private var disabledReasonHint: String? {
        if !canUseAPI {
            return L10n.Trade.addCredentialsBeforeOrder(locale: locale)
        }
        return store.validation.firstIssue?.message
    }
}

private struct TradeOrderLimitsTaskID: Hashable {
    let request: TradeOrderLimitsRequest?
    let accountID: String?
    let refreshToken: UInt64
}

private struct TradeMarginToggle: View {
    let store: TradeStore
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            TradeMarginToggleLabel(store: store)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44)
        .tint(AppTheme.ColorToken.warning)
    }
}

private struct TradeMarginToggleLabel: View {
    @Environment(\.locale) private var locale
    let store: TradeStore

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(
                store.draft.side == .buy
                    ? L10n.Trade.marginToggleBuy(locale: locale)
                    : L10n.Trade.marginToggleSell(locale: locale)
            )
            .font(.subheadline.weight(.medium))
            .foregroundStyle(store.isMarginEnabled ? AppTheme.ColorToken.warning : .primary)

            if let marginBuyingPower {
                let label = L10n.Trade.simpleMarginBuyingPower(locale: locale)
                let amount = AppFormatter.money(marginBuyingPower, currencyCode: store.currencyCode)
                ViewThatFits(in: .horizontal) {
                    Text("\(label) \(amount)")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label)
                        Text(amount)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private var marginBuyingPower: Decimal? {
        guard store.draft.side == .buy, !store.isMarginEnabled else { return nil }
        return store.accountBuyingPower
    }
}

struct TradeBlinkingCursor: View {
    let color: Color
    var width: CGFloat = 2.5
    var height: CGFloat = 46

    @State private var isVisible = true

    var body: some View {
        RoundedRectangle(cornerRadius: width / 2, style: .continuous)
            .fill(color)
            .frame(width: width, height: height)
            .opacity(isVisible ? 1 : 0.08)
            .onAppear {
                isVisible = true
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    isVisible = false
                }
            }
            .onDisappear {
                isVisible = true
            }
    }
}

struct TradeInlineStatusStrip: View {
    let status: TradeSimpleStatus?
    var alignment: Alignment = .leading
    var reservesSpace: Bool = true

    var body: some View {
        if let status {
            HStack(spacing: 6) {
                Image(systemName: status.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(status.tint)

                Text(status.text)
                    .font(AppTypography.caption.weight(.medium))
                    .foregroundStyle(status.tint == AppTheme.ColorToken.error ? AppTheme.ColorToken.error : .secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 20, alignment: alignment)
        } else if reservesSpace {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 20, alignment: alignment)
        }
    }
}

struct TradeSimpleStatus {
    let systemImage: String
    let text: String
    let tint: Color
}

struct TradeSimpleActionButtonState {
    let title: String
    let tint: Color
    let isEnabled: Bool
    var showsProgress = false
    var accessibilityHint: String? = nil
}

struct TradeSimpleActionButton: View {
    let state: TradeSimpleActionButtonState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if state.showsProgress {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }

                Text(state.title)
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .padding(.horizontal, 16)
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(backgroundColor, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(TradeFlatPressButtonStyle())
        .disabled(!state.isEnabled)
        .accessibilityHint(state.accessibilityHint ?? "")
    }

    private var foregroundColor: Color {
        if state.isEnabled || state.showsProgress {
            return .white
        }
        return Color(.secondaryLabel)
    }

    private var backgroundColor: Color {
        if state.isEnabled || state.showsProgress {
            return state.tint
        }
        return Color(.tertiarySystemFill)
    }
}

struct TradeSimpleQuickFillRow: View {
    enum Style {
        case regular
        case embedded

        var height: CGFloat {
            switch self {
            case .regular:
                40
            case .embedded:
                38
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .regular:
                10
            case .embedded:
                10
            }
        }

        var spacing: CGFloat {
            8
        }

        var font: Font {
            .subheadline.weight(.semibold).monospacedDigit()
        }
    }

    let items: [TradeSimpleQuickFillItem]
    var selectedPercent: Decimal? = nil
    var style: Style = .regular
    var isDisabled = false
    let action: (Decimal) -> Void

    var body: some View {
        HStack(spacing: style.spacing) {
            ForEach(items) { item in
                let isSelected = !isDisabled && selectedPercent == item.percent
                Button {
                    action(item.percent)
                } label: {
                    Text(item.title)
                        .font(style.font)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(textColor(isSelected: isSelected))
                        .frame(maxWidth: .infinity)
                        .frame(height: style.height)
                        .background(
                            fillColor(isSelected: isSelected),
                            in: RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TradeFlatPressButtonStyle())
                .disabled(isDisabled)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func textColor(isSelected: Bool) -> Color {
        if isDisabled {
            return Color(.tertiaryLabel)
        }
        return isSelected ? Color(.systemBackground) : .primary
    }

    private func fillColor(isSelected: Bool) -> Color {
        if isDisabled {
            return style == .embedded
                ? Color(.tertiarySystemFill).opacity(0.35)
                : AppTheme.ColorToken.groupedSurface.opacity(0.55)
        }
        if isSelected {
            return Color.primary
        }
        return style == .embedded
            ? Color(.tertiarySystemFill).opacity(0.68)
            : AppTheme.ColorToken.groupedSurface
    }
}

struct TradeSimpleQuickFillItem: Identifiable {
    let title: String
    let percent: Decimal

    var id: String {
        "\(title)-\(percent)"
    }
}

struct TradeFlatPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

enum TradeNumberPadKey: Identifiable, Equatable {
    case digit(String)
    case decimal
    case backspace
    case clear

    var id: String {
        switch self {
        case .digit(let value):
            return value
        case .decimal:
            return "decimal"
        case .backspace:
            return "backspace"
        case .clear:
            return "clear"
        }
    }
}

struct TradeNumberPad: View {
    var rowHeight: CGFloat = 55
    let action: (TradeNumberPadKey) -> Void

    @Environment(\.locale) private var locale

    private static let rows: [[TradeNumberPadKey]] = [
        [.digit("1"), .digit("2"), .digit("3")],
        [.digit("4"), .digit("5"), .digit("6")],
        [.digit("7"), .digit("8"), .digit("9")],
        [.decimal, .digit("0"), .backspace]
    ]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(0..<Self.rows.count, id: \.self) { rowIndex in
                HStack(spacing: 8) {
                    ForEach(Self.rows[rowIndex]) { key in
                        keyButton(for: key)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func keyButton(for key: TradeNumberPadKey) -> some View {
        let baseButton = Button {
            action(key)
        } label: {
            TradeNumberPadKeyLabel(key: key)
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(TradeNumberPadButtonStyle())
        .accessibilityLabel(accessibilityLabel(for: key))

        if key == .backspace {
            baseButton.simultaneousGesture(
                LongPressGesture(minimumDuration: 0.4)
                    .onEnded { _ in
                        action(.clear)
                    }
            )
        } else {
            baseButton
        }
    }

    private func accessibilityLabel(for key: TradeNumberPadKey) -> String {
        switch key {
        case .digit(let value):
            return value
        case .decimal:
            return L10n.Trade.simpleDecimalPoint(locale: locale)
        case .backspace, .clear:
            return L10n.Trade.simpleDelete(locale: locale)
        }
    }
}

private struct TradeNumberPadButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed ? Color(.tertiarySystemFill) : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

private struct TradeNumberPadKeyLabel: View {
    let key: TradeNumberPadKey

    var body: some View {
        Group {
            switch key {
            case .digit(let value):
                Text(value)
                    .font(.system(size: 28, weight: .medium, design: .rounded).monospacedDigit())
            case .decimal:
                Text(verbatim: ".")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
            case .backspace, .clear:
                Image(systemName: "delete.left")
                    .font(.system(size: 22, weight: .medium))
            }
        }
        .foregroundStyle(.primary)
    }
}

private enum TradeFormat {
    static func price(_ value: Decimal?, currency: String) -> String {
        AppFormatter.price(value, category: .stock, currencyCode: currency)
    }

    static func quantity(_ value: Decimal, scale: Int) -> String {
        let normalized = AppPrecision.plainDecimalString(
            value,
            scale: scale
        )
        return normalized.isEmpty ? "0" : normalized
    }
}

enum TradeInputLimit {
    static let notionalMaxIntegerDigits = 8
    static let notionalMaxTotalDigits = 10

    static let sharesMaxIntegerDigits = 7
    static let sharesMaxTotalDigits = 10

    static let priceMaxIntegerDigits = 6
    static let priceMaxTotalDigits = 8
}

enum TradeInputFormat {
    private static let defaultMaxIntegerDigits = 8

    static func applyKey(
        _ key: TradeNumberPadKey,
        to current: String,
        maxIntegerDigits: Int = defaultMaxIntegerDigits,
        maxFractionDigits: Int,
        maxTotalDigits: Int? = nil
    ) -> String {
        switch key {
        case .digit(let digit):
            if current.isEmpty || current == "0" {
                return digit == "0" ? "0" : digit
            }

            if let maxTotalDigits {
                let currentDigitCount = current.reduce(into: 0) { count, ch in
                    if ch >= "0" && ch <= "9" { count += 1 }
                }
                guard currentDigitCount < maxTotalDigits else { return current }
            }

            if let dotIndex = current.firstIndex(of: ".") {
                let fractionCount = current.distance(from: current.index(after: dotIndex), to: current.endIndex)
                guard fractionCount < maxFractionDigits else { return current }
                return current + digit
            } else {
                guard current.count < maxIntegerDigits else { return current }
                return current + digit
            }
        case .decimal:
            guard maxFractionDigits > 0, !current.contains(".") else { return current }
            if let maxTotalDigits {
                let currentDigitCount = current.reduce(into: 0) { count, ch in
                    if ch >= "0" && ch <= "9" { count += 1 }
                }
                guard currentDigitCount < maxTotalDigits else { return current }
            }
            return current.isEmpty ? "0." : (current + ".")
        case .backspace:
            guard !current.isEmpty else { return "" }
            var next = current
            next.removeLast()
            return next
        case .clear:
            return ""
        }
    }

    static func sanitizePrice(_ value: String) -> String {
        OrderPricePrecision.equity.sanitize(value)
    }

    static func sanitizePrice(
        _ value: String,
        precision: BrokerPrecision
    ) -> String {
        OrderPricePrecision.equity.sanitize(value, brokerPrecision: precision)
    }

    static func sanitize(
        _ value: String,
        maxIntegerDigits: Int = defaultMaxIntegerDigits,
        maxFractionDigits: Int
    ) -> String {
        var integerChars: [Character] = []
        var fractionChars: [Character] = []
        var seenDecimal = false

        for ch in value {
            if ch >= "0" && ch <= "9" {
                if seenDecimal {
                    if fractionChars.count < maxFractionDigits {
                        fractionChars.append(ch)
                    }
                } else if integerChars.count < maxIntegerDigits {
                    integerChars.append(ch)
                }
            } else if (ch == "." || ch == ","), !seenDecimal {
                guard maxFractionDigits > 0 else {
                    break
                }
                seenDecimal = true
            }
        }

        if integerChars.isEmpty && !seenDecimal {
            return ""
        }

        let trimmedInteger = integerChars.drop { $0 == "0" }
        let integerPart = trimmedInteger.isEmpty ? "0" : String(trimmedInteger)

        if seenDecimal {
            return "\(integerPart).\(String(fractionChars))"
        }
        return integerPart
    }

    static func formattedDisplay(_ rawText: String) -> String {
        guard !rawText.isEmpty else {
            return "0"
        }

        if let dotIndex = rawText.firstIndex(of: ".") {
            let integerSlice = rawText[..<dotIndex]
            let fractionSlice = rawText[dotIndex...]
            return groupIntegerDigits(integerSlice) + fractionSlice
        }

        return groupIntegerDigits(rawText[...])
    }

    static func hasPositiveValue(_ value: String) -> Bool {
        guard !value.isEmpty,
              let decimal = NumberParser.decimal(from: NumberText.trimTrailingZeros(value)) else {
            return false
        }

        return decimal > 0
    }

    private static func groupIntegerDigits(_ digits: Substring) -> String {
        let count = digits.count
        guard count > 3 else {
            return digits.isEmpty ? "0" : String(digits)
        }

        var result = ""
        result.reserveCapacity(count + (count - 1) / 3)
        var remaining = count
        for ch in digits {
            result.append(ch)
            remaining -= 1
            if remaining > 0, remaining % 3 == 0 {
                result.append(",")
            }
        }
        return result
    }
}

#Preview {
    NavigationStack {
        TradeView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
