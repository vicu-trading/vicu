import SwiftUI

struct PositionDetailView: View {
    @Environment(\.marketColors) private var market
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = false
    @State private var loadFailed = false
    @State private var positionSharePayload: AssetPositionSharePayload?
    @State private var optionSharePayload: OptionStrategySharePayload?
    @State private var underlyingPrice: Double?
    @State private var closeConfirmation: PositionCloseConfirmationSnapshot?
    @State private var uncertainClose: UnconfirmedSubmission<PositionCloseConfirmationSnapshot>?
    @State private var optionCloseRequest: OptionTradeRequest?

    private let symbol: String
    private let initialPosition: Holding?

    init(position: Holding) {
        symbol = PositionDisplay.normalizedSymbol(position.symbol)
        initialPosition = position
    }

    init(symbol: String) {
        self.symbol = PositionDisplay.normalizedSymbol(symbol)
        initialPosition = nil
    }

    private var position: Holding? {
        let current = if let initialPosition {
            app.portfolio.positions.current(initialPosition)
        } else {
            app.portfolio.positions.first { PositionDisplay.normalizedSymbol($0.symbol) == symbol }
        }
        return current ?? (app.portfolio.hasLoadedPositions ? nil : initialPosition)
    }

    private enum ScrollTarget {
        case closePosition
    }

    var body: some View {
        ScrollViewReader { proxy in
            positionPage
                .sheet(item: $closeConfirmation, onDismiss: {
                    proxy.scrollTo(ScrollTarget.closePosition)
                }) { snapshot in
                    PositionCloseConfirmationSheet(snapshot: snapshot) {
                        guard let scope = snapshot.accountScope, scope == app.activeAccountContext?.cacheScopeID else {
                            throw APIClientError.underlying(L10n.string("trade.confirm.environment_changed", locale: app.appLanguage.locale))
                        }
                        if let previous = uncertainClose {
                            guard app.isBrokerFeatureEnabled(.idempotentSubmission),
                                  previous.snapshot.id == snapshot.id, previous.mayRetry() else {
                                throw APIClientError.underlying(L10n.string("trade.confirm.retry_unavailable", locale: app.appLanguage.locale))
                            }
                        }
                        let startedAt = uncertainClose?.startedAt ?? .now
                        do {
                            let order = try await app.closePosition(snapshot.position, clientOrderID: snapshot.clientOrderID)
                            guard scope == app.activeAccountContext?.cacheScopeID else { throw CancellationError() }
                            uncertainClose = nil
                            return order
                        } catch {
                            guard scope == app.activeAccountContext?.cacheScopeID else { throw CancellationError() }
                            if error.isWriteOutcomeUnknown {
                                uncertainClose = UnconfirmedSubmission(snapshot: snapshot, startedAt: startedAt)
                                throw BrokerError.outcomeUnknown
                            }
                            if case .brokerRejected? = error as? BrokerError {
                                uncertainClose = nil
                                closeConfirmation?.clientOrderID = OrderDraft.newClientOrderID()
                            }
                            throw error
                        }
                    } onClosed: { _ in
                        dismiss()
                    }
                    .overlay { AppToastOverlay() }
                }
        }
    }

