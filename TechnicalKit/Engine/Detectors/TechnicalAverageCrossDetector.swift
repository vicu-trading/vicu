import Foundation

struct TechnicalAverageCrossDetector: TechnicalPatternDetector {
    private static let fastPeriod = 50
    private static let slowPeriod = 200
    private static let maximumAge = 10
    private static let visibleBars = 60

    func detect(in context: TechnicalContext) -> [TechnicalPattern] {
        [averageCross(in: context.series)].compactMap { $0 }
    }

    private func averageCross(in series: TechnicalSeries) -> TechnicalPattern? {
        let fast = TechnicalIndicators.simpleAverage(series.closes, period: Self.fastPeriod)
        let slow = TechnicalIndicators.simpleAverage(series.closes, period: Self.slowPeriod)
        let spread = zip(fast, slow).map { pair -> Double? in
            guard let fast = pair.0, let slow = pair.1 else { return nil }
            return fast - slow
        }
        guard series.lastIndex > Self.slowPeriod + Self.maximumAge,
              let current = spread[series.lastIndex], current != 0,
              let currentFast = fast[series.lastIndex], let currentSlow = slow[series.lastIndex] else { return nil }

        let recent = (series.lastIndex - Self.maximumAge)...series.lastIndex
        guard let priorIndex = (0..<recent.lowerBound).last(where: { (spread[$0] ?? 0) != 0 }),
              let initial = spread[priorIndex] else { return nil }
        var previousSign = initial > 0
        var crossings: [Int] = []
        for index in recent {
            guard let value = spread[index], value != 0 else { continue }
            let sign = value > 0
            if sign != previousSign {
                crossings.append(index)
                previousSign = sign
            }
        }
        guard crossings.count == 1,
              let crossing = crossings.first,
              let price = slow[crossing],
              (current > 0) == previousSign else { return nil }

        let start = series.lastIndex - Self.visibleBars
        func points(_ values: [Double?]) -> [TechnicalPoint] {
            (start...series.lastIndex).compactMap { index in
                values[index].map { TechnicalPoint(index: index, price: $0) }
            }
        }
        return TechnicalPattern(
            kind: current > 0 ? .goldenCross : .deathCross,
            stage: .crossed(index: crossing),
            span: start...series.lastIndex,
            lines: [
                .init(role: .slowAverage, points: points(slow)),
                .init(role: .fastAverage, points: points(fast))
            ],
            area: [],
            anchors: [TechnicalPoint(index: crossing, price: price)],
            levels: [
                .init(kind: .fastAverage, price: currentFast),
                .init(kind: .slowAverage, price: currentSlow)
            ],
            quality: 0.7
        )
    }
}
