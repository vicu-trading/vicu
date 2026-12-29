import SwiftUI

struct RecentOrdersSummaryView: View {
    @Environment(AppModel.self) private var app
    var showsInitialSkeleton = false
    let openOrder: (AlpacaOrder) -> Void

    private var recentOrders: [AlpacaOrder] {
        Array(app.portfolio.orders.prefix(3))
    }

    var body: some View {
        let orders = recentOrders

        if showsInitialSkeleton {
            HomeRecentOrdersSummarySkeleton()
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
                NavigationLink {
                    OrdersView()
                } label: {
                    AppSectionHeader(L10n.Orders.recentTitle) {
                        HStack(spacing: 6) {
                            if !orders.isEmpty {
                                Text("\(orders.count)")
                                    .font(AppTypography.detail.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if orders.isEmpty, !app.portfolio.hasLoadedOrders {
                    PortfolioLoadFailureView(minHeight: 150)
                } else if orders.isEmpty {
                    NavigationLink {
                        OrdersView()
                    } label: {
                        AppEmptyStateView(
                            title: L10n.Orders.recentEmptyTitle,
                            message: L10n.Orders.recentEmptyDescription,
                            systemImage: AppIcon.More.orders,
                            minHeight: 150
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    orderList(orders)
                }
            }
        }
    }

    private func orderList(_ orders: [AlpacaOrder]) -> some View {
        OrderSummaryListCard(orders: orders, openOrder: openOrder)
            .environment(\.closingCombinationIDs, app.portfolio.closingCombinationIDs)
            .environment(\.positionIntents, app.portfolio.positionIntents)
    }
}

struct PortfolioLoadFailureView: View {
    @Environment(AppModel.self) private var app
    var title: LocalizedStringKey = L10n.Orders.loadFailedTitle
    var style: AppEmptyStateStyle = .card
    var minHeight: CGFloat = AppEmptyStateMetrics.cardMinHeight

    var body: some View {
        AppEmptyStateView(
            title: title,
            systemImage: "exclamationmark.triangle",
            style: style,
            minHeight: minHeight
        ) {
            Button {
                Task { await app.refresh() }
            } label: {
                AppEmptyStateActionButton(L10n.Common.retry, systemImage: "arrow.clockwise")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

#Preview {
    NavigationStack {
        RecentOrdersSummaryView { _ in }
            .environment(AppModel())
    }
}
