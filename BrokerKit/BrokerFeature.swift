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
    static let reauthorizationWhileConnected = BrokerFeature("core.reauthorization_while_connected")
    static let multiAccountAuthorization = BrokerFeature("core.multi_account_authorization")
    static let dollarSizing = BrokerFeature("core.dollar_sizing")
    static let extendedHoursFractionalShares = BrokerFeature("core.extended_hours_fractional_shares")
    static let timeInForceReplacement = BrokerFeature("core.time_in_force_replacement")
    static let replacementReadback = BrokerFeature("core.replacement_readback")
    static let optionTradingLevels = BrokerFeature("core.option_trading_levels")
    static let guardedPositionClose = BrokerFeature("core.guarded_position_close")
    static let idempotentSubmission = BrokerFeature("core.idempotent_submission")
    static let requiresCashBuyingPower = BrokerFeature("core.requires_cash_buying_power")
    static let optionLimitClose = BrokerFeature("core.option_limit_close")
    static let stockSellIntent = BrokerFeature("core.stock_sell_intent")
    static let fractionalOrderLimits = BrokerFeature("core.fractional_order_limits")
    static let completeOrderHistory = BrokerFeature("core.complete_order_history")

    static let accountActivities = BrokerFeature("core.account_activities")
    static let marketNews = BrokerFeature("core.market_news")
    static let optionCharts = BrokerFeature("core.option_charts")
    static let bracketOrders = BrokerFeature("core.bracket_orders")
    static let extendedHoursTrading = BrokerFeature("core.extended_hours_trading")
}
