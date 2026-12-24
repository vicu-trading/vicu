import Foundation

@MainActor
final class SearchDataCache {
    var popularSymbols: TimedCacheEntry<[MarketActiveSymbol]>?
    let popularSymbolsTTL: TimeInterval = 60

    var quoteCache: [String: TimedCacheEntry<MarketActiveSymbol>] = [:]
    let quoteCacheTTL: TimeInterval = 30
}
