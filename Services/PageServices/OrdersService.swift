import Foundation

protocol OrdersServicing: Sendable {
    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder]
    func fetchOpenOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder]
    func fetchSymbolOrders(
        symbol: String,
        after: Date?,
        limit: Int,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder]
    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder
    func cancelOrder(id: String, context: ActiveAccountContext) async throws
    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder
}

extension OrdersServicing {
    func fetchOpenOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await fetchRecentOrders(context: context).filter { OrderStatusFilter.open.matches($0) }
    }
}

struct OrdersService: OrdersServicing {
    private let broker: any BrokerGateway

    init(broker: any BrokerGateway) {
        self.broker = broker
    }

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await broker.fetchRecentOrders(context: context)
    }

    func fetchOpenOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] {
        try await broker.fetchOpenOrders(context: context)
    }

    func fetchSymbolOrders(
        symbol: String,
        after: Date? = nil,
        limit: Int = 500,
        context: ActiveAccountContext
    ) async throws -> [AlpacaOrder] {
        try await broker.fetchSymbolOrders(symbol: symbol, after: after, limit: limit, context: context)
    }

    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        try await broker.fetchOrder(id: id, nested: nested, context: context)
    }

    func cancelOrder(id: String, context: ActiveAccountContext) async throws {
        try await broker.cancelOrder(id: id, context: context)
    }

    func replaceOrder(
        id: String,
        request: AlpacaReplaceOrderRequest,
        context: ActiveAccountContext
    ) async throws -> AlpacaOrder {
        try await broker.replaceOrder(id: id, request: request, context: context)
    }
}
