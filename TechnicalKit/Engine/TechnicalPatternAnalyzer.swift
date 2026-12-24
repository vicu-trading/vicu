import Foundation

protocol TechnicalPatternDetector: Sendable {
    func detect(in context: TechnicalContext) -> [TechnicalPattern]
}

struct TechnicalContext: Sendable {
    let series: TechnicalSeries
    let inverted: TechnicalSeries
    let pivotSets: [[TechnicalPivot]]
    let invertedPivotSets: [[TechnicalPivot]]

    init(bars: [TechnicalBar]) {
        series = TechnicalSeries(bars: bars)
        inverted = series.inverted
        pivotSets = TechnicalPivotFinder.sensitivities.map { [series] in
            TechnicalPivotFinder.pivots(in: series, sensitivity: $0)
        }
        invertedPivotSets = pivotSets.map { pivots in
            pivots.map { TechnicalPivot(index: $0.index, price: -$0.price, isHigh: !$0.isHigh) }
        }
    }

    var orientations: [(series: TechnicalSeries, pivotSets: [[TechnicalPivot]])] {
        [(series, pivotSets), (inverted, invertedPivotSets)]
    }
}

struct TechnicalPatternAnalyzer: Sendable {
    static let minimumBars = 60
    static let standard = TechnicalPatternAnalyzer(detectors: [
        TechnicalDoubleDetector(),
        TechnicalHeadShouldersDetector(),
        TechnicalCupHandleDetector(),
        TechnicalFlagDetector(),
        TechnicalBoundaryDetector(),
        TechnicalAverageCrossDetector(),
        TechnicalSqueezeDetector()
    ])

    let detectors: [any TechnicalPatternDetector]
    var limit = 4

    private static let maximumOverlap = 0.5

    func analyze(_ bars: [TechnicalBar]) -> [TechnicalPattern] {
        guard bars.count >= Self.minimumBars, bars.allSatisfy(\.isValid) else { return [] }
        let context = TechnicalContext(bars: bars)
        let ranked = detectors
            .flatMap { $0.detect(in: context) }
            .filter { $0.quality.isFinite }
            .sorted { $0.quality > $1.quality }
        var accepted: [TechnicalPattern] = []
        for pattern in ranked where accepted.count < limit {
            let isDuplicate = accepted.contains { other in
                other.kind == pattern.kind
                    || (!other.kind.isIndicator && !pattern.kind.isIndicator
                        && Self.overlap(other.span, pattern.span) > Self.maximumOverlap)
            }
            if !isDuplicate { accepted.append(pattern) }
        }
        return accepted
    }

    private static func overlap(_ lhs: ClosedRange<Int>, _ rhs: ClosedRange<Int>) -> Double {
        let shared = min(lhs.upperBound, rhs.upperBound) - max(lhs.lowerBound, rhs.lowerBound)
        let shorter = min(lhs.count, rhs.count) - 1
        guard shared > 0, shorter > 0 else { return 0 }
        return Double(shared) / Double(shorter)
    }
}
