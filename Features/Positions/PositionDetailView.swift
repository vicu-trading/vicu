import SwiftUI

struct PositionDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = false
    @State private var positionSharePayload: AssetPositionSharePayload?
    @State private var optionSharePayload: OptionStrategySharePayload?
    @State private var underlyingPrice: Double?
    @State private var closeConfirmation: PositionCloseConfirmationSnapshot?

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
        app.portfolio.positions.first { PositionDisplay.normalizedSymbol($0.symbol) == symbol }
            ?? (app.portfolio.hasLoadedPositions ? nil : initialPosition)
    }

    var body: some View {
        BasicLayout(L10n.PositionDetail.title, titleDisplayMode: .inline, style: .scroll(spacing: 20)) {
            content
                .opacity(isLoading && position != nil ? 0.6 : 1)
                .animation(.easeOut(duration: 0.2), value: isLoading)
        }
        .toolbar(.hidden, for: .tabBar)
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
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(position == nil)
                    .accessibilityLabel(L10n.PositionDetail.share)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        AssetDetailView(symbol: displaySymbol)
                    } label: {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                    }
                    .accessibilityLabel(L10n.PositionDetail.viewAsset)
                }
            }
        }
        .refreshable {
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
            dismiss()
        }
        .sheet(item: $positionSharePayload) { payload in
            AssetPositionShareSheet(payload: payload)
                .presentationDetents([.height(700)])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $optionSharePayload) { payload in
            OptionStrategyShareSheet(payload: payload)
                .presentationDetents([.height(700)])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $closeConfirmation) { snapshot in
            PositionCloseConfirmationSheet(snapshot: snapshot) {
                try await app.closePosition(snapshot.position)
            } onClosed: { _ in
                dismiss()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && position == nil {
            ProgressView(L10n.PositionDetail.loading)
                .frame(maxWidth: .infinity, minHeight: 280)
        } else if let position {
            PositionOverviewPanel(position: position, title: L10n.PositionDetail.overview)

            ForEach(PositionDetailSectionModel.sections(
                for: position,
                locale: app.appLanguage.locale,
                precision: app.activeBrokerPrecision
            )) { section in
                PositionDetailSection(section: section)
            }

            if position.isUSMarketTradable {
                PositionCloseActionButton {
                    presentCloseConfirmation(for: position)
                }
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

    private func presentCloseConfirmation(for position: Holding) {
        guard app.hasCredentials else {
            toastCenter.showErrorMessage(L10n.Credentials.accountRequired(locale: app.appLanguage.locale))
            return
        }

        closeConfirmation = PositionCloseConfirmationSnapshot(
            position: position
        )
    }

    private func loadPosition() async {
        guard app.hasCredentials else {
            toastCenter.showErrorMessage(L10n.Credentials.accountRequired(locale: app.appLanguage.locale))
            return
        }

        guard !symbol.isEmpty else {
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            try await app.refreshPositions()
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: app.appLanguage.locale)
        }
    }
}

private struct PositionCloseConfirmationSnapshot: Identifiable {
    let id = UUID()
    let position: Holding

    var symbol: String {
        PositionDisplay.normalizedSymbol(position.symbol)
    }
}

private struct PositionCloseActionButton: View {
    @Environment(\.locale) private var locale

    let action: () -> Void

    var body: some View {
        barContent
            .padding(.top, 2)
    }

    @ViewBuilder
    private var barContent: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                closeButton(usesGlass: true)
            }
        } else {
            closeButton(usesGlass: false)
        }
    }

    @ViewBuilder
    private func closeButton(usesGlass: Bool) -> some View {
        let tint = AppTheme.ColorToken.negative
        let button = Button(action: action) {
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
            .frame(height: 52)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.PositionDetail.closeAction(locale: locale))

        button
            .background(tint.opacity(0.13), in: Capsule())
    }
}

