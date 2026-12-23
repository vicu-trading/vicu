import SwiftUI
import UIKit

enum SignalShareScope: String, Hashable {
    case current
    case history
}

struct SignalSharePayload: Identifiable {
    struct Current {
        let interval: SignalInterval
        let riskLine: Decimal?
        let positionLimit: Double?
        let isWeakening: Bool
    }

    struct History {
        let intervals: [SignalInterval]
        let averageBars: Int
        let windowStartDate: String
    }

    let id = UUID()
    let symbol: String
    let displayName: String
    let horizon: SignalHorizon
    let isWeekly: Bool
    let includesTrainingData: Bool
    let asOfDate: String
    let current: Current?
    let chart: SignalIntervalChart?
    let history: History?

    init(symbol: String, displayName: String, selection: SignalIntervalSelection, chart: SignalIntervalChart?) {
        self.init(
            symbol: symbol,
            displayName: displayName,
            signal: selection.signal,
            asOfDate: selection.asOfDate,
            current: Current(interval: selection.interval, signal: selection.signal),
            chart: chart,
            history: nil
        )
    }

    init?(symbol: String, displayName: String, signal: SymbolSignal, activeInterval: SignalInterval?, asOfDate: String) {
        let closed = SignalInterval.intervals(from: signal.history).filter { !$0.isOngoing }
        guard signal.isAvailable, activeInterval != nil || !closed.isEmpty else { return nil }
        self.init(
            symbol: symbol,
            displayName: displayName,
            signal: signal,
            asOfDate: asOfDate,
            current: activeInterval.map { Current(interval: $0, signal: signal) },
            chart: nil,
            history: closed.isEmpty ? nil : History(
                intervals: closed,
                averageBars: signal.averageBars,
                windowStartDate: signal.windowStartDate
            )
        )
    }

    private init(
        symbol: String,
        displayName: String,
        signal: SymbolSignal,
        asOfDate: String,
        current: Current?,
        chart: SignalIntervalChart?,
        history: History?
    ) {
        self.symbol = symbol
        self.displayName = displayName
        horizon = signal.horizon
        isWeekly = signal.isWeekly
        includesTrainingData = signal.historyIncludesTrainingData
        self.asOfDate = asOfDate
        self.current = current
        self.chart = chart
        self.history = history
    }
}

private extension SignalSharePayload.Current {
    init(interval: SignalInterval, signal: SymbolSignal) {
        self.interval = interval
        riskLine = signal.riskLine(for: interval)
        positionLimit = interval.isOngoing && interval.direction == .long
            ? signal.positionLimit.flatMap { $0 > 0 ? $0 : nil }
            : nil
        isWeakening = interval.isOngoing && signal.isWeakening
    }
}

