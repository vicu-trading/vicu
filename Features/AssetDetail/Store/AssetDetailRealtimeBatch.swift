import Foundation
import RxSwift

struct AssetRealtimeBatch: Sendable {
    var connectionStatus: AssetRealtimeConnectionStatus?
    var latestTrade: AlpacaRealtimeTrade?
    var latestQuote: AlpacaRealtimeQuote?
    var dailyBar: AlpacaRealtimeBar?
    var bars: [AlpacaMarketBar] = []

    var hasMarketData: Bool {
        latestTrade != nil
            || latestQuote != nil
            || dailyBar != nil
            || !bars.isEmpty
    }

    init?(events: [AssetRealtimeEvent], symbol: String) {
        guard !events.isEmpty else {
            return nil
        }

        let normalizedSymbol = symbol.uppercased()
        var barsByTimestamp: [String: AlpacaMarketBar] = [:]
        var orderedTimestamps: [String] = []
        var untimedBars: [AlpacaMarketBar] = []

        for event in events {
            switch event {
            case .connection(let status):
                connectionStatus = status
            case .trade(let trade):
                guard trade.symbol == normalizedSymbol else { continue }
                latestTrade = trade
            case .quote(let quote):
                guard quote.symbol == normalizedSymbol else { continue }
                latestQuote = quote
            case .minuteBar(let bar), .updatedBar(let bar):
                guard bar.symbol == normalizedSymbol else { continue }
                if let timestamp = bar.marketBar.timestamp {
                    if barsByTimestamp[timestamp] == nil {
                        orderedTimestamps.append(timestamp)
                    }
                    barsByTimestamp[timestamp] = bar.marketBar
                } else {
                    untimedBars.append(bar.marketBar)
                }
            case .dailyBar(let bar):
                guard bar.symbol == normalizedSymbol else { continue }
                dailyBar = bar
            }
        }

        var resolvedBars: [AlpacaMarketBar] = []
        resolvedBars.reserveCapacity(orderedTimestamps.count + untimedBars.count)
        for timestamp in orderedTimestamps {
            if let bar = barsByTimestamp[timestamp] {
                resolvedBars.append(bar)
            }
        }
        resolvedBars.append(contentsOf: untimedBars)
        bars = resolvedBars

        if connectionStatus == nil, !hasMarketData {
            return nil
        }
    }
}

func assetRealtimeBatches(
    from source: Observable<AssetRealtimeEvent>,
    symbol: String,
    scheduler: SerialDispatchQueueScheduler
) -> Observable<AssetRealtimeBatch> {
    source
        .observe(on: scheduler)
        .buffer(timeSpan: .milliseconds(250), count: 128, scheduler: scheduler)
        .compactMap { events in
            AssetRealtimeBatch(events: events, symbol: symbol)
        }
}

enum AssetExtendedTradingSession: Equatable, Sendable {
    case preMarket
    case afterHours
    case overnight

    var title: String {
        title(locale: .current)
    }

    func title(locale: Locale) -> String {
        switch self {
        case .preMarket:
            L10n.Chart.sessionPreMarket(locale: locale)
        case .afterHours:
            L10n.Chart.sessionAfterHours(locale: locale)
        case .overnight:
            L10n.Chart.sessionOvernight(locale: locale)
        }
    }

    var completedTitle: String {
        completedTitle(locale: .current)
    }

    func completedTitle(locale: Locale) -> String {
        switch self {
        case .preMarket:
            L10n.Chart.sessionLastPreMarket(locale: locale)
        case .afterHours:
            L10n.Chart.sessionLastAfterHours(locale: locale)
        case .overnight:
            L10n.Chart.sessionLastOvernight(locale: locale)
        }
    }
}

enum AssetMarketDataStatus: Equatable, Sendable {
    case liveRegular(feed: AlpacaMarketDataFeed)
    case liveExtended(session: AssetExtendedTradingSession, feed: AlpacaMarketDataFeed)
    case extendedUnavailable(session: AssetExtendedTradingSession, feed: AlpacaMarketDataFeed)
    case closed

    var isLive: Bool {
        switch self {
        case .liveRegular, .liveExtended:
            true
        case .extendedUnavailable, .closed:
            false
        }
    }

    var feed: AlpacaMarketDataFeed? {
        switch self {
        case .liveRegular(let feed),
             .liveExtended(_, let feed),
             .extendedUnavailable(_, let feed):
            feed
        case .closed:
            nil
        }
    }

    func pillTitle(locale: Locale) -> String {
        switch self {
        case .liveRegular(let feed):
            feed == .iex
                ? L10n.MarketDataStatus.liveRegularIEX(locale: locale)
                : L10n.MarketDataStatus.liveRegular(locale: locale)
        case .liveExtended(let session, _):
            session.title(locale: locale)
        case .extendedUnavailable(let session, _):
            L10n.MarketDataStatus.noLive(session: session.title(locale: locale), locale: locale)
        case .closed:
            L10n.MarketDataStatus.closed(locale: locale)
        }
    }

    func sessionDisplayTitle(locale: Locale) -> String {
        switch self {
        case .liveRegular:
            L10n.Chart.timelineRegular(locale: locale)
        case .liveExtended(let session, _), .extendedUnavailable(let session, _):
            session.title(locale: locale)
        case .closed:
            L10n.MarketDataStatus.closed(locale: locale)
        }
    }
}
