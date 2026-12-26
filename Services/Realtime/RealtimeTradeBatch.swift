import Foundation
import RxSwift

struct RealtimeTradeBatch: Sendable {
    let trades: [String: AlpacaRealtimeTrade]
    let hasResumed: Bool
}

func realtimeTradeBatches(
    from source: Observable<AssetRealtimeEvent>,
    every interval: RxTimeInterval,
    limit: Int
) -> Observable<RealtimeTradeBatch> {
    Observable.deferred {
        let scheduler = SerialDispatchQueueScheduler(
            qos: .userInitiated,
            internalSerialQueueName: "vicu.realtime.trade-batches"
        )
        var interruption = RealtimeInterruption()
        return source
            .observe(on: scheduler)
            .buffer(timeSpan: interval, count: limit, scheduler: scheduler)
            .filter { !$0.isEmpty }
            .map { events in
                var trades: [String: AlpacaRealtimeTrade] = [:]
                var hasResumed = false
                for event in events {
                    switch event {
                    case .trade(let trade):
                        guard let price = trade.price, price.isFinite, price > 0 else { continue }
                        let symbol = WatchlistSymbolParser.listSymbol(from: trade.symbol)
                        var latest = trade
                        if trade.previousClose.map({ $0.isFinite && $0 > 0 }) != true {
                            latest.previousClose = trades[symbol]?.previousClose
                        }
                        trades[symbol] = latest
                    case .connection(let status):
                        if interruption.ends(with: status) { hasResumed = true }
                    default:
                        continue
                    }
                }
                return RealtimeTradeBatch(trades: trades, hasResumed: hasResumed)
            }
            .filter { !$0.trades.isEmpty || $0.hasResumed }
    }
}

struct RealtimePriceChange {
    let change: Double?
    let percentChange: Double?

    init(price: Double, previousClose: Double?, priorPrice: Double?, priorChange: Double?, priorPercent: Double?) {
        let close: Decimal?
        if let explicit = AppPrecision.decimal(from: previousClose), explicit > 0 {
            close = explicit
        } else if let prior = AppPrecision.decimal(from: priorPrice),
                  let change = AppPrecision.decimal(from: priorChange) {
            close = prior - change
        } else if let prior = AppPrecision.decimal(from: priorPrice),
                  let percent = AppPrecision.decimal(from: priorPercent), percent > -1 {
            close = prior / (1 + percent)
        } else {
            close = nil
        }
        guard let close, close > 0, let latest = AppPrecision.decimal(from: price) else {
            change = nil
            percentChange = nil
            return
        }
        let difference = latest - close
        change = NSDecimalNumber(decimal: difference).doubleValue
        percentChange = NSDecimalNumber(decimal: difference / close).doubleValue
    }
}