    private var positionPage: some View {
        BasicLayout(verbatim: displaySymbol, titleDisplayMode: .inline, style: .scroll(spacing: 20)) {
            content
                .opacity(isLoading && position != nil ? 0.6 : 1)
                .animation(.easeOut(duration: 0.2), value: isLoading)
        }
        .hidesTabBarWhenCompact()
        .toolbar {
            if !displaySymbol.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        guard let position else {
                            return
                        }
                        if let group = optionGroup(for: position) {
                            optionSharePayload = OptionStrategySharePayload(group: group, underlyingPrice: underlyingPrice)
                        } else {
                            positionSharePayload = sharePayload(for: position)
                        }
                    } label: {
                        Label(L10n.PositionDetail.share, systemImage: "square.and.arrow.up")
                    }
                    .disabled(position == nil)
                    .accessibilityLabel(L10n.PositionDetail.share)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        AssetDetailView(symbol: displaySymbol)
                    } label: {
                        Label(L10n.PositionDetail.viewAsset, systemImage: "chart.line.uptrend.xyaxis")
                    }
                    .accessibilityLabel(L10n.PositionDetail.viewAsset)
                }
            }
        }
        .vicuRefreshable {
            await loadPosition()
            await loadUnderlyingPrice()
        }
        .task(id: symbol) {
            if !app.portfolio.hasLoadedPositions || position == nil {
                await loadPosition()
            }
            await loadUnderlyingPrice()
        }
        .followsHoldingPrices(in: app)
        .onChange(of: app.activeAccountContext?.cacheScopeID) { oldScope, newScope in
            guard oldScope != newScope else { return }
            closeConfirmation = nil
            uncertainClose = nil
            optionCloseRequest = nil
            dismiss()
        }
        .navigationDestination(item: $optionCloseRequest) { request in
            OptionTradeView(presentedStore: request.store)
        }
        .sheet(item: $positionSharePayload) { payload in
            AssetPositionShareSheet(payload: payload)
        }
        .sheet(item: $optionSharePayload) { payload in
            OptionStrategyShareSheet(payload: payload)
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && position == nil {
            VicuLoadingView(L10n.PositionDetail.loading)
                .frame(maxWidth: .infinity, minHeight: 280)
        } else if let position {
            AdaptiveColumns(spacing: 20) {
                PositionOverviewPanel(position: position, title: L10n.PositionDetail.overview)
                    .adaptiveColumn(.leading)

                ForEach(PositionDetailSectionModel.sections(
                    market: market,
                    for: position,
                    locale: app.appLanguage.locale,
                    precision: app.activeBrokerPrecision
                )) { section in
                    PositionDetailSection(section: section)
                        .adaptiveColumn(.trailing)
                }

                if position.isUSMarketTradable {
                    if position.isClosable {
                        PositionCloseActionButton {
                            presentClose(for: position)
                        }
                        .adaptiveColumn(.leading)
                        .id(ScrollTarget.closePosition)
                    } else {
                        AppSheetWarningBanner(
                            message: L10n.PositionDetail.managedByBroker(locale: app.appLanguage.locale),
                            systemImage: "info.circle"
                        )
                        .adaptiveColumn(.leading)
                    }
                }
            }
        } else if loadFailed {
            AppEmptyStateView(
                title: L10n.Positions.loadFailedTitle,
                systemImage: "exclamationmark.triangle",
                style: .page
            ) {
                Button {
                    Task {
                        await loadPosition()
                        await loadUnderlyingPrice()
                    }
                } label: {
                    AppEmptyStateActionButton(L10n.Common.retry, systemImage: "arrow.clockwise")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(isLoading)
            }
        } else {
            ContentUnavailableView(
                L10n.PositionDetail.notFound,
                systemImage: AppIcon.Position.empty,
                description: Text(L10n.PositionDetail.notFoundDescription(locale: app.appLanguage.locale))
            )
            .frame(maxWidth: .infinity, minHeight: 320)
        }
    }

    private var displaySymbol: String {
        PositionDisplay.normalizedSymbol(position?.symbol ?? symbol)
    }

    private func sharePayload(for position: Holding) -> AssetPositionSharePayload {
        let symbol = PositionDisplay.normalizedSymbol(position.symbol)
        let exchange = PositionDisplay.text(position.exchange)
        let displayName = AppFormatter.displayText(
            app.cachedCompanyName(for: symbol),
            placeholder: symbol
        )

        return AssetPositionSharePayload(
            symbol: symbol,
            displayName: displayName,
            exchange: exchange,
            position: position
        )
    }

    private func optionGroup(for position: Holding) -> OptionStrategyGroup? {
        guard position.assetCategory == .option,
              let input = OptionStrategyLegInput(position: position) else {
            return nil
        }
        return OptionStrategyMatcher.groups(for: [input]).first
    }

    private func loadUnderlyingPrice() async {
        guard let position, position.assetCategory == .option,
              let contract = OCCOptionSymbol(position.symbol),
              let resolved = try? await app.fetchTradeSnapshot(symbol: OCCOptionSymbol.baseUnderlying(from: contract.underlying)) else {
            return
        }

        let snapshot = resolved.snapshot
        let candidates = [
            snapshot?.latestTrade?.price,
            snapshot?.minuteBar?.close,
            snapshot?.dailyBar?.close,
            snapshot?.previousDailyBar?.close
        ]
        if let price = candidates.compactMap({ $0 }).first(where: { $0.isFinite && $0 > 0 }) {
            underlyingPrice = price
        }
    }

    private func presentClose(for position: Holding) {
        guard app.hasCredentials else {
            toastCenter.showErrorMessage(L10n.Credentials.accountRequired(locale: app.appLanguage.locale))
            return
        }

        if position.assetCategory == .option, app.isBrokerFeatureEnabled(.optionLimitClose) {
            optionCloseRequest = OptionTradeRequest(store: OptionTradeStore(closing: position))
            return
        }

        if let previous = uncertainClose {
            if app.isBrokerFeatureEnabled(.idempotentSubmission), previous.mayRetry(),
               previous.snapshot.position.id == position.id,
               previous.snapshot.position.signedQuantity == position.signedQuantity {
                closeConfirmation = previous.snapshot
            } else {
                Task { await confirmCloseAfterRefresh() }
            }
            return
        }
        confirmClose(of: position)
    }

    private func confirmCloseAfterRefresh() async {
        guard !isLoading, await loadPosition(), uncertainClose != nil, closeConfirmation == nil,
              let position, position.isClosable else { return }
        uncertainClose = nil
        confirmClose(of: position)
    }

    private func confirmClose(of position: Holding) {
        closeConfirmation = PositionCloseConfirmationSnapshot(
            position: position,
            environment: app.environment,
            limitsFractionalOrders: app.isBrokerFeatureEnabled(.fractionalOrderLimits),
            accountScope: app.activeAccountContext?.cacheScopeID
        )
    }

    @discardableResult
    private func loadPosition() async -> Bool {
        guard app.hasCredentials else {
            toastCenter.showErrorMessage(L10n.Credentials.accountRequired(locale: app.appLanguage.locale))
            return false
        }

        guard !symbol.isEmpty else {
            return false
        }

        isLoading = true
        defer { isLoading = false }

        do {
            try await app.refreshPositions()
            loadFailed = false
            return true
        } catch where error.isRequestCancellation {
            return false
        } catch {
            loadFailed = true
            toastCenter.showError(error, locale: app.appLanguage.locale)
            return false
        }
    }
}

