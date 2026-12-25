import SwiftUI

struct HomeHeroView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    var showsInitialSkeleton = false

    @State private var chartMode: PortfolioChartMode = .value
    @State private var chartSelection: PortfolioChartSelection?
    @State private var isChartScrubbing = false

    private var isLoadingPortfolioChart: Bool {
        app.portfolio.isLoadingHistory || (!app.portfolio.hasLoadedHistory && app.portfolio.isRefreshing)
    }

    private var chartReferenceNow: Date {
        if let updatedAt = app.portfolio.historyUpdatedAtByRange[app.portfolio.historyRange] {
            return updatedAt
        }
        let minuteBucket = floor(Date().timeIntervalSince1970 / 60.0) * 60.0
        return Date(timeIntervalSince1970: minuteBucket)
    }

    private func computeNormalizedHistory(now: Date) -> [NormalizedPortfolioHistoryPoint] {
        PortfolioEquitySeriesNormalizer.normalize(
            history: app.portfolio.displayedHistory(for: app.portfolio.historyRange),
            account: app.portfolio.account,
            range: app.portfolio.historyRange,
            isDailySeries: app.isDailyPortfolioHistory,
            now: now
        )
    }

    private func portfolioValue(from history: [NormalizedPortfolioHistoryPoint]) -> Double? {
        PortfolioEquitySeriesNormalizer.liveAccountEquity(from: app.portfolio.account) ??
        history.last?.equity
    }

    private func rangeChange(from history: [NormalizedPortfolioHistoryPoint]) -> PortfolioRangeChange {
        guard let latest = history.last else {
            return PortfolioRangeChange(amount: nil, percent: nil)
        }
        return PortfolioRangeChange(
            amount: latest.profitLoss,
            percent: PortfolioPerformanceSeries.ratio(for: latest)
        )
    }

    private func displayedPortfolioValue(from history: [NormalizedPortfolioHistoryPoint]) -> Double? {
        if let selectedValue = chartSelection?.point.value {
            return selectedValue
        }
        return portfolioValue(from: history)
    }

    private func displayedPerformancePercent(resolvedChange: PortfolioRangeChange) -> Double? {
        if let selectedValue = chartSelection?.point.value {
            return selectedValue
        }
        return resolvedChange.percent
    }

    private func displayedRangeChange(resolvedChange: PortfolioRangeChange) -> PortfolioRangeChange {
        guard let chartSelection else {
            return resolvedChange
        }

        return PortfolioRangeChange(
            amount: chartSelection.point.profitLoss,
            percent: chartSelection.point.profitLossPercent
        )
    }

    private func changeColor(for change: PortfolioRangeChange) -> Color {
        if let amount = change.amount {
            return amount >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        }
        if let percent = change.percent {
            return percent >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        }
        return .secondary
    }

    private func performanceColor(for percent: Double?) -> Color {
        guard let percent else {
            return .secondary
        }
        return percent >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    var body: some View {
        Group {
            if showsInitialSkeleton {
                HomeHeroSkeleton()
            } else {
                content
            }
        }
        .onChange(of: chartMode) { _, _ in
            clearChartSelection()
        }
        .onChange(of: app.portfolio.historyRange) { _, _ in
            clearChartSelection()
        }
        .onChange(of: app.portfolio.historyServerErrorNoticeID) { _, _ in
            toastCenter.showErrorMessage(
                L10n.Home.portfolioHistoryServiceUnavailableToast(locale: app.appLanguage.locale)
            )
        }
    }

    private var content: some View {
        let referenceNow = chartReferenceNow
        let normalized = computeNormalizedHistory(now: referenceNow)
        let resolvedChange = rangeChange(from: normalized)
        let displayedChange = displayedRangeChange(resolvedChange: resolvedChange)

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                switch chartMode {
                case .value:
                    let heroValue = displayedPortfolioValue(from: normalized)

                    AppPriceText(
                        heroValue,
                        font: AppTypography.heroValue,
                        minimumScaleFactor: 0.82,
                        isAnimated: true,
                        animationDuration: chartSelection == nil ? 0.18 : 0.08,
                        notation: .compact,
                        usesCompactFormatting: false
                    )
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 8) {
                        Text(AppFormatter.signedCompactMoney(displayedChange.amount))
                        Text("(\(AppFormatter.signedPercent(displayedChange.percent)))")
                        Text(app.portfolio.historyRange.title)
                            .foregroundStyle(.secondary)
                            .opacity(chartSelection == nil ? 1 : 0)
                    }
                    .font(AppTypography.heroDelta)
                    .foregroundStyle(changeColor(for: displayedChange))

                case .performance:
                    let heroPercent = displayedPerformancePercent(resolvedChange: displayedChange)

                    Text(AppFormatter.signedPercent(heroPercent))
                        .font(AppTypography.heroValue)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .foregroundStyle(performanceColor(for: heroPercent))
                        .contentTransition(.numericText(value: heroPercent ?? 0))
                        .animation(.snappy(duration: chartSelection == nil ? 0.18 : 0.08), value: heroPercent)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(app.portfolio.historyRange.title)
                        .font(AppTypography.heroDelta)
                        .foregroundStyle(.secondary)
                        .opacity(chartSelection == nil ? 1 : 0)
                }
            }

            PortfolioChartView(
                mode: chartMode,
                history: normalized,
                referenceNow: referenceNow,
                selection: $chartSelection,
                isScrubbing: $isChartScrubbing
            )

            ZStack {
                HStack(spacing: 8) {
                    PortfolioRangePicker()
                        .frame(maxWidth: .infinity)

                    PortfolioChartModePicker(selection: $chartMode)
                }
                .opacity(isChartScrubbing ? 0 : 1)
                .allowsHitTesting(!isChartScrubbing)

                if isChartScrubbing {
                    let ticks = PortfolioChartTimeline.axisLabels(
                        for: app.portfolio.historyRange,
                        dates: normalized.map(\.date),
                        isDailySeries: app.isDailyPortfolioHistory,
                        now: referenceNow,
                        locale: app.appLanguage.locale
                    )
                    if !ticks.isEmpty {
                        FinancialChartTimeAxisStrip(labels: ticks)
                            .transition(.opacity)
                    }
                }
            }
            .animation(.easeOut(duration: 0.16), value: isChartScrubbing)
        }
        .padding(.top, 4)
    }

    private func clearChartSelection() {
        chartSelection = nil
        isChartScrubbing = false
    }
}

