import SwiftUI

struct SignalIntervalSelection: Identifiable, Hashable {
    let interval: SignalInterval
    let signal: SymbolSignal
    let asOfDate: String

    var id: String { interval.id }
    var isWeekly: Bool { signal.isWeekly }
    var riskLine: Decimal? { signal.riskLine(for: interval) }
}

struct SignalIntervalSheet: View {
    @Environment(\.marketColors) private var market
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let symbol: String
    let displayName: String
    let selection: SignalIntervalSelection

    @State private var chart: SignalIntervalChart?
    @State private var loadFailed = false
    @State private var loadAttempt = 0
    @State private var chartSelection: FinancialChartSelection?
    @State private var isScrubbing = false
    @State private var sharePayload: SignalSharePayload?

    private static let chartHeight: CGFloat = 250
    private static let riskLineBarSpan: Double = 4

    private var interval: SignalInterval { selection.interval }

    private var direction: String {
        SignalIntervalText.direction(interval.direction, locale: locale)
    }

    var body: some View {
        AppChartSheet(
            title: "\(symbol) \(direction)" as String,
            fallbackHeight: 620
        ) {
            VStack(spacing: AppTheme.Spacing.group) {
                VStack(alignment: .leading, spacing: 10) {
                    header
                        .padding(.horizontal, 4)
                    chartArea
                        .frame(height: Self.chartHeight)
                }
                .padding(12)
                .background(cardBackground)

                details
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .background(cardBackground)
            }
            .padding(.bottom, AppTheme.Spacing.group)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        sharePayload = SignalSharePayload(
                            symbol: symbol,
                            displayName: displayName,
                            selection: selection,
                            chart: chart
                        )
                    } label: {
                        Label(L10n.Signals.text("share.title", locale: locale), systemImage: "square.and.arrow.up")
                    }
                    .tint(.primary)
                    .accessibilityLabel(L10n.Signals.text("share.title", locale: locale))
                }
            }
        }
        .sheet(item: $sharePayload) { payload in
            SignalShareSheet(payload: payload)
        }
        .task(id: loadAttempt) {
            await load()
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            .fill(AppTheme.ColorToken.groupedSurface)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let point = chartSelection?.point {
                Text(price(point.close))
                    .font(.title.weight(.bold))
                Text(scrubText(point))
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
            } else {
                Text(interval.returnFraction.map(SignalStyle.signedReturn) ?? AppFormatter.placeholder)
                    .font(.title.weight(.bold))
                    .foregroundStyle(interval.returnFraction.map { SignalStyle.returnTint(market, $0) } ?? .primary)
                Text(summaryText)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var chartArea: some View {
        if let chart {
            let series = makeSeries(chart)
            FinancialChartView(
                series: series,
                style: FinancialChartStyle(
                    market: market,
                    showsEndpointPulse: false
                ),
                insets: FinancialChartInsets(top: 24, leading: 2, bottom: 30, trailing: labelGutter(series)),
                selection: $chartSelection,
                isScrubbing: $isScrubbing
            ) { _ in "" }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.Signals.format("interval.chart.accessibility", locale: locale, summaryText))
        } else if loadFailed {
            ContentUnavailableView {
                Label(L10n.Signals.text("interval.chart.error", locale: locale), systemImage: "exclamationmark.triangle")
            } actions: {
                Button(L10n.Signals.text("retry", locale: locale)) {
                    loadFailed = false
                    loadAttempt += 1
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
            }
        } else {
            SignalIntervalChartPlaceholder()
                .accessibilityElement()
                .accessibilityLabel(L10n.Signals.text("interval.chart.loading", locale: locale))
        }
    }

    private var details: some View {
        VStack(spacing: 0) {
            detailRow(
                L10n.Signals.action(interval.direction.entryAction, locale: locale),
                date: interval.entryDate,
                value: SignalStyle.price(interval.entryPrice)
            )
            AppSheetDivider()
            detailRow(
                SignalIntervalText.exitLabel(interval, locale: locale),
                date: interval.exitDate ?? selection.asOfDate,
                value: SignalStyle.price(interval.exitPrice)
            )
            AppSheetDivider()
            detailRow(
                L10n.Signals.text("interval.max_gain", locale: locale),
                value: chart.map { SignalStyle.signedReturn($0.maxGain) } ?? AppFormatter.placeholder,
                tint: chart.map { SignalStyle.returnTint(market, $0.maxGain) } ?? .secondary
            )
            AppSheetDivider()
            detailRow(
                L10n.Signals.text("interval.max_loss", locale: locale),
                value: chart.map { SignalStyle.signedReturn(-$0.maxLoss) } ?? AppFormatter.placeholder,
                tint: chart.map { SignalStyle.returnTint(market, -$0.maxLoss) } ?? .secondary
            )
            if let riskLine = selection.riskLine {
                AppSheetDivider()
                detailRow(
                    L10n.Signals.text("risk_line", locale: locale),
                    value: SignalStyle.price(riskLine),
                    tint: AppTheme.ColorToken.warning
                )
            }
        }
    }

    private func detailRow(_ title: String, date: String = "", value: String, tint: Color = .primary) -> some View {
        HStack(spacing: 12) {
            Text(title)
            if !date.isEmpty {
                Text(SignalStyle.date(date, locale: locale))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(value)
                .fontWeight(.medium)
                .foregroundStyle(tint)
        }
        .font(AppTypography.rowMeta)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var summaryText: String {
        guard let exitDate = interval.exitDate else {
            return L10n.Signals.format("interval.since", locale: locale, SignalStyle.date(interval.entryDate, locale: locale))
        }
        return L10n.Signals.format(
            "interval.summary",
            locale: locale,
            SignalStyle.dateRange(from: interval.entryDate, to: exitDate, locale: locale),
            SignalIntervalText.duration(interval, isWeekly: selection.isWeekly, locale: locale)
        )
    }

    private func scrubText(_ point: FinancialChartPoint) -> String {
        let index = Int(point.x.rounded())
        let day = chart.flatMap { chart -> String? in
            guard chart.bars.indices.contains(index) else { return nil }
            let bar = chart.bars[index]
            return SignalStyle.dateRange(from: bar.startDay, to: bar.day, locale: locale)
        } ?? ""
        let prices = L10n.Signals.format(
            "interval.ohl",
            locale: locale,
            price(point.open),
            price(point.high),
            price(point.low)
        )
        return "\(day)  \(prices)"
    }

    private func price(_ value: Double) -> String {
        SignalStyle.price(Decimal(value))
    }

    private func labelGutter(_ series: FinancialChartSeries) -> CGFloat {
        let longest = series.annotations.priceLevels.map(\.label.count).max() ?? 0
        return max(CGFloat(longest) * 6.8 + 8, 44)
    }

    private func makeSeries(_ chart: SignalIntervalChart) -> FinancialChartSeries {
        let points = chart.bars.enumerated().map { index, bar in
            FinancialChartPoint(
                date: bar.date,
                x: Double(index),
                open: bar.open,
                high: bar.high,
                low: bar.low,
                close: bar.close,
                volume: bar.volume
            )
        }
        let entryX = Double(chart.entryIndex)
        let exitX = Double(chart.exitIndex)
        var levels = [
            FinancialChartAnnotations.PriceLevel(
                price: NSDecimalNumber(decimal: interval.entryPrice).doubleValue,
                startX: entryX,
                label: SignalStyle.price(interval.entryPrice),
                tone: .neutral
            )
        ]
        let risk = selection.riskLine.map { NSDecimalNumber(decimal: $0).doubleValue }
        if let risk, let riskLine = selection.riskLine {
            let riskStartX = max(entryX, exitX - Self.riskLineBarSpan)
            levels.append(.init(price: risk, startX: riskStartX, label: SignalStyle.price(riskLine), tone: .warning))
        }
        var markers = [marker(interval.direction.entryAction, at: chart.entryIndex, price: interval.entryPrice, in: chart)]
        if !interval.isOngoing {
            markers.append(marker(interval.direction.exitAction, at: chart.exitIndex, price: interval.exitPrice, in: chart))
        }
        var marks = [
            FinancialChartAnnotations.AxisMark(x: entryX, label: SignalStyle.shortDate(interval.entryDate, locale: locale))
        ]
        if chart.exitIndex > chart.entryIndex {
            let exitDay = interval.exitDate ?? chart.bars[chart.exitIndex].day
            marks.append(.init(x: exitX, label: SignalStyle.shortDate(exitDay, locale: locale)))
        }
        return FinancialChartSeries(
            kind: .candles,
            points: points,
            baselinePolicy: risk.map { .alwaysInclude(value: $0, showsReferenceLine: false) } ?? .none,
            tradeMarkers: markers,
            annotations: FinancialChartAnnotations(
                emphasizedRange: entryX...exitX,
                priceLevels: levels,
                axisMarks: marks
            )
        )
    }

    private func marker(
        _ action: SignalAction,
        at index: Int,
        price: Decimal,
        in chart: SignalIntervalChart
    ) -> FinancialChartTradeMarker {
        let bar = chart.bars[index]
        return FinancialChartTradeMarker(
            id: "\(interval.id)-\(action.rawValue)",
            side: action == .buy ? .buy : .sell,
            x: Double(index),
            barDate: bar.date,
            averagePrice: NSDecimalNumber(decimal: price).doubleValue,
            totalQuantity: 1,
            fillCount: 1,
            barClose: bar.close,
            barHigh: bar.high,
            barLow: bar.low,
            isSignal: true
        )
    }

    private func load() async {
        guard chart == nil else { return }
        do {
            chart = try await app.fetchSignalIntervalChart(
                symbol: symbol,
                interval: interval,
                weekly: selection.isWeekly,
                asOfDate: selection.asOfDate
            )
        } catch where error.isRequestCancellation {
            return
        } catch {
            loadFailed = true
        }
    }
}

private struct SignalIntervalChartPlaceholder: View {
    private static let barCount = 28

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<Self.barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                    .frame(maxWidth: .infinity)
                    .frame(height: CGFloat(26 + index * 7 % 22))
                    .offset(y: -38 * sin(Double(index) / 4.2))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
