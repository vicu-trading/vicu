import Foundation
import RxSwift

struct QuoteChannel: Sendable {
    let connection: RealtimeConnection
    let depth: DepthPoller

    func stream(symbols: [String], includesDepth: Bool) -> Observable<AssetRealtimeEvent> {
        let feeds = Set(symbols.compactMap(RealtimeFeed.quotes))
        guard !feeds.isEmpty else { return .empty() }
        let prices = Observable<AssetRealtimeEvent>.create { [connection] observer in
            let observer = UncheckedObserver(observer)
            let subscription = connection.subscribe(to: feeds) { event in
                if let event = AssetRealtimeEvent(event) {
                    observer.value.onNext(event)
                }
            }
            return Disposables.create { subscription.cancel() }
        }
        guard includesDepth else { return prices }
        let depths = feeds.compactMap { feed -> Observable<AssetRealtimeEvent>? in
            guard case .symbol(let symbol) = feed else { return nil }
            return depth.quotes(symbol: symbol).map(AssetRealtimeEvent.quote)
        }
        return .merge([prices] + depths)
    }
}

private struct UncheckedObserver: @unchecked Sendable {
    let value: AnyObserver<AssetRealtimeEvent>

    init(_ value: AnyObserver<AssetRealtimeEvent>) {
        self.value = value
    }
}

private extension AssetRealtimeEvent {
    init?(_ event: RealtimeEvent) {
        switch event {
        case .state(let state):
            self = .connection(AssetRealtimeConnectionStatus(state))
        case .refused(_, let reason):
            self = .connection(.failed(reason))
        case .price(let price):
            self = .trade(AlpacaRealtimeTrade(
                symbol: price.symbol,
                price: price.price,
                size: nil,
                exchange: nil,
                timestamp: price.date.map(VicuProtoJSON.formatTimestamp),
                conditions: nil,
                tape: nil
            ))
        case .subscribed, .frame:
            return nil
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
