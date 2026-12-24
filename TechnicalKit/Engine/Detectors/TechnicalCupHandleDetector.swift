import Foundation

struct TechnicalCupHandleDetector: TechnicalPatternDetector {
    private static let curveSamples = 24

    func detect(in context: TechnicalContext) -> [TechnicalPattern] {
        let series = context.series
        return context.pivotSets.flatMap { pivots in
            let highs = pivots.filter(\.isHigh)
            return highs.suffix(3).flatMap { right in
                highs.filter { (35...160).contains(right.index - $0.index) }
                    .compactMap { pattern(left: $0, right: right, in: series) }
            }
        }
    }

    private func pattern(left: TechnicalPivot, right: TechnicalPivot, in series: TechnicalSeries) -> TechnicalPattern? {
        let length = right.index - left.index
        let cup = left.index...right.index
        guard let bottom = series.lows[cup].min(), let ceiling = series.closes[cup].max() else { return nil }
        let rim = min(left.price, right.price)
        let depth = rim - bottom
        let handleLength = series.lastIndex - right.index
        guard rim > 0,
              depth >= series.range * 4,
              (0.12...0.5).contains(depth / rim),
              abs(left.price - right.price) <= depth * 0.2,
              ceiling <= max(left.price, right.price),
              (4...max(length / 3, 5)).contains(handleLength),
              let curve = TechnicalCupCurve(closes: series.closes[cup], left: left.price, right: right.price),
              curve.depth > 0,
              curve.fit >= 0.6,
              let bottomIndex = cup.min(by: { series.lows[$0] < series.lows[$1] }),
              (0.25...0.75).contains(Double(bottomIndex - left.index) / Double(length)) else { return nil }

        guard let breakout = TechnicalBreakout(
                  in: series,
                  after: right.index,
                  trigger: TechnicalTrendLine(slope: 0, intercept: right.price),
                  floor: right.price - depth * 0.45,
                  height: depth,
                  minimumRecovery: 0.55
              ),
              breakout.index.map({ $0 - right.index >= 4 }) ?? true else { return nil }

        let end = breakout.index ?? series.lastIndex
        guard let handleLow = series.lows[(right.index + 1)...end].min(),
              right.price - handleLow <= depth * 0.45,
              !(end...series.lastIndex).contains(where: { series.closes[$0] < handleLow }) else { return nil }

        let samples = (0...Self.curveSamples).map { step -> TechnicalPoint in
            let progress = Double(step) / Double(Self.curveSamples)
            return TechnicalPoint(
                index: Double(left.index) + progress * Double(length),
                price: curve.value(at: progress)
            )
        }
        let lowIndex = ((right.index + 1)...end).min { series.lows[$0] < series.lows[$1] } ?? end
        let trigger = TechnicalTrendLine(slope: 0, intercept: right.price)
        return TechnicalPattern(
            kind: .cupHandle,
            stage: breakout.index.map { .brokeUp(index: $0) } ?? .forming,
            span: left.index...end,
            lines: [
                .init(role: .outline, points: samples),
                .init(role: .outline, points: [
                    series.point(right),
                    series.point(lowIndex, series.lows[lowIndex]),
                    series.point(end, breakout.index == nil ? series.lastClose : right.price)
                ]),
                .init(role: .trigger, points: series.line(trigger, from: left.index, to: series.lastIndex))
            ],
            area: [],
            anchors: [series.point(left), series.point(right)],
            levels: series.levels(trigger: right.price, target: breakout.target, invalidation: handleLow),
            quality: 0.5 + 0.4 * curve.fit
        )
    }
}
