import Charts
import SwiftUI

struct MarketTemperatureReadout: View {
    @Environment(\.locale) private var locale
    @Environment(\.redactionReasons) private var redactionReasons

    let temperature: CloudMarketTemperature

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    scoreLabel
                    levelLabel
                    Spacer(minLength: 8)
                    previousLabel
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        scoreLabel
                        levelLabel
                    }
                    previousLabel
                }
            }

            MarketTemperatureLevelScale(level: temperature.level, score: temperature.score)
        }
        .accessibilityElement(children: .combine)
    }

    private var scoreLabel: some View {
        Text(temperature.score, format: .number)
            .font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .contentTransition(.numericText())
            .accessibilityLabel(Text(L10n.format("markets.temperature.score_a11y_format", locale: locale, temperature.score)))
    }

    private var levelLabel: some View {
        Text(temperature.level.title)
            .font(.headline)
            .foregroundStyle(redactionReasons.contains(.placeholder) ? AnyShapeStyle(.primary) : AnyShapeStyle(temperature.level.textTint))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    @ViewBuilder
    private var previousLabel: some View {
        if let previous = temperature.previousScore {
            Text(L10n.format("markets.temperature.previous_format", locale: locale, previous))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

private struct MarketTemperatureLevelScale: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.redactionReasons) private var redactionReasons

    let level: MarketTemperatureLevel
    let score: Int

    private var isPlaceholder: Bool {
        redactionReasons.contains(.placeholder)
    }

    private static let levels: [MarketTemperatureLevel] = [.freezing, .cold, .mild, .warm, .hot]
    private static let markerHeight: CGFloat = 16

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    HStack(spacing: 3) {
                        ForEach(Self.levels, id: \.self) { step in
                            Capsule()
                                .fill(isPlaceholder ? Color(.tertiarySystemFill) : step.tint.opacity(step == level ? 1 : 0.5))
                                .frame(height: 8)
                        }
                    }
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 3, height: Self.markerHeight)
                        .offset(x: offset(for: score, in: width, markerWidth: 3))
                        .opacity(isPlaceholder ? 0 : 1)
                }
                .frame(height: Self.markerHeight)
            }
            .frame(height: Self.markerHeight)

            if !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 3) {
                    ForEach(Self.levels, id: \.self) { step in
                        Text(step.title)
                            .font(.caption2)
                            .foregroundStyle(step == level && !isPlaceholder ? AnyShapeStyle(step.textTint) : AnyShapeStyle(.secondary))
                            .fontWeight(!isPlaceholder && step == level ? .semibold : .regular)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func offset(for value: Int, in width: CGFloat, markerWidth: CGFloat) -> CGFloat {
        let fraction = CGFloat(min(max(value, 0), 100)) / 100
        return min(max(0, width * fraction - markerWidth / 2), max(0, width - markerWidth))
    }
}

private struct MarketTemperatureScale: View {
    let score: Int
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let fraction = CGFloat(min(max(score, 0), 100)) / 100
            let fillWidth = proxy.size.width > 0
                ? min(proxy.size.width, max(height, proxy.size.width * fraction))
                : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                Capsule()
                    .fill(MarketTemperatureLevel(score: score).tint)
                    .frame(width: fillWidth)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct MarketTemperatureBreakdown: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let temperature: CloudMarketTemperature

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
            let reading = temperature.localizedReading(locale: locale)
            if !reading.isEmpty {
                Text(reading)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                    )
            }

            let contributions = temperature.contributions
            if contributions.count >= 2 {
                section(L10n.Markets.temperatureSectionContribution) {
                    MarketTemperatureContributionChart(contributions: contributions)
                        .padding(16)
                }
            }

            if !temperature.components.isEmpty {
                section(L10n.Markets.temperatureSectionDimensions) {
                    VStack(spacing: 0) {
                        ForEach(Array(temperature.components.enumerated()), id: \.element.id) { index, component in
                            if index > 0 {
                                Divider()
                                    .padding(.leading, 16)
                                    .opacity(0.6)
                            }
                            componentRow(component)
                        }
                    }
                }
            }

            let historySeries = MarketTemperatureHistoryChart.resolvedSeries(from: temperature.history)
            if historySeries.count >= 5 {
                section(L10n.Markets.temperatureSectionHistory) {
                    MarketTemperatureHistorySection(series: historySeries)
                        .padding(16)
                }
            }
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            AppSectionHeader(title)
                .accessibilityAddTraits(.isHeader)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )
        }
    }

    private func componentRow(_ component: MarketTemperatureComponent) -> some View {
        VStack(alignment: .leading, spacing: dynamicTypeSize.isAccessibilitySize ? 8 : 4) {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(component.kind.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    Text(component.score, format: .number)
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                MarketTemperatureScale(score: component.score)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    Text(component.kind.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 8)

                    MarketTemperatureScale(score: component.score)
                        .frame(width: 72)

                    Text(component.score, format: .number)
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 28, alignment: .trailing)
                }
            }

            if let figure = component.figure(locale: locale) {
                Text(figure)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let stale = component.staleSessions, stale > 0 {
                Label {
                    Text(L10n.format("markets.temperature.stale_format", locale: locale, stale))
                } icon: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct MarketTemperatureHistorySection: View {
    enum Range: Hashable { case month, all }

    let series: [(date: Date, score: Int)]
    @State private var range: Range = .all

    private var monthSeries: [(date: Date, score: Int)]? {
        guard let first = series.first?.date, let last = series.last?.date,
              let start = Calendar.current.date(byAdding: .month, value: -1, to: last),
              first < start else { return nil }
        let slice = series.filter { $0.date >= start }
        return slice.count >= 2 ? slice : nil
    }

    private var visible: [(date: Date, score: Int)] {
        guard range == .month, let slice = monthSeries else { return series }
        return slice
    }

    var body: some View {
        VStack(spacing: 12) {
            if monthSeries != nil {
                Picker(L10n.Markets.temperatureRangeLabel, selection: $range) {
                    Text(L10n.Markets.temperatureRangeMonth).tag(Range.month)
                    Text(L10n.Markets.temperatureRangeAll).tag(Range.all)
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: range)
            }

            MarketTemperatureHistoryChart(series: visible)
        }
    }
}

private struct MarketTemperatureContributionChart: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let contributions: [MarketTemperatureContribution]

    private var scale: Double {
        max(contributions.map { abs($0.points) }.max() ?? 0, 1)
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(contributions) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.kind.title)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 8)

                            Text(signed(item.points))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        bar(item.points)
                            .frame(height: 12)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(contributions) { item in
                    GridRow {
                        Text(item.kind.title)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .gridColumnAlignment(.leading)

                        bar(item.points)
                            .frame(height: 12)

                        Text(signed(item.points))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 40, alignment: .trailing)
                            .gridColumnAlignment(.trailing)
                    }
                    .frame(minHeight: 28)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func bar(_ points: Double) -> some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            let isNeutral = abs(points) < 0.05
            let length = isNeutral ? 3 : max(2, half * CGFloat(abs(points) / scale))
            let barTint: Color = if isNeutral {
                MarketTemperatureLevel.mild.tint
            } else if points > 0 {
                MarketTemperatureLevel.hot.tint
            } else {
                MarketTemperatureLevel.freezing.tint
            }
            let barOffset: CGFloat = if isNeutral {
                half - length / 2
            } else if points > 0 {
                half
            } else {
                half - length
            }
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color(.separator))
                    .frame(width: 1)
                    .offset(x: half - 0.5)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(barTint)
                    .frame(width: length, height: 10)
                    .offset(x: barOffset)
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    private func signed(_ points: Double) -> String {
        let value = abs(points) < 0.05 ? 0 : points
        return value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale))
    }
}