struct PositionCloseConfirmationSnapshot: Identifiable {
    let id = UUID()
    var clientOrderID = OrderDraft.newClientOrderID()
    let position: Holding
    let environment: TradeEnvironment
    let limitsFractionalOrders: Bool
    var accountScope: String? = nil

    var mayExceedFractionalLimit: Bool {
        guard limitsFractionalOrders, [.stock, .etf].contains(position.assetCategory),
              let quantity = NumberParser.decimal(from: position.quantity) else { return false }
        return quantity.isFractional && abs(quantity) > 1
    }

    func reducedQuantity(in order: AlpacaOrder) -> Decimal? {
        guard let held = NumberParser.decimal(from: position.quantity),
              let ordered = NumberParser.decimal(from: order.quantity),
              ordered > 0, ordered < abs(held) else { return nil }
        return ordered
    }

    var symbol: String {
        PositionDisplay.normalizedSymbol(position.symbol)
    }
}

private struct PositionCloseActionButton: View {
    @Environment(\.locale) private var locale

    let action: () -> Void

    var body: some View {
        let tint = AppTheme.ColorToken.negative
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "xmark.circle.fill")
                    .font(.headline.weight(.semibold))

                Text(L10n.PositionDetail.closeAction(locale: locale))
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.PositionDetail.closeAction(locale: locale))

        .background(tint.opacity(0.13), in: Capsule())
        .padding(.top, 2)
    }
}

private struct PositionCloseConfirmationSheet: View {
    @Environment(\.marketColors) private var market
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let snapshot: PositionCloseConfirmationSnapshot
    let onConfirm: () async throws -> AlpacaOrder
    let onClosed: (AlpacaOrder) -> Void

    @State private var isSubmitting = false

