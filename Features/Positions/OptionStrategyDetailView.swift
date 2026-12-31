import SwiftUI

struct OptionStrategyDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss

    private let initialGroup: OptionStrategyGroup
    @State private var underlyingPrice: Double?
    @State private var sharePayload: OptionStrategySharePayload?

    init(group: OptionStrategyGroup) {
        initialGroup = group
    }

    private var liveGroup: OptionStrategyGroup? {
        app.portfolio.optionStrategy(id: initialGroup.id)
    }

    private var isUnavailable: Bool {
        app.portfolio.hasLoadedPositions && liveGroup == nil
    }

    private var group: OptionStrategyGroup {
        liveGroup ?? initialGroup
    }

    private var locale: Locale {
        app.appLanguage.locale
    }

    var body: some View {
        let group = group
        let baseUnderlying = OCCOptionSymbol.baseUnderlying(from: group.underlying)

        let strategyName = L10n.OptionStrategy.kind(group.kind, locale: locale)
        let quote = underlyingPrice.map { "\(group.underlying) \(AppFormatter.price($0, category: .stock))" } ?? group.underlying
        let payoff = OptionStrategyDisplay.payoffSpec(group, underlyingPrice: underlyingPrice)
        AdaptiveDetailScroll(layout: payoff == nil ? .brief : .detailed) {
            if isUnavailable {
                ContentUnavailableView(
                    L10n.OptionStrategy.unavailableTitle(locale: locale),
                    systemImage: AppIcon.Position.empty,
                    description: Text(L10n.OptionStrategy.unavailableMessage(locale: locale))
                )
                .frame(maxWidth: .infinity, minHeight: 280)
                .pagePadding()
                .padding(.top, AppTheme.Spacing.pageTop)
            } else {
                AdaptiveColumns(spacing: 18) {
                    OptionStrategyHero(group: group, locale: locale)
                        .adaptiveColumn(.leading)

                    if let spec = payoff {
                        OptionPayoffChartCard(
                            spec: spec,
                            underlyingSymbol: baseUnderlying,
                            showsScrubHint: false
                        )
                        .adaptiveColumn(.leading)
                    }

                    OptionStrategySummaryCard(group: group, locale: locale)
                        .adaptiveColumn(payoff == nil ? .leading : .trailing)

                    OptionStrategyLegsSection(
                        group: group,
                        stockPosition: app.portfolio.positions.first {
                            ($0.assetCategory == .stock || $0.assetCategory == .etf)
                                && $0.isUSMarketTradable
                                && $0.isTradableBySymbol
                                && !$0.isShort
                                && $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == group.underlying
                        },
                        locale: locale
                    )
                    .adaptiveColumn(.trailing)
                }
                .pagePadding()
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .globalNotice()
        .hidesTabBarWhenCompact()
        .adaptiveNavigationHeading(strategyName, subtitle: quote) {
            VStack(spacing: 1) {
                Text(strategyName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(quote)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.16), value: underlyingPrice)
            }
            .accessibilityElement(children: .combine)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    sharePayload = OptionStrategySharePayload(group: group, underlyingPrice: underlyingPrice)
                } label: {
                    Label(L10n.PositionDetail.share, systemImage: "square.and.arrow.up")
                }
                .disabled(isUnavailable)
                .accessibilityLabel(L10n.PositionDetail.share)
            }
        }
        .sheet(item: $sharePayload) { payload in
            OptionStrategyShareSheet(payload: payload)
        }
        .vicuRefreshable {
            await refresh()
        }
        .task(id: initialGroup.underlying) {
            await loadUnderlyingPrice()
            for await price in app.stockPrices(symbol: OCCOptionSymbol.baseUnderlying(from: initialGroup.underlying)) {
                underlyingPrice = price
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .followsHoldingPrices(in: app)
        .onChange(of: app.activeAccountContext?.cacheScopeID) { oldScope, newScope in
            guard oldScope != newScope else { return }
            dismiss()
        }
    }

    private func refresh() async {
        async let price: Void = loadUnderlyingPrice()
        do {
            try await app.refreshPositions()
        } catch where error.isRequestCancellation {
        } catch {
            toastCenter.showError(error, locale: locale)
        }
        await price
    }

    private func loadUnderlyingPrice() async {
        let baseSymbol = OCCOptionSymbol.baseUnderlying(from: initialGroup.underlying)
        guard let resolved = try? await app.fetchTradeSnapshot(symbol: baseSymbol) else {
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
}

private struct OptionStrategyHero: View {
    @Environment(\.marketColors) private var market
    let group: OptionStrategyGroup
    let locale: Locale

    var body: some View {
        let tint = market.money(group.unrealizedProfitLoss)

        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.PositionDetail.unrealizedPL)
                .font(AppTypography.heroLabel)
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(OptionStrategyDisplay.signedMoney(group.unrealizedProfitLoss))
                    .font(AppTypography.heroValue)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())

                Text(AppFormatter.signedPercent(group.unrealizedProfitLossRatio))
                    .font(AppTypography.heroDelta)
                    .foregroundStyle(market.color(for: .percentRatio(group.unrealizedProfitLossRatio)))
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .animation(.easeOut(duration: 0.16), value: group.unrealizedProfitLoss)

            Text(OptionStrategyDisplay.summaryText(group, locale: locale))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct OptionStrategySummaryCard: View {
    let group: OptionStrategyGroup
    let locale: Locale

    var body: some View {
        VStack(spacing: 0) {
            row(
                title: Text(OptionStrategyDisplay.netPremiumTitle(group, locale: locale)),
                value: OptionStrategyDisplay.netPremiumText(group)
            )
            AppSheetDivider()
            row(
                title: Text(L10n.PositionDetail.marketValue),
                value: AppFormatter.money(group.marketValue)
            )
            AppSheetDivider()
            row(
                title: Text(L10n.OptionStrategy.unitsTitle(locale: locale)),
                value: "\(group.units)"
            )
        }
        .padding(.horizontal, 16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func row(title: Text, value: String) -> some View {
        HStack(spacing: 12) {
            title
                .font(AppTypography.rowTitle)
                .lineLimit(1)

            Spacer(minLength: 12)

            Text(value)
                .font(AppTypography.rowValue)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
    }
}

private struct OptionStrategyLegsSection: View {
    @Environment(\.marketColors) private var market
    let group: OptionStrategyGroup
    let stockPosition: Holding?
    let locale: Locale

    private var sideMinWidth: CGFloat {
        locale.language.languageCode?.identifier == "zh" ? 22 : 34
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.OptionStrategy.legs(locale: locale))
                .font(AppTypography.sectionHeader)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if let stock = group.stock {
                    stockLink(stock)
                }

                ForEach(Array(group.legs.enumerated()), id: \.element.id) { index, leg in
                    if index > 0 || group.stock != nil {
                        AppSheetDivider()
                            .padding(.leading, sideMinWidth + 10)
                    }

                    NavigationLink {
                        OptionDetailView(contractSymbol: leg.input.symbol)
                    } label: {
                        legRow(leg)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
    }

    @ViewBuilder
    private func stockLink(_ stock: OptionStrategyStockLeg) -> some View {
        let averageCost = AppFormatter.price(stock.input.averageCost, category: .stock)
        let label = row(
            side: L10n.OptionStrategy.holdShort(locale: locale),
            sideTint: .secondary,
            name: L10n.OptionStrategy.shares(locale: locale),
            detail: "\(OptionStrategyDisplay.signedShares(stock)) · \(L10n.OptionStrategy.averageCost(averageCost, locale: locale))",
            price: AppFormatter.price(stock.input.price, category: .stock),
            profitLoss: stock.unrealizedProfitLoss,
            showsChevron: stockPosition != nil
        )

        if let position = stockPosition {
            NavigationLink {
                PositionDetailView(position: position)
            } label: {
                label
            }
            .buttonStyle(.plain)
        } else {
            label
        }
    }

    private func legRow(_ leg: OptionStrategyLeg) -> some View {
        row(
            side: OptionStrategyDisplay.sideText(leg, locale: locale),
            sideTint: OptionStrategyDisplay.sideTint(leg),
            name: OptionStrategyDisplay.contractText(leg, showsExpiration: !group.hasSingleExpiration),
            detail: detailText(leg),
            price: OptionStrategyDisplay.optionPrice(leg.input.price),
            profitLoss: leg.unrealizedProfitLoss,
            showsChevron: true
        )
    }

    private func row(
        side: String,
        sideTint: Color,
        name: String,
        detail: String,
        price: String,
        profitLoss: Decimal?,
        showsChevron: Bool
    ) -> some View {
        HStack(spacing: 10) {
            Text(side)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(sideTint)
                .lineLimit(1)
                .frame(minWidth: sideMinWidth, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(AppTypography.rowTitle.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(detail)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 3) {
                Text(price)
                    .font(AppTypography.rowValue)
                    .lineLimit(1)
                    .contentTransition(.numericText())

                Text(OptionStrategyDisplay.signedMoney(profitLoss))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(market.money(profitLoss))
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .animation(.easeOut(duration: 0.16), value: price)
            .animation(.easeOut(duration: 0.16), value: profitLoss)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detailText(_ leg: OptionStrategyLeg) -> String {
        let quantity = OptionStrategyDisplay.signedQuantity(leg)
        let averageCost = OptionStrategyDisplay.optionPrice(leg.input.averageCost)
        return "\(quantity) · \(L10n.OptionStrategy.averageCost(averageCost, locale: locale))"
    }
}
