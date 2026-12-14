import Foundation

struct BrokerFeature: Hashable, Sendable {
    let id: String

    init(_ id: String) {
        self.id = id
    }
}

extension BrokerFeature {
    static let intradayPortfolioHistory = BrokerFeature("core.intraday_portfolio_history")
    static let watchlistImport = BrokerFeature("core.watchlist_import")
    static let oauthDashboardRetryHint = BrokerFeature("core.oauth_dashboard_retry_hint")
    static let orderLimits = BrokerFeature("core.order_limits")

    static let accountActivities = BrokerFeature("core.account_activities")
    static let marketNews = BrokerFeature("core.market_news")
    static let optionCharts = BrokerFeature("core.option_charts")
    static let bracketOrders = BrokerFeature("core.bracket_orders")
    static let extendedHoursTrading = BrokerFeature("core.extended_hours_trading")
}