    var body: some View {
        AppActionSheetContainer(
            title: L10n.PositionDetail.closeSheetTitle(locale: locale),
            isSubmitting: isSubmitting,
            minHeight: 400,
            maxHeight: 680,
            fallbackHeight: 506,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 0) {
                PositionCloseHeroHeader(snapshot: snapshot)
                    .padding(.top, 6)
                    .padding(.bottom, 22)

                AppSheetInfoCard(items: detailItems)

                AppSheetWarningBanner(messages: warningMessages)
                    .padding(.top, 12)

                AppSheetActionButton(
                    title: L10n.PositionDetail.closeConfirmAction(locale: locale),
                    submittingTitle: L10n.Trade.simpleSubmitting(locale: locale),
                    tint: AppTheme.ColorToken.negative,
                    isSubmitting: isSubmitting
                ) {
                    await submit()
                }
                .disabled(snapshot.mayExceedFractionalLimit)
                .padding(.top, 20)
                .padding(.bottom, 4)
            }
        }
    }

    private var warningMessages: [String] {
        var messages = [L10n.PositionDetail.closeSheetMessage(symbol: snapshot.symbol, locale: locale)]
        if snapshot.mayExceedFractionalLimit {
            messages.append(L10n.Trade.fractionalAboveOneShare(locale: locale))
        }
        return messages
    }

    private var detailItems: [AppSheetInfoItem] {
        var items: [AppSheetInfoItem] = [
            .accountType(snapshot.environment, locale: locale),
            AppSheetInfoItem(
                title: L10n.PositionDetail.quantity,
                value: PositionDisplay.quantityText(
                    snapshot.position.quantity,
                    assetClass: snapshot.position.assetClass,
                    symbol: snapshot.position.symbol,
                    locale: locale
                )
            )
        ]

        if let currentPrice = NumberParser.decimal(from: snapshot.position.currentPrice) {
            items.append(AppSheetInfoItem(
                title: L10n.PositionDetail.currentPrice,
                value: AppFormatter.price(
                    currentPrice,
                    category: snapshot.position.assetCategory,
                    currencyCode: snapshot.position.currencyCode
                )
            ))
        }

        if let unrealizedPL = NumberParser.decimal(from: snapshot.position.unrealizedPL) {
            items.append(AppSheetInfoItem(
                title: L10n.PositionDetail.unrealizedPL,
                value: AppFormatter.signedMoney(unrealizedPL, currencyCode: snapshot.position.currencyCode),
                tint: PositionDisplay.tint(market, for: unrealizedPL)
            ))
        }

        return items
    }

    private func submit() async {
        guard !isSubmitting, !snapshot.mayExceedFractionalLimit else {
            return
        }

        AppFeedback.play(.confirm)
        isSubmitting = true

        do {
            let order = try await onConfirm()
            dismiss()
            showResultAfterDismissal(of: order)
            onClosed(order)
        } catch {
            isSubmitting = false
            if !error.isRequestCancellation { toastCenter.showError(error, locale: locale) }
        }
    }

    private func showResultAfterDismissal(of order: AlpacaOrder) {
        let reducedQuantity = snapshot.reducedQuantity(in: order)
        let message = if let reducedQuantity {
            L10n.PositionDetail.closeSubmittedPartially(
                symbol: snapshot.symbol,
                ordered: quantityText(reducedQuantity),
                held: quantityText(NumberParser.decimal(from: snapshot.position.quantity).map(abs)),
                locale: locale
            )
        } else {
            L10n.PositionDetail.closeSubmitted(symbol: snapshot.symbol, locale: locale)
        }
        Task { @MainActor [toastCenter] in
            try? await Task.sleep(for: .milliseconds(320))
            if reducedQuantity == nil {
                toastCenter.show(message)
            } else {
                toastCenter.show(
                    message,
                    systemImage: "exclamationmark.triangle.fill",
                    tone: .warning,
                    duration: .seconds(4)
                )
            }
        }
    }

    private func quantityText(_ quantity: Decimal?) -> String {
        PositionDisplay.quantityText(
            quantity.map { NSDecimalNumber(decimal: $0).stringValue },
            assetClass: snapshot.position.assetClass,
            symbol: snapshot.position.symbol,
            locale: locale
        )
    }
}

private struct PositionCloseHeroHeader: View {
    @Environment(\.locale) private var locale

    let snapshot: PositionCloseConfirmationSnapshot

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            AppSheetBadgePill(
                title: PositionDisplay.sideText(of: snapshot.position, locale: locale),
                tint: PositionDisplay.sideTint(of: snapshot.position)
            )

