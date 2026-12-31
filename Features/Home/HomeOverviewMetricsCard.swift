import SwiftUI

struct HomeOverviewMetricsCard: View {
    @Environment(\.marketColors) private var market
    @Environment(\.prefersStackedMetrics) private var prefersStackedMetrics
    let allocation: PortfolioAllocationBreakdown
    let totalUnrealizedPL: Decimal?
    let hasLoadedPositions: Bool
    let hasPositions: Bool
    var showsInitialSkeleton = false

    private var currencyCode: String {
        allocation.currencyCode
    }

    private var positionsMarketValue: Double? {
        guard let long = allocation.longMarketValue, let short = allocation.shortMarketValue else { return nil }
        return long + short
    }

    private var unrealizedPLTint: Color {
        guard hasLoadedPositions, hasPositions else { return .secondary }
        return market.money(totalUnrealizedPL)
    }

    var body: some View {
        if showsInitialSkeleton {
            HomeOverviewMetricsSkeleton()
        } else {
            NavigationLink {
                AccountView()
            } label: {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
                    AppSectionHeader(L10n.HomeAI.overviewSectionTitle) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }

                    HomeOverviewLayout {
                        metricCell(
                            title: L10n.Account.buyingPower,
                            value: AppFormatter.compactMoney(allocation.buyingPower, currencyCode: currencyCode),
                            valueTint: .primary
                        )

                        HomeOverviewDivider()

                        metricCell(
                            title: L10n.HomeAI.overviewMarketValue,
                            value: hasLoadedPositions
                                ? AppFormatter.compactMoney(positionsMarketValue, currencyCode: currencyCode)
                                : AppFormatter.placeholder,
                            valueTint: .primary
                        )

                        HomeOverviewDivider()

                        metricCell(
                            title: L10n.HomeAI.unrealizedPLTitle,
                            value: hasLoadedPositions && hasPositions
                                ? AppFormatter.signedCompactMoney(totalUnrealizedPL, currencyCode: currencyCode)
                                : AppFormatter.placeholder,
                            valueTint: unrealizedPLTint
                        )
                    }
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func metricCell(
        title: LocalizedStringKey,
        value: String,
        valueTint: Color
    ) -> some View {
        let label = Text(title)
            .font(AppTypography.caption)
            .foregroundStyle(.secondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        let amount = Text(verbatim: value)
            .font(.headline.weight(.semibold).monospacedDigit())
            .foregroundStyle(valueTint)
            .lineLimit(1)
        return Group {
            if prefersStackedMetrics {
                AdaptiveLabelValue {
                    label
                } value: {
                    amount.minimumScaleFactor(0.8)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    label
                    ZStack(alignment: .leadingFirstTextBaseline) {
                        Text(verbatim: "0")
                            .font(.headline.weight(.semibold).monospacedDigit())
                            .hidden()
                        amount.minimumScaleFactor(0.5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, prefersStackedMetrics ? 10 : 14)
        .accessibilityElement(children: .combine)
    }
}

struct HomeOverviewLayout<Content: View>: View {
    @Environment(\.prefersStackedMetrics) private var prefersStackedMetrics
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = prefersStackedMetrics
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 0))
        layout { content() }
    }
}

struct HomeOverviewDivider: View {
    @Environment(\.prefersStackedMetrics) private var prefersStackedMetrics

    var body: some View {
        Divider()
            .padding(prefersStackedMetrics ? .horizontal : .vertical, 12)
    }
}
