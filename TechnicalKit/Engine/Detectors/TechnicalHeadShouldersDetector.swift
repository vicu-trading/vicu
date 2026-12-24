import Foundation

struct TechnicalHeadShouldersDetector: TechnicalPatternDetector {
    private static let maximumSpan = 130

    func detect(in context: TechnicalContext) -> [TechnicalPattern] {
        context.orientations.flatMap { series, pivotSets in
            pivotSets.flatMap { headShoulders(in: series, pivots: $0) }
        }
    }

    private func headShoulders(in series: TechnicalSeries, pivots: [TechnicalPivot]) -> [TechnicalPattern] {
        TechnicalReversalRules.windows(of: 6, in: pivots).compactMap { window in
            let (prior, left, firstPeak) = (window[0], window[1], window[2])
            let (head, secondPeak, right) = (window[3], window[4], window[5])
            let neckline = TechnicalTrendLine(from: firstPeak, to: secondPeak)
            let height = neckline.value(at: head.index) - head.price
            guard TechnicalReversalRules.isTall(height, around: neckline.value(at: head.index), in: series) else { return nil }

            let leftDepth = (neckline.value(at: left.index) - left.price) / height
            let rightDepth = (neckline.value(at: right.index) - right.price) / height
            let tilt = abs(secondPeak.price - firstPeak.price) / height
            let mismatch = abs(leftDepth - rightDepth)
            let timing = Double(head.index - left.index) / Double(max(right.index - head.index, 1))
            guard (15...Self.maximumSpan).contains(right.index - left.index),
                  (0.25...0.8).contains(leftDepth),
                  (0.25...0.8).contains(rightDepth),
                  mismatch <= 0.3,
                  tilt <= 0.35,
                  (0.4...2.5).contains(timing),
                  prior.price >= neckline.value(at: prior.index) + height * 0.15,
                  series.lastIndex - right.index <= (right.index - left.index) / 2 + 5,
                  let breakout = TechnicalBreakout(
                      in: series,
                      after: right.index,
                      trigger: neckline,
                      floor: right.price,
                      height: height,
                      minimumRecovery: 0.6
                  ) else { return nil }

            let end = breakout.index ?? series.lastIndex
            let start = TechnicalReversalRules.crossing(of: neckline.value(at: left.index), from: prior, to: left)
            guard left.index - start <= right.index - left.index else { return nil }
            let closing = breakout.index.map(neckline.value) ?? series.lastClose
            return TechnicalPattern(
                kind: series.isInverted ? .headShoulders : .inverseHeadShoulders,
                stage: breakout.index.map(series.brokeUp) ?? .forming,
                span: start...end,
                lines: [
                    .init(role: .outline, points: [series.point(start, neckline.value(at: start))]
                        + [left, firstPeak, head, secondPeak, right].map(series.point)
                        + [series.point(end, closing)]),
                    .init(role: .trigger, points: series.line(neckline, from: start, to: series.lastIndex))
                ],
                area: [],
                anchors: [left, head, right].map(series.point),
                levels: series.levels(
                    trigger: neckline.value(at: series.lastIndex),
                    target: breakout.target,
                    invalidation: right.price
                ),
                quality: 0.65 + 0.2 * (1 - mismatch / 0.3) + 0.15 * (1 - tilt / 0.35)
            )
        }
    }
}
