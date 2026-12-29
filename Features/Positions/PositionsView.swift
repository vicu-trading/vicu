import SwiftUI

struct PositionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @State private var selectedCategory: PositionAssetCategory?
    @State private var hasLoaded = false
    @State private var positionsSharePayload: PositionsSharePayload?

    private let underlying: String?

    init(initialCategory: PositionAssetCategory? = nil) {
        _selectedCategory = State(initialValue: initialCategory)
        underlying = nil
    }

    init(underlying: String) {
        _selectedCategory = State(initialValue: nil)
        self.underlying = underlying
    }

    var body: some View {
        Group {
            if let underlying {
                underlyingBody(underlying)
            } else {
                allPositionsBody
            }
        }
        .followsHoldingPrices(in: app)
    }

    private func underlyingBody(_ underlying: String) -> some View {
        let positions = app.portfolio.positions.filter {
            OCCOptionSymbol.underlyingSymbol(for: $0.symbol, isOption: $0.assetCategory == .option) == underlying
        }
        let options = positions.filter { $0.assetCategory == .option }
        let cachedStrategies = app.portfolio.optionStrategiesByUnderlying[underlying] ?? []

        return BasicLayout(verbatim: underlying, titleDisplayMode: .inline, style: .scroll(spacing: 12)) {
            if positions.isEmpty {
                AppEmptyStateView(
                    title: L10n.Positions.emptyTitle,
                    message: L10n.Positions.emptyDescription,
                    systemImage: AppIcon.Position.empty,
                    style: .page
                )
            } else {
                Group {
                    ForEach(positions.filter { $0.assetCategory != .option }) { position in
                        NavigationLink {
                            PositionDetailView(position: position)
                        } label: {
                            PositionListCard(position: position, locale: locale)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(position.listAccessibilityTitle(locale: locale))
                    }

                    if !options.isEmpty {
                        LazyVStack(spacing: 12) {
                            OptionStrategyPositionRows(
                                positions: options,
                                stocks: positions.filter { $0.assetCategory != .option },
                                precomputedGroups: cachedStrategies,
                                locale: locale
                            )
                        }
                    }
                }
                .opacity(app.portfolio.isRefreshing ? 0.6 : 1)
                .animation(.easeOut(duration: 0.2), value: app.portfolio.isRefreshing)
            }
        }
        .hidesTabBarWhenCompact()
        .vicuRefreshable {
            await refreshPositions()
        }
    }

    private var allPositionsBody: some View {
        let snapshot = PositionCategorySnapshot(
            positions: app.portfolio.positions,
            selectedCategory: selectedCategory
        )

        return BasicLayout(L10n.Positions.title, titleDisplayMode: .inline, style: .scroll(spacing: 18)) {
            content(snapshot: snapshot)
                .opacity(app.portfolio.isRefreshing && !snapshot.isEmpty ? 0.6 : 1)
                .animation(.easeOut(duration: 0.2), value: app.portfolio.isRefreshing)
        }
        .hidesTabBarWhenCompact()
        .toolbar {
            if !app.portfolio.positions.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        positionsSharePayload = PositionsSharePayload(
                            positions: app.portfolio.positions,
                            account: app.portfolio.account
                        )
                    } label: {
                        Label(L10n.Common.share, systemImage: "square.and.arrow.up")
                    }
                    .accessibilityLabel(L10n.Common.share)
                }
            }
        }
        .vicuRefreshable {
            await refreshPositions()
        }
        .task {
            guard !hasLoaded else {
                return
            }

            await refreshPositions()
        }
        .sheet(item: $positionsSharePayload) { payload in
            PositionsShareSheet(payload: payload)
        }
    }

    @ViewBuilder
    private func content(snapshot: PositionCategorySnapshot) -> some View {
        if snapshot.isEmpty, !app.portfolio.hasLoadedPositions, app.portfolio.isRefreshing || !hasLoaded {
            VicuLoadingView(L10n.Positions.loading)
                .frame(maxWidth: .infinity, minHeight: 280)
        } else if snapshot.isEmpty, !app.portfolio.hasLoadedPositions {
            PortfolioLoadFailureView(title: L10n.Positions.loadFailedTitle, style: .page)
        } else if snapshot.isEmpty {
            AppEmptyStateView(
                title: L10n.Positions.emptyTitle,
                message: L10n.Positions.emptyDescription,
                systemImage: AppIcon.Position.empty,
                style: .page
            )
        } else {
            AdaptiveCardGrid(spacing: 12) {
                VStack(spacing: 18) {
                    PositionsSummaryPanel(
                        positions: app.portfolio.positions,
                        account: app.portfolio.account
                    )

                    if let selectedCategory = snapshot.selectedCategory {
                        PositionCategoryFilter(
                            selection: Binding(
                                get: { selectedCategory },
                                set: { self.selectedCategory = $0 }
                            ),
                            categories: snapshot.visibleCategories,
                            counts: snapshot.counts,
                            locale: locale
                        )
                    }
                }
                positionCards(snapshot: snapshot)
            }
        }
    }

    @ViewBuilder
    private func positionCards(snapshot: PositionCategorySnapshot) -> some View {
        if snapshot.selectedCategory == .option {
            OptionStrategyPositionRows(
                positions: snapshot.visiblePositions,
                stocks: app.portfolio.positions.filter { $0.assetCategory != .option },
                precomputedGroups: app.portfolio.optionStrategies,
                locale: locale
            )
        } else {
            ForEach(snapshot.visiblePositions) { position in
                NavigationLink {
                    PositionDetailView(position: position)
                } label: {
                    PositionListCard(position: position, locale: locale)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(position.listAccessibilityTitle(locale: locale))
            }
        }
    }

    private var locale: Locale {
        app.appLanguage.locale
    }

    private func refreshPositions() async {
        do {
            try await app.refreshPositions()
        } catch where error.isRequestCancellation {
            guard !Task.isCancelled else { return }
        } catch {
            toastCenter.showError(error, locale: locale)
        }

        hasLoaded = true
    }
}

