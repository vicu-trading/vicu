import SwiftUI

struct MarketCardRows: View {
    let notice: AppNotice?
    let events: [MarketCalendarEvent]
    let now: Date

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var presentedNotice: AppNotice?
    @State private var presentedEvent: MarketCalendarEvent?

    var body: some View {
        VStack(spacing: 0) {
            if let notice {
                Divider()
                Button {
                    presentedNotice = notice
                } label: {
                    row(title: notice.title.text(locale: locale), time: nil) {
                        NoticeIcon(severity: notice.severity)
                    }
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .accessibilityIdentifier("notice.markets")
            }

            ForEach(events) { event in
                Divider()
                Button {
                    presentedEvent = event
                } label: {
                    row(title: event.title(locale: locale), time: event.shortTime(now: now, locale: locale)) {
                        Image(systemName: "calendar")
                            .foregroundStyle(AppTheme.ColorToken.icon)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .accessibilityIdentifier("markets.calendar.\(event.id)")
            }
        }
        .noticeDetail($presentedNotice)
        .onChange(of: events) { _, updated in
            if let presentedEvent, !updated.contains(presentedEvent) { self.presentedEvent = nil }
        }
        .sheet(item: $presentedEvent) { MarketCalendarSheet(event: $0) }
    }

    private func row(title: String, time: String?, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 10) {
            icon()
                .font(.body)
                .frame(minWidth: 20)

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(verbatim: title)
                    .font(AppTypography.control)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : (time == nil ? 1 : 2))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let time {
                    Text(verbatim: time)
                        .font(AppTypography.rowMeta)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .layoutPriority(1)
                }
            }

            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct MarketCalendarSheet: View {
    let event: MarketCalendarEvent

    @Environment(\.locale) private var locale

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Markets.calendarTitle,
            minHeight: 260,
            fallbackHeight: 320,
            allowsLargeDetent: true
        ) {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: event.title(locale: locale))
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                AppSheetInfoCard(items: items)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    private var items: [AppSheetInfoItem] {
        let times: [(LocalizedStringKey, Date?)] = [
            (L10n.Markets.calendarLastClose, event.previousClose),
            (L10n.Markets.calendarNextOpen, event.reopensAt),
            (L10n.Markets.calendarClose, event.closesAt),
            (L10n.Markets.calendarAfterHoursEnd, event.afterHoursEnd)
        ]
        return [AppSheetInfoItem(title: L10n.Markets.calendarDate, value: event.marketDate(locale: locale))]
            + times.compactMap { title, date in
                date.map {
                    let value = $0.formatted(.dateTime.month(.abbreviated).day().hour().minute().timeZone(.specificName(.short)).locale(locale))
                    return AppSheetInfoItem(title: title, value: value)
                }
            }
    }
}

private extension MarketCalendarEvent {
    func title(locale: Locale) -> String {
        L10n.string(titleKey, locale: locale)
    }

    func marketDate(locale: Locale) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().weekday(.abbreviated).locale(locale)
        style.timeZone = SignalDateParser.timeZone
        if !Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) { style = style.year() }
        return date.formatted(style)
    }

    func shortTime(now: Date, locale: Locale) -> String {
        if let closesAt {
            guard let relativeDay = Self.relativeDay(of: closesAt, now: now, locale: locale) else {
                return closesAt.noticeTime(locale: locale)
            }
            let time = closesAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
            return "\(relativeDay) \(time)"
        }

        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        let parts = local.dateComponents([.year, .month, .day], from: now)
        var exchange = local
        exchange.timeZone = SignalDateParser.timeZone
        guard exchange.dateComponents([.year, .month, .day], from: now) == parts,
              let localDate = local.date(from: exchange.dateComponents([.year, .month, .day], from: date)),
              let relativeDay = Self.relativeDay(of: localDate, now: now, locale: locale) else {
            return marketDate(locale: locale)
        }
        return relativeDay
    }

    private static func relativeDay(of date: Date, now: Date, locale: Locale) -> String? {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return L10n.string("markets.calendar.today", locale: locale)
        }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
              calendar.isDate(date, inSameDayAs: tomorrow) else {
            return nil
        }
        return L10n.string("markets.calendar.tomorrow", locale: locale)
    }
}