            Text(heroPrimaryText)
                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.58)
                .padding(.top, 14)

            if let heroSubtitleText {
                Text(heroSubtitleText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var hasMarketValue: Bool {
        NumberParser.decimal(from: snapshot.position.marketValue) != nil
    }

    private var heroPrimaryText: String {
        if hasMarketValue {
            return AppFormatter.money(snapshot.position.marketValue, currencyCode: snapshot.position.currencyCode)
        }
        return snapshot.symbol
    }

    private var heroSubtitleText: String? {
        hasMarketValue ? snapshot.symbol : nil
    }
}

struct PositionOverviewPanel: View {
    @Environment(\.marketColors) private var market
    @Environment(\.locale) private var locale
    @Environment(BrokerRuntime.self) private var brokerRuntime: BrokerRuntime?

    let position: Holding
    let title: LocalizedStringKey
    let surface: Color
    let onShare: (() -> Void)?

    init(
        position: Holding,
        title: LocalizedStringKey = L10n.PositionDetail.yourPosition,
        surface: Color = AppTheme.ColorToken.groupedSurface,
        onShare: (() -> Void)? = nil
    ) {
        self.position = position
        self.title = title
        self.surface = surface
        self.onShare = onShare
    }

    private var activePrecision: BrokerPrecision {
        brokerRuntime?.precision ?? AppPrecision.current
    }

    private var totalPL: Decimal? {
        NumberParser.decimal(from: position.unrealizedPL)
    }

    private var totalPLPercent: Decimal? {
        NumberParser.decimal(from: position.unrealizedPLPC)
    }

    private var intradayPL: Decimal? {
        NumberParser.decimal(from: position.unrealizedIntradayPL)
    }

    private var intradayPLPercent: Decimal? {
        NumberParser.decimal(from: position.unrealizedIntradayPLPC)
    }

    private var totalTint: Color {
        PositionDisplay.tint(market, for: totalPL, precision: activePrecision)
    }

    private var intradayTint: Color {
        PositionDisplay.tint(market, for: intradayPL, precision: activePrecision)
    }

    var body: some View {
        let precision = activePrecision
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            AssetDetailSectionHeader(title, alignment: .center) {
                if let onShare {
                    PositionShareIconButton(action: onShare)
                }
            }

            VStack(alignment: .leading, spacing: 16) {
                holdingSummary(precision: precision)

                HStack(spacing: 10) {
                    PositionChangeTile(
                        title: L10n.PositionDetail.today,
                        value: intradayPL,
                        currencyCode: position.currencyCode,
                        percent: AppFormatter.signedPercent(intradayPLPercent, precision: precision),
                        tint: intradayTint,
                        percentTint: market.color(for: .percentRatio(intradayPLPercent, precision: precision))
                    )

                    PositionChangeTile(
                        title: L10n.PositionDetail.unrealizedPL,
                        value: totalPL,
                        currencyCode: position.currencyCode,
                        percent: AppFormatter.signedPercent(totalPLPercent, precision: precision),
                        tint: totalTint,
                        percentTint: market.color(for: .percentRatio(totalPLPercent, precision: precision))
                    )
                }

                Divider()
                    .opacity(0.45)

                positionMetrics(precision: precision)
            }
            .padding(14)
            .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func holdingSummary(precision: BrokerPrecision) -> some View {
        let side = Text(PositionDisplay.sideText(of: position, locale: locale))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        let quantity = Text(PositionDisplay.quantityText(
            position.quantity,
            assetClass: position.assetClass,
            symbol: position.symbol,
            locale: locale,
            precision: precision
        ))
        .font(.title3.monospacedDigit().weight(.semibold))
        .foregroundStyle(.primary)
        let marketTitle = Text(L10n.PositionDetail.marketValue)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        let marketValue = AppPriceText(
            position.marketValue,
            currencyCode: position.currencyCode,
            font: .title3.monospacedDigit().weight(.semibold),
            minimumScaleFactor: 0.76,
            notation: .compact
        )
        .foregroundStyle(.primary)

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    side
                    quantity
                }
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 5) {
                    marketTitle
                    marketValue
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: 10) {
                summaryRow(side, quantity)
                summaryRow(marketTitle, marketValue)
            }
        }
    }

    private func positionMetrics(precision: BrokerPrecision) -> some View {
        let average = PositionMiniMetric(
            title: L10n.PositionDetail.averageEntryPriceShort,
            value: AppFormatter.compactPrice(
                position.averageEntryPrice,
                category: position.assetCategory,
                currencyCode: position.currencyCode,
                precision: precision
            )
        )
        let cost = PositionMiniMetric(
            title: L10n.PositionDetail.costBasisShort,
            value: AppFormatter.compactMoney(
                position.costBasis,
                currencyCode: position.currencyCode,
                precision: precision
            )
        )
        let available = PositionMiniMetric(
            title: L10n.PositionDetail.availableShort,
            value: PositionDisplay.quantityText(
                position.quantityAvailable,
                assetClass: position.assetClass,
                symbol: position.symbol,
                locale: locale,
                precision: precision
            )
        )

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                average
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                cost
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                available
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 10) {
                metricRow(average)
                metricRow(cost)
                metricRow(available)
            }
        }
    }

    private func metricRow(_ metric: PositionMiniMetric) -> some View {
        summaryRow(
            Text(metric.title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary),
            Text(metric.value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
        )
    }

    private func summaryRow(_ label: some View, _ value: some View) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                label
                Spacer(minLength: 0)
                value
            }

            VStack(alignment: .leading, spacing: 5) {
                label
                value
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct PositionShareIconButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .offset(y: -1)
                .frame(width: 32, height: 32)
                .background(Color(.tertiarySystemFill), in: Circle())
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -10)
        .accessibilityLabel(L10n.PositionDetail.share)
    }
}

