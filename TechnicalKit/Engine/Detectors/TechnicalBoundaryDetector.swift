import Foundation

struct TechnicalBoundaryDetector: TechnicalPatternDetector {
    private static let pivotCounts = 5...9
    private static let spans = 18...150
    private static let maximumBreakoutAge = 8
    private static let maximumGap = 0.5

    private struct Boundary {
        let upper: TechnicalTrendLine
        let lower: TechnicalTrendLine
        let pivots: [TechnicalPivot]
        let error: Double
        let upperStart: Int
        let lowerStart: Int

        var start: Int { min(upperStart, lowerStart) }
        var origin: Int { max(upperStart, lowerStart) }

        func width(at index: Int) -> Double {
            upper.value(at: index) - lower.value(at: index)
        }
    }

    func detect(in context: TechnicalContext) -> [TechnicalPattern] {
        let series = context.series
        return context.pivotSets.flatMap { pivots in
            Self.pivotCounts.flatMap { count in
                (0...1).compactMap { skipped in
                    let end = pivots.count - skipped
                    guard end >= count else { return nil }
                    return pattern(pivots: Array(pivots[(end - count)..<end]), in: series)
                }
            }
        }
    }

    private func pattern(pivots: [TechnicalPivot], in series: TechnicalSeries) -> TechnicalPattern? {
        guard let boundary = boundary(pivots: pivots, in: series), let last = pivots.last else { return nil }
        let margin = series.range * 0.25
        let breakout = last.index < series.lastIndex
            ? ((last.index + 1)...series.lastIndex).first { index in
                series.closes[index] > boundary.upper.value(at: index) + margin
                    || series.closes[index] < boundary.lower.value(at: index) - margin
            }
            : nil
        let end = breakout ?? series.lastIndex
        guard Self.spans.contains(end - boundary.start),
              boundary.width(at: end) > 0,
              end - last.index <= (last.index - boundary.start) / 2 + 3,
              let kind = classify(boundary, end: end) else { return nil }

        let isUp = breakout.map { series.closes[$0] > boundary.upper.value(at: $0) } ?? false
        if let breakout {
            let line = isUp ? boundary.upper : boundary.lower
            let distance = series.lastClose - line.value(at: series.lastIndex)
            guard series.lastIndex - breakout <= Self.maximumBreakoutAge,
                  isUp ? distance > 0 : distance < 0 else { return nil }
        }

        let resistance = boundary.upper.value(at: end)
        let support = boundary.lower.value(at: end)
        guard resistance > 0, support > 0 else { return nil }
        let target = target(of: kind, boundary: boundary, end: end, isUp: breakout.map { _ in isUp })
        if let breakout, let target {
            let reached = series.closes.indices.suffix(from: breakout).contains {
                isUp ? series.highs[$0] >= target : series.lows[$0] <= target
            }
            guard !reached else { return nil }
        }

        var levels = [
            TechnicalPatternLevel(kind: .resistance, price: resistance),
            TechnicalPatternLevel(kind: .support, price: support)
        ]
        if let target, target > 0 { levels.append(.init(kind: .target, price: target)) }

        let upper = series.line(boundary.upper, from: boundary.upperStart, to: end)
        let lower = series.line(boundary.lower, from: boundary.lowerStart, to: end)
        return TechnicalPattern(
            kind: kind,
            stage: breakout.map { isUp ? .brokeUp(index: $0) : .brokeDown(index: $0) } ?? .forming,
            span: boundary.start...end,
            lines: [.init(role: .outline, points: upper), .init(role: .outline, points: lower)],
            area: series.line(boundary.upper, from: boundary.origin, to: end)
                + series.line(boundary.lower, from: boundary.origin, to: end).reversed(),
            anchors: pivots.map(series.point),
            levels: levels,
            quality: 0.45 + 0.3 * (1 - boundary.error) + 0.05 * Double(min(pivots.count, 9) - 4)
        )
    }

    private func boundary(pivots: [TechnicalPivot], in series: TechnicalSeries) -> Boundary? {
        let highs = pivots.filter(\.isHigh)
        let lows = pivots.filter { !$0.isHigh }
        guard highs.count >= 2, lows.count >= 2,
              let first = pivots.first, let last = pivots.last,
              let upperStart = highs.first?.index, let lowerStart = lows.first?.index,
              let upper = TechnicalTrendLine(fitting: highs),
              let lower = TechnicalTrendLine(fitting: lows) else { return nil }

        let origin = max(upperStart, lowerStart)
        let upperOrigin = upper.value(at: origin)
        let width = upperOrigin - lower.value(at: origin)
        let widestGap = zip(pivots, pivots.dropFirst()).map { $1.index - $0.index }.max() ?? 0
        guard series.range > 0,
              upperOrigin > 0,
              width > 0,
              width >= series.range * 2.5,
              width >= upperOrigin * 0.05,
              Double(widestGap) <= Double(last.index - first.index) * Self.maximumGap else { return nil }

        let tolerance = min(series.range * 0.8, width * 0.14)
        guard tolerance > 0 else { return nil }
        let errors = pivots.map { abs($0.price - ($0.isHigh ? upper : lower).value(at: $0.index)) }
        guard let worst = errors.max(), worst <= tolerance else { return nil }
        let isContained = (origin...last.index).allSatisfy { index in
            series.closes[index] <= upper.value(at: index) + tolerance * 0.5
                && series.closes[index] >= lower.value(at: index) - tolerance * 0.5
        }
        guard isContained else { return nil }
        return Boundary(
            upper: upper, lower: lower, pivots: pivots, error: worst / tolerance,
            upperStart: upperStart, lowerStart: lowerStart
        )
    }

    private func classify(_ boundary: Boundary, end: Int) -> TechnicalPatternKind? {
        let startWidth = boundary.width(at: boundary.origin)
        let length = Double(end - boundary.origin)
        guard startWidth > 0, length > 0 else { return nil }
        let top = boundary.upper.slope * length / startWidth
        let bottom = boundary.lower.slope * length / startWidth
        let ratio = boundary.width(at: end) / startWidth

        if (0.08...0.68).contains(ratio) {
            if abs(top) <= 0.15, bottom >= 0.25 { return .ascendingTriangle }
            if abs(bottom) <= 0.15, top <= -0.25 { return .descendingTriangle }
            if top < -0.15, bottom > 0.15 { return .symmetricalTriangle }
            if top > 0.15, bottom > 0.15 { return .risingWedge }
            if top < -0.15, bottom < -0.15 { return .fallingWedge }
            return nil
        }
        guard (0.78...1.28).contains(ratio) else { return nil }
        if abs(top) <= 0.22, abs(bottom) <= 0.22 { return .rectangle }
        if min(top, bottom) >= 0.5 { return .risingChannel }
        if max(top, bottom) <= -0.5 { return .fallingChannel }
        return nil
    }

    private func target(of kind: TechnicalPatternKind, boundary: Boundary, end: Int, isUp: Bool?) -> Double? {
        let height = boundary.width(at: boundary.origin)
        let resistance = boundary.upper.value(at: end)
        let support = boundary.lower.value(at: end)
        if let isUp {
            return isUp ? resistance + height : support - height
        }
        return switch kind {
        case .ascendingTriangle, .fallingWedge: resistance + height
        case .descendingTriangle, .risingWedge: support - height
        default: nil
        }
    }
}
