import SwiftUI

struct SignalHistoryCard: View {
    let signal: SymbolSignal
    let locale: Locale
    let onSelect: (SignalInterval) -> Void

    private static let maxVisibleIntervals = 12

    var body: some View {
        let intervals = SignalInterval.intervals(from: signal.history)
        if !intervals.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header(intervals)
                ForEach(Array(intervals.prefix(Self.maxVisibleIntervals).enumerated()), id: \.element.id) { index, interval in
                    if index > 0 { AppSheetDivider() }
                    Button {
                        onSelect(interval)
                    } label: {
                        SignalIntervalRow(interval: interval, isWeekly: signal.isWeekly, locale: locale)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 2)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
    }

    private func header(_ intervals: [SignalInterval]) -> some View {
        let closed = intervals.filter { !$0.isOngoing }
        let profitable = closed.filter { ($0.returnFraction ?? 0) > 0 }
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(L10n.Signals.text("history", locale: locale))
                .font(AppTypography.sectionHeader)
            Spacer(minLength: 0)
            if !closed.isEmpty {
                Text(L10n.Signals.format("interval.stats", locale: locale, closed.count, profitable.count))
                    .font(AppTypography.detail)
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.secondary)
    }
}

private struct SignalIntervalRow: View {
    let interval: SignalInterval
    let isWeekly: Bool
    let locale: Locale

    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 28
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 68

    private let dotSize: CGFloat = 9

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(SignalIntervalText.direction(interval.direction, locale: locale))
                    .font(AppTypography.rowTitle.weight(.semibold))
                Text(SignalIntervalText.duration(interval, isWeekly: isWeekly, locale: locale))
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let value = interval.returnFraction {
                    Text(SignalStyle.signedReturn(value))
                        .font(AppTypography.rowValue)
                        .foregroundStyle(SignalStyle.returnTint(value))
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                rail
                VStack(spacing: 0) {
                    point(
                        label: L10n.Signals.action(interval.direction.entryAction, locale: locale),
                        date: SignalStyle.date(interval.entryDate, locale: locale),
                        price: interval.entryPrice
                    )
                    point(
                        label: SignalIntervalText.exitLabel(interval, locale: locale),
                        date: interval.exitDate.map { SignalStyle.date($0, locale: locale) } ?? "",
                        price: interval.exitPrice
                    )
                }
            }
        }
        .monospacedDigit()
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var rail: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(SignalStyle.tint(interval.direction.entryAction))
                .frame(width: dotSize, height: dotSize)
            Rectangle()
                .fill(Color(.separator))
                .frame(width: 1.5, height: max(rowHeight - dotSize, 0))
            if interval.isOngoing {
                Circle()
                    .strokeBorder(.secondary, lineWidth: 1.5)
                    .frame(width: dotSize, height: dotSize)
            } else {
                Circle()
                    .fill(SignalStyle.tint(interval.direction.exitAction))
                    .frame(width: dotSize, height: dotSize)
            }
        }
        .accessibilityHidden(true)
    }

    private func point(label: String, date: String, price: Decimal) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .frame(width: labelWidth, alignment: .leading)
            Text(date)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(SignalStyle.price(price))
        }
        .font(AppTypography.rowMeta)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(height: rowHeight)
    }
}

enum SignalIntervalText {
    static func direction(_ direction: SignalDirection, locale: Locale) -> String {
        L10n.Signals.text("interval.\(direction.rawValue)", locale: locale)
    }

    static func duration(_ interval: SignalInterval, isWeekly: Bool, locale: Locale) -> String {
        if interval.isOngoing {
            return L10n.Signals.text("history.ongoing", locale: locale)
        }
        return L10n.Signals.format(isWeekly ? "history.weeks" : "history.days", locale: locale, interval.bars)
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
