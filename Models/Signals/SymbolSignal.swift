import Foundation

enum SignalHorizon: String, CaseIterable, Codable, Identifiable, Sendable, Hashable {
    case short
    case medium
    case long

    var id: String { rawValue }
}

enum SignalAction: String, Sendable, Hashable {
    case hold
    case buy
    case sell
}

enum SignalTrigger: String, Sendable, Hashable {
    case score
    case stop
}

enum SignalFactor: String, Sendable, Hashable {
    case trend
    case momentum
    case volume
    case relStrength = "rel_strength"
    case stretch
    case reversal
}

enum SignalAnalysisState: Sendable, Hashable {
    case ready
    case pending
    case unavailable
}

enum SignalConviction: String, Sendable, Hashable {
    case low
    case medium
    case high
}

enum SignalKeyLevelKind: String, Sendable, Hashable {
    case support
    case resistance
    case risk
}

struct SignalBilingualText: Sendable, Hashable {
    let en: String
    let zh: String

    func text(locale: Locale) -> String {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        let preferred = isZh ? zh : en
        return preferred.isEmpty ? (isZh ? en : zh) : preferred
    }
}

struct SignalReason: Sendable, Hashable {
    let factor: SignalFactor
    let positive: Bool
    let weight: Double
}

struct SignalPeriod: Sendable, Hashable, Identifiable {
    let action: SignalAction
    let trigger: SignalTrigger
    let startDate: String
    let endDate: String
    let startPrice: Decimal
    let endPrice: Decimal
    let bars: Int

    var id: String { "\(action.rawValue)-\(startDate)" }

    var isOngoing: Bool { endDate.isEmpty }
}

struct SignalKeyLevel: Sendable, Hashable {
    let kind: SignalKeyLevelKind
    let price: Decimal
}

struct SignalAnalysis: Sendable, Hashable {
    let summary: SignalBilingualText
    let thesis: [SignalBilingualText]
    let risks: [SignalBilingualText]
    let invalidation: SignalBilingualText
    let keyLevels: [SignalKeyLevel]
    let conviction: SignalConviction?
    let generatedAt: Date?
}

struct SymbolSignal: Sendable, Hashable, Identifiable {
    let horizon: SignalHorizon
    let isAvailable: Bool
    let signalID: String
    let action: SignalAction
    let sinceDate: String
    let sincePrice: Decimal
    let barsHeld: Int
    let gauge: Double
    let lockRemainingBars: Int
    let pendingAction: SignalAction?
    let pendingBars: Int
    let confirmBars: Int
    let riskLine: Decimal?
    let isWeakening: Bool
    let positionLimit: Double?
    let entryLimitPrice: Decimal?
    let reasons: [SignalReason]
    let history: [SignalPeriod]
    let signalCount: Int
    let averageBars: Int
    let windowStartDate: String
    let analysisState: SignalAnalysisState
    let analysis: SignalAnalysis?
    let isWeekly: Bool
    let lastClose: Decimal
    var modelID: String?

    var id: String { horizon.rawValue }

    var nextSessionEntryLimit: Decimal? {
        guard action == .buy, barsHeld == 0, let entryLimitPrice, entryLimitPrice > 0 else { return nil }
        return entryLimitPrice
    }

    func riskLine(for interval: SignalInterval) -> Decimal? {
        guard interval.isOngoing, interval.direction == .long, let riskLine, riskLine > 0 else { return nil }
        return riskLine
    }

    func tradeSeed(side: OrderSide, livePrice: Decimal?) -> TradeSignalSeed {
        TradeSignalSeed(
            limitPrice: (side == .buy ? nextSessionEntryLimit : nil) ?? livePrice ?? lastClose,
            timeInForce: horizon == .short ? .day : .gtc
        )
    }
}

struct SymbolSignals: Sendable, Hashable {
    let symbol: String
    let asOfDate: String
    let signals: [SymbolSignal]

    func signal(for horizon: SignalHorizon) -> SymbolSignal? {
        signals.first { $0.horizon == horizon }
    }
}

enum SignalTrend: String, Sendable, Hashable {
    case strong
    case rising
    case falling
}

struct BuySignal: Sendable, Hashable, Identifiable {
    let symbol: String
    let sinceDate: String
    let sincePrice: Decimal
    let barsHeld: Int
    let isWeekly: Bool
    let lastClose: Decimal
    let asOfDate: String
    let trendStrength: Double
    let trend: SignalTrend?
    let entryLimitPrice: Decimal?
    var modelScore: Double?

    var id: String { symbol }

    var changeSinceStart: Decimal? {
        guard sincePrice > 0, lastClose > 0 else { return nil }
        return (lastClose - sincePrice) / sincePrice
    }
}

struct BuySignalList: Sendable, Hashable {
    let signals: [BuySignal]
    let unavailableSymbols: [String]

    var isRankedByModel: Bool {
        signals.contains { $0.modelScore != nil }
    }

    static func merging(_ parts: [BuySignalList]) -> BuySignalList {
        BuySignalList(
            signals: parts.flatMap(\.signals).sorted {
                ($1.modelScore ?? 0, $1.trendStrength, $0.symbol) < ($0.modelScore ?? 0, $0.trendStrength, $1.symbol)
            },
            unavailableSymbols: parts.flatMap(\.unavailableSymbols)
        )
    }
}

enum SignalDateParser {
    static let timeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600) ?? .gmt

    static func parse(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    static func day(of date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()
}
