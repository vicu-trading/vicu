import Foundation

struct TechnicalSeries: Sendable {
    let highs: [Double]
    let lows: [Double]
    let closes: [Double]
    let ranges: [Double]
    let isInverted: Bool

    var count: Int { closes.count }
    var lastIndex: Int { closes.count - 1 }
    var lastClose: Double { closes[lastIndex] }
    var range: Double { ranges[lastIndex] }

    init(bars: [TechnicalBar]) {
        let normalized = bars.map { bar in
            TechnicalBar(
                date: bar.date,
                open: bar.open,
                high: max(bar.high, bar.open, bar.close),
                low: min(bar.low, bar.open, bar.close),
                close: bar.close,
                volume: max(bar.volume, 0)
            )
        }
        highs = normalized.map(\.high)
        lows = normalized.map(\.low)
        closes = normalized.map(\.close)
        ranges = TechnicalIndicators.averageTrueRange(normalized)
        isInverted = false
    }

    private init(highs: [Double], lows: [Double], closes: [Double], ranges: [Double], isInverted: Bool) {
        self.highs = highs
        self.lows = lows
        self.closes = closes
        self.ranges = ranges
        self.isInverted = isInverted
    }

    var inverted: TechnicalSeries {
        TechnicalSeries(
            highs: lows.map { -$0 },
            lows: highs.map { -$0 },
            closes: closes.map { -$0 },
            ranges: ranges,
            isInverted: !isInverted
        )
    }

    func price(_ value: Double) -> Double {
        isInverted ? -value : value
    }

    func point(_ index: Int, _ value: Double) -> TechnicalPoint {
        TechnicalPoint(index: index, price: price(value))
    }

    func point(_ pivot: TechnicalPivot) -> TechnicalPoint {
        point(pivot.index, pivot.price)
    }

    func line(_ line: TechnicalTrendLine, from start: Int, to end: Int) -> [TechnicalPoint] {
        [point(start, line.value(at: start)), point(end, line.value(at: end))]
    }

    func brokeUp(at index: Int) -> TechnicalPatternStage {
        isInverted ? .brokeDown(index: index) : .brokeUp(index: index)
    }

    func levels(trigger: Double, target: Double, invalidation: Double) -> [TechnicalPatternLevel] {
        [
            .init(kind: isInverted ? .support : .resistance, price: price(trigger)),
            .init(kind: .target, price: price(target)),
            .init(kind: .invalidation, price: price(invalidation))
        ].filter { $0.price > 0 }
    }
}

struct TechnicalPivot: Hashable, Sendable {
    let index: Int
    let price: Double
    let isHigh: Bool
}

enum TechnicalPivotFinder {
    static let sensitivities: [Double] = [1.8, 2.8, 4.2]

    static func pivots(in series: TechnicalSeries, sensitivity: Double) -> [TechnicalPivot] {
        guard series.count > 2 else { return [] }
        var pivots: [TechnicalPivot] = []
        var high = TechnicalPivot(index: 0, price: series.highs[0], isHigh: true)
        var low = TechnicalPivot(index: 0, price: series.lows[0], isHigh: false)
        var isRising: Bool?

        for index in 1..<series.count {
            let threshold = series.ranges[index] * sensitivity
            if isRising != false, series.highs[index] >= high.price {
                high = TechnicalPivot(index: index, price: series.highs[index], isHigh: true)
            }
            if isRising != true, series.lows[index] <= low.price {
                low = TechnicalPivot(index: index, price: series.lows[index], isHigh: false)
            }
            if isRising != false, high.index < index, high.price - series.lows[index] >= threshold {
                pivots.append(high)
                isRising = false
                low = TechnicalPivot(index: index, price: series.lows[index], isHigh: false)
            } else if isRising != true, low.index < index, series.highs[index] - low.price >= threshold {
                pivots.append(low)
                isRising = true
                high = TechnicalPivot(index: index, price: series.highs[index], isHigh: true)
            }
        }
        return pivots
    }
}
