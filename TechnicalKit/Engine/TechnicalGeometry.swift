import Foundation

struct TechnicalTrendLine: Sendable {
    let slope: Double
    let intercept: Double

    init(slope: Double, intercept: Double) {
        self.slope = slope
        self.intercept = intercept
    }

    init(from start: TechnicalPivot, to end: TechnicalPivot) {
        let slope = (end.price - start.price) / Double(max(end.index - start.index, 1))
        self.init(slope: slope, intercept: start.price - slope * Double(start.index))
    }

    init?(fitting points: [(x: Double, y: Double)]) {
        guard points.count >= 2 else { return nil }
        let count = Double(points.count)
        let meanX = points.reduce(0) { $0 + $1.x } / count
        let meanY = points.reduce(0) { $0 + $1.y } / count
        let spread = points.reduce(0) { $0 + ($1.x - meanX) * ($1.x - meanX) }
        guard spread > 0 else { return nil }
        let slope = points.reduce(0) { $0 + ($1.x - meanX) * ($1.y - meanY) } / spread
        self.init(slope: slope, intercept: meanY - slope * meanX)
    }

    init?(fitting pivots: [TechnicalPivot]) {
        self.init(fitting: pivots.map { (Double($0.index), $0.price) })
    }

    func value(at index: Int) -> Double {
        intercept + slope * Double(index)
    }

    func shifted(by offset: Double) -> TechnicalTrendLine {
        TechnicalTrendLine(slope: slope, intercept: intercept + offset)
    }
}

struct TechnicalCupCurve: Sendable {
    let left: Double
    let right: Double
    let depth: Double
    let fit: Double

    init?(closes: ArraySlice<Double>, left: Double, right: Double) {
        guard closes.count >= 5 else { return nil }
        let samples = closes.enumerated().map { offset, close in
            let progress = Double(offset) / Double(closes.count - 1)
            return (bowl: 4 * progress * (1 - progress), drop: left + (right - left) * progress - close, close: close)
        }
        let depth = samples.reduce(0) { $0 + $1.bowl * $1.drop } / samples.reduce(0) { $0 + $1.bowl * $1.bowl }
        let mean = closes.reduce(0, +) / Double(closes.count)
        let residual = samples.reduce(0) { $0 + ($1.drop - depth * $1.bowl) * ($1.drop - depth * $1.bowl) }
        let total = samples.reduce(0) { $0 + ($1.close - mean) * ($1.close - mean) }
        guard total > 0 else { return nil }
        self.left = left
        self.right = right
        self.depth = depth
        fit = 1 - residual / total
    }

    func value(at progress: Double) -> Double {
        left + (right - left) * progress - depth * 4 * progress * (1 - progress)
    }
}
