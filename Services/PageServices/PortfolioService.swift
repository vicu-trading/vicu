import Foundation

protocol PortfolioServicing: Sendable {
    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount
    func fetchPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio
    func fetchPositions(context: ActiveAccountContext) async throws -> [Holding]
    func closeOpenPosition(symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?, context: ActiveAccountContext) async throws -> AlpacaOrder
    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint]
}

struct PortfolioService: PortfolioServicing {
    private let broker: any BrokerGateway

    init(broker: any BrokerGateway) {
        self.broker = broker
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        try await broker.fetchAccount(context: context)
    }

    func fetchPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        try await broker.fetchPortfolio(context: context)
    }

    func fetchPositions(context: ActiveAccountContext) async throws -> [Holding] {
        try await broker.fetchPositions(context: context)
    }

    func closeOpenPosition(symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await broker.closeOpenPosition(symbolOrAssetID: symbolOrAssetID, clientOrderID: clientOrderID, limits: limits, context: context)
    }

    func fetchPortfolioHistory(
        range: PortfolioHistoryRange,
        accountCreatedAt: String?,
        context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] {
        try await broker.fetchPortfolioHistory(
            range: range,
            accountCreatedAt: accountCreatedAt,
            context: context
        )
    }
}
