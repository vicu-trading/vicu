import Observation
import SwiftUI
import UIKit

struct TradeView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss

    @State private var store: TradeStore
    @State private var confirmation: TradeOrderConfirmationSnapshot?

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

    var body: some View {
        let limitsRequest = store.orderLimitsRequest
        let supportsExtendedHours = app.isBrokerFeatureEnabled(.extendedHoursTrading)
        TradeSimpleView(
            store: store,
            canUseAPI: app.canUseAlpacaAPI,
            environment: app.environment,
            showsExtendedHours: supportsExtendedHours,
            showsCloseButton: showsCloseButton,
            close: { dismiss() },
            review: reviewOrder
        )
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
            store.setSupportsBracketOrders(app.isBrokerFeatureEnabled(.bracketOrders))
            store.setSupportsExtendedHoursTrading(app.isBrokerFeatureEnabled(.extendedHoursTrading))
            store.setActiveAccountID(app.activeAccountContext?.identityID)
        }
        .onChange(of: app.appLanguage) { _, language in
            store.updateLocale(language.locale)
        }
        .onChange(of: app.allowsFractionalShares) { _, enabled in
            store.setAllowsFractionalShares(enabled)
        }
        .onChange(of: app.activeAccountContext) { _, nextContext in
            store.setPrecision(app.activeBrokerPrecision)
            store.setSupportsBracketOrders(app.isBrokerFeatureEnabled(.bracketOrders))
            store.setSupportsExtendedHoursTrading(app.isBrokerFeatureEnabled(.extendedHoursTrading))
            store.setActiveAccountID(nextContext?.identityID)
        }
        .onChange(of: app.activeAccountContext?.cacheScopeID) { oldScope, newScope in
            guard oldScope != newScope else { return }
            confirmation = nil
            store.stopPolling()
            dismiss()
        }
        .onChange(of: app.brokerPrecisions) { _, _ in
            store.setPrecision(app.activeBrokerPrecision)
        }
        .onDisappear {
            guard confirmation == nil else {
                return
            }

            store.stopPolling()
        }
        .sheet(item: $confirmation) { snapshot in
            TradeOrderConfirmationSheet(snapshot: snapshot) {
                await store.submit(
                    snapshot.order,
                    submissionOrder: snapshot.submissionOrder,
                    clientOrderID: snapshot.clientOrderID,
                    confirmedEnvironment: snapshot.environment,
                    app: app
                )
            } onSubmitted: { order in
                showSubmittedOrder(order)
            }
        }
    }

    private func reviewOrder() {
        let validation = store.validation
        if validation.canSubmit {
            confirmation = TradeOrderConfirmationSnapshot(store: store, environment: app.environment)
        } else {
            store.message = validation.errors.first
        }
    }

    private func showSubmittedOrder(_ order: AlpacaOrder) {
        if let submittedOrderHandler {
            store.stopPolling()
            submittedOrderHandler(order)
            return
        }

        store.stopPolling()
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

    @Environment(\.locale) private var locale

    var body: some View {
        TradeOrderModeHost(
            store: store,
            canUseAPI: canUseAPI,
            environment: environment,
            showsExtendedHours: showsExtendedHours,
            review: review
        )
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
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
                TradeOrderTypeMenu(store: store)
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
                HStack(spacing: 5) {
                    Text(store.draft.side.titleText(locale: locale))
                        .foregroundStyle(store.draft.side.tradeActionTint)

                    Text(store.normalizedSymbol)
                        .foregroundStyle(.primary)
                }
                .font(.subheadline.weight(.bold))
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

    @Environment(\.locale) private var locale

    var body: some View {
        Menu {
            Button {
                TradeKeypadHaptics.selection()
                store.prepareMarketOrder()
            } label: {
                if store.draft.orderType == .market {
                    Label(L10n.Trade.simpleMarketOrder(locale: locale), systemImage: "checkmark")
                } else {
                    Text(L10n.Trade.simpleMarketOrder(locale: locale))
                }
            }

            Button {
                TradeKeypadHaptics.selection()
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
                Text(orderTypeTitle)
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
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

private struct TradeMarketContentLayout: View {
    let store: TradeStore
    let canUseAPI: Bool
    let environment: TradeEnvironment
    let showsExtendedHours: Bool
    let review: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            TradeSimpleHeroInput(store: store, canUseAPI: canUseAPI)

            Spacer(minLength: 16)

            TradeSimpleOrderCard(store: store, showsExtendedHours: showsExtendedHours)
                .padding(.bottom, 12)

            TradeSimpleQuickFillSection(store: store)
                .padding(.bottom, 10)

            TradeSimpleActionSection(
                store: store,
                canUseAPI: canUseAPI,
                review: review
            )
            .padding(.bottom, 8)

            TradeNumberPad(action: handleMarketKey(_:))
                .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleMarketKey(_ key: TradeNumberPadKey) {
        let current = store.activeInputText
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
    }
}

private struct TradeSimpleHeroInput: View {
    let store: TradeStore
    let canUseAPI: Bool

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .center, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(formattedPrimaryText)
                    .font(.system(size: primaryFontSize, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                    .overlay(alignment: .trailing) {
                        TradeBlinkingCursor(
                            color: store.draft.side.tradeActionTint,
                            width: 2.5,
                            height: cursorHeight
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
            .frame(height: 84, alignment: .center)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(formattedPrimaryText) \(primaryUnitLabel)")

            Button {
                guard canToggleSizingMode else { return }
                TradeKeypadHaptics.selection()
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
                        .foregroundStyle(canToggleSizingMode ? .primary : .secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 16)
                .frame(minWidth: 160, minHeight: 36, maxHeight: 36)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: Capsule()
                )
                .contentShape(Capsule())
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

    private var formattedPrimaryText: String {
        TradeInputFormat.formattedDisplay(rawInputText)
    }

    private var primaryFontSize: CGFloat {
        switch formattedPrimaryText.count {
        case 0...5:
            return 68
        case 6...7:
            return 56
        case 8...10:
            return 44
        default:
            return 34
        }
    }

    private var unitFontSize: CGFloat {
        switch formattedPrimaryText.count {
        case 0...5:
            return 32
        case 6...7:
            return 28
        case 8...10:
            return 24
        default:
            return 20
        }
    }

    private var cursorHeight: CGFloat {
        round(primaryFontSize * 0.80)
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

    private var secondaryEstimateText: String {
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
            return "≈ \(TradeFormat.quantity(estimatedQty)) \(symbol)"
        case .shares:
            guard TradeInputFormat.hasPositiveValue(rawInputText) else {
                return "≈ \(AppFormatter.money(Decimal.zero, currencyCode: store.currencyCode))"
            }
            guard let estimatedNotional = store.estimatedNotional, estimatedNotional > 0 else {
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
                    tint: AppTheme.ColorToken.negative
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

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            fundingRow
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

            if showsExtendedHours && store.supportsExtendedHoursTrading {
                AppSheetDivider()
                    .padding(.horizontal, 16)

                extendedHoursRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }

            if store.canToggleMarginMode {
                AppSheetDivider()
                    .padding(.horizontal, 16)

                marginRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private var fundingRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(fundingTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let fundingSubtitle {
                    Text(fundingSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(fundingPrimaryValue)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.16), value: fundingPrimaryValue)

                if let fundingSecondaryValue {
                    Text(fundingSecondaryValue)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    private var extendedHoursRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.Trade.limitExtendedHours(locale: locale))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if store.draft.extendedHours {
                    Text(L10n.Trade.simpleExtendedHoursProtectiveHint(locale: locale))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            Toggle("", isOn: extendedHoursBinding)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(L10n.Trade.limitExtendedHours(locale: locale))
        }
    }

    private var marginRow: some View {
        HStack(spacing: 12) {
            TradeMarginToggleLabel(store: store)

            Spacer(minLength: 8)

            Toggle("", isOn: marginBinding)
                .labelsHidden()
                .controlSize(.small)
                .tint(AppTheme.ColorToken.warning)
                .accessibilityLabel(
                    store.draft.side == .buy
                        ? L10n.Trade.marginToggleBuy(locale: locale)
                        : L10n.Trade.marginToggleSell(locale: locale)
                )
        }
    }

    private var extendedHoursBinding: Binding<Bool> {
        Binding(
            get: { store.draft.extendedHours },
            set: { newValue in
                TradeKeypadHaptics.selection()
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
                TradeKeypadHaptics.selection()
                withAnimation(.easeOut(duration: 0.18)) {
                    store.setMarginEnabled(newValue)
                }
            }
        )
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
            let qty = TradeFormat.quantity(store.availableSellQuantity)
            let symbol = store.normalizedSymbol
            return symbol.isEmpty ? qty : "\(qty) \(symbol)"
        }
    }

    private var fundingSecondaryValue: String? {
        if store.draft.side == .sell, store.availableSellQuantity > 0 {
            return "≈ \(AppFormatter.money(store.availableSellMarketValue, currencyCode: store.currencyCode))"
        }
        return nil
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
            TradeKeypadHaptics.selection()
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

        if !canUseAPI {
            return TradeSimpleActionButtonState(
                title: L10n.Trade.addCredentialsBeforeOrder(locale: locale),
                tint: AppTheme.ColorToken.warning,
                isEnabled: false,
                isError: true
            )
        }

        let hasInput = !store.activeInputText.isEmpty
        if hasInput, let issue = store.validation.firstIssue {
            return TradeSimpleActionButtonState(
                title: TradeValidationActionTitle.title(for: issue, locale: locale),
                tint: AppTheme.ColorToken.negative,
                isEnabled: false,
                isError: issue.kind != .missingInput
            )
        }

        return TradeSimpleActionButtonState(
            title: reviewActionTitle,
            tint: actionTint,
            isEnabled: store.validation.canSubmit
        )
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
                VStack(spacing: 14) {
                    TradeLimitAssetHeader(store: store)
                        .padding(.top, 10)
                        .padding(.bottom, 2)

                    TradeLimitPriceCard(store: store, focusedField: $focusedField)
                        .id("limitPriceCard")

                    TradeLimitQuantityCard(store: store, focusedField: $focusedField)
                        .id("limitQuantityCard")

                    TradeLimitTakeProfitStopLossCard(store: store, focusedField: $focusedField)
                        .id("limitBracketCard")

                    TradeLimitOptionsBar(store: store, showsExtendedHours: showsExtendedHours)

                    TradeLimitStatusSection(store: store, canUseAPI: canUseAPI)
                }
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
            TradeLimitActionSection(
                store: store,
                canUseAPI: canUseAPI,
                review: {
                    focusedField = nil
                    review()
                }
            )
            .padding(.top, 8)
            .padding(.bottom, 8)
            .background(
                AppTheme.ColorToken.pageBackground
                    .ignoresSafeArea(edges: .bottom)
            )
        }
    }
}

private struct TradeLimitAssetHeader: View {
    let store: TradeStore

    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 12) {
            Text(availableLabel)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text(availablePrimaryValue)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.16), value: availablePrimaryValue)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private var availableLabel: String {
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

    private var availablePrimaryValue: String {
        switch store.draft.side {
        case .buy:
            return AppFormatter.money(store.effectiveBuyingPower, currencyCode: store.currencyCode)
        case .sell:
            if store.isShortSellModeActive {
                return AppFormatter.money(store.accountBuyingPower, currencyCode: store.currencyCode)
            }
            let qty = TradeFormat.quantity(store.availableSellQuantity)
            let symbol = store.normalizedSymbol
            return symbol.isEmpty ? qty : "\(qty) \(symbol)"
        }
    }
}

private struct TradeLimitPriceCard: View {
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
        let tint: Color = isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        return (label, tint)
    }
}

private struct TradeLimitQuantityCard: View {
    let store: TradeStore
    let focusedField: FocusState<TradeLimitFocusedField?>.Binding

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Text(L10n.Trade.limitNumberOfShares(locale: locale))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isFocused ? .primary : .secondary)

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    Text(
                        store.draft.side == .buy
                            ? L10n.Trade.simpleEstimatedDebit(locale: locale)
                            : L10n.Trade.simpleEstimatedCredit(locale: locale)
                    )
                    .foregroundStyle(.secondary)

                    Text(AppFormatter.money(store.estimatedNotional, currencyCode: store.currencyCode))
                        .foregroundStyle(store.estimatedNotional != nil ? .primary : .secondary)
                }
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .tint(store.draft.side.tradeActionTint)
                        .frame(maxWidth: 180)

                    Text(unitLabel)
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 34)
                .frame(maxWidth: .infinity)
                .frame(height: 50, alignment: .center)

                if !store.draft.quantityText.isEmpty {
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            TradeKeypadHaptics.keyTap()
                            store.setLimitQuantityText("")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(Color(.tertiaryLabel))
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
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
                TradeKeypadHaptics.selection()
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
                TradeKeypadHaptics.keyTap()
                store.stepTakeProfitPrice(steps: steps)
            },
            onClear: {
                TradeKeypadHaptics.keyTap()
                store.setTakeProfitPriceText("")
            },
            onPreset: { percent in
                TradeKeypadHaptics.selection()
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
                TradeKeypadHaptics.keyTap()
                store.stepStopLossPrice(steps: steps)
            },
            onClear: {
                TradeKeypadHaptics.keyTap()
                store.setStopLossPriceText("")
            },
            onPreset: { percent in
                TradeKeypadHaptics.selection()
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
                TradeKeypadHaptics.selection()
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
        guard let fraction = store.takeProfitReturnFraction else { return nil }
        let isPositive = fraction > 0
        let tint = isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        let sign = fraction > 0 ? "+" : ""
        let percentText = "\(sign)\(AppFormatter.percent(fraction, fractionLength: 2))"
        if let pnl = store.estimatedTakeProfitPnL {
            let moneySign = pnl > 0 ? "+" : ""
            let moneyText = "\(moneySign)\(AppFormatter.money(pnl, currencyCode: store.currencyCode))"
            return ("\(moneyText) (\(percentText))", tint)
        }
        return (percentText, tint)
    }

    private var stopLossMetric: (text: String, tint: Color)? {
        guard let fraction = store.stopLossReturnFraction else { return nil }
        let isPositive = fraction > 0
        let tint = isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        let sign = fraction > 0 ? "+" : ""
        let percentText = "\(sign)\(AppFormatter.percent(fraction, fractionLength: 2))"
        if let pnl = store.estimatedStopLossPnL {
            let moneySign = pnl > 0 ? "+" : ""
            let moneyText = "\(moneySign)\(AppFormatter.money(pnl, currencyCode: store.currencyCode))"
            return ("\(moneyText) (\(percentText))", tint)
        }
        return (percentText, tint)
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
                            .tint(.primary)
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

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.Trade.limitExtendedHours(locale: locale))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(store.draft.takeProfitStopLossEnabled ? .secondary : .primary)
                            .lineLimit(1)

                        if store.draft.takeProfitStopLossEnabled {
                            Text(L10n.Trade.limitTakeProfitStopLossRegularHoursOnly(locale: locale))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 8)

                    Toggle("", isOn: extendedHoursBinding)
                        .labelsHidden()
                        .controlSize(.small)
                        .disabled(store.draft.takeProfitStopLossEnabled)
                        .accessibilityLabel(L10n.Trade.limitExtendedHours(locale: locale))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if store.canToggleMarginMode {
                AppSheetDivider()
                    .padding(.horizontal, 16)

                HStack(spacing: 12) {
                    TradeMarginToggleLabel(store: store)

                    Spacer(minLength: 8)

                    Toggle("", isOn: marginBinding)
                        .labelsHidden()
                        .controlSize(.small)
                        .tint(AppTheme.ColorToken.warning)
                        .accessibilityLabel(
                            store.draft.side == .buy
                                ? L10n.Trade.marginToggleBuy(locale: locale)
                                : L10n.Trade.marginToggleSell(locale: locale)
                        )
                }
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
                TradeKeypadHaptics.selection()
                store.setTimeInForce(newValue)
            }
        )
    }

    private var extendedHoursBinding: Binding<Bool> {
        Binding(
            get: { store.draft.extendedHours },
            set: { newValue in
                TradeKeypadHaptics.selection()
                store.setExtendedHours(newValue)
            }
        )
    }

    private var marginBinding: Binding<Bool> {
        Binding(
            get: { store.isMarginEnabled },
            set: { newValue in
                TradeKeypadHaptics.selection()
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
        TradeInlineStatusStrip(status: status)
            .padding(.horizontal, 4)
    }

    private var hasRequiredInputs: Bool {
        TradeInputFormat.hasPositiveValue(store.draft.quantityText)
            && TradeInputFormat.hasPositiveValue(store.draft.limitPriceText)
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

        if hasRequiredInputs {
            if let issue = store.validation.firstIssue, issue.kind != .missingTakeProfitOrStopLoss {
                return TradeSimpleStatus(
                    systemImage: "exclamationmark.triangle.fill",
                    text: issue.message,
                    tint: AppTheme.ColorToken.negative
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

        if let message = store.message, hasRequiredInputs {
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

    private var hasRequiredInputs: Bool {
        TradeInputFormat.hasPositiveValue(store.draft.quantityText)
            && TradeInputFormat.hasPositiveValue(store.draft.limitPriceText)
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

        if !canUseAPI {
            return TradeSimpleActionButtonState(
                title: L10n.Trade.addCredentialsBeforeOrder(locale: locale),
                tint: AppTheme.ColorToken.warning,
                isEnabled: false,
                isError: true
            )
        }

        if hasRequiredInputs, let issue = store.validation.firstIssue {
            let isSoftMissing = issue.kind == .missingInput || issue.kind == .missingTakeProfitOrStopLoss
            return TradeSimpleActionButtonState(
                title: TradeValidationActionTitle.title(for: issue, locale: locale),
                tint: AppTheme.ColorToken.negative,
                isEnabled: false,
                isError: !isSoftMissing
            )
        }

        return TradeSimpleActionButtonState(
            title: reviewActionTitle,
            tint: tint,
            isEnabled: store.validation.canSubmit
        )
    }
}

enum TradeValidationActionTitle {
    static func title(for issue: TradeValidationIssue, locale: Locale) -> String {
        switch issue.kind {
        case .missingInput:
            return L10n.Trade.simpleEnterAmount(locale: locale)
        case .missingTakeProfitOrStopLoss:
            return L10n.Trade.limitSetTakeProfitOrStopLoss(locale: locale)
        case .invalidTakeProfitStopLoss:
            return L10n.Trade.limitCheckTakeProfitStopLoss(locale: locale)
        case .notionalBelowMinimum:
            return L10n.Trade.simpleNotionalMinShort(locale: locale)
        case .notionalBelowOneShare:
            return L10n.Trade.notionalBelowOneShareShort(locale: locale)
        case .buyExceedsBuyingPower, .shortExceedsBuyingPower:
            return L10n.Trade.simpleInsufficientBuyingPower(locale: locale)
        case .sellExceedsPosition:
            return L10n.Trade.simpleExceedsPosition(locale: locale)
        case .fractionalShortSaleUnsupported:
            return L10n.Trade.simpleShortUnavailable(locale: locale)
        case .generic:
            return L10n.Trade.simpleOrderUnavailable(locale: locale)
        }
    }
}

private struct TradeOrderLimitsTaskID: Hashable {
    let request: TradeOrderLimitsRequest?
    let accountID: String?
    let refreshToken: UInt64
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
            .lineLimit(1)

            if let marginBuyingPower {
                Text("\(L10n.Trade.simpleMarginBuyingPower(locale: locale)) \(AppFormatter.money(marginBuyingPower, currencyCode: store.currencyCode))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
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

    var body: some View {
        Group {
            if let status {
                HStack(spacing: 6) {
                    Image(systemName: status.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(status.tint)

                    Text(status.text)
                        .font(AppTypography.caption.weight(.medium))
                        .foregroundStyle(status.tint == AppTheme.ColorToken.negative ? AppTheme.ColorToken.negative : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                }
                .frame(maxWidth: .infinity, alignment: alignment)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 20, alignment: alignment)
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
    var isError = false
    var showsProgress = false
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
    }

    private var foregroundColor: Color {
        if state.isEnabled || state.showsProgress {
            return .white
        }
        if state.isError {
            return state.tint
        }
        return Color(.secondaryLabel)
    }

    private var backgroundColor: Color {
        if state.isEnabled || state.showsProgress {
            return state.tint
        }
        if state.isError {
            return state.tint.opacity(0.14)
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
                        .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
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

private extension View {
    func tradeToggleAccessibility(isOn: Bool) -> some View {
        accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : [.isToggle])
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

@MainActor
enum TradeKeypadHaptics {
    private static let keyTapGenerator: UIImpactFeedbackGenerator = {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        return generator
    }()

    private static let clearGenerator: UIImpactFeedbackGenerator = {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        return generator
    }()

    private static let selectionGenerator: UISelectionFeedbackGenerator = {
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        return generator
    }()

    static func keyTap() {
        keyTapGenerator.impactOccurred(intensity: 0.65)
    }

    static func clear() {
        clearGenerator.impactOccurred(intensity: 0.85)
    }

    static func selection() {
        selectionGenerator.selectionChanged()
    }
}

struct TradeNumberPad: View {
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
            TradeKeypadHaptics.keyTap()
            action(key)
        } label: {
            TradeNumberPadKeyLabel(key: key)
                .frame(maxWidth: .infinity)
                .frame(height: 55)
                .contentShape(Rectangle())
        }
        .buttonStyle(TradeNumberPadButtonStyle())
        .accessibilityLabel(accessibilityLabel(for: key))

        if key == .backspace {
            baseButton.simultaneousGesture(
                LongPressGesture(minimumDuration: 0.4)
                    .onEnded { _ in
                        TradeKeypadHaptics.clear()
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

    static func quantity(_ value: Decimal) -> String {
        let normalized = AppPrecision.plainDecimalString(
            value,
            scale: AppPrecision.current.shareQuantityDecimals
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