private struct PortfolioRangeChange: Equatable {
    let amount: Double?
    let percent: Double?
}

enum PortfolioChartMode: String, CaseIterable, Identifiable {
    case value
    case performance

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .value:
            AppIcon.Portfolio.modeValue
        case .performance:
            AppIcon.Portfolio.modePerformance
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .value:
            L10n.Portfolio.modeValue
        case .performance:
            L10n.Portfolio.modePerformance
        }
    }
}

enum PortfolioPerformanceSeries {
    static func ratio(for point: NormalizedPortfolioHistoryPoint) -> Double? {
        let roundedAway = point.profitLossPercent == 0 && (point.profitLoss ?? 0) != 0
        if let pct = point.profitLossPercent, pct.isFinite, !roundedAway {
            return pct
        }
        guard let pl = point.profitLoss, pl.isFinite else {
            return nil
        }
        let impliedBase = point.equity - pl
        if impliedBase > 0.01 {
            return pl / impliedBase
        }
        if abs(pl) <= 1e-9 {
            return 0
        }
        return nil
    }
}

private struct PortfolioChartView: View {
    @Environment(AppModel.self) private var app
    let mode: PortfolioChartMode
    let history: [NormalizedPortfolioHistoryPoint]
    let referenceNow: Date
    @Binding var selection: PortfolioChartSelection?
    @Binding var isScrubbing: Bool
    @State private var chartSelection: FinancialChartSelection?
    @State private var seriesCache = PortfolioChartSeriesCache()

