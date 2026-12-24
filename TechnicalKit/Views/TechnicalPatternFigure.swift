import Foundation

struct TechnicalPatternFigure: Equatable {
    let pattern: TechnicalPattern
    let bars: ArraySlice<TechnicalBar>

    private static let minimumContext = 8
    private static let contextExpansion = 0.5
    private static let levelSpan: Double = 4

    init(pattern: TechnicalPattern, bars: [TechnicalBar]) {
        self.pattern = pattern
        guard !bars.isEmpty else {
            self.bars = []
            return
        }
        let start = Self.firstVisibleIndex(for: pattern, in: bars)
        self.bars = bars[start...]
    }

    private static func firstVisibleIndex(for pattern: TechnicalPattern, in bars: [TechnicalBar]) -> Int {
        let lower = min(max(pattern.span.lowerBound, 0), bars.count - 1)
        let visible = bars[lower...]
        guard let low = visible.map(\.low).min(), let high = visible.map(\.high).max() else {
            return lower
        }
        let margin = (high - low) * contextExpansion
        let earliest = max(lower - max(pattern.span.count / 4, minimumContext), 0)
        var index = lower
        while index > earliest, bars[index - 1].low >= low - margin, bars[index - 1].high <= high + margin {
            index -= 1
        }
        return index
    }

    var points: [FinancialChartPoint] {
        bars.enumerated().map { offset, bar in
            FinancialChartPoint(
                date: bar.date,
                x: Double(offset),
                open: bar.open,
                high: bar.high,
                low: bar.low,
                close: bar.close,
                volume: bar.volume
            )
        }
    }

    var overlay: FinancialChartOverlay {
        FinancialChartOverlay(
            strokes: pattern.lines.map { .init(style: strokeStyle($0.role), vertices: $0.points.map(vertex)) },
            area: pattern.area.map(vertex),
            anchors: pattern.anchors.map(vertex)
        )
    }

    var startDate: Date? {
        guard !bars.isEmpty else { return nil }
        let index = min(max(pattern.span.lowerBound, bars.startIndex), bars.index(before: bars.endIndex))
        return bars[index].date
    }

    var endDate: Date? {
        guard !bars.isEmpty else { return nil }
        let raw = pattern.stage.eventIndex ?? bars.index(before: bars.endIndex)
        let index = min(max(raw, bars.startIndex), bars.index(before: bars.endIndex))
        return bars[index].date
    }

    func series(
        priceLabel: (Double) -> String,
        dateLabel: (Date) -> String
    ) -> FinancialChartSeries {
        guard !bars.isEmpty else { return .empty }
        let lastX = Double(bars.count - 1)
        let start = min(max(position(Double(pattern.span.lowerBound)), 0), lastX)
        let event = pattern.stage.eventIndex.map { min(max(position(Double($0)), 0), lastX) }
        let hasTrigger = pattern.lines.contains { $0.role == .trigger }
        var axisMarks: [FinancialChartAnnotations.AxisMark] = []
        if let startDate {
            axisMarks.append(.init(x: start, label: dateLabel(startDate)))
        }
        if let endDate, (event ?? lastX) > start {
            axisMarks.append(.init(x: event ?? lastX, label: dateLabel(endDate)))
        }
        return FinancialChartSeries(
            kind: .candles,
            points: points,
            baselinePolicy: pattern.level(.target).map {
                .softInclude(value: $0, maxExpansionRatio: 0.6, showsReferenceLine: false)
            } ?? .none,
            annotations: FinancialChartAnnotations(
                emphasizedRange: start...lastX,
                priceLevels: pattern.levels.map { level in
                    let isDrawn = hasTrigger && (level.kind == .resistance || level.kind == .support)
                    return .init(
                        price: level.price,
                        startX: isDrawn ? lastX : max(min(event ?? lastX, lastX - Self.levelSpan), 0),
                        label: priceLabel(level.price),
                        tone: level.kind == .invalidation ? .warning : .neutral
                    )
                },
                axisMarks: axisMarks,
                overlay: overlay
            )
        )
    }

    private func position(_ index: Double) -> Double {
        index - Double(bars.startIndex)
    }

    private func vertex(_ point: TechnicalPoint) -> FinancialChartOverlay.Vertex {
        .init(x: position(point.index), price: point.price)
    }

    private func strokeStyle(_ role: TechnicalPatternLine.Role) -> FinancialChartOverlay.StrokeStyle {
        switch role {
        case .outline, .fastAverage: .primary
        case .slowAverage: .secondary
        case .trigger: .dashed
        }
    }
}
