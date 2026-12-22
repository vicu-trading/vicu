import Foundation

struct ThemeQuoteSummary: Codable, Equatable, Hashable, Sendable {
    let changePercent: Double
    let advancers: Int
    let decliners: Int
    let unchanged: Int
    let quotedCount: Int
    let memberCount: Int
    let sessionDateISO: String?
    let priceAsOf: Date?
    let updatedAt: Date?

    var changeFraction: Double {
        changePercent / 100.0
    }

    var isPositive: Bool {
        changePercent >= 0
    }

    var isPartialQuote: Bool {
        memberCount > 0 && quotedCount < memberCount
    }

    var totalBreadthCount: Int {
        max(advancers + decliners + unchanged, 0)
    }

    var advancerRatio: Double {
        let total = totalBreadthCount
        guard total > 0 else { return 0 }
        return Double(advancers) / Double(total)
    }

    var unchangedRatio: Double {
        let total = totalBreadthCount
        guard total > 0 else { return 0 }
        return Double(unchanged) / Double(total)
    }

    var declinerRatio: Double {
        let total = totalBreadthCount
        guard total > 0 else { return 0 }
        return Double(decliners) / Double(total)
    }
}

struct ThemeHeat: Codable, Equatable, Hashable, Sendable {
    let score: Double
    let rank: Int
    let sessionDateISO: String?
    let change5DPercent: Double
    let change20DPercent: Double
    var excess5DPercent: Double? = nil
    var excess20DPercent: Double? = nil
    var breadthRatio: Double? = nil
    var relativeVolume: Double? = nil

    var change5DFraction: Double { change5DPercent / 100.0 }
    var change20DFraction: Double { change20DPercent / 100.0 }
    var excess5DFraction: Double? { excess5DPercent.map { $0 / 100.0 } }
    var excess20DFraction: Double? { excess20DPercent.map { $0 / 100.0 } }
    var is5DPositive: Bool { change5DPercent >= 0 }
    var is20DPositive: Bool { change20DPercent >= 0 }
}

struct ThemeHistoryPoint: Codable, Equatable, Hashable, Identifiable, Sendable {
    let sessionDateISO: String
    let change1DPercent: Double
    let cumulativeReturnPercent: Double
    let benchmarkCumulativeReturnPercent: Double?
    let score: Double
    let rank: Int
    let breadthRatio: Double
    let relativeVolume: Double

    var id: String { sessionDateISO }
}

struct ThemeHistory: Codable, Equatable, Hashable, Sendable {
    let slug: String
    let benchmarkSymbol: String
    let points: [ThemeHistoryPoint]
}