private struct PositionCloseConfirmationSheet: View {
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
            fallbackHeight: 460
        ) {
            VStack(spacing: 0) {
                PositionCloseHeroHeader(snapshot: snapshot)
                    .padding(.top, 6)
                    .padding(.bottom, 22)

                AppSheetInfoCard(items: detailItems)

                AppSheetWarningBanner(
                    message: L10n.PositionDetail.closeSheetMessage(symbol: snapshot.symbol, locale: locale)
                )
                .padding(.top, 12)

                AppSheetActionButton(
                    title: L10n.PositionDetail.closeConfirmAction(locale: locale),
                    submittingTitle: L10n.Trade.simpleSubmitting(locale: locale),
                    tint: AppTheme.ColorToken.negative,
                    isSubmitting: isSubmitting
                ) {
                    await submit()
                }
                .padding(.top, 20)
                .padding(.bottom, 4)
            }
        }
    }

    private var detailItems: [AppSheetInfoItem] {
        var items: [AppSheetInfoItem] = [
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
                tint: PositionDisplay.tint(for: unrealizedPL)
            ))
        }

        return items
    }

    private func submit() async {
        guard !isSubmitting else {
            return
        }

        isSubmitting = true

        do {
            let order = try await onConfirm()
            dismiss()
            showSuccessToastAfterDismissal()
            onClosed(order)
        } catch {
            isSubmitting = false
            toastCenter.showError(error, locale: locale)
        }
    }

    private func showSuccessToastAfterDismissal() {
        Task { @MainActor [toastCenter, symbol = snapshot.symbol, locale = locale] in
            try? await Task.sleep(for: .milliseconds(320))
            toastCenter.show(L10n.PositionDetail.closeSubmitted(symbol: symbol, locale: locale))
        }
    }
}

private struct PositionCloseHeroHeader: View {
    @Environment(\.locale) private var locale

    let snapshot: PositionCloseConfirmationSnapshot

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            AppSheetBadgePill(
                title: PositionDisplay.sideText(snapshot.position.side, locale: locale),
                tint: PositionDisplay.sideTint(snapshot.position.side)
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
    @Environment(\.locale) private var locale
    @Environment(BrokerRuntime.self) private var brokerRuntime: BrokerRuntime?

    let position: Holding
    let title: LocalizedStringKey
    let onShare: (() -> Void)?

    init(
        position: Holding,
        title: LocalizedStringKey = L10n.PositionDetail.yourPosition,
        onShare: (() -> Void)? = nil
    ) {
        self.position = position
        self.title = title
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
        PositionDisplay.tint(for: totalPL)
    }

    private var intradayTint: Color {
        PositionDisplay.tint(for: intradayPL)
    }

    var body: some View {
        let precision = activePrecision
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Text(title)
                    .font(.title3.weight(.semibold))

                Spacer()

                if let onShare {
                    PositionShareIconButton(action: onShare)
                }
            }

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(PositionDisplay.sideText(position.side, locale: locale))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text(PositionDisplay.quantityText(
                            position.quantity,
                            assetClass: position.assetClass,
                            symbol: position.symbol,
                            locale: locale,
                            precision: precision
                        ))
                            .font(.title3.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.76)
                    }

                    Spacer(minLength: 12)

                    VStack(alignment: .trailing, spacing: 5) {
                        Text(L10n.PositionDetail.marketValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        AppPriceText(
                            position.marketValue,
                            currencyCode: position.currencyCode,
                            font: .title3.monospacedDigit().weight(.semibold),
                            minimumScaleFactor: 0.76,
                            notation: .compact
                        )
                        .foregroundStyle(.primary)
                    }
                }

                HStack(spacing: 10) {
                    PositionChangeTile(
                        title: L10n.PositionDetail.today,
                        value: intradayPL,
                        currencyCode: position.currencyCode,
                        percent: AppFormatter.signedPercent(intradayPLPercent, precision: precision),
                        tint: intradayTint
                    )

                    PositionChangeTile(
                        title: L10n.PositionDetail.unrealizedPL,
                        value: totalPL,
                        currencyCode: position.currencyCode,
                        percent: AppFormatter.signedPercent(totalPLPercent, precision: precision),
                        tint: totalTint
                    )
                }

                Divider()
                    .opacity(0.45)

