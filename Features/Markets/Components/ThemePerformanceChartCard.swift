import Charts
import SwiftUI

enum ThemeHistoryRange: String, CaseIterable, Identifiable {
    case oneWeek
    case oneMonth
    case threeMonths

    var id: String { rawValue }

    var sessionLimit: Int {
        switch self {
        case .oneWeek: 5
        case .oneMonth: 20
        case .threeMonths: 60
        }
    }

    var pointLimit: Int { sessionLimit + 1 }

    static let requestedSessions = ThemeHistoryRange.threeMonths.pointLimit

    static func available(pointCount: Int) -> [ThemeHistoryRange] {
        var ranges: [ThemeHistoryRange] = []
        for range in allCases {
            if let previous = ranges.last, pointCount <= previous.pointLimit {
                break
            }
            ranges.append(range)
        }
        return ranges
    }

    var label: String {
        switch self {
        case .oneWeek: "1W"
        case .oneMonth: "1M"
        case .threeMonths: "3M"
        }
    }
}

enum ThemeHistoryMetric: String, CaseIterable, Identifiable {
    case returnVsBenchmark
    case heatRank

    var id: String { rawValue }
}

enum ThemeRankAxis {
    static func domain(ranks: [Int]) -> ClosedRange<Double> {
        let best = ranks.min() ?? 1
        let worst = ranks.max() ?? 1
        let padding = max(Double(worst - best) * 0.12, 0.6)
        return (-Double(worst) - padding)...(-Double(best) + padding)
    }

    static func ticks(ranks: [Int]) -> [Double] {
        guard let best = ranks.min(), let worst = ranks.max() else { return [] }
        let middle = best + (worst - best) / 2
        return Set([best, middle, worst]).sorted().map { -Double($0) }
    }
}

