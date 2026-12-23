import Foundation
import Synchronization

struct HoldingPriceUpdate: Equatable, Sendable {
    var prices: [String: Decimal] = [:]
    var startsNewSession = false
    var followsInterruption = false
}

struct HoldingPriceFeed: Sendable {
    private static let stockLimit = 150
    private static let optionLimit = 40

    let realtime: any RealtimeServicing
    var pace: Duration = .seconds(1)

    @MainActor
    func follow(_ holdings: [Holding], apply: (HoldingPriceUpdate) async -> Void) async {
        let board = HoldingPriceBoard()
        let subscriptions = subscribe(to: holdings, board: board)
        defer { subscriptions.forEach { $0.cancel() } }
        for await _ in board.news {
            let update = board.take()
            guard update != HoldingPriceUpdate() else { continue }
            await apply(update)
            try? await Task.sleep(for: pace)
        }
    }

    private func subscribe(to holdings: [Holding], board: HoldingPriceBoard) -> [RealtimeSubscription] {
        let priced = holdings.filter(\.isUSMarketTradable).sorted { $0.grossValue > $1.grossValue }
        let options = priced.filter { $0.assetCategory == .option }.prefix(Self.optionLimit)
        let stocks = priced.filter { [.stock, .etf].contains($0.assetCategory) }.prefix(Self.stockLimit)
        let symbolsByFeed = Dictionary(
            stocks.compactMap { stock in RealtimeFeed.quotes(for: stock.symbol).map { ($0, [stock.symbol]) } },
            uniquingKeysWith: +
        )
        var subscriptions = options.map { option in
            let topic = RealtimeTopic.option(contract: option.symbol)
            return realtime.subscribe(to: [.topic(topic.name)]) { event in
                switch event {
                case .state(let state): board.connectionChanged(to: state)
                case .frame(let data):
                    guard let price = topic.decode(data)?.referencePrice else { return }
                    board.post(price, for: [option.symbol])
                case .subscribed, .refused, .price: break
                }
            }
        }
        if !symbolsByFeed.isEmpty {
            subscriptions.append(realtime.subscribe(to: Set(symbolsByFeed.keys)) { event in
                switch event {
                case .state(let state): board.connectionChanged(to: state)
                case .price(let quote):
                    guard let price = Decimal(string: String(quote.price)) else { return }
                    board.post(price, previousClose: quote.previousClose, for: symbolsByFeed[.symbol(quote.symbol)] ?? [])
                case .subscribed, .refused, .frame: break
                }
            })
        }
        return subscriptions
    }
}

private final class HoldingPriceBoard: Sendable {
    private struct State {
        var update = HoldingPriceUpdate()
        var previousCloses: [String: Double] = [:]
    }

    let news: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private let state = Mutex(State())

    init() {
        (news, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func post(_ price: Decimal, previousClose: Double? = nil, for symbols: [String]) {
        state.withLock { state in
            for symbol in symbols {
                state.update.prices[symbol] = price
                guard let previousClose else { continue }
                if let known = state.previousCloses.updateValue(previousClose, forKey: symbol), known != previousClose {
                    state.update.startsNewSession = true
                }
            }
        }
        signal.yield()
    }

    func connectionChanged(to connection: RealtimeConnectionState) {
        guard connection != .live else { return }
        state.withLock { $0.update = HoldingPriceUpdate(followsInterruption: true) }
        signal.yield()
    }

    func take() -> HoldingPriceUpdate {
        state.withLock { state in
            defer { state.update = HoldingPriceUpdate() }
            return state.update
        }
    }
}

private extension Holding {
    var grossValue: Decimal {
        abs(NumberParser.decimal(from: marketValue) ?? 0)
    }
}
