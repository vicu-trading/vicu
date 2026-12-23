import Foundation
import RxSwift

extension AppModel {
    func streamAssetMarketData(
        symbol: String,
        feed: AlpacaMarketDataFeed = .iex,
        channels: Set<AlpacaRealtimeChannel> = AlpacaRealtimeChannel.assetDetail
    ) throws -> Observable<AssetRealtimeEvent> {
        guard marketContext != nil else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return services.realtime.quotes(symbols: [symbol], includesDepth: channels.contains(.quotes))
    }

    func streamAssetMarketData(
        symbols: [String],
        feed: AlpacaMarketDataFeed = .iex,
        channels: Set<AlpacaRealtimeChannel> = AlpacaRealtimeChannel.assetDetail
    ) throws -> Observable<AssetRealtimeEvent> {
        guard marketContext != nil else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        var seenSymbols = Set<String>()
        let normalizedSymbols = symbols
            .map(normalizedMarketSymbol)
            .filter { symbol in
                !symbol.isEmpty && seenSymbols.insert(symbol).inserted
            }

        guard !normalizedSymbols.isEmpty else {
            return Observable.empty()
        }

        return services.realtime.quotes(symbols: normalizedSymbols, includesDepth: false)
    }

    func streamTradeQuoteEvents(symbol: String, feed: AlpacaMarketDataFeed = .iex) throws -> Observable<AssetRealtimeEvent> {
        guard marketContext != nil else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return services.realtime.quotes(symbols: [symbol], includesDepth: true)
    }
}