private struct PositionsSummaryPanel: View {
    @Environment(\.marketColors) private var market
    let positions: [Holding]
    let account: AlpacaAccount?

    private var countedPositions: [Holding] {
        positions.inCurrency(currencyCode)
    }

    private var totalMarketValue: Decimal? {
        Self.sum(countedPositions.map(\.marketValue))
    }

    private var totalUnrealizedPL: Decimal? {
        Self.sum(countedPositions.map(\.unrealizedPL))
    }

    private var totalIntradayPL: Decimal? {
        Self.sum(countedPositions.map(\.unrealizedIntradayPL))
    }

    private var currencyCode: String {
        account?.currency ?? "USD"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.Positions.overview)
                    .font(.title3.weight(.semibold))

                Spacer()

                Text("\(positions.count)")
                    .font(AppTypography.detail.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            metrics(
                PositionsSummaryMetric(
                    title: L10n.Positions.totalMarketValue,
                    value: AppFormatter.compactMoney(totalMarketValue, currencyCode: currencyCode),
                    tint: .primary
                ),
                PositionsSummaryMetric(
                    title: L10n.Positions.totalUnrealizedPL,
                    value: AppFormatter.signedCompactMoney(totalUnrealizedPL, currencyCode: currencyCode),
                    tint: PositionDisplay.tint(market, for: totalUnrealizedPL)
                ),
                PositionsSummaryMetric(
                    title: L10n.Positions.totalIntradayPL,
                    value: AppFormatter.signedCompactMoney(totalIntradayPL, currencyCode: currencyCode),
                    tint: PositionDisplay.tint(market, for: totalIntradayPL)
                )
            )

            Divider()
                .opacity(0.36)

            metrics(
                PositionsSummaryMetric(
                    title: L10n.Account.buyingPower,
                    value: AppFormatter.compactMoney(account?.buyingPower, currencyCode: currencyCode),
                    tint: .primary
                ),
                PositionsSummaryMetric(
                    title: L10n.Account.cash,
                    value: AppFormatter.compactMoney(account?.cash, currencyCode: currencyCode),
                    tint: .primary
                ),
                PositionsSummaryMetric(
                    title: L10n.AccountDetail.portfolioValue,
                    value: AppFormatter.compactMoney(account?.portfolioValue, currencyCode: currencyCode),
                    tint: .primary
                )
            )
        }
        .padding(18)
        .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    private func metrics(_ items: PositionsSummaryMetric...) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(items.indices, id: \.self) { index in
                    items[index]
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            VStack(spacing: 12) {
                ForEach(items.indices, id: \.self) { index in
                    items[index].row
                }
            }
        }
    }

    private static func sum(_ values: [String?]) -> Decimal? {
        guard !values.isEmpty else {
            return nil
        }

        var total: Decimal = 0
        for raw in values {
            guard let decimal = NumberParser.decimal(from: raw) else {
                return nil
            }
            total += decimal
        }
        return total
    }
}