    var body: some View {
        let range = app.portfolio.historyRange
        let prepared = seriesCache.resolve(
            history: history,
            mode: mode,
            range: range,
            referenceNow: referenceNow
        )
        let points = prepared.points
        let isLoadingPortfolioChart = app.portfolio.isLoadingHistory || (!app.portfolio.hasLoadedHistory && app.portfolio.isRefreshing)

        Group {
            if points.count < 2 && !isLoadingPortfolioChart {
                unavailableContent(range: range, hasSinglePoint: points.count == 1)
                    .frame(maxWidth: .infinity, minHeight: Self.chartHeight)
            } else {
                chart(prepared: prepared, range: range, isLoading: isLoadingPortfolioChart)
                    .frame(height: Self.chartHeight)
            }
        }
        .onChange(of: chartSelection) { _, next in
            guard let next else {
                if selection != nil {
                    selection = nil
                }
                return
            }

            let matchingPoint: PortfolioChartPoint? = {
                if points.indices.contains(next.index), points[next.index].date == next.point.date {
                    return points[next.index]
                }
                return points.first(where: { $0.date == next.point.date })
            }()
            guard let matchingPoint else {
                return
            }

            selection = PortfolioChartSelection(point: matchingPoint)
        }
        .onChange(of: mode) { _, _ in
            clearSelection()
        }
        .onChange(of: app.portfolio.historyRange) { _, _ in
            clearSelection()
        }
    }

    private static let chartHeight: CGFloat = 216

    @ViewBuilder
    private func unavailableContent(range: PortfolioHistoryRange, hasSinglePoint: Bool) -> some View {
        if let historyError = app.portfolio.historyError(for: range) {
            ContentUnavailableView {
                Label(L10n.Home.portfolioHistoryErrorTitle, systemImage: "exclamationmark.triangle")
            } description: {
                Text(historyError)
            } actions: {
                Button(L10n.Common.retry) {
                    Task {
                        await app.refreshPortfolioHistory(for: range, forceRefresh: true, isUserInitiated: true)
                    }
                }
                .buttonStyle(.bordered)
            }
        } else if hasSinglePoint {
            ContentUnavailableView {
                Label(L10n.Home.portfolioHistoryEmptyTitle, systemImage: AppIcon.Portfolio.history)
            } description: {
                Text(L10n.Home.portfolioHistoryEmptyDescription)
            } actions: {
                Button(L10n.Common.retry) {
                    Task {
                        await app.refreshPortfolioHistory(for: range, forceRefresh: true, isUserInitiated: true)
                    }
                }
                .buttonStyle(.bordered)
            }
        } else {
            ContentUnavailableView(
                L10n.Home.portfolioHistoryEmptyTitle,
                systemImage: AppIcon.Portfolio.history,
                description: Text(L10n.Home.portfolioHistoryEmptyDescription)
            )
        }
    }

    private func chart(
        prepared: PortfolioChartPreparedData,
        range: PortfolioHistoryRange,
        isLoading: Bool
    ) -> some View {
        let style = FinancialChartStyle(
            lineColor: prepared.tint,
            positiveColor: AppTheme.ColorToken.positive,
            negativeColor: AppTheme.ColorToken.negative,
            areaFillStyle: .dotMatrix(spacing: 4.5, dotDiameter: 1.5),
            areaTopOpacity: 0.18,
            areaBottomOpacity: 0.0,
            lineWidth: 2.0,
            glowRadius: 5.0,
            glowOpacity: 0.42,
            referenceLineColor: Color(.tertiaryLabel).opacity(0.42),
            crosshairColor: Color(.tertiaryLabel).opacity(0.85),
            showsGrid: false,
            showsVolume: false,
            showsEndpointPulse: false,
            interpolation: .monotone
        )
        let locale = app.appLanguage.locale
        let isDailySeries = app.isDailyPortfolioHistory

        return FinancialChartView(
            series: prepared.series,
            style: style,
            insets: .compact,
            isLoading: isLoading,
            transitionKey: "\(range.rawValue)-\(mode.rawValue)",
            selection: $chartSelection,
            isScrubbing: $isScrubbing
        ) { point in
            PortfolioChartDateLabelFormatter.string(
                from: point.date,
                range: range,
                isDailySeries: isDailySeries,
                locale: locale
            )
        }
        .accessibilityLabel(
            mode == .value
                ? L10n.Portfolio.chartAccessibility
                : L10n.Portfolio.performanceChartAccessibility
        )
    }