private struct PositionDetailSection: View {
    let section: PositionDetailSectionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(section.title)
                .font(AppTypography.sectionHeader)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            VStack(spacing: 0) {
                ForEach(section.rows) { row in
                    PositionDetailRow(row: row)

                    if row.id != section.rows.last?.id {
                        Divider()
                            .padding(.leading, 54)
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

private struct PositionDetailRow: View {
    let row: PositionDetailRowModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: row.systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(row.tint)
                .frame(width: 28)

            Text(row.title)
                .font(AppTypography.rowTitle)
                .foregroundStyle(.primary)

            Spacer(minLength: 12)

            valueContent
        }
        .padding(.vertical, row.copyValue == nil ? 12 : 3)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var valueContent: some View {
        if let copyValue = row.copyValue, PositionDisplay.clean(copyValue) != nil {
            AppCopyableIdentifier(
                value: copyValue,
                displayValue: row.value,
                accessibilityLabel: row.title
            )
        } else {
            Text(row.value)
                .font(AppTypography.detail.monospacedDigit())
                .foregroundStyle(row.value == AppFormatter.placeholder ? Color.secondary : row.valueTint)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.78)
        }
    }
}

private struct PositionChangeTile: View {
    let title: LocalizedStringKey
    let value: Decimal?
    let currencyCode: String
    let percent: String
    let tint: Color
    let percentTint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            AppPriceText(
                value,
                currencyCode: currencyCode,
                font: .headline.monospacedDigit().weight(.semibold),
                minimumScaleFactor: 0.72,
                isSigned: true,
                notation: .compact
            )
            .foregroundStyle(tint)

            Text(percent)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(percentTint.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct PositionMiniMetric: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.70)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PositionDetailSectionModel: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let rows: [PositionDetailRowModel]

    static func sections(
        market: MarketColorMode,
        for position: Holding,
        locale: Locale,
        precision: BrokerPrecision = AppPrecision.current
    ) -> [PositionDetailSectionModel] {
        [
            PositionDetailSectionModel(id: "holdings", title: L10n.PositionDetail.holdings, rows: [
                PositionDetailRowModel(
                    id: "side",
                    title: L10n.PositionDetail.side,
                    value: PositionDisplay.sideText(of: position, locale: locale),
                    systemImage: PositionDisplay.sideImage(of: position),
                    valueTint: PositionDisplay.sideTint(of: position)
                ),
                PositionDetailRowModel(
                    id: "quantity",
                    title: L10n.PositionDetail.quantity,
                    value: PositionDisplay.quantityText(
                        position.quantity,
                        assetClass: position.assetClass,
                        symbol: position.symbol,
                        locale: locale,
                        precision: precision
                    ),
                    systemImage: "number"
                ),
                PositionDetailRowModel(
                    id: "quantityAvailable",
                    title: L10n.PositionDetail.available,
                    value: PositionDisplay.quantityText(
                        position.quantityAvailable,
                        assetClass: position.assetClass,
                        symbol: position.symbol,
                        locale: locale,
                        precision: precision
                    ),
                    systemImage: "checkmark.circle"
                ),
                PositionDetailRowModel(
                    id: "marketValue",
                    title: L10n.PositionDetail.marketValue,
                    value: AppFormatter.compactMoney(
                        position.marketValue,
                        currencyCode: position.currencyCode,
                        precision: precision
                    ),
                    systemImage: "briefcase"
                )
            ]),
            PositionDetailSectionModel(id: "performance", title: L10n.PositionDetail.performance, rows: [
                PositionDetailRowModel(
                    id: "unrealizedPL",
                    title: L10n.PositionDetail.unrealizedPL,
                    value: PositionDisplay.signedCompactMoney(
                        position.unrealizedPL,
                        currencyCode: position.currencyCode,
                        precision: precision
                    ),
                    systemImage: "chart.line.uptrend.xyaxis",
                    valueTint: PositionDisplay.tint(market, for: position.unrealizedPL, precision: precision)
                ),
                PositionDetailRowModel(
                    id: "unrealizedPLPC",
                    title: L10n.PositionDetail.unrealizedPLPercent,
                    value: PositionDisplay.signedPercent(position.unrealizedPLPC, precision: precision),
                    systemImage: "percent",
                    valueTint: PositionDisplay.tint(market, for: position.unrealizedPLPC, as: .percentRatio, precision: precision)
                ),
                PositionDetailRowModel(
                    id: "unrealizedIntradayPL",
                    title: L10n.PositionDetail.intradayPL,
                    value: PositionDisplay.signedCompactMoney(
                        position.unrealizedIntradayPL,
                        currencyCode: position.currencyCode,
                        precision: precision
                    ),
                    systemImage: "sun.max",
                    valueTint: PositionDisplay.tint(market, for: position.unrealizedIntradayPL, precision: precision)
                ),
                PositionDetailRowModel(
                    id: "unrealizedIntradayPLPC",
                    title: L10n.PositionDetail.intradayPLPercent,
                    value: PositionDisplay.signedPercent(position.unrealizedIntradayPLPC, precision: precision),
                    systemImage: "clock.arrow.circlepath",
                    valueTint: PositionDisplay.tint(market, for: position.unrealizedIntradayPLPC, as: .percentRatio, precision: precision)
                ),
                PositionDetailRowModel(
                    id: "changeToday",
                    title: L10n.PositionDetail.changeToday,
                    value: PositionDisplay.signedPercent(position.changeToday, precision: precision),
                    systemImage: "arrow.left.and.right",
                    valueTint: PositionDisplay.tint(market, for: position.changeToday, as: .percentRatio, precision: precision)
                )
            ]),
            PositionDetailSectionModel(id: "pricing", title: L10n.PositionDetail.pricingCost, rows: [
                PositionDetailRowModel(
                    id: "averageEntryPrice",
                    title: L10n.PositionDetail.averageEntryPrice,
                    value: AppFormatter.compactPrice(
                        position.averageEntryPrice,
                        category: position.assetCategory,
                        currencyCode: position.currencyCode,
                        precision: precision
                    ),
                    systemImage: "flag"
                ),
                PositionDetailRowModel(
                    id: "currentPrice",
                    title: L10n.PositionDetail.currentPrice,
                    value: AppFormatter.compactPrice(
                        position.currentPrice,
                        category: position.assetCategory,
                        currencyCode: position.currencyCode,
                        precision: precision
                    ),
                    systemImage: "dollarsign.circle"
                ),
                PositionDetailRowModel(
                    id: "lastDayPrice",
                    title: L10n.PositionDetail.lastDayPrice,
                    value: AppFormatter.compactPrice(
                        position.lastDayPrice,
                        category: position.assetCategory,
                        currencyCode: position.currencyCode,
                        precision: precision
                    ),
                    systemImage: "clock"
                ),
                PositionDetailRowModel(
                    id: "costBasis",
                    title: L10n.PositionDetail.costBasis,
                    value: AppFormatter.compactMoney(
                        position.costBasis,
                        currencyCode: position.currencyCode,
                        precision: precision
                    ),
                    systemImage: "sum"
                )
            ]),
            PositionDetailSectionModel(id: "instrument", title: L10n.PositionDetail.instrument, rows: [
                PositionDetailRowModel(
                    id: "symbol",
                    title: L10n.PositionDetail.symbol,
                    value: PositionDisplay.normalizedSymbol(position.symbol),
                    systemImage: "tag",
                    copyValue: position.symbol
                ),
                PositionDetailRowModel(
                    id: "assetClass",
                    title: L10n.PositionDetail.assetClass,
                    value: PositionDisplay.apiValue(position.assetClass),
                    systemImage: position.assetCategory.systemImage
                )
            ])
        ]
    }
}

private struct PositionDetailRowModel: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let value: String
    let systemImage: String
    let tint: Color
    let valueTint: Color
    var copyValue: String?

    init(
        id: String,
        title: LocalizedStringKey,
        value: String,
        systemImage: String,
        tint: Color = AppTheme.ColorToken.icon,
        valueTint: Color = .secondary,
        copyValue: String? = nil
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.systemImage = systemImage
        self.tint = tint
        self.valueTint = valueTint
        self.copyValue = copyValue
    }
}

enum PositionDisplay {
    static func normalizedSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func clean(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedValue.isEmpty ? nil : trimmedValue
    }

