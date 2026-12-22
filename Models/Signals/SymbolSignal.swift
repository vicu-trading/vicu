import Foundation

enum SignalHorizon: String, CaseIterable, Identifiable, Sendable, Hashable {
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

    var changeFraction: Double? {
        guard startPrice > 0, endPrice > 0 else { return nil }
        return NSDecimalNumber(decimal: (endPrice - startPrice) / startPrice).doubleValue
    }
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
    let reasons: [SignalReason]
    let history: [SignalPeriod]
    let signalCount: Int
    let averageBars: Int
    let windowStartDate: String
    let analysisState: SignalAnalysisState
    let analysis: SignalAnalysis?
    let isWeekly: Bool
    let lastClose: Decimal

    var id: String { horizon.rawValue }
}

struct SymbolSignals: Sendable, Hashable {
    let symbol: String
    let asOfDate: String
    let signals: [SymbolSignal]

    func signal(for horizon: SignalHorizon) -> SymbolSignal? {
        signals.first { $0.horizon == horizon }
    }
}

enum SignalDateParser {
    private static let nyTimeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600) ?? .gmt

    static func parse(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = nyTimeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }
}