    private func clearSelection() {
        chartSelection = nil
        selection = nil
        isScrubbing = false
    }
}

private struct PortfolioChartPreparedData {
    let points: [PortfolioChartPoint]
    let series: FinancialChartSeries
    let tint: Color
}

@MainActor
private final class PortfolioChartSeriesCache {
    private struct CacheKey: Equatable {
        let mode: PortfolioChartMode
        let range: PortfolioHistoryRange
        let referenceTimestamp: TimeInterval
        let count: Int
        let firstTimestamp: TimeInterval?
        let lastTimestamp: TimeInterval?
        let lastEquity: Double?
        let lastPerformanceRatio: Double?
        let checksum: Int
    }

    private var lastKey: CacheKey?
    private var lastValue: PortfolioChartPreparedData?

    func resolve(
        history: [NormalizedPortfolioHistoryPoint],
        mode: PortfolioChartMode,
        range: PortfolioHistoryRange,
        referenceNow: Date
    ) -> PortfolioChartPreparedData {
        var hasher = Hasher()
        hasher.combine(history.count)
        for point in history {
            hasher.combine(point.date.timeIntervalSince1970)
            switch mode {
            case .value:
                hasher.combine(point.equity)
            case .performance:
                hasher.combine(PortfolioPerformanceSeries.ratio(for: point))
            }
        }
        let key = CacheKey(
            mode: mode,
            range: range,
            referenceTimestamp: referenceNow.timeIntervalSince1970,
            count: history.count,
            firstTimestamp: history.first?.date.timeIntervalSince1970,
            lastTimestamp: history.last?.date.timeIntervalSince1970,
            lastEquity: history.last?.equity,
            lastPerformanceRatio: history.last.flatMap(PortfolioPerformanceSeries.ratio(for:)),
            checksum: hasher.finalize()
        )
        if let lastKey, lastKey == key, let lastValue {
            return lastValue
        }

        var points: [PortfolioChartPoint] = []
        var financialPoints: [FinancialChartPoint] = []
        var dates: [Date] = []
        points.reserveCapacity(history.count)
        financialPoints.reserveCapacity(history.count)
        dates.reserveCapacity(history.count)

        for point in history {
            let resolvedPercent = PortfolioPerformanceSeries.ratio(for: point)
            let value: Double?
            switch mode {
            case .value:
                value = point.equity
            case .performance:
                value = resolvedPercent
            }

            guard let value, value.isFinite else {
                continue
            }

            let xPosition = point.date.timeIntervalSince1970
            points.append(
                PortfolioChartPoint(
                    date: point.date,
                    xPosition: xPosition,
                    value: value,
                    profitLoss: point.profitLoss,
                    profitLossPercent: resolvedPercent
                )
            )
            financialPoints.append(
                FinancialChartPoint(date: point.date, x: xPosition, value: value)
            )
            dates.append(point.date)
        }

        let baselinePolicy: FinancialChartBaselinePolicy = mode == .performance
            ? .softInclude(value: 0, maxExpansionRatio: 0.60, showsReferenceLine: true)
            : .none
        let scaleConfig: FinancialChartYScaleConfig = mode == .performance
            ? .portfolioPerformance
            : .portfolioEquity
        let xDomain = PortfolioChartTimeline.xDomain(for: range, dates: dates, now: referenceNow)
        let series = FinancialChartSeries(
            kind: .area,
            points: financialPoints,
            xDomain: xDomain,
            baselinePolicy: baselinePolicy,
            yScaleConfig: scaleConfig,
            allowsZoomAndPan: false
        )
        let periodDelta: Double = if mode == .performance {
            points.last?.value ?? 0
        } else if let pnl = points.last?.profitLoss, pnl.isFinite {
            pnl
        } else if let first = points.first?.value, let last = points.last?.value {
            last - first
        } else {
            0
        }
        let tint: Color = periodDelta >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative

        let prepared = PortfolioChartPreparedData(points: points, series: series, tint: tint)
        lastKey = key
        lastValue = prepared
        return prepared
    }
}