struct MarketTemperatureHistoryChart: View {
    @Environment(\.locale) private var locale

    let series: [(date: Date, score: Int)]

    nonisolated static func parseTradingDay(
        _ dateISO: String,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> Date? {
        let parts = dateISO.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        guard let date = calendar.date(from: components) else { return nil }
        let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
        guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else {
            return nil
        }
        return date
    }

    nonisolated static func resolvedSeries(
        from points: [MarketTemperaturePoint],
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> [(date: Date, score: Int)] {
        var byDate: [Date: Int] = [:]
        for point in points {
            guard let date = parseTradingDay(point.dateISO, timeZone: timeZone) else { continue }
            byDate[date] = min(max(point.score, 0), 100)
        }
        return byDate
            .map { (date: $0.key, score: $0.value) }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        Chart {
            if let first = series.first?.date, let last = series.last?.date {
                ForEach([0, 20, 40, 60, 80], id: \.self) { lower in
                    RectangleMark(
                        xStart: .value("Start", first),
                        xEnd: .value("End", last),
                        yStart: .value("Lower", lower),
                        yEnd: .value("Upper", lower + 20)
                    )
                    .foregroundStyle(MarketTemperatureLevel(score: lower).tint.opacity(0.12))
                }
            }
            ForEach(series, id: \.date) { point in
                LineMark(x: .value("Date", point.date), y: .value("Temperature", point.score))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if let last = series.last {
                PointMark(x: .value("Date", last.date), y: .value("Temperature", last.score))
                    .foregroundStyle(Color.primary)
                    .symbolSize(30)
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 20, 40, 60, 80, 100]) { _ in
                AxisGridLine().foregroundStyle(Color(.separator).opacity(0.5))
                AxisValueLabel().font(.caption2.monospacedDigit())
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(locale))
                    .font(.caption2.monospacedDigit())
            }
        }
        .frame(height: 160)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L10n.Markets.temperatureSectionHistory))
        .accessibilityValue(Text(series.last.map {
            L10n.format("markets.temperature.score_a11y_format", locale: locale, $0.score)
        } ?? ""))
    }
}

