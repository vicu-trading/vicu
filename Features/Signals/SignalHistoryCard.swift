import SwiftUI

struct SignalHistoryCard: View {
    let signal: SymbolSignal
    let locale: Locale
    let onSelect: (SignalInterval) -> Void

    private static let maxVisibleIntervals = 12

    var body: some View {
        let closed = SignalInterval.intervals(from: signal.history).filter { !$0.isOngoing }
        if !closed.isEmpty {
            let visible = Array(closed.prefix(Self.maxVisibleIntervals))
            let largestReturn = visible.compactMap(\.returnFraction).map { abs($0) }.max() ?? 0
            let showsDirection = visible.contains { $0.direction == .short }

            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.Signals.text("history", locale: locale))
                    .font(AppTypography.sectionHeader)
                    .foregroundStyle(.secondary)
                SignalMetricGrid(metrics: metrics(closed))
                VStack(spacing: 0) {
                    ForEach(visible) { interval in
                        AppSheetDivider()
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
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
    }

    private func metrics(_ closed: [SignalInterval]) -> [SignalMetric] {
        let profitable = closed.filter { ($0.returnFraction ?? 0) > 0 }
        var result = [
            SignalMetric(
                title: L10n.Signals.text("stats.closed", locale: locale),
                value: L10n.Signals.format("stats.count", locale: locale, closed.count)
            ),
            SignalMetric(
                title: L10n.Signals.text("stats.profitable", locale: locale),
                value: L10n.Signals.format("stats.count", locale: locale, profitable.count)
            )
        ]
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

private struct SignalIntervalRow: View {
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
                    Text(detail)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                    if let value = interval.returnFraction {
                        Text(SignalStyle.signedReturn(value))
                            .font(AppTypography.rowValue)
                            .foregroundStyle(SignalStyle.returnTint(value))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(dateRangeText)
                        .font(AppTypography.rowMeta)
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
                    .foregroundStyle(SignalStyle.returnTint(value))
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

    private var dateRangeText: String {
        SignalStyle.dateRange(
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
