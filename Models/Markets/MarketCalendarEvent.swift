import Foundation

struct MarketCalendarEvent: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable {
        case closed
        case earlyClose = "early_close"
    }

    enum Occasion: String, Sendable {
        case newYear = "new_year"
        case martinLutherKing = "martin_luther_king"
        case presidents
        case goodFriday = "good_friday"
        case memorial
        case juneteenth
        case independence
        case labor
        case thanksgiving
        case christmas
        case other
    }

    let day: String
    let date: Date
    let kind: Kind
    let occasion: Occasion
    let previousClose: Date?
    let closesAt: Date?
    let afterHoursEnd: Date?
    let reopensAt: Date?

    var id: String { "\(day)-\(kind.rawValue)" }

    var titleKey: String { "markets.calendar.\(kind.rawValue).\(occasion.rawValue)" }

    static func upcoming(
        in days: [AlpacaCalendarDay],
        intervals: [MarketSessionInterval],
        now: Date
    ) -> [MarketCalendarEvent] {
        let sessions = intervals.filter { $0.session == .regular }
        guard !sessions.isEmpty, sessions.count == days.count,
              sessions.allSatisfy({
                  SignalDateParser.day(of: $0.start) == $0.marketDate &&
                  SignalDateParser.day(of: $0.end) == $0.marketDate
              }),
              let today = SignalDateParser.parse(SignalDateParser.day(of: now)) else { return [] }

        return (0...7).compactMap { offset in
            guard let date = newYork.date(byAdding: .day, value: offset, to: today) else { return nil }
            let day = SignalDateParser.day(of: date)

            if let session = sessions.first(where: { $0.marketDate == day }) {
                let closesAt = session.end
                guard closesAt > now, newYork.component(.hour, from: closesAt) < 16 else { return nil }
                let postEnd = AlpacaDateParser.date(days.first { $0.date == day }?.postEnd)
                return MarketCalendarEvent(
                    day: day,
                    date: date,
                    kind: .earlyClose,
                    occasion: earlyCloseOccasion(on: date),
                    previousClose: nil,
                    closesAt: closesAt,
                    afterHoursEnd: postEnd.flatMap { $0 > closesAt && SignalDateParser.day(of: $0) == day ? $0 : nil },
                    reopensAt: nil
                )
            }

            guard !newYork.isDateInWeekend(date),
                  let previous = sessions.last(where: { $0.marketDate < day }),
                  let next = sessions.first(where: { $0.marketDate > day }),
                  let gap = newYork.dateComponents([.day], from: previous.start, to: next.start).day,
                  gap <= 5 else { return nil }
            return MarketCalendarEvent(
                day: day,
                date: date,
                kind: .closed,
                occasion: closedOccasion(on: date),
                previousClose: previous.end,
                closesAt: nil,
                afterHoursEnd: nil,
                reopensAt: next.start
            )
        }
    }

    private static let newYork: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = SignalDateParser.timeZone
        return calendar
    }()

    private static func closedOccasion(on date: Date) -> Occasion {
        let parts = newYork.dateComponents([.year, .month, .day, .weekday], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day, let weekday = parts.weekday else {
            return .other
        }

        switch (month, weekday, day) {
        case (12, 6, 31): return .other
        case (1, 2, 15...21): return .martinLutherKing
        case (2, 2, 15...21): return .presidents
        case (5, 2, 25...31): return .memorial
        case (9, 2, 1...7): return .labor
        case (11, 5, 22...28): return .thanksgiving
        default: break
        }

        if weekday == 6, isGoodFriday(year: year, month: month, day: day) {
            return .goodFriday
        }

        let observedOffset = switch weekday {
        case 2: -1
        case 6: 1
        default: 0
        }
        return fixedOccasion(on: date)
            ?? newYork.date(byAdding: .day, value: observedOffset, to: date).flatMap(fixedOccasion)
            ?? .other
    }

    private static func earlyCloseOccasion(on date: Date) -> Occasion {
        let parts = newYork.dateComponents([.month, .day, .weekday], from: date)
        switch (parts.month, parts.weekday, parts.day) {
        case (7, _, 3): return .independence
        case (11, 6, .some(23...29)): return .thanksgiving
        case (12, _, 24): return .christmas
        default: return .other
        }
    }

    private static func fixedOccasion(on date: Date) -> Occasion? {
        let parts = newYork.dateComponents([.month, .day], from: date)
        switch (parts.month, parts.day) {
        case (1, 1): return .newYear
        case (6, 19): return .juneteenth
        case (7, 4): return .independence
        case (12, 25): return .christmas
        default: return nil
        }
    }

    private static func isGoodFriday(year: Int, month: Int, day: Int) -> Bool {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let h = (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30
        let l = (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let easter = h + l - 7 * m + 114
        guard let sunday = newYork.date(from: DateComponents(
            year: year, month: easter / 31, day: easter % 31 + 1, hour: 12
        )), let friday = newYork.date(byAdding: .day, value: -2, to: sunday) else {
            return false
        }
        let parts = newYork.dateComponents([.month, .day], from: friday)
        return parts.month == month && parts.day == day
    }
}