struct InvestmentTheme: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let slug: String
    let name: String
    let nameZh: String
    let description: String
    let descriptionZh: String
    let memberCount: Int
    let quote: ThemeQuoteSummary?
    let updatedAt: Date?
    let previewSymbols: [String]
    let heat: ThemeHeat?

    init(
        id: String,
        slug: String,
        name: String,
        nameZh: String = "",
        description: String = "",
        descriptionZh: String = "",
        memberCount: Int = 0,
        quote: ThemeQuoteSummary? = nil,
        updatedAt: Date? = nil,
        previewSymbols: [String] = [],
        heat: ThemeHeat? = nil
    ) {
        self.id = id.isEmpty ? slug : id
        self.slug = slug
        self.name = name
        self.nameZh = nameZh
        self.description = description
        self.descriptionZh = descriptionZh
        self.memberCount = memberCount
        self.quote = quote
        self.updatedAt = updatedAt
        self.previewSymbols = previewSymbols
        self.heat = heat
    }

    func withQuote(_ quote: ThemeQuoteSummary?) -> InvestmentTheme {
        InvestmentTheme(
            id: id,
            slug: slug,
            name: name,
            nameZh: nameZh,
            description: description,
            descriptionZh: descriptionZh,
            memberCount: memberCount,
            quote: quote,
            updatedAt: updatedAt,
            previewSymbols: previewSymbols,
            heat: heat
        )
    }

    func localizedName(locale: Locale) -> String {
        let isChinese = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isChinese {
            let zh = nameZh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !zh.isEmpty { return zh }
        }
        let en = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return en.isEmpty ? slug : en
    }

    func localizedDescription(locale: Locale) -> String {
        let isChinese = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isChinese {
            let zh = descriptionZh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !zh.isEmpty { return zh }
        }
        return description.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ThemeMemberQuote: Codable, Equatable, Hashable, Sendable {
    let price: Double
    let previousClose: Double
    let changePercent: Double
    let sessionDateISO: String?
    let priceAsOf: Date?

    var changeFraction: Double {
        changePercent / 100.0
    }

    var isPositive: Bool {
        changePercent >= 0
    }
}

struct ThemeMember: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { symbol }

    let symbol: String
    let name: String
    let exchange: String
    let fractionable: Bool
    let note: String
    let checkedAt: Date?
    let quote: ThemeMemberQuote?

    var trimmedNote: String? {
        let value = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func withQuote(_ quote: ThemeMemberQuote?) -> ThemeMember {
        ThemeMember(
            symbol: symbol,
            name: name,
            exchange: exchange,
            fractionable: fractionable,
            note: note,
            checkedAt: checkedAt,
            quote: quote
        )
    }
}

struct InvestmentThemeDetail: Codable, Equatable, Hashable, Sendable {
    let theme: InvestmentTheme
    let members: [ThemeMember]
    var quotesVersion: Int64? = nil
}

struct VersionedThemeQuote: Equatable, Sendable {
    let version: Int64
    let quote: ThemeQuoteSummary?
}

struct ThemeDetailRecord: Equatable, Sendable {
    var theme: InvestmentTheme
    var members: [ThemeMember]
    var version: Int64
}

struct InvestmentThemeList: Equatable, Sendable {
    let themes: [InvestmentTheme]
    let quotesVersion: Int64
}

struct ThemeDetailFrame: Equatable, Sendable {
    struct Member: Equatable, Sendable {
        let symbol: String
        let quote: ThemeMemberQuote?
    }

    static let topicPrefix = "theme"

    static func topicName(slug: String) -> String {
        "\(topicPrefix):\(slug)"
    }

    let version: Int64
    let full: Bool
    let slug: String
    let removed: Bool
    let quote: ThemeQuoteSummary?
    let members: [Member]
}

struct ThemeQuotesFrame: Equatable, Sendable {
    static let topicName = "themes"

    struct Entry: Equatable, Sendable {
        let slug: String
        let quote: ThemeQuoteSummary?
    }

    let version: Int64
    let full: Bool
    let themes: [Entry]
}

enum ThemeShelfSort: String, CaseIterable, Identifiable, Sendable {
    case following
    case gainers
    case losers
    case hot

    var id: String { rawValue }
}

enum ThemeDirectorySort: String, CaseIterable, Identifiable, Sendable {
    case hot
    case gainers
    case losers
    case change5D
    case change20D
    case breadth

    var id: String { rawValue }
}

enum MarketIntelligenceEngineMode: String, Sendable {
    case localQuant
    case cloudAI
}

struct MarketPulseMover: Equatable, Hashable, Identifiable, Sendable {
    var id: String { slug }
    let slug: String
    let title: String
    let changeFraction: Double
    let isPositive: Bool
}

struct MarketPulseSnapshot: Equatable, Sendable {
    let generatedAt: Date
    let engineMode: MarketIntelligenceEngineMode
    let breadthSummary: String
    let summaryText: String
    let leadingTheme: MarketPulseMover?
    let laggingTheme: MarketPulseMover?
    let suggestedPrompts: [String]
}

struct PortfolioThemeExposure: Equatable, Hashable, Identifiable, Sendable {
    var id: String { theme.slug }
    let theme: InvestmentTheme
    let matchedSymbols: [String]
    let portfolioWeightFraction: Double
}

enum ThemeBriefMode: String, Codable, Equatable, Sendable {
    case move
    case summary

    static func resolve(themeChangePercent: Double?, memberChangePercents: [Double]) -> ThemeBriefMode {
        if let change = themeChangePercent, abs(change) >= 1.5 { return .move }
        if memberChangePercents.contains(where: { abs($0) >= 4.0 }) { return .move }
        return .summary
    }
}

enum ThemeBriefSlot: String, Codable, Equatable, Sendable {
    case preMarket
    case intraday
    case postMarket
}

struct ThemeBriefSource: Codable, Equatable, Hashable, Sendable {
    let headline: String
    let source: String
    let url: URL?
    let symbols: [String]
    let publishedAt: Date?
}

struct ThemeBriefSnapshot: Equatable, Sendable {
    let mode: ThemeBriefMode
    let headline: String
    let analysis: String?
    let watch: String?
    let sources: [ThemeBriefSource]
    let changePercent: Double?
    let generatedAt: Date?
    var slot: ThemeBriefSlot? = nil
    var points: [String] = []
    var nextUpdateAt: Date? = nil
}

struct CloudMarketPulse: Codable, Equatable, Sendable {
    let sessionDateISO: String?
    let risingThemes: Int
    let totalThemes: Int
    let summaryEn: String
    let summaryZh: String
    let leadingSlug: String
    let laggingSlug: String
    let suggestedPromptsEn: [String]
    let suggestedPromptsZh: [String]
    let generatedAt: Date?
    var slot: ThemeBriefSlot?
    var indices: [MarketPulseIndex]?
    var inflows: [MarketPulseThemeFlow]?
    var outflows: [MarketPulseThemeFlow]?
    var leaders: [MarketPulseThemeNote]?
    var laggards: [MarketPulseThemeNote]?
    var news: [MarketPulseNews]?
    var watchEn: [String]?
    var watchZh: [String]?
    var marketReadEn: String?
    var marketReadZh: String?
    var divergences: [MarketPulseThemeNote]?
    var themeFlows: [MarketPulseThemeFlow]? = nil

    func netInflow(forSlug slug: String) -> Double? {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if let flow = themeFlows?.first(where: { $0.slug.lowercased() == normalized }) {
            return flow.netInflow
        }
        if let flow = inflows?.first(where: { $0.slug.lowercased() == normalized }) {
            return flow.netInflow
        }
        if let flow = outflows?.first(where: { $0.slug.lowercased() == normalized }) {
            return flow.netInflow
        }
        return nil
    }

    func localizedMarketRead(locale: Locale) -> String? {
        MarketPulseText.pick(zh: marketReadZh ?? "", en: marketReadEn ?? "", isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh"))
    }

    var hasDetail: Bool {
        !(indices ?? []).isEmpty
            || !(leaders ?? []).isEmpty
            || !(laggards ?? []).isEmpty
            || !(divergences ?? []).isEmpty
            || !(news ?? []).isEmpty
            || !(watchEn ?? []).isEmpty
            || !(watchZh ?? []).isEmpty
            || !(marketReadEn ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(marketReadZh ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func localizedWatch(locale: Locale) -> [String] {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        let en = watchEn ?? []
        let zh = watchZh ?? []
        return (0..<max(en.count, zh.count)).compactMap { index in
            MarketPulseText.pick(
                zh: index < zh.count ? zh[index] : "",
                en: index < en.count ? en[index] : "",
                isZh: isZh
            )
        }
    }

    func localizedSummary(locale: Locale) -> String {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isZh {
            let zh = summaryZh.trimmingCharacters(in: .whitespacesAndNewlines)
            if !zh.isEmpty { return zh }
        }
        return summaryEn.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func localizedSuggestedPrompts(locale: Locale) -> [String] {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        if isZh, !suggestedPromptsZh.isEmpty {
            return suggestedPromptsZh
        }
        return suggestedPromptsEn
    }
}

struct CloudThemeBrief: Codable, Equatable, Sendable {
    let slug: String
    let sessionDateISO: String?
    let driverEn: String
    let driverZh: String
    let breadthEn: String
    let breadthZh: String
    let riskEn: String
    let riskZh: String
    let generatedAt: Date?
    var mode: ThemeBriefMode?
    var changePercent: Double?
    var sources: [ThemeBriefSource] = []
    var slot: ThemeBriefSlot?
    var pointsEn: [String]?
    var pointsZh: [String]?
    var nextUpdateAt: Date?

    func toBriefSnapshot(locale: Locale) -> ThemeBriefSnapshot {
        let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        func pick(_ zh: String, _ en: String) -> String {
            if isZh {
                let t = zh.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
            return en.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let analysis = pick(breadthZh, breadthEn)
        let watch = pick(riskZh, riskEn)
        let zhPoints = (pointsZh ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let enPoints = (pointsEn ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return ThemeBriefSnapshot(
            mode: mode ?? .summary,
            headline: pick(driverZh, driverEn),
            analysis: analysis.isEmpty ? nil : analysis,
            watch: watch.isEmpty ? nil : watch,
            sources: sources,
            changePercent: changePercent,
            generatedAt: generatedAt,
            slot: slot,
            points: isZh && !zhPoints.isEmpty ? zhPoints : enPoints,
            nextUpdateAt: nextUpdateAt
        )
    }

    func isFromOtherSession(than quoteSessionDateISO: String?) -> Bool {
        guard let quoteSessionDateISO, let own = sessionDateISO else { return false }
        return own != quoteSessionDateISO
    }
}

enum ThemeBriefRefreshPolicy {
    static let pendingInterval: TimeInterval = 8
    static let scheduleSlack: TimeInterval = 45
    static let maxIdle: TimeInterval = 15 * 60
    static let unscheduledIdle: TimeInterval = 5 * 60

    static func isPending(brief: CloudThemeBrief?, quoteSessionDateISO: String?, awaitedSlotAt: Date?) -> Bool {
        guard let brief else { return true }
        if brief.isFromOtherSession(than: quoteSessionDateISO) { return true }
        if let awaitedSlotAt {
            return (brief.generatedAt ?? .distantPast) < awaitedSlotAt
        }
        return false
    }

    static func pendingAttemptLimit(brief: CloudThemeBrief?) -> Int {
        brief == nil ? 8 : 6
    }

    static func idleDelay(brief: CloudThemeBrief?, now: Date) -> TimeInterval {
        guard let next = brief?.nextUpdateAt else {
            return brief == nil ? 60 : unscheduledIdle
        }
        return min(max(next.timeIntervalSince(now) + scheduleSlack, pendingInterval), maxIdle)
    }
}

enum MarketPulseText {
    static func pick(zh: String, en: String, isZh: Bool) -> String? {
        let zhText = zh.trimmingCharacters(in: .whitespacesAndNewlines)
        let enText = en.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = isZh && !zhText.isEmpty ? zhText : enText
        return text.isEmpty ? nil : text
    }
}

struct MarketPulseIndex: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { symbol }
    let symbol: String
    var changePercent: Double?
    var vsMA20Percent: Double?
    var netInflow: Double?
    var largeNetInflow: Double?
}

struct MarketPulseThemeFlow: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { slug }
    let slug: String
    let netInflow: Double
}

struct MarketPulseThemeNote: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { slug }
    let slug: String
    let changePercent: Double
    let reasonEn: String
    let reasonZh: String
    var flowSignal: MarketPulseFlowSignal? = nil

    func reason(locale: Locale) -> String? {
        MarketPulseText.pick(zh: reasonZh, en: reasonEn, isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh"))
    }
}

enum MarketPulseFlowSignal: String, Codable, Equatable, Hashable, Sendable {
    case inflow, outflow, divergence
}

struct MarketPulseNews: Codable, Equatable, Hashable, Sendable {
    let source: ThemeBriefSource
    let whyEn: String
    let whyZh: String

    func why(locale: Locale) -> String? {
        MarketPulseText.pick(zh: whyZh, en: whyEn, isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh"))
    }
}

enum MarketTemperatureLevel: String, Codable, Equatable, Sendable {
    case freezing, cold, mild, warm, hot

    init(score: Int) {
        switch score {
        case ..<20: self = .freezing
        case ..<40: self = .cold
        case ..<60: self = .mild
        case ..<80: self = .warm
        default: self = .hot
        }
    }
}

enum MarketTemperatureKind: String, Codable, Equatable, Sendable {
    case fear, trend, breadth, flow, options, haven
}

struct MarketTemperatureComponent: Codable, Equatable, Sendable, Identifiable {
    let kind: MarketTemperatureKind
    let score: Int
    let value: Double?
    let usesRealizedVolatility: Bool
    var weight: Double? = nil
    var staleSessions: Int? = nil

    var id: MarketTemperatureKind { kind }

    static let baseWeights: [MarketTemperatureKind: Double] = [
        .fear: 0.25, .trend: 0.20, .breadth: 0.20, .options: 0.15, .flow: 0.10, .haven: 0.10,
    ]
}

struct MarketTemperatureContribution: Equatable, Sendable, Identifiable {
    let kind: MarketTemperatureKind
    let points: Double

    var id: MarketTemperatureKind { kind }
}

extension CloudMarketTemperature {
    var contributions: [MarketTemperatureContribution] {
        let explicit = components.allSatisfy { ($0.weight ?? 0) > 0 }
        let raw = components.map { explicit ? ($0.weight ?? 0) : (MarketTemperatureComponent.baseWeights[$0.kind] ?? 0) }
        let total = raw.reduce(0, +)
        guard total > 0 else { return [] }
        return zip(components, raw)
            .map { MarketTemperatureContribution(kind: $0.kind, points: Double($0.score - 50) * $1 / total) }
            .sorted { abs($0.points) > abs($1.points) }
    }
}

struct MarketTemperaturePoint: Codable, Equatable, Sendable, Identifiable {
    let dateISO: String
    let score: Int

    var id: String { dateISO }
}

struct CloudMarketTemperature: Codable, Equatable, Sendable {
    let sessionDateISO: String?
    let score: Int
    let level: MarketTemperatureLevel
    let previousScore: Int?
    let components: [MarketTemperatureComponent]
    let readingEn: String
    let readingZh: String
    let slot: ThemeBriefSlot?
    let generatedAt: Date?
    let history: [MarketTemperaturePoint]

    func localizedReading(locale: Locale) -> String {
        MarketPulseText.pick(
            zh: readingZh,
            en: readingEn,
            isZh: AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
        ) ?? ""
    }
}
