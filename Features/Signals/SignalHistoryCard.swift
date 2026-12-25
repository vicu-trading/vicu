import SwiftUI

struct SignalHistoryCard: View {
    @Environment(\.marketColors) private var market
    let signal: SymbolSignal
    let locale: Locale
    let onSelect: (SignalInterval) -> Void

    @State private var toggledYears: Set<Int> = []

    var body: some View {
        let closed = SignalInterval.intervals(from: signal.history).filter { !$0.isOngoing }
        if !closed.isEmpty {
            let groups = SignalHistoryYear.grouping(closed)
            let largestReturn = groups
                .filter { isExpanded($0.year).wrappedValue }
                .flatMap(\.intervals)
                .compactMap(\.returnFraction)
                .map { abs($0) }
                .max() ?? 0
            let showsDirection = closed.contains { $0.direction == .short }

            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.Signals.text("history", locale: locale))
                    .font(AppTypography.sectionHeader)
                    .foregroundStyle(.secondary)
                SignalMetricGrid(metrics: metrics(closed))
                VStack(spacing: 0) {
                    ForEach(groups) { group in
                        AppSheetDivider()
                        DisclosureGroup(isExpanded: isExpanded(group.year)) {
                            VStack(spacing: 0) {
                                ForEach(group.intervals) { interval in
                                    if interval.id != group.intervals.first?.id {
                                        AppSheetDivider()
                                    }
                                    Button {
                                        onSelect(interval)
                                    } label: {
                                        SignalIntervalRow(
                                            interval: interval,
                                            isWeekly: signal.isWeekly,
                                            showsDirection: showsDirection,
                                            largestReturn: largestReturn,
                                            locale: locale
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.bottom, 8)
                        } label: {
                            yearLabel(group)
                        }
                        .disclosureGroupStyle(SignalDisclosureStyle(locale: locale))
                    }
                }
            }
            .appFeedback(.selection, trigger: toggledYears)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
    }

    private func isExpanded(_ year: Int) -> Binding<Bool> {
        let isCurrent = year == SignalHistoryYear.current
        return Binding(
            get: { isCurrent != toggledYears.contains(year) },
            set: { expanded in
                if expanded == isCurrent {
                    toggledYears.remove(year)
                } else {
                    toggledYears.insert(year)
                }
            }
        )
    }

    private func yearLabel(_ group: SignalHistoryYear) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(group.title(locale: locale))
                .font(AppTypography.rowMeta.weight(.medium))
            Text(L10n.Signals.format("history.count", locale: locale, group.intervals.count))
                .font(AppTypography.detail)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let total = SignalInterval.compoundedReturn(group.intervals) {
                Text(SignalStyle.signedReturn(total))
                    .font(AppTypography.rowMeta.weight(.medium))
                    .foregroundStyle(SignalStyle.returnTint(market, total))
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func metrics(_ closed: [SignalInterval]) -> [SignalMetric] {
        let profitable = closed.filter { ($0.returnFraction ?? 0) > 0 }
        var result: [SignalMetric] = []
        if let total = SignalInterval.compoundedReturn(closed) {
            result.append(SignalMetric(
                title: L10n.Signals.text("stats.total_return", locale: locale),
                value: SignalStyle.signedReturn(total),
                tint: SignalStyle.returnTint(market, total)
            ))
        }
        result.append(SignalMetric(
            title: L10n.Signals.text("stats.profitable", locale: locale),
            value: L10n.Signals.format("stats.ratio", locale: locale, profitable.count, closed.count)
        ))
        if signal.averageBars > 0 {
            result.append(SignalMetric(
                title: L10n.Signals.text("stats.average", locale: locale),
                value: L10n.Signals.format(
                    signal.isWeekly ? "history.weeks" : "history.days",
                    locale: locale,
                    signal.averageBars
                )
            ))
        }
        return result
    }
}

struct SignalHistoryYear: Identifiable, Equatable {
    let year: Int
    let intervals: [SignalInterval]

    var id: Int { year }

    static var current: Int {
        year(of: SignalDateParser.day(of: .now))
    }

    static func grouping(_ intervals: [SignalInterval]) -> [SignalHistoryYear] {
        Dictionary(grouping: intervals) { year(of: $0.exitDate ?? $0.entryDate) }
        .map { SignalHistoryYear(year: $0.key, intervals: $0.value) }
        .sorted { $0.year > $1.year }
    }

    func title(locale: Locale) -> String {
        guard let date = SignalDateParser.parse("\(year)-07-01") else {
            return String(year)
        }
        var style = Date.FormatStyle.dateTime.year().locale(locale)
        style.timeZone = SignalDateParser.timeZone
        return date.formatted(style)
    }

    private static func year(of iso: String) -> Int {
        Int(iso.prefix(4)) ?? 0
    }
}

private struct SignalIntervalRow: View {
    @Environment(\.marketColors) private var market
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let interval: SignalInterval
    let isWeekly: Bool
    let showsDirection: Bool
    let largestReturn: Decimal
    let locale: Locale

    private static let barWidth: CGFloat = 60

    var body: some View {
        HStack(spacing: 8) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(dateRangeText)
                        .font(AppTypography.rowMeta)
                        .accessibilityLabel(spokenDateRange)
                    Text(detail)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                    if let value = interval.returnFraction {
                        Text(SignalStyle.signedReturn(value))
                            .font(AppTypography.rowValue)
                            .foregroundStyle(SignalStyle.returnTint(market, value))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(dateRangeText)
                        .font(AppTypography.rowMeta)
                        .accessibilityLabel(spokenDateRange)
                    Text(detail)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)

                if let value = interval.returnFraction {
                    VStack(alignment: .trailing, spacing: 5) {
                        Text(SignalStyle.signedReturn(value))
                            .font(AppTypography.rowValue)
                            .fixedSize()
                        Capsule()
                            .frame(width: barLength(value), height: 4)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(SignalStyle.returnTint(market, value))
                    .frame(minWidth: Self.barWidth, alignment: .trailing)
                }
            }

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .monospacedDigit()
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var spokenDateRange: String {
        SignalStyle.dateRange(
            from: interval.entryDate,
            to: interval.exitDate ?? interval.entryDate,
            locale: locale
        )
    }

    private var dateRangeText: String {
        SignalIntervalText.compactDateRange(
            from: interval.entryDate,
            to: interval.exitDate ?? interval.entryDate,
            locale: locale
        )
    }

    private var detail: String {
        var parts: [String] = []
        if showsDirection {
            parts.append(SignalIntervalText.direction(interval.direction, locale: locale))
        }
        if interval.entryPrice > 0, interval.exitPrice > 0 {
            parts.append(L10n.Signals.format(
                "history.prices",
                locale: locale,
                SignalStyle.price(interval.entryPrice),
                SignalStyle.price(interval.exitPrice)
            ))
        }
        parts.append(SignalIntervalText.duration(interval, isWeekly: isWeekly, locale: locale))
        if interval.isStoppedOut {
            parts.append(L10n.Signals.text("history.stopped", locale: locale))
        }
        return parts.joined(separator: L10n.Signals.text("list_separator", locale: locale))
    }

    private func barLength(_ value: Decimal) -> CGFloat {
        guard largestReturn > 0 else { return 3 }
        let ratio = NSDecimalNumber(decimal: abs(value) / largestReturn).doubleValue
        return max(CGFloat(ratio) * Self.barWidth, 3)
    }
}

enum SignalIntervalText {
    static func compactDateRange(from start: String, to end: String, locale: Locale) -> String {
        let endText = compactDate(end, showsYear: false, locale: locale)
        guard start != end else { return endText }
        let crossesYear = start.prefix(4) != end.prefix(4)
        return "\(compactDate(start, showsYear: crossesYear, locale: locale)) – \(endText)"
    }

    private static func compactDate(_ iso: String, showsYear: Bool, locale: Locale) -> String {
        guard let date = SignalDateParser.parse(iso) else { return iso }
        var style = Date.FormatStyle.dateTime.locale(locale)
        if locale.language.languageCode == .chinese {
            style = style.month(.twoDigits).day(.twoDigits)
        } else {
            style = style.month(.abbreviated).day()
        }
        if showsYear {
            style = style.year()
        }
        style.timeZone = SignalDateParser.timeZone
        return date.formatted(style)
    }

    static func direction(_ direction: SignalDirection, locale: Locale) -> String {
        L10n.Signals.text("interval.\(direction.rawValue)", locale: locale)
    }

    static func duration(_ interval: SignalInterval, isWeekly: Bool, locale: Locale) -> String {
        L10n.Signals.format(isWeekly ? "history.weeks" : "history.days", locale: locale, interval.bars)
    }

    static func exitLabel(_ interval: SignalInterval, locale: Locale) -> String {
        if interval.isOngoing {
            return L10n.Signals.text("interval.last_price", locale: locale)
        }
        if interval.isStoppedOut {
            return L10n.Signals.text("interval.stop_sell", locale: locale)
        }
        return L10n.Signals.action(interval.direction.exitAction, locale: locale)
    }
}
