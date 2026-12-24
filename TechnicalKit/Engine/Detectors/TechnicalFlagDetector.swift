import Foundation

struct TechnicalFlagDetector: TechnicalPatternDetector {
    private static let poleLengths = 4...20
    private static let flagLengths = 5...22
    private static let maximumBreakoutAge = 4

    func detect(in context: TechnicalContext) -> [TechnicalPattern] {
        context.orientations.flatMap { series, pivotSets in
            pivotSets.flatMap { pivots in
                zip(pivots, pivots.dropFirst()).suffix(4)
                    .filter { !$0.0.isHigh }
                    .compactMap { pattern(base: $0.0, tip: $0.1, in: series) }
            }
        }
    }

    private func pattern(base: TechnicalPivot, tip: TechnicalPivot, in series: TechnicalSeries) -> TechnicalPattern? {
        let gain = tip.price - base.price
        let poleLength = tip.index - base.index
        guard Self.poleLengths.contains(poleLength),
              series.range > 0,
              series.ranges[base.index] > 0,
              gain >= series.ranges[base.index] * 5,
              gain >= abs(base.price) * 0.1,
              efficiency(from: base.index, to: tip.index, in: series) >= 0.55 else { return nil }

        for age in stride(from: Self.maximumBreakoutAge, through: 0, by: -1) {
            let end = series.lastIndex - age
            let length = end - tip.index
            guard Self.flagLengths.contains(length), length <= poleLength * 2,
                  let channel = channel(from: tip.index + 1, to: end, in: series) else { continue }
            let drift = channel.upper.slope * Double(length)
            guard let low = series.lows[(tip.index + 1)...end].min(),
                  tip.price - low <= gain * 0.5,
                  tip.price - low >= series.range,
                  drift <= gain * 0.02,
                  drift >= -gain * 0.5,
                  channel.width <= gain * 0.42 else { continue }

            let breakout = age == 0 ? nil : end + 1
            if let breakout {
                guard series.closes[breakout] > channel.upper.value(at: breakout) + series.range * 0.15,
                      series.lastClose > channel.upper.value(at: series.lastIndex),
                      !series.closes[breakout...].contains(where: { $0 < low }) else { continue }
            }
            let trigger = channel.upper.value(at: breakout ?? series.lastIndex)
            let target = trigger + gain
            if let breakout, series.highs[breakout...].contains(where: { $0 >= target }) { continue }

            let start = tip.index
            let upper = series.line(channel.upper, from: start, to: end)
            let lower = series.line(channel.lower, from: start, to: end)
            return TechnicalPattern(
                kind: series.isInverted ? .bearFlag : .bullFlag,
                stage: breakout.map(series.brokeUp) ?? .forming,
                span: base.index...(breakout ?? end),
                lines: [
                    .init(role: .outline, points: [series.point(base), series.point(tip)]),
                    .init(role: .outline, points: upper),
                    .init(role: .outline, points: lower)
                ],
                area: upper + lower.reversed(),
                anchors: [series.point(base), series.point(tip)],
                levels: series.levels(trigger: trigger, target: target, invalidation: low),
                quality: 0.6 + 0.2 * (1 - (tip.price - low) / (gain * 0.5)) + 0.2 * (1 - channel.width / (gain * 0.42))
            )
        }
        return nil
    }

    private func channel(
        from start: Int,
        to end: Int,
        in series: TechnicalSeries
    ) -> (upper: TechnicalTrendLine, lower: TechnicalTrendLine, width: Double)? {
        guard let middle = TechnicalTrendLine(fitting: (start...end).map { (Double($0), series.closes[$0]) }) else {
            return nil
        }
        let above = (start...end).map { series.highs[$0] - middle.value(at: $0) }.max() ?? 0
        let below = (start...end).map { series.lows[$0] - middle.value(at: $0) }.min() ?? 0
        return (middle.shifted(by: above), middle.shifted(by: below), above - below)
    }

    private func efficiency(from start: Int, to end: Int, in series: TechnicalSeries) -> Double {
        let travelled = ((start + 1)...end).reduce(0) { $0 + abs(series.closes[$1] - series.closes[$1 - 1]) }
        return travelled > 0 ? (series.closes[end] - series.closes[start]) / travelled : 0
    }
}