    static func text(_ value: String?) -> String {
        clean(value) ?? AppFormatter.placeholder
    }

    static func apiValue(_ value: String?) -> String {
        guard let value = clean(value) else {
            return AppFormatter.placeholder
        }

        return value
            .replacingOccurrences(of: "_", with: " ")
            .uppercased()
    }

    static func sideText(of position: Holding, locale: Locale) -> String {
        guard !position.isSideUnknown else { return L10n.PositionDetail.sideUnknown(locale: locale) }
        return position.isShort
            ? L10n.PositionDetail.short(locale: locale)
            : L10n.PositionDetail.long(locale: locale)
    }

    static func sideTint(of position: Holding) -> Color {
        guard !position.isSideUnknown else { return .secondary }
        return position.isShort ? AppTheme.ColorToken.negative : AppTheme.ColorToken.positive
    }

    static func sideImage(of position: Holding) -> String {
        guard !position.isSideUnknown else { return "questionmark.circle" }
        return position.isShort ? "arrow.down.right.circle" : "arrow.up.right.circle"
    }

    static func quantityText(
        _ value: String?,
        assetClass: String?,
        symbol: String?,
        locale: Locale,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        let category = PositionAssetCategory(symbol: symbol ?? "", assetClass: assetClass)
        let quantity = AppFormatter.quantity(value, category: category, precision: precision)
        guard quantity != AppFormatter.placeholder else {
            return AppFormatter.placeholder
        }

        guard let unit = PositionQuantityUnit(assetClass: assetClass, symbol: symbol).text(for: quantity, locale: locale) else {
            return quantity
        }

        return "\(quantity) \(unit)"
    }

    static func signedMoney(
        _ value: String?,
        currencyCode: String = "USD",
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        AppFormatter.signedMoney(value, currencyCode: currencyCode, precision: precision)
    }

    static func signedCompactMoney(
        _ value: String?,
        currencyCode: String = "USD",
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        AppFormatter.signedCompactMoney(value, currencyCode: currencyCode, precision: precision)
    }