struct SignalShareSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let payload: SignalSharePayload
    @State private var scope: SignalShareScope
    @State private var chart: SignalIntervalChart?

    private static let contentMaxWidth: CGFloat = 356
    private static let cardSize = CGSize(width: 540, height: 675)

    init(payload: SignalSharePayload) {
        self.payload = payload
        _scope = State(initialValue: payload.current == nil ? .history : .current)
        _chart = State(initialValue: payload.chart)
    }

    private var showsScopePicker: Bool {
        payload.current != nil && payload.history != nil
    }

    var body: some View {
        SharePosterSheet(
            title: L10n.Signals.shareTitle,
            previewAccessibility: L10n.Signals.sharePreviewAccessibility,
            sharePreviewTitle: L10n.Signals.format("share.preview_title", locale: locale, payload.symbol),
            aspectRatio: Self.cardSize.width / Self.cardSize.height,
            contentMaxWidth: Self.contentMaxWidth,
            topPadding: 8,
            renderTriggerID: "\(payload.id)-\(scope.rawValue)-\(locale.identifier)-\(colorScheme)",
            render: { await makeImage() },
            header: { isSaving in
                if showsScopePicker {
                    Picker(L10n.Signals.text("share.scope", locale: locale), selection: $scope) {
                        Text(L10n.Signals.text("share.current", locale: locale)).tag(SignalShareScope.current)
                        Text(L10n.Signals.text("share.history", locale: locale)).tag(SignalShareScope.history)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: Self.contentMaxWidth)
                    .disabled(isSaving)
                    .sensoryFeedback(.selection, trigger: scope)
                }
            }
        )
        .presentationDetents([.height(showsScopePicker ? 656 : 610), .large])
        .presentationDragIndicator(.visible)
    }

    private func makeImage() async -> AssetRenderedShareImage? {
        let currentScope = scope
        if currentScope == .current, chart == nil {
            guard let interval = payload.current?.interval,
                  let fetched = try? await app.fetchSignalIntervalChart(
                      symbol: payload.symbol,
                      interval: interval,
                      weekly: payload.isWeekly,
                      asOfDate: payload.asOfDate
                  ) else { return nil }
            chart = fetched
            guard !Task.isCancelled else { return nil }
            return Self.renderImage(payload: payload, scope: currentScope, chart: fetched, locale: locale, colorScheme: colorScheme)
        }
        guard !Task.isCancelled else { return nil }
        return Self.renderImage(payload: payload, scope: currentScope, chart: chart, locale: locale, colorScheme: colorScheme)
    }

    @MainActor
    static func renderImage(
        payload: SignalSharePayload,
        scope: SignalShareScope,
        chart: SignalIntervalChart?,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        guard (scope == .current && payload.current != nil) || (scope == .history && payload.history != nil) else {
            return nil
        }
        let content = SignalShareCard(payload: payload, scope: scope, chart: chart, locale: locale)
            .frame(width: cardSize.width, height: cardSize.height)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, locale)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(cardSize)
        renderer.scale = 2
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private struct SignalShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: SignalSharePayload
    let scope: SignalShareScope
    let chart: SignalIntervalChart?
    let locale: Locale

    private var style: ShareCardStyle { ShareCardStyle(colorScheme: colorScheme) }

    private var headlineReturn: Decimal? {
        switch scope {
        case .current: payload.current?.interval.returnFraction
        case .history: payload.history.flatMap { SignalInterval.compoundedReturn($0.intervals) }
        }
    }

    private var tint: Color {
        guard let headlineReturn else { return style.secondaryText }
        let tint = SignalStyle.returnTint(headlineReturn)
        return tint == .primary ? style.secondaryText : tint
    }

    var body: some View {
        ZStack {
            ShareCardBackground(accentTint: tint, style: style)

            VStack(alignment: .leading, spacing: 0) {
                header
                Spacer(minLength: 14)
                hero
                chartArea
                    .frame(height: 194)
                    .padding(.top, 16)
                if !columns.isEmpty {
                    strip
                        .padding(.top, 16)
                }
                Text(L10n.Signals.text(noteKey, locale: locale))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(style.metricTitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 14)
                    .padding(.bottom, 14)
                ShareCardFooter(timestampText: SignalStyle.date(payload.asOfDate, locale: locale), style: style)
            }
            .padding(40)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Text(payload.symbol)
                        .font(.system(size: 46, weight: .black, design: .rounded))
                        .monospaced()
                        .foregroundStyle(style.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)

                    Text(L10n.Signals.horizon(payload.horizon, locale: locale))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(style.badgeText)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(style.badgeBackground, in: Capsule())
                        .fixedSize()
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 6) {
                    Text(L10n.Signals.text("title", locale: locale))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(style.secondaryText)
                    Text(L10n.Signals.text(payload.isWeekly ? "share.weekly" : "share.daily", locale: locale))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(style.tertiaryText)
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.top, 6)
            }

            if !payload.displayName.isEmpty && payload.displayName != payload.symbol {
                Text(payload.displayName)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(heroTitle)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)

            Text(headlineReturn.map(SignalStyle.signedReturn) ?? AppFormatter.placeholder)
                .font(.system(size: 64, weight: .black, design: .rounded))
                .monospacedDigit()
                .tracking(-1.5)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.48)
                .padding(.top, -2)

            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    if isActive {
                        Circle().fill(isWeakening ? AppTheme.ColorToken.warning : tint).frame(width: 8, height: 8)
                    }
                    Text(pillText)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(style.secondaryText)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(style.pillBackground, in: Capsule())
                .overlay { Capsule().strokeBorder(style.metricBorder, lineWidth: 1) }
                .fixedSize()

                if !periodText.isEmpty {
                    Text(periodText)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(style.metricTitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.74)
                }
            }
            .padding(.top, 4)
        }
    }

    private var isActive: Bool { scope == .current && payload.current?.interval.isOngoing == true }
    private var isWeakening: Bool { scope == .current && payload.current?.isWeakening == true }

    private var heroTitle: String {
        switch scope {
        case .current:
            L10n.Signals.text("share.signal.\((payload.current?.interval.direction ?? .long).rawValue)", locale: locale)
        case .history:
            L10n.Signals.text("stats.total_return", locale: locale)
        }
    }

    private var pillText: String {
        switch scope {
        case .current:
            guard let interval = payload.current?.interval else { return "" }
            if interval.isOngoing {
                return L10n.Signals.text(isWeakening ? "action.weakening" : "active", locale: locale)
            }
            return interval.isStoppedOut
                ? L10n.Signals.text("interval.stop_sell", locale: locale)
                : L10n.Signals.text("share.closed", locale: locale)
        case .history:
            guard let intervals = payload.history?.intervals else { return "" }
            let wins = intervals.filter { ($0.returnFraction ?? 0) > 0 }.count
            let title = L10n.Signals.text("stats.profitable", locale: locale)
            return "\(title) \(L10n.Signals.format("stats.ratio", locale: locale, wins, intervals.count))"
        }
    }

    private var periodText: String {
        switch scope {
        case .current:
            guard let interval = payload.current?.interval else { return "" }
            if let exit = interval.exitDate {
                let range = SignalStyle.dateRange(from: interval.entryDate, to: exit, locale: locale)
                guard interval.bars > 0 else { return range }
                return L10n.Signals.format("interval.summary", locale: locale, range, duration(interval.bars))
            }
            let entryDate = SignalStyle.date(interval.entryDate, locale: locale)
            guard interval.bars > 0 else {
                return L10n.Signals.format("interval.since", locale: locale, entryDate)
            }
            return L10n.Signals.format("share.since", locale: locale, entryDate, duration(interval.bars))
        case .history:
            guard let date = payload.history.flatMap({ SignalDateParser.parse($0.windowStartDate) }) else { return "" }
            var format = Date.FormatStyle.dateTime.year().month(.abbreviated).locale(locale)
            format.timeZone = SignalDateParser.timeZone
            return L10n.Signals.format("share.window", locale: locale, date.formatted(format))
        }
    }

    private var noteKey: String {
        payload.includesTrainingData && !isActive ? "share.note.training" : "share.note"
    }

    private func duration(_ bars: Int) -> String {
        L10n.Signals.format(payload.isWeekly ? "history.weeks" : "share.days", locale: locale, bars)
    }

    @ViewBuilder
    private var chartArea: some View {
        switch scope {
        case .current:
            if let current = payload.current, let chart {
                SignalShareIntervalChart(current: current, chart: chart, tint: tint, style: style, locale: locale)
            }
        case .history:
            if let history = payload.history {
                SignalShareHistoryChart(intervals: history.intervals.reversed(), style: style)
            }
        }
    }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                if index > 0 {
                    Rectangle().fill(style.divider).frame(width: 1).padding(.vertical, 12)
                }
                ShareCardMetricColumn(
                    title: column.0,
                    value: column.1,
                    valueTint: column.2,
                    style: style,
                    verticalPadding: 13,
                    horizontalPadding: 12
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }

    private var columns: [(String, String, Color?)] {
        switch scope {
        case .current:
            guard let current = payload.current else { return [] }
            let interval = current.interval
            let entryText = interval.entryPrice > 0 ? SignalStyle.price(interval.entryPrice) : AppFormatter.placeholder
            let exitText = interval.exitPrice > 0 ? SignalStyle.price(interval.exitPrice) : AppFormatter.placeholder
            var result: [(String, String, Color?)] = [
                (L10n.Signals.text("entry_price.\(interval.direction.rawValue)", locale: locale), entryText, nil)
            ]
            if interval.isOngoing {
                result.append((L10n.Signals.text("interval.last_price", locale: locale), exitText, nil))
                if let risk = current.riskLine {
                    result.append((L10n.Signals.text("risk_line", locale: locale), SignalStyle.price(risk), AppTheme.ColorToken.warning))
                }
                if let limit = current.positionLimit {
                    result.append((L10n.Signals.text("position_limit", locale: locale), limit.formatted(.percent.precision(.fractionLength(0...1)).locale(locale)), nil))
                }
            } else {
                let exitDirection: SignalDirection = interval.direction == .long ? .short : .long
                result.append((L10n.Signals.text("entry_price.\(exitDirection.rawValue)", locale: locale), exitText, nil))
                if let chart, interval.entryPrice > 0 {
                    result.append((L10n.Signals.text("share.max_gain", locale: locale), SignalStyle.signedReturn(chart.maxGain), SignalStyle.returnTint(chart.maxGain)))
                    result.append((L10n.Signals.text("share.max_loss", locale: locale), SignalStyle.signedReturn(-chart.maxLoss), SignalStyle.returnTint(-chart.maxLoss)))
                }
            }
            return result
        case .history:
            guard let history = payload.history else { return [] }
            let returns = history.intervals.compactMap(\.returnFraction)
            var result: [(String, String, Color?)] = []
            if history.averageBars > 0 {
                result.append((L10n.Signals.text("stats.average", locale: locale), duration(history.averageBars), nil))
            }
            if let best = returns.max(), let worst = returns.min() {
                result.append((L10n.Signals.text("share.best", locale: locale), SignalStyle.signedReturn(best), SignalStyle.returnTint(best)))
                result.append((L10n.Signals.text("share.worst", locale: locale), SignalStyle.signedReturn(worst), SignalStyle.returnTint(worst)))
            }
            return result
        }
    }
}