struct ThemePerformanceChartCard: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.history == rhs.history }

    @Environment(\.marketColors) private var market
    let history: ThemeHistory
    @Environment(\.locale) private var locale
    @Environment(\.prefersMultilineAssetName) private var prefersMultilineAssetName

    @State private var selectedRange: ThemeHistoryRange = .oneMonth
    @State private var selectedMetric: ThemeHistoryMetric = .returnVsBenchmark
    @State private var selectedDateISO: String?
    @State private var isScrubbing = false
    @Namespace private var chartSpace
    @State private var plotFrame: CGRect = .zero

    private var availableRanges: [ThemeHistoryRange] {
        ThemeHistoryRange.available(pointCount: history.points.count)
    }

    private var activeRange: ThemeHistoryRange {
        availableRanges.contains(selectedRange) ? selectedRange : availableRanges.last ?? .oneWeek
    }

    private var slicePoints: [ThemeHistoryPoint] {
        Array(history.points.suffix(activeRange.pointLimit))
    }

    private var normalizedPoints: [RebasedPoint] {
        let points = slicePoints
        guard let first = points.first else { return [] }
        let baseThemeFactor = 1.0 + first.cumulativeReturnPercent / 100.0
        let baseBenchFactor = first.benchmarkCumulativeReturnPercent.map { 1.0 + $0 / 100.0 }

        return points.enumerated().map { index, point in
            let themeReturn: Double
            if index == 0 || !baseThemeFactor.isFinite || baseThemeFactor <= 0 {
                themeReturn = 0
            } else {
                themeReturn = ((1.0 + point.cumulativeReturnPercent / 100.0) / baseThemeFactor - 1.0) * 100.0
            }

            let benchReturn: Double?
            if let baseBenchFactor, baseBenchFactor > 0, let rawBench = point.benchmarkCumulativeReturnPercent {
                benchReturn = index == 0 ? 0 : ((1.0 + rawBench / 100.0) / baseBenchFactor - 1.0) * 100.0
            } else {
                benchReturn = nil
            }

            return RebasedPoint(
                index: index,
                sessionDateISO: point.sessionDateISO,
                themeReturnPercent: themeReturn,
                benchmarkReturnPercent: benchReturn,
                rank: point.rank,
                score: point.score
            )
        }
    }

    private var activePoint: RebasedPoint? {
        guard !normalizedPoints.isEmpty else { return nil }
        if let selectedDateISO,
           let matched = normalizedPoints.first(where: { $0.sessionDateISO == selectedDateISO }) {
            return matched
        }
        return normalizedPoints.last
    }

    private var hasBenchmark: Bool {
        normalizedPoints.contains { $0.benchmarkReturnPercent != nil }
    }

    private var trendTint: Color {
        market.percentPoints(normalizedPoints.last?.themeReturnPercent)
    }

    var body: some View {
        if history.points.count >= 2 {
            VStack(alignment: .leading, spacing: 12) {
                headerRow
                readoutRow
                chartView
                controlsRow
                    .padding(.vertical, -8)
            }
            .padding(16)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(L10n.string(
                selectedMetric == .returnVsBenchmark
                    ? "markets.theme.chart.return_title"
                    : "markets.theme.chart.rank_title",
                locale: locale
            ))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)

            Spacer(minLength: 8)

            Picker(L10n.string("markets.theme.chart.metric_label", locale: locale), selection: $selectedMetric) {
                Text(L10n.string("markets.theme.chart.mode_return", locale: locale))
                    .tag(ThemeHistoryMetric.returnVsBenchmark)
                Text(L10n.string("markets.theme.chart.mode_rank", locale: locale))
                    .tag(ThemeHistoryMetric.heatRank)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .appFeedback(.selection, trigger: selectedMetric)
        }
    }

    @ViewBuilder
    private var readoutRow: some View {
        if let point = activePoint {
            ViewThatFits(in: .horizontal) {
                ZStack {
                    if prefersMultilineAssetName {
                        singleLineReadout(widestPoint(like: point))
                            .hidden()
                    }
                    singleLineReadout(point)
                }
                .frame(idealWidth: prefersMultilineAssetName ? nil : 0, maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        mainValue(point)
                        Spacer(minLength: 4)
                        sessionDate(point)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        comparison(point)
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }

    private func singleLineReadout(_ point: RebasedPoint) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            mainValue(point)
            comparison(point)
            Spacer(minLength: 4)
            sessionDate(point)
        }
    }

    private func widestPoint(like point: RebasedPoint) -> RebasedPoint {
        RebasedPoint(
            index: point.index,
            sessionDateISO: point.sessionDateISO,
            themeReturnPercent: -188.88,
            benchmarkReturnPercent: point.benchmarkReturnPercent == nil ? nil : 88.88,
            rank: 88,
            score: 88
        )
    }

    private func mainValue(_ point: RebasedPoint) -> some View {
        let isReturn = selectedMetric == .returnVsBenchmark
        return Text(isReturn
            ? ThemeSharePayload.formattedPercent(point.themeReturnPercent)
            : L10n.format("markets.themes.heat.rank_format", locale: locale, point.rank))
            .font(.title3.weight(.bold).monospacedDigit())
            .foregroundStyle(isReturn ? market.percentPoints(point.themeReturnPercent) : Color.primary)
    }

    private func sessionDate(_ point: RebasedPoint) -> some View {
        Text(point.sessionDateISO)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func comparison(_ point: RebasedPoint) -> some View {
        switch selectedMetric {
        case .returnVsBenchmark:
            if let bench = point.benchmarkReturnPercent {
                HStack(spacing: 4) {
                    Text(verbatim: history.benchmarkSymbol)
                    Text(ThemeSharePayload.formattedPercent(bench))
                }
                .foregroundStyle(.secondary)
                .font(.caption.weight(.semibold).monospacedDigit())

                let spread = point.themeReturnPercent - bench
                Text(ThemeSharePayload.formattedPercent(spread))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(market.percentPoints(spread))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }
        case .heatRank:
            Text(L10n.format("markets.theme.chart.score_format", locale: locale, Int(point.score.rounded())))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var chartView: some View {
        let space = chartSpace
        let points = normalizedPoints
        let rankedPoints = points.filter { $0.rank > 0 }
        let ranks = rankedPoints.map(\.rank)
        return Chart {
            switch selectedMetric {
            case .returnVsBenchmark:
                RuleMark(y: .value("Zero", 0))
                    .foregroundStyle(Color(.separator).opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                ForEach(points) { point in
                    AreaMark(
                        x: .value("Date", Double(point.index)),
                        y: .value("Theme", point.themeReturnPercent)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [trendTint.opacity(0.18), trendTint.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("Date", Double(point.index)),
                        y: .value("Theme", point.themeReturnPercent),
                        series: .value("Series", "Theme")
                    )
                    .foregroundStyle(trendTint)
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)

                    if let bench = point.benchmarkReturnPercent {
                        LineMark(
                            x: .value("Date", Double(point.index)),
                            y: .value("Benchmark", bench),
                            series: .value("Series", history.benchmarkSymbol)
                        )
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                        .interpolationMethod(.monotone)
                    }
                }
            case .heatRank:
                ForEach(rankedPoints) { point in
                    LineMark(
                        x: .value("Date", Double(point.index)),
                        y: .value("Rank", -Double(point.rank))
                    )
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)

                    PointMark(
                        x: .value("Date", Double(point.index)),
                        y: .value("Rank", -Double(point.rank))
                    )
                    .foregroundStyle(Color.primary)
                    .symbolSize(points.count <= ThemeHistoryRange.oneMonth.pointLimit ? 18 : 8)
                }
            }

            if isScrubbing, let active = activePoint {
                RuleMark(x: .value("Selected", Double(active.index)))
                    .foregroundStyle(Color(.tertiaryLabel))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXAxis(.hidden)
        .chartXScale(domain: 0...Double(max(points.count - 1, 1)))
        .modifier(ThemeChartYAxis(metric: selectedMetric, ranks: ranks))
        .chartPlotStyle { plot in
            plot.onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .named(space))
            } action: { frame in
                plotFrame = frame
            }
        }
        .frame(height: 156)
        .coordinateSpace(name: space)
        .overlay {
            FinancialChartGestureOverlay(
                allowsZoomAndPan: false,
                isZoomed: false,
                onScrubChanged: { location in
                    scrub(to: location.x - plotFrame.minX, points: points)
                },
                onScrubEnded: endScrub,
                onPinchChanged: { _, _ in },
                onPanChanged: { _ in },
                onDoubleTapReset: {}
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.string(
            selectedMetric == .returnVsBenchmark
                ? "markets.theme.chart.return_title"
                : "markets.theme.chart.rank_title",
            locale: locale
        ))
    }

    private func scrub(to plotX: CGFloat, points: [RebasedPoint]) {
        guard !points.isEmpty, plotFrame.width > 0, plotX.isFinite else {
            return
        }
        let position = Double(min(max(plotX / plotFrame.width, 0), 1)) * Double(max(points.count - 1, 1))
        let index = max(0, min(Int(position.rounded()), points.count - 1))
        let dateISO = points[index].sessionDateISO
        if selectedDateISO != dateISO {
            selectedDateISO = dateISO
        }
        isScrubbing = true
    }

    private func endScrub() {
        isScrubbing = false
        selectedDateISO = nil
    }

    private var controlsRow: some View {
        HStack(spacing: 6) {
            if availableRanges.count > 1 {
                ForEach(availableRanges) { range in
                    ThemeFilterPill(title: range.label, isSelected: activeRange == range) {
                        selectedRange = range
                        endScrub()
                    }
                }
            }

            Spacer()

            if selectedMetric == .returnVsBenchmark, hasBenchmark {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Capsule()
                            .fill(trendTint)
                            .frame(width: 10, height: 2.5)
                        Text(L10n.string("markets.theme.chart.legend_theme", locale: locale))
                    }
                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(Color(.secondaryLabel))
                            .frame(width: 10, height: 1.5)
                        Text(verbatim: history.benchmarkSymbol)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .appFeedback(.selection, trigger: selectedRange)
    }

    private struct RebasedPoint: Identifiable {
        let index: Int
        let sessionDateISO: String
        let themeReturnPercent: Double
        let benchmarkReturnPercent: Double?
        let rank: Int
        let score: Double

        var id: String { sessionDateISO }
    }
}

private struct ThemeChartYAxis: ViewModifier {
    let metric: ThemeHistoryMetric
    let ranks: [Int]

    func body(content: Content) -> some View {
        switch metric {
        case .returnVsBenchmark:
            content.chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisValueLabel {
                        if let percent = value.as(Double.self) {
                            label(String(format: "%.1f%%", percent))
                        }
                    }
                }
            }
        case .heatRank:
            content
                .chartYScale(domain: ThemeRankAxis.domain(ranks: ranks))
                .chartYAxis {
                    AxisMarks(position: .trailing, values: ThemeRankAxis.ticks(ranks: ranks)) { value in
                        AxisValueLabel {
                            if let rank = value.as(Double.self) {
                                label("#\(Int(-rank))")
                            }
                        }
                    }
                }
        }
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}
