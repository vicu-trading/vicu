import Foundation
import RxSwift

struct QuoteChannel: Sendable {
    let connection: RealtimeConnection
    let now: @Sendable () -> Date

    func stream(symbols: [String], includesDepth: Bool) -> Observable<AssetRealtimeEvent> {
        let feeds = Set(symbols.compactMap(RealtimeFeed.quotes))
        guard !feeds.isEmpty else { return .empty() }
        let prices = events(of: feeds).flatMap { Observable.from(AssetRealtimeEvent.events(for: $0)) }
        guard includesDepth else { return prices }
        let depths = feeds.compactMap { feed -> Observable<AssetRealtimeEvent>? in
            guard case .symbol(let symbol) = feed else { return nil }
            return bestQuotes(symbol: symbol).map(AssetRealtimeEvent.quote)
        }
        return .merge([prices] + depths)
    }

    private func bestQuotes(symbol: String) -> Observable<AlpacaRealtimeQuote> {
        let topic = RealtimeTopic.depth(symbol: symbol)
        return events(of: [.topic(topic.name)])
            .compactMap { event in
                guard case .frame(let data) = event else { return nil }
                return topic.decode(data)?.toBestStockQuote(symbol: symbol, timestamp: VicuProtoJSON.formatTimestamp(now()))
            }
            .distinctUntilChanged { $0.hasSameDepth(as: $1) }
            .map { AlpacaRealtimeQuote(symbol: symbol, quote: $0) }
    }

    private func events(of feeds: Set<RealtimeFeed>) -> Observable<RealtimeEvent> {
        .create { [connection] observer in
            let observer = UncheckedObserver(observer)
            let subscription = connection.subscribe(to: feeds) { observer.value.onNext($0) }
            return Disposables.create { subscription.cancel() }
        }
    }
}

private struct UncheckedObserver: @unchecked Sendable {
    let value: AnyObserver<RealtimeEvent>

    init(_ value: AnyObserver<RealtimeEvent>) {
        self.value = value
    }
}

private extension AssetRealtimeEvent {
    static func events(for event: RealtimeEvent) -> [AssetRealtimeEvent] {
        switch event {
        case .state(let state): [.connection(AssetRealtimeConnectionStatus(state))]
        case .refused(_, let reason): [.connection(.failed(reason))]
        case .price(let price): [.trade(AlpacaRealtimeTrade(price))] + [price.dayBar.map(AssetRealtimeEvent.dailyBar)].compactMap(\.self)
        case .subscribed, .frame: []
        }
    }
}

private extension AlpacaRealtimeTrade {
    init(_ price: RealtimePrice) {
        self.init(
            symbol: price.symbol,
            price: price.price,
            size: nil,
            exchange: nil,
            timestamp: price.date.map(VicuProtoJSON.formatTimestamp),
            conditions: nil,
            tape: nil,
            previousClose: price.previousClose
        )
    }
}

private extension AlpacaRealtimeQuote {
    init(symbol: String, quote: AlpacaStockQuote) {
        self.init(
            symbol: symbol,
            askExchange: quote.askExchange,
            askPrice: quote.askPrice,
            askSize: quote.askSize,
            bidExchange: quote.bidExchange,
            bidPrice: quote.bidPrice,
            bidSize: quote.bidSize,
            conditions: quote.conditions,
            timestamp: quote.timestamp,
            tape: quote.tape
        )
    }
}

private extension AlpacaStockQuote {
    func hasSameDepth(as other: AlpacaStockQuote) -> Bool {
        askPrice == other.askPrice && askSize == other.askSize
            && bidPrice == other.bidPrice && bidSize == other.bidSize
    }
}

private extension RealtimePrice {
    var dayBar: AlpacaRealtimeBar? {
        day.map { day in
            AlpacaRealtimeBar(
                symbol: symbol,
                open: day.open,
                high: day.high,
                low: day.low,
                close: day.close,
                volume: day.volume,
                vwap: nil,
                tradeCount: nil,
                timestamp: day.date.map(VicuProtoJSON.formatTimestamp)
            )
        }
    }
}

extension AssetRealtimeConnectionStatus {
    init(_ state: RealtimeConnectionState) {
        self = switch state {
        case .idle, .connecting: .connecting
        case .suspended: .disconnected
        case .live: .live
        case .waiting(let failure): .reconnecting(failure.message)
        }
    }
}