private struct PortfolioChartPoint: Identifiable, Equatable {
    let date: Date
    let xPosition: Double
    let value: Double
    let profitLoss: Double?
    let profitLossPercent: Double?

    var id: Date { date }
}

private struct PortfolioChartSelection: Equatable {
    let point: PortfolioChartPoint
}

private enum PortfolioChartDateLabelFormatter {
    private static let cache = LockedPortfolioChartDateFormatterCache()

    static func string(
        from date: Date,
        range: PortfolioHistoryRange,
        isDailySeries: Bool = false,
        locale: Locale
    ) -> String {
        cache.string(from: date, range: range, isDailySeries: isDailySeries, locale: locale)
    }
}

private final class LockedPortfolioChartDateFormatterCache: @unchecked Sendable {
    private struct Key: Hashable {
        let range: PortfolioHistoryRange
        let isDailySeries: Bool
        let localeIdentifier: String
        let timeZoneIdentifier: String
    }

    private let lock = NSLock()
    private var formatters: [Key: DateFormatter] = [:]

    func string(
        from date: Date,
        range: PortfolioHistoryRange,
        isDailySeries: Bool,
        locale: Locale
    ) -> String {
        let resolvedLocale = AppLocale.resolvedLocale(for: locale)
        let effectiveDaily1W = range == .oneWeek && isDailySeries
        let timeZone: TimeZone = switch range {
        case .oneDay:
            .current
        case .oneWeek:
            effectiveDaily1W ? PortfolioHistoryRange.newYorkTimeZone : .current
        case .oneMonth, .threeMonths, .oneYear, .yearToDate:
            PortfolioHistoryRange.newYorkTimeZone
        }
        let key = Key(
            range: range,
            isDailySeries: isDailySeries,
            localeIdentifier: resolvedLocale.identifier,
            timeZoneIdentifier: timeZone.identifier
        )

        lock.lock()
        defer { lock.unlock() }

        let formatter: DateFormatter
        if let cached = formatters[key] {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.locale = resolvedLocale
            created.timeZone = timeZone
            switch range {
            case .oneDay:
                created.setLocalizedDateFormatFromTemplate("yMdHm")
            case .oneWeek:
                created.setLocalizedDateFormatFromTemplate(effectiveDaily1W ? "yMMMd" : "MMMdHm")
            case .oneMonth, .threeMonths, .oneYear, .yearToDate:
                created.setLocalizedDateFormatFromTemplate("yMMMd")
            }
            formatters[key] = created
            formatter = created
        }

        return formatter.string(from: date)
    }
}

private struct PortfolioRangePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        AppRangePicker(
            options: app.availablePortfolioHistoryRanges,
            selection: app.portfolio.historyRange,
            layout: .compact,
            isDisabled: false,
            title: \.title,
            accessibilityLabel: { range in
                L10n.PortfolioRange.accessibility(title: range.title, locale: locale)
            }
        ) { range in
            Task {
                await app.selectPortfolioHistoryRange(range)
            }
        }
    }
}

private struct PortfolioChartModePicker: View {
    @Binding var selection: PortfolioChartMode

    var body: some View {
        Menu {
            Picker(L10n.Portfolio.modePickerAccessibility, selection: $selection) {
                ForEach(PortfolioChartMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.icon)
                        .tag(mode)
                }
            }
        } label: {
            Image(systemName: selection.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 30)
                .contentShape(Capsule())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .modifier(PortfolioChartModeButtonStyle())
        .appFeedback(.selection, trigger: selection)
        .accessibilityLabel(L10n.Portfolio.modePickerAccessibility)
    }
}

private struct PortfolioChartModeButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(Color.white.opacity(0.08)).interactive(),
                    in: .capsule
                )
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(Color(.separator).opacity(0.12))
                }
        }
    }
}
