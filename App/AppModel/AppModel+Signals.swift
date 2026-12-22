import Foundation

extension AppModel {
    func fetchSymbolSignals(symbol: String) async throws -> SymbolSignals {
        try await services.vicuSignals.fetchSymbolSignals(symbol: symbol)
    }

    func fetchBuySignals(symbols: [String]) async throws -> BuySignalList {
        try await services.vicuSignals.fetchBuySignals(symbols: symbols, horizon: .medium)
    }

    func fetchSignalIntervalChart(
        symbol: String,
        interval: SignalInterval,
        weekly: Bool,
        asOfDate: String
    ) async throws -> SignalIntervalChart {
        guard let window = SignalIntervalChartBuilder.fetchWindow(
            for: interval,
            weekly: weekly,
            asOfDate: asOfDate,
            now: Date()
        ) else {
            throw APIClientError.emptyResponse
        }
        let bars = try await services.vicuMarket.fetchDailyBars(
            symbol: symbol,
            from: window.lowerBound,
            to: window.upperBound
        )
        guard let chart = SignalIntervalChartBuilder.build(
            interval: interval,
            dailyBars: bars,
            weekly: weekly,
            asOfDate: asOfDate
        ) else {
            throw APIClientError.emptyResponse
        }
        return chart
    }
}