extension MarketTemperatureLevel {
    var tint: Color {
        switch self {
        case .freezing: AppTheme.ColorToken.temperatureFreezing
        case .cold: AppTheme.ColorToken.temperatureCold
        case .mild: AppTheme.ColorToken.temperatureMild
        case .warm: AppTheme.ColorToken.temperatureWarm
        case .hot: AppTheme.ColorToken.temperatureHot
        }
    }

    var textTint: Color {
        switch self {
        case .freezing: AppTheme.ColorToken.temperatureFreezingText
        case .cold: AppTheme.ColorToken.temperatureColdText
        case .mild: AppTheme.ColorToken.temperatureMildText
        case .warm: AppTheme.ColorToken.temperatureWarmText
        case .hot: AppTheme.ColorToken.temperatureHotText
        }
    }
}

private extension MarketTemperatureLevel {
    var title: LocalizedStringKey {
        switch self {
        case .freezing: L10n.Markets.temperatureLevelFreezing
        case .cold: L10n.Markets.temperatureLevelCold
        case .mild: L10n.Markets.temperatureLevelMild
        case .warm: L10n.Markets.temperatureLevelWarm
        case .hot: L10n.Markets.temperatureLevelHot
        }
    }
}

private extension MarketTemperatureKind {
    var title: LocalizedStringKey {
        switch self {
        case .fear: L10n.Markets.temperatureKindFear
        case .trend: L10n.Markets.temperatureKindTrend
        case .breadth: L10n.Markets.temperatureKindBreadth
        case .flow: L10n.Markets.temperatureKindFlow
        case .options: L10n.Markets.temperatureKindOptions
        case .haven: L10n.Markets.temperatureKindHaven
        }
    }
}

extension MarketTemperatureComponent {
    func figure(locale: Locale) -> String? {
        guard let rawValue = value, rawValue.isFinite else { return nil }
        let rounded2 = abs(rawValue) < 0.005 ? 0 : rawValue
        let rounded1 = abs(rawValue) < 0.05 ? 0 : rawValue
        let plain = rounded2.formatted(.number.precision(.fractionLength(2)).locale(locale))
        let signed = rounded2.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always()).locale(locale))
        switch kind {
        case .fear:
            return usesRealizedVolatility
                ? L10n.format("markets.temperature.value_realized_vol_format", locale: locale, plain + "%")
                : L10n.format("markets.temperature.value_vix_format", locale: locale, plain)
        case .trend:
            return L10n.format("markets.temperature.value_trend_format", locale: locale, signed + "%")
        case .breadth:
            let share = rounded1.formatted(.number.precision(.fractionLength(1)).locale(locale))
            return L10n.format("markets.temperature.value_breadth_format", locale: locale, share + "%")
        case .flow:
            return L10n.format("markets.temperature.value_flow_format", locale: locale, signed + "%")
        case .options:
            return L10n.format("markets.temperature.value_options_format", locale: locale, plain)
        case .haven:
            return L10n.format("markets.temperature.value_haven_format", locale: locale, signed)
        }
    }
}
