import Foundation

struct TechnicalSnapshot: Equatable, Sendable {
    let symbol: String
    let bars: [TechnicalBar]
    let patterns: [TechnicalPattern]

    static func analyzing(
        symbol: String,
        bars: [TechnicalBar],
        completedCount: Int,
        analyzer: TechnicalPatternAnalyzer = .standard
    ) -> TechnicalSnapshot {
        let clamped = min(max(completedCount, 0), bars.count)
        var validBars: [TechnicalBar] = []
        validBars.reserveCapacity(bars.count)
        var validCompleted = 0
        for (index, bar) in bars.enumerated() where bar.isValid {
            validBars.append(bar)
            if index < clamped { validCompleted += 1 }
        }
        return TechnicalSnapshot(
            symbol: symbol,
            bars: validBars,
            patterns: analyzer.analyze(Array(validBars.prefix(validCompleted)))
        )
    }
}
