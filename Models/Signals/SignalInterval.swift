import Foundation

enum SignalDirection: String, Sendable, Hashable {
    case long
    case short

    var entryAction: SignalAction { self == .long ? .buy : .sell }
    var exitAction: SignalAction { self == .long ? .sell : .buy }
}

struct SignalInterval: Identifiable, Hashable, Sendable {
    let id: String
    let direction: SignalDirection
    let entryDate: String
    let entryPrice: Decimal
    let exitDate: String?
    let exitPrice: Decimal
    let bars: Int
    let isStoppedOut: Bool

    var isOngoing: Bool { exitDate == nil }

    var returnFraction: Decimal? {
        guard entryPrice > 0, exitPrice > 0 else { return nil }
        let change = (exitPrice - entryPrice) / entryPrice
        return direction == .long ? change : -change
    }

    static func compoundedReturn(_ intervals: [SignalInterval]) -> Decimal? {
        let returns = intervals.compactMap(\.returnFraction)
        guard !returns.isEmpty else { return nil }
        return returns.reduce(Decimal(1)) { $0 * max(1 + $1, 0) } - 1
    }

    static func intervals(from history: [SignalPeriod]) -> [SignalInterval] {
        history.enumerated().compactMap { index, period in
            let direction: SignalDirection
            switch period.action {
            case .buy: direction = .long
            case .sell: direction = .short
            case .hold: return nil
            }
            let next = index > 0 ? history[index - 1] : nil
            return SignalInterval(
                id: period.id,
                direction: direction,
                entryDate: period.startDate,
                entryPrice: period.startPrice,
                exitDate: period.isOngoing ? nil : period.endDate,
                exitPrice: period.endPrice,
                bars: period.bars,
                isStoppedOut: direction == .long && !period.isOngoing && next?.trigger == .stop
            )
        }
    }
}

struct SignalBar: Equatable, Sendable {
    let startDay: String
    let day: String
    let date: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double
}

struct SignalIntervalChart: Equatable, Sendable {
    let bars: [SignalBar]
    let entryIndex: Int
    let exitIndex: Int
    let maxGain: Decimal
    let maxLoss: Decimal
}

enum SignalIntervalChartBuilder {
    static let maxVisibleBars = 80

    private static let minContextBars = 10
    private static let maxContextBars = 30
    private static let tightContextBars = 5
    private static let weeklyFallbackContextBars = 8

    static func fetchWindow(
        for interval: SignalInterval,
        weekly: Bool,
        asOfDate: String,
        now: Date
    ) -> ClosedRange<Date>? {
        guard let entry = SignalDateParser.parse(interval.entryDate) else { return nil }
        let latest = SignalDateParser.parse(asOfDate) ?? now
        let exit = interval.exitDate.flatMap(SignalDateParser.parse) ?? latest
        let padding = TimeInterval(weekly ? 240 : 70) * 86_400
        let start = entry.addingTimeInterval(-padding)
        let end = min(exit.addingTimeInterval(padding), latest)
        guard start <= end else { return nil }
        return start...end
    }

    static func build(
        interval: SignalInterval,
        dailyBars: [AlpacaMarketBar],
        weekly: Bool,
        asOfDate: String
    ) -> SignalIntervalChart? {
        let daily = signalBars(from: dailyBars).filter { asOfDate.isEmpty || $0.day <= asOfDate }
        let source = weekly ? weeklyBars(from: daily) : daily
        guard let span = span(of: interval, in: source) else { return nil }
        let extremes = extremes(of: interval, in: source, span: span)

        let count = span.upperBound - span.lowerBound + 1
        if !weekly, count + tightContextBars * 2 > maxVisibleBars {
            let aggregated = weeklyBars(from: daily)
            guard let weeklySpan = self.span(of: interval, in: aggregated) else { return nil }
            return window(aggregated, span: weeklySpan, contextLimit: weeklyFallbackContextBars, extremes: extremes)
        }
        return window(source, span: span, contextLimit: maxContextBars, extremes: extremes)
    }

    static func weeklyBars(from daily: [SignalBar]) -> [SignalBar] {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = SignalDateParser.timeZone
        var result: [SignalBar] = []
        var currentWeek: DateComponents?
        for bar in daily {
            let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: bar.date)
            guard week == currentWeek, let last = result.last else {
                result.append(bar)
                currentWeek = week
                continue
            }
            result[result.count - 1] = SignalBar(
                startDay: last.startDay,
                day: bar.day,
                date: bar.date,
                open: last.open,
                high: max(last.high, bar.high),
                low: min(last.low, bar.low),
                close: bar.close,
                volume: last.volume + bar.volume
            )
        }
        return result
    }

    static func signalBars(from bars: [AlpacaMarketBar]) -> [SignalBar] {
        var byDay: [String: SignalBar] = [:]
        for bar in bars {
            guard let timestamp = AlpacaDateParser.date(bar.timestamp),
                  let open = bar.open, let high = bar.high, let low = bar.low, let close = bar.close,
                  open.isFinite, high.isFinite, low.isFinite, close.isFinite,
                  open > 0, high > 0, low > 0, close > 0 else { continue }
            let day = SignalDateParser.day(of: timestamp)
            guard let date = SignalDateParser.parse(day) else { continue }
            byDay[day] = SignalBar(
                startDay: day,
                day: day,
                date: date,
                open: open,
                high: max(high, open, close),
                low: min(low, open, close),
                close: close,
                volume: bar.volume.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
            )
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    private static func span(of interval: SignalInterval, in bars: [SignalBar]) -> ClosedRange<Int>? {
        guard let entry = index(of: interval.entryDate, in: bars) else { return nil }
        let exit: Int
        if let exitDate = interval.exitDate {
            guard let found = index(of: exitDate, in: bars) else { return nil }
            exit = found
        } else {
            exit = bars.count - 1
        }
        return entry <= exit ? entry...exit : nil
    }

    private static func index(of day: String, in bars: [SignalBar]) -> Int? {
        bars.firstIndex { $0.startDay <= day && day <= $0.day }
    }

    private static func extremes(
        of interval: SignalInterval,
        in bars: [SignalBar],
        span: ClosedRange<Int>
    ) -> (gain: Decimal, loss: Decimal) {
        let held = bars[(span.lowerBound + 1)..<(span.upperBound + 1)]
        guard interval.entryPrice > 0,
              let high = held.map(\.high).max(),
              let low = held.map(\.low).min() else { return (0, 0) }
        let rise = max((Decimal(high) - interval.entryPrice) / interval.entryPrice, 0)
        let fall = max((interval.entryPrice - Decimal(low)) / interval.entryPrice, 0)
        return interval.direction == .long ? (rise, fall) : (fall, rise)
    }

    private static func window(
        _ bars: [SignalBar],
        span: ClosedRange<Int>,
        contextLimit: Int,
        extremes: (gain: Decimal, loss: Decimal)
    ) -> SignalIntervalChart {
        let count = span.upperBound - span.lowerBound + 1
        let preferred = min(max(count / 3, minContextBars), contextLimit)
        let available = max((maxVisibleBars - count) / 2, tightContextBars)
        let context = min(preferred, available)
        let lower = max(span.lowerBound - context, 0)
        let upper = min(span.upperBound + context, bars.count - 1)
        return SignalIntervalChart(
            bars: Array(bars[lower...upper]),
            entryIndex: span.lowerBound - lower,
            exitIndex: span.upperBound - lower,
            maxGain: extremes.gain,
            maxLoss: extremes.loss
        )
    }
}
