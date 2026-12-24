import Foundation

enum TechnicalIndicators {
    static func simpleAverage(_ values: [Double], period: Int) -> [Double?] {
        guard period > 0, values.count >= period, values.allSatisfy(\.isFinite) else {
            return Array(repeating: nil, count: values.count)
        }
        var result = [Double?](repeating: nil, count: values.count)
        var sum = values[..<period].reduce(0, +)
        result[period - 1] = sum / Double(period)
        for index in period..<values.count {
            sum += values[index] - values[index - period]
            result[index] = sum / Double(period)
        }
        return result
    }

    static func averageTrueRange(_ bars: [TechnicalBar], period: Int = 14) -> [Double] {
        guard let first = bars.first else { return [] }
        let period = max(period, 1)
        var result = [max(first.high - first.low, 0)]
        result.reserveCapacity(bars.count)
        for index in 1..<max(bars.count, 1) {
            let bar = bars[index]
            let previous = bars[index - 1].close
            let range = max(max(bar.high, previous) - min(bar.low, previous), 0)
            let weight = Double(min(index + 1, period))
            result.append(result[index - 1] + (range - result[index - 1]) / weight)
        }
        return result
    }

    struct Band: Sendable {
        let middle: Double
        let upper: Double
        let lower: Double

        var relativeWidth: Double { (upper - lower) / middle }
    }

    static func bollingerBands(_ closes: [Double], period: Int = 20, deviations: Double = 2) -> [Band?] {
        simpleAverage(closes, period: period).enumerated().map { index, average in
            guard let average, average > 0 else { return nil }
            let window = closes[(index - period + 1)...index]
            let variance = window.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Double(period)
            let offset = variance.squareRoot() * deviations
            return Band(middle: average, upper: average + offset, lower: average - offset)
        }
    }
}
