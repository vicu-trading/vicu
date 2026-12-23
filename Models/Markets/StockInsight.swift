import Foundation

struct StockInsightMetrics: Equatable, Sendable {
    var price: Double?
    var changePercent: Double?
    var ma20: Double?
    var ma50: Double?
    var high20d: Double?
    var low20d: Double?
    var high60d: Double?
    var low60d: Double?
    var change5dPercent: Double?
    var change10dPercent: Double?
    var change30dPercent: Double?
    var changeHalfYearPercent: Double?
    var changeYtdPercent: Double?
    var upDownVolumeRatio: Double?
    var marketCap: Double?
    var peTtm: Double?
    var pb: Double?
    var dividendYieldPercent: Double?
    var turnoverRatePercent: Double?
    var volumeRatio: Double?
    var netInflow: Double?
    var largeNetInflow: Double?
}

struct CloudStockInsight: Equatable, Sendable {
    let symbol: String
    let sessionDateISO: String?
    let slot: ThemeBriefSlot?
    let headlineEn: String
    let headlineZh: String
    let driversEn: String
    let driversZh: String
    let valuationEn: String
    let valuationZh: String
    let levelsEn: String
    let levelsZh: String
    let metrics: StockInsightMetrics
    let sources: [ThemeBriefSource]
    let generatedAt: Date?

    func snapshot(locale: Locale) -> StockInsightSnapshot {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        func pick(_ zh: String, _ en: String) -> String? {
            MarketPulseText.pick(zh: zh, en: en, isZh: isZh)
        }
        return StockInsightSnapshot(
            symbol: symbol,
            headline: pick(headlineZh, headlineEn) ?? headlineZh,
            drivers: pick(driversZh, driversEn),
            valuation: pick(valuationZh, valuationEn),
            levels: pick(levelsZh, levelsEn),
            metrics: metrics,
            sources: sources,
            slot: slot,
            generatedAt: generatedAt
        )
    }
}

struct StockInsightSnapshot: Equatable, Sendable {
    let symbol: String
    let headline: String
    let drivers: String?
    let valuation: String?
    let levels: String?
    let metrics: StockInsightMetrics
    let sources: [ThemeBriefSource]
    let slot: ThemeBriefSlot?
    let generatedAt: Date?
}

enum StockInsightFetch: Equatable, Sendable {
    case ready(CloudStockInsight, refreshing: Bool)
    case pending
    case unavailable
}

enum StockInsightRefreshPolicy {
    static let pollInterval: TimeInterval = 4
    static let livePollInterval: TimeInterval = 30
    static let pollLimit = 12

    static func topicName(symbol: String) -> String {
        "insight:\(symbol)"
    }

    static func shouldPoll(after fetch: StockInsightFetch, attempts: Int) -> Bool {
        guard attempts < pollLimit else { return false }
        switch fetch {
        case .pending:
            return true
        case let .ready(_, refreshing):
            return refreshing
        case .unavailable:
            return false
        }
    }
}

struct StockInsightLevel: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable {
        case high60d, high20d, ma50, ma20, price, low20d, low60d
    }

    let kind: Kind
    let value: Double
    let distancePercent: Double?

    var id: Kind { kind }
}

extension StockInsightMetrics {
    func keyLevels(perSide: Int = 2) -> [StockInsightLevel] {
        guard let price, price > 0 else { return [] }
        var candidates: [(StockInsightLevel.Kind, Double)] = []
        func add(_ kind: StockInsightLevel.Kind, _ value: Double?) {
            if let value, value > 0 { candidates.append((kind, value)) }
        }
        add(.high60d, high60d)
        if high20d != high60d { add(.high20d, high20d) }
        add(.ma50, ma50)
        add(.ma20, ma20)
        if low20d != low60d { add(.low20d, low20d) }
        add(.low60d, low60d)
        guard !candidates.isEmpty else { return [] }

        func level(_ kind: StockInsightLevel.Kind, _ value: Double) -> StockInsightLevel {
            StockInsightLevel(kind: kind, value: value, distancePercent: (value / price - 1) * 100)
        }
        let above = candidates.filter { $0.1 > price }.sorted { $0.1 < $1.1 }.prefix(perSide)
        let below = candidates.filter { $0.1 <= price }.sorted { $0.1 > $1.1 }.prefix(perSide)
        return above.reversed().map { level($0.0, $0.1) }
            + [StockInsightLevel(kind: .price, value: price, distancePercent: nil)]
            + below.map { level($0.0, $0.1) }
    }
}
