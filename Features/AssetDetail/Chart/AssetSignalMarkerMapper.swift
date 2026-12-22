import Foundation

enum AssetSignalMarkerMapper {
    private static let supportedRanges: Set<AssetChartRange> = [.oneMonth, .threeMonths, .yearToDate, .oneYear]

    static func supportsRange(_ range: AssetChartRange) -> Bool {
        supportedRanges.contains(range)
    }

    static func executions(from periods: [SignalPeriod], symbol: String) -> [AssetTradeExecution] {
        periods.compactMap { period -> AssetTradeExecution? in
            let side: FinancialChartTradeSide
            switch period.action {
            case .buy: side = .buy
            case .sell: side = .sell
            case .hold: return nil
            }
            guard let executedAt = SignalDateParser.parse(period.startDate) else { return nil }
            let price = NSDecimalNumber(decimal: period.startPrice).doubleValue
            guard price.isFinite, price > 0 else { return nil }
            return AssetTradeExecution(
                id: "signal-\(period.id)",
                symbol: symbol,
                side: side,
                executedAt: executedAt,
                quantity: 1,
                price: price
            )
        }
        .sorted { $0.executedAt < $1.executedAt }
    }

    static func markers(
        executions: [AssetTradeExecution],
        onto points: [FinancialChartPoint],
        range: AssetChartRange
    ) -> AssetChartTradeMarkerSet {
        guard !executions.isEmpty, supportsRange(range) else { return .empty }
        let mapped = AssetTradeMarkerMapper.map(executions: executions, onto: points, range: range)
        guard !mapped.isEmpty else { return .empty }
        return AssetChartTradeMarkerSet(
            markers: mapped.markers.map { marker in
                FinancialChartTradeMarker(
                    id: "signal-\(marker.id)",
                    side: marker.side,
                    x: marker.x,
                    barDate: marker.barDate,
                    averagePrice: marker.averagePrice,
                    totalQuantity: marker.totalQuantity,
                    fillCount: marker.fillCount,
                    barClose: marker.barClose,
                    barHigh: marker.barHigh,
                    barLow: marker.barLow,
                    isSignal: true
                )
            }
        )
    }
}
