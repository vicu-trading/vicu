import Foundation

struct TechnicalDoubleDetector: TechnicalPatternDetector {
    func detect(in context: TechnicalContext) -> [TechnicalPattern] {
        context.orientations.flatMap { series, pivotSets in
            pivotSets.flatMap { doubles(in: series, pivots: $0) }
        }
    }

    private func doubles(in series: TechnicalSeries, pivots: [TechnicalPivot]) -> [TechnicalPattern] {
        TechnicalReversalRules.windows(of: 4, in: pivots).compactMap { window in
            let (prior, first, peak, second) = (window[0], window[1], window[2], window[3])
            let base = (first.price + second.price) / 2
            let floor = min(first.price, second.price)
            let height = peak.price - base
            let span = second.index - first.index
            let balance = Double(peak.index - first.index) / Double(max(span, 1))
            guard TechnicalReversalRules.isTall(height, around: peak.price, in: series) else { return nil }
            let mismatch = abs(first.price - second.price) / height
            guard (12...90).contains(span),
                  mismatch <= 0.18,
                  (0.22...0.78).contains(balance),
                  prior.price >= peak.price + height * 0.25 else { return nil }

            let trigger = TechnicalTrendLine(slope: 0, intercept: peak.price)
            guard series.lastIndex - second.index <= span + 5,
                  let breakout = TechnicalBreakout(
                      in: series,
                      after: second.index,
                      trigger: trigger,
                      floor: floor,
                      height: height,
                      minimumRecovery: 0.45
                  ) else { return nil }

            let end = breakout.index ?? series.lastIndex
            let start = TechnicalReversalRules.crossing(of: peak.price, from: prior, to: first)
            guard first.index - start <= span else { return nil }
            let closing = breakout.index == nil ? series.lastClose : peak.price
            return TechnicalPattern(
                kind: series.isInverted ? .doubleTop : .doubleBottom,
                stage: breakout.index.map(series.brokeUp) ?? .forming,
                span: start...end,
                lines: [
                    .init(role: .outline, points: [series.point(start, peak.price)]
                        + [first, peak, second].map(series.point)
                        + [series.point(end, closing)]),
                    .init(role: .trigger, points: series.line(trigger, from: start, to: series.lastIndex))
                ],
                area: [],
                anchors: [first, peak, second].map(series.point),
                levels: series.levels(trigger: peak.price, target: breakout.target, invalidation: floor),
                quality: 0.55 + 0.25 * (1 - mismatch / 0.18) + 0.2 * (1 - abs(balance - 0.5) / 0.28)
            )
        }
    }
}
