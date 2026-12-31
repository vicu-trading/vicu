import Foundation

struct BrokerMarketSchedule: Sendable {
    let clock: AlpacaMarketClock
    let calendar: [AlpacaCalendarDay]
    let overnightCalendar: [AlpacaCalendarDay]
}

protocol BrokerGateway: Sendable {
    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount
    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset
    func fetchInstrument(symbol: String) async throws -> AlpacaAsset
    func fetchTradingCalendar(startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule
    func fetchMarketSchedule(
        startDate: String?,
        endDate: String?,
        context: ActiveAccountContext
    ) async throws -> BrokerMarketSchedule
    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint]

    func fetchPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio
    func fetchPositions(context: ActiveAccountContext) async throws -> [Holding]
    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> Holding?
    func closeOpenPosition(symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?, context: ActiveAccountContext) async throws -> AlpacaOrder

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder]
    func fetchOpenOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder]
    func fetchSymbolOrders(
        symbol: String,
        after: Date?,
        limit: Int,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder]
    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder
    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder
    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder
    func cancelOrder(id: String, context: ActiveAccountContext) async throws

    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage
}

extension BrokerGateway {
    func fetchTradingCalendar(startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule {
        throw APIClientError.emptyResponse
    }
}

struct VicuTradingBrokerAdapter: BrokerGateway {
    private let trading: any VicuTradingServicing
    private let brokerage: any BrokerageServicing

    init(trading: any VicuTradingServicing, brokerage: any BrokerageServicing) {
        self.trading = trading
        self.brokerage = brokerage
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await trading.getAccount(target: makeTarget(from: context))
    }

    func fetchAsset(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaAsset {
        try await trading.getAsset(target: makeTarget(from: context), symbolOrAssetID: symbolOrAssetID)
    }

    func fetchInstrument(symbol: String) async throws -> AlpacaAsset {
        try await brokerage.getInstrument(symbol: symbol)
    }

    func fetchTradingCalendar(startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule {
        try await brokerage.getTradingCalendar(startDate: startDate, endDate: endDate)
    }

    func fetchMarketSchedule(
        startDate: String?,
        endDate: String?,
        context: ActiveAccountContext
    ) async throws -> BrokerMarketSchedule {
        try await trading.getMarketSchedule(
            target: makeTarget(from: context),
            startDate: startDate,
            endDate: endDate
        )
    }

    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] {
        try await trading.getPortfolioHistory(
            target: makeTarget(from: context),
            range: range,
            accountCreatedAt: accountCreatedAt
        )
    }

    func fetchPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        try await brokerage.getPortfolio(context: context)
    }

    func fetchPositions(context: ActiveAccountContext) async throws -> [Holding] {
        try await fetchPortfolio(context: context).holdings
    }

    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> Holding? {
        let query = symbolOrAssetID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let positions = try await brokerage.getPortfolio(context: context).holdings
        return positions.filter { position in
            position.symbol.caseInsensitiveCompare(query) == .orderedSame
                || position.assetID?.caseInsensitiveCompare(query) == .orderedSame
        }.tradingPosition
    }

    func closeOpenPosition(symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await trading.closePosition(
            target: makeTarget(from: context),
            symbolOrAssetID: symbolOrAssetID,
            clientOrderID: clientOrderID,
            limits: limits
        )
    }

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await listOrders(status: "all", context: context)
    }

    func fetchOpenOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await listOrders(status: "open", context: context)
    }

    private func listOrders(status: String, context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await trading.listOrders(
            target: makeTarget(from: context),
            status: status,
            limit: 500,
            symbols: nil,
            after: nil,
            nested: true
        )
    }

    func fetchSymbolOrders(
        symbol: String,
        after: Date?,
        limit: Int,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder] {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return [] }
        return try await trading.listOrders(
            target: makeTarget(from: context),
            status: "closed",
            limit: limit,
            symbols: [normalized],
            after: after,
            nested: false
        )
    }

    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await trading.getOrder(
            target: makeTarget(from: context),
            orderID: id,
            nested: nested
        )
    }

    func submitOrder(
        _ draft: OrderDraft,
        clientOrderID: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await trading.placeOrder(
            target: makeTarget(from: context),
            draft: draft,
            clientOrderID: clientOrderID
        )
    }

    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await trading.replaceOrder(
            target: makeTarget(from: context),
            orderID: id,
            request: request
        )
    }

    func cancelOrder(id: String, context: ActiveAccountContext) async throws {
        try await trading.cancelOrder(target: makeTarget(from: context), orderID: id)
    }

    func fetchAccountActivities(
        pageSize: Int,
        pageToken: String?,
        context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage {
        throw BrokerError.unsupportedCapability(
            L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
        )
    }

    private func makeTarget(from context: ActiveAccountContext) -> VicuAccountTargetDTO {
        VicuAccountTargetDTO(
            provider: context.brokerProvider,
            environment: context.environment,
            identityID: context.identityID
        )
    }
}