private struct SignalShareIntervalChart: View {
    @Environment(\.colorScheme) private var colorScheme
    let current: SignalSharePayload.Current
    let chart: SignalIntervalChart
    let tint: Color
    let style: ShareCardStyle
    let locale: Locale

    private static let markerScale: CGFloat = 1.42
    private static let minimumPriceSpan = 0.002
    private static let insets = FinancialChartInsets(top: 28, leading: 6, bottom: 48, trailing: 14)

    var body: some View {
        Canvas { context, size in
            draw(&context, size: size)
        }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        guard !chart.bars.isEmpty, chart.bars.indices.contains(chart.entryIndex), chart.bars.indices.contains(chart.exitIndex) else {
            return
        }
        let interval = current.interval
        let points = chart.bars.enumerated().map { index, bar in
            FinancialChartPoint(
                date: bar.date, x: Double(index), open: bar.open, high: bar.high,
                low: bar.low, close: bar.close, volume: bar.volume
            )
        }
        let hasEntryPrice = interval.entryPrice > 0
        let entryPrice = NSDecimalNumber(decimal: interval.entryPrice).doubleValue
        let risk = current.riskLine.map { NSDecimalNumber(decimal: $0).doubleValue }
        let extra = (hasEntryPrice ? [entryPrice] : []) + (risk.map { [$0] } ?? [])
        let prices = points.map(\.close) + extra
        let low = prices.min() ?? 0
        let high = prices.max() ?? 1
        let minimumSpan = high * Self.minimumPriceSpan
        let pad = max((high - low) * 0.04, (minimumSpan - (high - low)) / 2)
        let coords = FinancialChartCoordinateSystem(
            canvasSize: size,
            insets: Self.insets,
            xDomain: 0...Double(max(points.count - 1, 1)),
            yDomain: (low - pad)...(high + pad)
        )
        let entryX = Double(chart.entryIndex)
        let exitX = Double(chart.exitIndex)

        drawGrid(&context, size: size, bottom: size.height - 24)

        let entryY = coords.y(for: entryPrice)
        let dash = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 6])

        let held = points[chart.entryIndex...chart.exitIndex].map { coords.point(forX: $0.x, price: $0.close) }
        let before = points[...chart.entryIndex].map { coords.point(forX: $0.x, price: $0.close) }
        let after = points[chart.exitIndex...].map { coords.point(forX: $0.x, price: $0.close) }

        let faded = style.tertiaryText.opacity(colorScheme == .dark ? 0.75 : 0.6)
        for segment in [before, after] where segment.count > 1 {
            context.stroke(
                FinancialChartPathBuilder.linePath(through: segment, interpolation: .monotone),
                with: .color(faded),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
            )
        }
        if hasEntryPrice, held.count > 1 {
            let line = FinancialChartPathBuilder.linePath(through: held, interpolation: .monotone)
            var area = line
            area.addLine(to: CGPoint(x: held[held.count - 1].x, y: entryY))
            area.addLine(to: CGPoint(x: held[0].x, y: entryY))
            area.closeSubpath()
            let up = interval.direction == .long ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
            let down = interval.direction == .long ? AppTheme.ColorToken.negative : AppTheme.ColorToken.positive
            fill(&context, area, in: CGRect(x: 0, y: 0, width: size.width, height: entryY), color: up, from: coords.plotRect.minY, to: entryY)
            fill(&context, area, in: CGRect(x: 0, y: entryY, width: size.width, height: size.height - entryY), color: down, from: coords.plotRect.maxY, to: entryY)
        }

        if hasEntryPrice {
            var entryLine = Path()
            entryLine.move(to: CGPoint(x: coords.x(for: entryX), y: entryY))
            entryLine.addLine(to: CGPoint(x: coords.x(for: exitX), y: entryY))
            context.stroke(entryLine, with: .color(style.metricTitleText), style: dash)
        }

        if let risk {
            let y = coords.y(for: risk)
            let anchoredStart = coords.x(for: max(entryX, exitX - Double(points.count) * 0.12))
            let startX = max(coords.plotRect.minX, min(anchoredStart, size.width - 48))
            var line = Path()
            line.move(to: CGPoint(x: startX, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(line, with: .color(AppTheme.ColorToken.warning), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }

        if held.count > 1 {
            FinancialChartAreaRenderer.drawLineAndArea(
                context: &context,
                size: size,
                screenPoints: held,
                plotRect: coords.plotRect,
                areaBaselineY: coords.plotRect.maxY,
                style: FinancialChartStyle(
                    lineColor: tint.opacity(0.92),
                    lineWidth: 4.5,
                    lineHighlightColor: style.chartHighlight,
                    lineHighlightWidth: 1.4,
                    showsEndpointPulse: false,
                    interpolation: .monotone
                ),
                fillsArea: false,
                isDarkMode: colorScheme == .dark
            )
        }
        if interval.isOngoing, held.count > 1, let last = held.last {
            context.fill(Path(ellipseIn: CGRect(x: last.x - 6, y: last.y - 6, width: 12, height: 12)), with: .color(tint))
            context.stroke(
                Path(ellipseIn: CGRect(x: last.x - 9, y: last.y - 9, width: 18, height: 18)),
                with: .color(tint.opacity(0.3)),
                lineWidth: 3
            )
        }

        var markers = [marker(interval.direction.entryAction, index: chart.entryIndex)]
        if !interval.isOngoing {
            markers.append(marker(interval.direction.exitAction, index: chart.exitIndex))
        }
        let placed = FinancialChartTradeMarkerLayout.place(
            markers: markers, displayPoints: points, kind: .area, coordinateSystem: coords, scale: Self.markerScale
        )
        FinancialChartTradeMarkerRenderer.draw(
            context: &context,
            markers: placed,
            kind: .area,
            style: FinancialChartStyle(showsEndpointPulse: false),
            isDarkMode: colorScheme == .dark,
            scale: Self.markerScale,
            cutoutColor: colorScheme == .dark
                ? Color(red: 0.048, green: 0.051, blue: 0.059)
                : Color(red: 0.974, green: 0.977, blue: 0.982)
        )

        drawDates(&context, size: size, coords: coords)
    }

    private func fill(_ context: inout GraphicsContext, _ area: Path, in rect: CGRect, color: Color, from: CGFloat, to: CGFloat) {
        guard rect.height > 0.5 else { return }
        context.drawLayer { layer in
            layer.clip(to: Path(rect))
            layer.fill(area, with: .linearGradient(
                Gradient(colors: [color.opacity(style.chartFillOpacity * 1.9), color.opacity(style.chartFillOpacity * 0.45)]),
                startPoint: CGPoint(x: 0, y: from),
                endPoint: CGPoint(x: 0, y: to)
            ))
        }
    }

    private func drawGrid(_ context: inout GraphicsContext, size: CGSize, bottom: CGFloat) {
        var path = Path()
        for index in 0...3 {
            let y = bottom * CGFloat(index) / 3
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(path, with: .color(style.chartGrid), lineWidth: 1)
    }

    private func drawDates(_ context: inout GraphicsContext, size: CGSize, coords: FinancialChartCoordinateSystem) {
        let interval = current.interval
        let end = interval.exitDate ?? chart.bars[chart.exitIndex].day
        let entry = context.resolve(label(interval.entryDate))
        guard chart.exitIndex > chart.entryIndex else {
            let width = entry.measure(in: size).width
            let x = min(max(coords.x(for: Double(chart.entryIndex)), width / 2), size.width - width / 2)
            context.draw(entry, at: CGPoint(x: x, y: size.height), anchor: .bottom)
            return
        }
        let exit = context.resolve(label(end))
        let bounds = CGSize(width: 200, height: 40)
        let entryWidth = entry.measure(in: bounds).width
        let exitWidth = exit.measure(in: bounds).width
        var x0 = min(max(coords.x(for: Double(chart.entryIndex)), entryWidth / 2), size.width - entryWidth / 2)
        var x1 = min(max(coords.x(for: Double(chart.exitIndex)), exitWidth / 2), size.width - exitWidth / 2)
        let needed = (entryWidth + exitWidth) / 2 + 12
        if x1 - x0 < needed {
            let mid = (x0 + x1) / 2
            x0 = mid - needed / 2
            x1 = mid + needed / 2
            if x0 < entryWidth / 2 {
                let shift = entryWidth / 2 - x0
                x0 += shift
                x1 += shift
            }
            if x1 > size.width - exitWidth / 2 {
                let shift = x1 - (size.width - exitWidth / 2)
                x0 -= shift
                x1 -= shift
            }
            x0 = max(x0, entryWidth / 2)
            x1 = min(x1, size.width - exitWidth / 2)
        }
        context.draw(entry, at: CGPoint(x: x0, y: size.height), anchor: .bottom)
        context.draw(exit, at: CGPoint(x: x1, y: size.height), anchor: .bottom)
    }

    private func label(_ iso: String) -> Text {
        Text(SignalStyle.shortDate(iso, locale: locale))
            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(style.metricTitleText)
    }

    private func marker(_ action: SignalAction, index: Int) -> FinancialChartTradeMarker {
        let bar = chart.bars[index]
        return FinancialChartTradeMarker(
            id: "\(action.rawValue)-\(index)", side: action == .buy ? .buy : .sell, x: Double(index), barDate: bar.date,
            averagePrice: bar.close, totalQuantity: 1, fillCount: 1, barClose: bar.close, barHigh: bar.high, barLow: bar.low,
            isSignal: true
        )
    }
}

private struct SignalShareHistoryChart: View {
    let intervals: [SignalInterval]
    let style: ShareCardStyle

    private static let fullLabelLimit = 8
    private static let yearLabelHeight: CGFloat = 24
    private static let valueLabelHeight: CGFloat = 22
    private static let labelSpacing: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            draw(&context, size: size)
        }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let entries = intervals.compactMap { interval in
            interval.returnFraction.map { (interval: interval, returnFraction: $0) }
        }
        guard !entries.isEmpty else { return }
        let returns = entries.map(\.returnFraction)
        let tints = returns.map(SignalStyle.returnTint)
        let values = zip(returns, tints).map { ret, tint in
            tint == .primary ? 0.0 : NSDecimalNumber(decimal: ret).doubleValue
        }
        guard let highest = values.max(), let lowest = values.min() else { return }
        let plotTop = Self.valueLabelHeight + 4
        let plotHeight = max(size.height - Self.yearLabelHeight - (Self.valueLabelHeight + 4) * 2, 1)
        let top = max(highest, 0)
        let span = max(top - min(lowest, 0), 0.0001)
        let zero = plotTop + plotHeight * CGFloat(top / span)
        let step = size.width / CGFloat(values.count)
        let width = min(max(step * 0.62, 1.5), 46)

        var axis = Path()
        axis.move(to: CGPoint(x: 0, y: zero))
        axis.addLine(to: CGPoint(x: size.width, y: zero))
        context.stroke(axis, with: .color(style.tertiaryText.opacity(0.5)), lineWidth: 1)

        let best = values.firstIndex(of: highest)
        let worst = values.firstIndex(of: lowest)
        let extremes = [best, worst == best ? nil : worst].compactMap { $0 }
        let labelled = values.count <= Self.fullLabelLimit
            ? extremes + values.indices.filter { !extremes.contains($0) }
            : extremes
        var labelFrames: [CGRect] = []
        var previousYear = ""
        var yearLabelEnd = -CGFloat.infinity

        for (index, value) in values.enumerated() {
            let center = step * (CGFloat(index) + 0.5)
            let height = max(plotHeight * CGFloat(abs(value) / span), 4)
            let rect = CGRect(x: center - width / 2, y: value >= 0 ? zero - height : zero, width: width, height: height)
            let radius = min(6, height / 2, width / 2)
            let corners = value >= 0
                ? RectangleCornerRadii(topLeading: radius, topTrailing: radius)
                : RectangleCornerRadii(bottomLeading: radius, bottomTrailing: radius)
            let tint = tints[index]
            context.fill(
                UnevenRoundedRectangle(cornerRadii: corners, style: .continuous).path(in: rect),
                with: .color(tint == .primary ? style.tertiaryText : tint.opacity(0.92))
            )

            let year = String((entries[index].interval.exitDate ?? entries[index].interval.entryDate).prefix(4))
            guard !year.isEmpty, year != previousYear else { continue }
            previousYear = year
            let label = context.resolve(text(year, tint: style.metricTitleText))
            let labelWidth = label.measure(in: size).width
            let x = min(rect.minX, size.width - labelWidth)
            guard x >= yearLabelEnd + Self.labelSpacing else { continue }
            context.draw(label, at: CGPoint(x: x, y: size.height), anchor: .bottomLeading)
            yearLabelEnd = x + labelWidth
        }

        for index in labelled {
            let value = values[index]
            let height = max(plotHeight * CGFloat(abs(value) / span), 4)
            let label = context.resolve(text(SignalStyle.signedReturn(returns[index]), tint: style.secondaryText))
            let labelSize = label.measure(in: size)
            let center = step * (CGFloat(index) + 0.5)
            let x = min(max(center, labelSize.width / 2), size.width - labelSize.width / 2)
            let rawY = value >= 0 ? zero - height - 4 - labelSize.height : zero + height + 4
            let maxY = max(size.height - Self.yearLabelHeight - labelSize.height, 0)
            let y = min(max(rawY, 0), maxY)
            let frame = CGRect(x: x - labelSize.width / 2, y: y, width: labelSize.width, height: labelSize.height)
            let padded = frame.insetBy(dx: -3, dy: -1)
            guard !labelFrames.contains(where: { $0.intersects(padded) }) else { continue }
            context.draw(label, in: frame)
            labelFrames.append(padded)
        }
    }

    private func text(_ value: String, tint: Color) -> Text {
        Text(value)
            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(tint)
    }
}