private struct PositionsSummaryMetric: View {
    let title: LocalizedStringKey
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            label
            amount
        }
        .accessibilityElement(children: .combine)
    }

    var row: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                label
                Spacer(minLength: 0)
                amount
            }
            VStack(alignment: .leading, spacing: 6) {
                label
                amount
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private var amount: some View {
        Text(value)
            .font(.callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(tint)
    }
}

struct PositionListCard: View {
    @Environment(\.marketColors) private var market
    let position: Holding
    let locale: Locale

    private var sideTint: Color {
        PositionDisplay.sideTint(of: position)
    }

    private var unrealizedTint: Color {
        market.color(for: .priceChange(
            amount: NumberParser.decimal(from: position.unrealizedPL),
            ratio: NumberParser.decimal(from: position.unrealizedPLPC)
        ))
    }

    private var intradayTint: Color {
        market.color(for: .priceChange(
            amount: NumberParser.decimal(from: position.unrealizedIntradayPL),
            ratio: NumberParser.decimal(from: position.unrealizedIntradayPLPC)
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider()
                .opacity(0.36)

            metrics
        }
        .padding(16)
        .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: position.assetCategory.systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppTheme.ColorToken.icon)
                .frame(width: 38, height: 38)
                .background(Color(.tertiarySystemFill), in: Circle())

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(PositionDisplay.normalizedSymbol(position.symbol))
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)

                    Text(PositionDisplay.sideText(of: position, locale: locale))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(sideTint)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(position.assetCategory.title(locale: locale))
                    if let exchange = PositionDisplay.clean(position.exchange) {
                        Text(PositionDisplay.apiValue(exchange))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)

                Text(PositionDisplay.quantityText(
                    position.quantity,
                    assetClass: position.assetClass,
                    symbol: position.symbol,
                    locale: locale
                ))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 7) {
                AppPriceText(
                    position.marketValue,
                    currencyCode: position.currencyCode,
                    font: .headline.monospacedDigit().weight(.semibold),
                    minimumScaleFactor: 0.76,
                    notation: .compact
                )

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }

    private var metrics: some View {
        LazyVGrid(columns: metricColumns, alignment: .leading, spacing: 14) {
            PositionListMetric(
                title: L10n.PositionDetail.unrealizedPL,
                value: "\(PositionDisplay.signedCompactMoney(position.unrealizedPL, currencyCode: position.currencyCode)) \(PositionDisplay.signedPercent(position.unrealizedPLPC))",
                valueTint: unrealizedTint
            )

            PositionListMetric(
                title: L10n.PositionDetail.today,
                value: "\(PositionDisplay.signedCompactMoney(position.unrealizedIntradayPL, currencyCode: position.currencyCode)) \(PositionDisplay.signedPercent(position.unrealizedIntradayPLPC))",
                valueTint: intradayTint
            )

            PositionListMetric(
                title: L10n.PositionDetail.availableShort,
                value: PositionDisplay.quantityText(
                    position.quantityAvailable,
                    assetClass: position.assetClass,
                    symbol: position.symbol,
                    locale: locale
                )
            )

            PositionListMetric(
                title: L10n.PositionDetail.averageEntryPriceShort,
                value: AppFormatter.compactPrice(
                    position.averageEntryPrice,
                    category: position.assetCategory,
                    currencyCode: position.currencyCode
                )
            )

            PositionListMetric(
                title: L10n.PositionDetail.currentPrice,
                value: AppFormatter.compactPrice(
                    position.currentPrice,
                    category: position.assetCategory,
                    currencyCode: position.currencyCode
                )
            )

            PositionListMetric(
                title: L10n.PositionDetail.costBasisShort,
                value: AppFormatter.compactMoney(position.costBasis, currencyCode: position.currencyCode)
            )
        }
    }

    private var metricColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
    }
}

private struct PositionListMetric: View {
    let title: LocalizedStringKey
    let value: String
    var valueTint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(valueTint)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Holding {
    func listAccessibilityTitle(locale: Locale) -> String {
        [
            PositionDisplay.normalizedSymbol(symbol),
            PositionDisplay.sideText(of: self, locale: locale),
            PositionDisplay.quantityText(quantity, assetClass: assetClass, symbol: symbol, locale: locale),
            AppFormatter.money(marketValue, currencyCode: currencyCode),
            PositionDisplay.signedMoney(unrealizedPL, currencyCode: currencyCode)
        ].joined(separator: ", ")
    }
}

#Preview {
    NavigationStack {
        PositionsView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