    static func signedPercent(
        _ value: String?,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        AppFormatter.signedPercent(value, precision: precision)
    }

    enum SignedValueKind {
        case money
        case percentRatio
    }

    static func tint(
        _ market: MarketColorMode,
        for value: String?,
        as kind: SignedValueKind = .money,
        precision: BrokerPrecision = AppPrecision.current,
        neutral: Color = .secondary
    ) -> Color {
        tint(market, for: NumberParser.decimal(from: value), as: kind, precision: precision, neutral: neutral)
    }

    static func tint(
        _ market: MarketColorMode,
        for value: Double?,
        as kind: SignedValueKind = .money,
        precision: BrokerPrecision = AppPrecision.current,
        neutral: Color = .secondary
    ) -> Color {
        tint(market, for: AppPrecision.decimal(from: value), as: kind, precision: precision, neutral: neutral)
    }

    static func tint(
        _ market: MarketColorMode,
        for value: Decimal?,
        as kind: SignedValueKind = .money,
        precision: BrokerPrecision = AppPrecision.current,
        neutral: Color = .secondary
    ) -> Color {
        let direction: MarketDirection = switch kind {
        case .money: .money(value, precision: precision)
        case .percentRatio: .percentRatio(value, precision: precision)
        }
        return market.color(for: direction, neutral: neutral)
    }
}

enum PositionQuantityUnit {
    case shares
    case contracts
    case crypto(String?)
    case units
    case none

    init(assetClass: String?, symbol: String?) {
        guard let normalizedAssetClass = PositionDisplay.clean(assetClass)?.lowercased() else {
            self = .none
            return
        }

        if normalizedAssetClass.contains("crypto") {
            self = .crypto(Self.cryptoBaseSymbol(from: symbol))
        } else if normalizedAssetClass.contains("option") {
            self = .contracts
        } else if normalizedAssetClass.contains("equity") || normalizedAssetClass.contains("stock") || normalizedAssetClass.contains("etf") {
            self = .shares
        } else {
            self = .units
        }
    }

    func text(for quantity: String?, locale: Locale) -> String? {
        switch self {
        case .shares:
            return isSingular(quantity)
                ? L10n.PositionDetail.quantityUnitShare(locale: locale)
                : L10n.PositionDetail.quantityUnitShares(locale: locale)
        case .contracts:
            return isSingular(quantity)
                ? L10n.PositionDetail.quantityUnitContract(locale: locale)
                : L10n.PositionDetail.quantityUnitContracts(locale: locale)
        case .crypto(let baseSymbol):
            return baseSymbol ?? L10n.PositionDetail.quantityUnitUnits(locale: locale)
        case .units:
            return isSingular(quantity)
                ? L10n.PositionDetail.quantityUnitUnit(locale: locale)
                : L10n.PositionDetail.quantityUnitUnits(locale: locale)
        case .none:
            return nil
        }
    }

    private func isSingular(_ quantity: String?) -> Bool {
        guard let quantity = NumberParser.decimal(from: quantity) else {
            return false
        }

        return abs(quantity) == Decimal(1)
    }

    private static func cryptoBaseSymbol(from symbol: String?) -> String? {
        guard let symbol = PositionDisplay.clean(symbol) else {
            return nil
        }

        let normalizedSymbol = symbol.uppercased().replacingOccurrences(of: " ", with: "")
        if let separatorIndex = normalizedSymbol.firstIndex(of: "/") {
            let baseSymbol = String(normalizedSymbol[..<separatorIndex])
            return baseSymbol.isEmpty ? nil : baseSymbol
        }

        for quoteCurrency in ["USDT", "USDC", "USD"] where normalizedSymbol.hasSuffix(quoteCurrency) {
            let baseSymbol = normalizedSymbol.dropLast(quoteCurrency.count)
            if !baseSymbol.isEmpty {
                return String(baseSymbol)
            }
        }

        return normalizedSymbol.isEmpty ? nil : normalizedSymbol
    }
}

#Preview {
    NavigationStack {
        PositionDetailView(position: .positionDetailPreview)
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}

private extension Holding {
    static let positionDetailPreview = Holding(
        assetID: "904837e3-3b76-47ec-b432-046db621571b",
        symbol: "AAPL",
        exchange: "NASDAQ",
        assetClass: "us_equity",
        assetMarginable: true,
        quantity: "5",
        quantityAvailable: "4",
        averageEntryPrice: "100.0",
        side: "long",
        marketValue: "600.0",
        costBasis: "500.0",
        unrealizedPL: "100.0",
        unrealizedPLPC: "0.20",
        unrealizedIntradayPL: "5.0",
        unrealizedIntradayPLPC: "0.0084",
        currentPrice: "120.0",
        lastDayPrice: "119.0",
        changeToday: "0.0084"
    )
}