                HStack(spacing: 10) {
                    PositionMiniMetric(
                        title: L10n.PositionDetail.averageEntryPriceShort,
                        value: AppFormatter.compactPrice(
                            position.averageEntryPrice,
                            category: position.assetCategory,
                            currencyCode: position.currencyCode,
                            precision: precision
                        )
                    )
                    PositionMiniMetric(
                        title: L10n.PositionDetail.costBasisShort,
                        value: AppFormatter.compactMoney(
                            position.costBasis,
                            currencyCode: position.currencyCode,
                            precision: precision
                        )
                    )
                    PositionMiniMetric(
                        title: L10n.PositionDetail.availableShort,
                        value: PositionDisplay.quantityText(
                            position.quantityAvailable,
                            assetClass: position.assetClass,
                            symbol: position.symbol,
                            locale: locale,
                            precision: precision
                        )
                    )
                }
            }
            .padding(16)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PositionShareIconButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 18, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44, alignment: .center)
                .offset(y: -1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(PositionShareGlassCircleModifier())
        .accessibilityLabel(L10n.PositionDetail.share)
    }
}

private struct PositionShareGlassCircleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(.tertiarySystemFill), in: Circle())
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
        .padding(.vertical, 12)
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
                .foregroundStyle(tint.opacity(0.86))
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
        for position: Holding,
        locale: Locale,
        precision: BrokerPrecision = AppPrecision.current
    ) -> [PositionDetailSectionModel] {
        [
            PositionDetailSectionModel(id: "holdings", title: L10n.PositionDetail.holdings, rows: [
                PositionDetailRowModel(
                    id: "side",
                    title: L10n.PositionDetail.side,
                    value: PositionDisplay.sideText(position.side, locale: locale),
                    systemImage: position.side?.lowercased() == "short" ? "arrow.down.right.circle" : "arrow.up.right.circle",
                    valueTint: PositionDisplay.sideTint(position.side)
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
                    valueTint: PositionDisplay.tint(for: position.unrealizedPL, precision: precision)
                ),
                PositionDetailRowModel(
                    id: "unrealizedPLPC",
                    title: L10n.PositionDetail.unrealizedPLPercent,
                    value: PositionDisplay.signedPercent(position.unrealizedPLPC, precision: precision),
                    systemImage: "percent",
                    valueTint: PositionDisplay.tint(for: position.unrealizedPLPC, as: .percentRatio, precision: precision)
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
                    valueTint: PositionDisplay.tint(for: position.unrealizedIntradayPL, precision: precision)
                ),
                PositionDetailRowModel(
                    id: "unrealizedIntradayPLPC",
                    title: L10n.PositionDetail.intradayPLPercent,
                    value: PositionDisplay.signedPercent(position.unrealizedIntradayPLPC, precision: precision),
                    systemImage: "clock.arrow.circlepath",
                    valueTint: PositionDisplay.tint(for: position.unrealizedIntradayPLPC, as: .percentRatio, precision: precision)
                ),
                PositionDetailRowModel(
                    id: "changeToday",
                    title: L10n.PositionDetail.changeToday,
                    value: PositionDisplay.signedPercent(position.changeToday, precision: precision),
                    systemImage: "arrow.left.and.right",
                    valueTint: PositionDisplay.tint(for: position.changeToday, as: .percentRatio, precision: precision)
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

    static func sideText(_ side: String?, locale: Locale) -> String {
        switch side?.lowercased() {
        case "long":
            L10n.PositionDetail.long(locale: locale)
        case "short":
            L10n.PositionDetail.short(locale: locale)
        default:
            apiValue(side)
        }
    }

    static func sideTint(_ side: String?) -> Color {
        switch side?.lowercased() {
        case "long":
            AppTheme.ColorToken.positive
        case "short":
            AppTheme.ColorToken.negative
        default:
            .secondary
        }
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
        for value: String?,
        as kind: SignedValueKind = .money,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Color {
        tint(for: NumberParser.decimal(from: value), as: kind, precision: precision)
    }

    static func tint(
        for value: Double?,
        as kind: SignedValueKind = .money,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Color {
        tint(for: AppPrecision.decimal(from: value), as: kind, precision: precision)
    }

    static func tint(
        for value: Decimal?,
        as kind: SignedValueKind = .money,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Color {
        guard let value, !value.isNaN else {
            return .secondary
        }

        let displayed: Decimal
        switch kind {
        case .money:
            displayed = AppPrecision.truncateMoney(value, precision: precision)
        case .percentRatio:
            displayed = AppPrecision.truncatePercentRatio(value, precision: precision)
        }
        return displayed >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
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
