import Foundation
import OSLog

protocol VicuThemeServicing: Sendable {
    func fetchThemes() async throws -> InvestmentThemeList
    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail
    func fetchThemeHistory(slug: String, days: Int) async throws -> ThemeHistory
}

extension VicuThemeServicing {
    func fetchThemeHistory(slug: String, days: Int) async throws -> ThemeHistory {
        ThemeHistory(slug: slug, benchmarkSymbol: "SPY", points: [])
    }
}

struct VicuThemeClient: VicuThemeServicing {
    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "VicuThemes")

    let connect: VicuConnectTransport

    init(connect: VicuConnectTransport) {
        self.connect = connect
    }

    func fetchThemes() async throws -> InvestmentThemeList {
        do {
            let response: ListThemesResponseDTO = try await connect.post(
                path: APIPaths.VicuServer.Themes.listThemes,
                body: EmptyThemesRequestDTO(),
                auth: .optionalSession,
                retryPolicy: .onStaleConnection
            )
            let themes = response.themes.map { $0.toDomain() }
            Self.logger.info("ListThemes returned \(themes.count, privacy: .public) themes")
            return InvestmentThemeList(themes: themes, quotesVersion: response.quotesVersion)
        } catch {
            Self.logger.error("ListThemes failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail {
        let normalizedSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedSlug.isEmpty else {
            throw APIClientError.invalidURL
        }

        let response: GetThemeResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Themes.getTheme,
            body: GetThemeRequestDTO(slug: normalizedSlug),
            auth: .optionalSession,
            retryPolicy: .onStaleConnection
        )
        guard let themeDTO = response.theme else {
            throw APIClientError.invalidResponse
        }
        return InvestmentThemeDetail(
            theme: themeDTO.toDomain(),
            members: response.members.map { $0.toDomain() },
            quotesVersion: response.quotesVersion
        )
    }

    func fetchThemeHistory(slug: String, days: Int) async throws -> ThemeHistory {
        let normalizedSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedSlug.isEmpty else {
            throw APIClientError.invalidURL
        }
        let clampedDays = max(0, min(days, 180))
        let response: GetThemeHistoryResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Themes.getThemeHistory,
            body: GetThemeHistoryRequestDTO(slug: normalizedSlug, days: clampedDays),
            auth: .optionalSession,
            retryPolicy: .onStaleConnection
        )
        return response.toDomain(fallbackSlug: normalizedSlug)
    }
}

struct NoopVicuThemeClient: VicuThemeServicing {
    func fetchThemes() async throws -> InvestmentThemeList { InvestmentThemeList(themes: [], quotesVersion: 0) }
    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail {
        throw VicuServerError.unauthenticatedSession
    }
}

private struct EmptyThemesRequestDTO: Encodable, Sendable {}

private struct GetThemeRequestDTO: Encodable, Sendable {
    let slug: String
}

private struct GetThemeHistoryRequestDTO: Encodable, Sendable {
    let slug: String
    let days: Int
}

struct GetThemeHistoryResponseDTO: Decodable, Sendable {
    let slug: String?
    let benchmarkSymbol: String?
    let points: [ThemeHistoryPointDTO]

    enum CodingKeys: String, CodingKey {
        case slug
        case benchmarkSymbol
        case points
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.slug = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .slug))
        self.benchmarkSymbol = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .benchmarkSymbol))
        self.points = (try? container.decode([ThemeHistoryPointDTO].self, forKey: .points)) ?? []
    }

    func toDomain(fallbackSlug: String) -> ThemeHistory {
        ThemeHistory(
            slug: slug ?? fallbackSlug,
            benchmarkSymbol: benchmarkSymbol ?? "SPY",
            points: points.compactMap { $0.toDomain() }
        )
    }
}

struct ThemeHistoryPointDTO: Decodable, Sendable {
    let sessionDateIso: String?
    let change1dPercent: Double
    let cumulativeReturnPercent: Double
    let benchmarkCumulativeReturnPercent: Double?
    let score: Double
    let rank: Int
    let breadthRatio: Double
    let relativeVolume: Double

    enum CodingKeys: String, CodingKey {
        case sessionDateIso
        case change1dPercent
        case cumulativeReturnPercent
        case benchmarkCumulativeReturnPercent
        case score
        case rank
        case breadthRatio
        case relativeVolume
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .sessionDateIso))
        self.change1dPercent = container.decodeProtoDoubleIfPresent(forKey: .change1dPercent) ?? 0
        self.cumulativeReturnPercent = container.decodeProtoDoubleIfPresent(forKey: .cumulativeReturnPercent) ?? 0
        self.benchmarkCumulativeReturnPercent = container.decodeProtoDoubleIfPresent(forKey: .benchmarkCumulativeReturnPercent)
        self.score = container.decodeProtoDoubleIfPresent(forKey: .score) ?? 0
        self.rank = (try? container.decode(Int.self, forKey: .rank)) ?? 0
        self.breadthRatio = container.decodeProtoDoubleIfPresent(forKey: .breadthRatio) ?? 0
        self.relativeVolume = container.decodeProtoDoubleIfPresent(forKey: .relativeVolume) ?? 0
    }

    func toDomain() -> ThemeHistoryPoint? {
        guard let sessionDateIso else { return nil }
        return ThemeHistoryPoint(
            sessionDateISO: sessionDateIso,
            change1DPercent: change1dPercent,
            cumulativeReturnPercent: cumulativeReturnPercent,
            benchmarkCumulativeReturnPercent: benchmarkCumulativeReturnPercent,
            score: score,
            rank: rank,
            breadthRatio: breadthRatio,
            relativeVolume: relativeVolume
        )
    }
}

struct ListThemesResponseDTO: Decodable, Sendable {
    let themes: [ThemeDTO]
    let quotesVersion: Int64

    enum CodingKeys: String, CodingKey {
        case themes
        case quotesVersion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.themes = try container.decodeIfPresent([ThemeDTO].self, forKey: .themes) ?? []
        self.quotesVersion = container.decodeProtoInt64IfPresent(forKey: .quotesVersion) ?? 0
    }
}

struct GetThemeResponseDTO: Decodable, Sendable {
    let theme: ThemeDTO?
    let members: [ThemeMemberDTO]
    let quotesVersion: Int64?

    enum CodingKeys: String, CodingKey {
        case theme
        case members
        case quotesVersion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.theme = try? container.decode(ThemeDTO.self, forKey: .theme)
        self.members = (try? container.decode([ThemeMemberDTO].self, forKey: .members)) ?? []
        self.quotesVersion = container.decodeProtoInt64IfPresent(forKey: .quotesVersion)
    }
}

struct ThemeDTO: Decodable, Sendable {
    let id: String
    let slug: String
    let name: String
    let nameZh: String
    let description: String
    let descriptionZh: String
    let memberCount: Int
    let quote: ThemeQuoteDTO?
    let updatedAt: String?
    let previewSymbols: [String]
    let heat: ThemeHeatDTO?

    enum CodingKeys: String, CodingKey {
        case id
        case slug
        case name
        case nameZh
        case description
        case descriptionZh
        case memberCount
        case quote
        case updatedAt
        case previewSymbols
        case heat
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(String.self, forKey: .id)) ?? ""
        self.slug = (try? container.decode(String.self, forKey: .slug)) ?? ""
        self.name = (try? container.decode(String.self, forKey: .name)) ?? ""
        self.nameZh = (try? container.decode(String.self, forKey: .nameZh)) ?? ""
        self.description = (try? container.decode(String.self, forKey: .description)) ?? ""
        self.descriptionZh = (try? container.decode(String.self, forKey: .descriptionZh)) ?? ""
        self.memberCount = (try? container.decode(Int.self, forKey: .memberCount)) ?? 0
        self.quote = try? container.decode(ThemeQuoteDTO.self, forKey: .quote)
        self.updatedAt = try? container.decode(String.self, forKey: .updatedAt)
        self.previewSymbols = (try? container.decode([String].self, forKey: .previewSymbols)) ?? []
        self.heat = try? container.decode(ThemeHeatDTO.self, forKey: .heat)
    }

    func toDomain() -> InvestmentTheme {
        InvestmentTheme(
            id: id.isEmpty ? slug : id,
            slug: slug,
            name: name,
            nameZh: nameZh,
            description: description,
            descriptionZh: descriptionZh,
            memberCount: memberCount,
            quote: quote?.toDomain(),
            updatedAt: VicuProtoJSON.parseTimestamp(updatedAt),
            previewSymbols: previewSymbols.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                .filter { !$0.isEmpty },
            heat: heat?.toDomain()
        )
    }
}

struct ThemeHeatDTO: Decodable, Sendable {
    let score: Double
    let rank: Int
    let sessionDateIso: String?
    let change5dPercent: Double
    let change20dPercent: Double
    let excess5dPercent: Double?
    let excess20dPercent: Double?
    let breadthRatio: Double?
    let relativeVolume: Double?

    enum CodingKeys: String, CodingKey {
        case score
        case rank
        case sessionDateIso
        case change5dPercent
        case change20dPercent
        case excess5dPercent
        case excess20dPercent
        case breadthRatio
        case relativeVolume
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.score = container.decodeProtoDoubleIfPresent(forKey: .score) ?? 0
        self.rank = (try? container.decode(Int.self, forKey: .rank)) ?? 0
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .sessionDateIso))
        self.change5dPercent = container.decodeProtoDoubleIfPresent(forKey: .change5dPercent) ?? 0
        self.change20dPercent = container.decodeProtoDoubleIfPresent(forKey: .change20dPercent) ?? 0
        let relativeVolume = container.decodeProtoDoubleIfPresent(forKey: .relativeVolume)
        let omittedValue: Double? = relativeVolume == nil ? nil : 0
        self.relativeVolume = relativeVolume
        self.excess5dPercent = container.decodeProtoDoubleIfPresent(forKey: .excess5dPercent) ?? omittedValue
        self.excess20dPercent = container.decodeProtoDoubleIfPresent(forKey: .excess20dPercent) ?? omittedValue
        self.breadthRatio = container.decodeProtoDoubleIfPresent(forKey: .breadthRatio) ?? omittedValue
    }

    func toDomain() -> ThemeHeat? {
        guard rank > 0 else { return nil }
        return ThemeHeat(
            score: score,
            rank: rank,
            sessionDateISO: sessionDateIso,
            change5DPercent: change5dPercent,
            change20DPercent: change20dPercent,
            excess5DPercent: excess5dPercent,
            excess20DPercent: excess20dPercent,
            breadthRatio: breadthRatio,
            relativeVolume: relativeVolume
        )
    }
}

struct ThemeQuoteDTO: Decodable, Sendable {
    let changePercent: Double
    let advancers: Int
    let decliners: Int
    let unchanged: Int
    let quotedCount: Int
    let memberCount: Int
    let sessionDateIso: String?
    let priceAsOf: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case changePercent
        case advancers
        case decliners
        case unchanged
        case quotedCount
        case memberCount
        case sessionDateIso
        case priceAsOf
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.changePercent = container.decodeProtoDoubleIfPresent(forKey: .changePercent) ?? 0
        self.advancers = (try? container.decode(Int.self, forKey: .advancers)) ?? 0
        self.decliners = (try? container.decode(Int.self, forKey: .decliners)) ?? 0
        self.unchanged = (try? container.decode(Int.self, forKey: .unchanged)) ?? 0
        self.quotedCount = (try? container.decode(Int.self, forKey: .quotedCount)) ?? 0
        self.memberCount = (try? container.decode(Int.self, forKey: .memberCount)) ?? 0
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .sessionDateIso))
        self.priceAsOf = try? container.decode(String.self, forKey: .priceAsOf)
        self.updatedAt = try? container.decode(String.self, forKey: .updatedAt)
    }

    func toDomain() -> ThemeQuoteSummary {
        ThemeQuoteSummary(
            changePercent: changePercent,
            advancers: advancers,
            decliners: decliners,
            unchanged: unchanged,
            quotedCount: quotedCount,
            memberCount: memberCount,
            sessionDateISO: sessionDateIso,
            priceAsOf: VicuProtoJSON.parseTimestamp(priceAsOf),
            updatedAt: VicuProtoJSON.parseTimestamp(updatedAt)
        )
    }
}

struct ThemeMemberDTO: Decodable, Sendable {
    let symbol: String
    let name: String
    let exchange: String
    let fractionable: Bool
    let note: String
    let checkedAt: String?
    let quote: ThemeMemberQuoteDTO?

    enum CodingKeys: String, CodingKey {
        case symbol
        case name
        case exchange
        case fractionable
        case note
        case checkedAt
        case quote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.symbol = ((try? container.decode(String.self, forKey: .symbol)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        self.name = (try? container.decode(String.self, forKey: .name)) ?? ""
        self.exchange = (try? container.decode(String.self, forKey: .exchange)) ?? ""
        self.fractionable = (try? container.decode(Bool.self, forKey: .fractionable)) ?? false
        self.note = (try? container.decode(String.self, forKey: .note)) ?? ""
        self.checkedAt = try? container.decode(String.self, forKey: .checkedAt)
        self.quote = try? container.decode(ThemeMemberQuoteDTO.self, forKey: .quote)
    }

    func toDomain() -> ThemeMember {
        ThemeMember(
            symbol: symbol,
            name: name,
            exchange: exchange,
            fractionable: fractionable,
            note: note,
            checkedAt: VicuProtoJSON.parseTimestamp(checkedAt),
            quote: quote?.toDomain()
        )
    }
}

struct ThemeMemberQuoteDTO: Decodable, Sendable {
    let price: Double
    let previousClose: Double
    let changePercent: Double
    let sessionDateIso: String?
    let priceAsOf: String?

    enum CodingKeys: String, CodingKey {
        case price
        case previousClose
        case changePercent
        case sessionDateIso
        case priceAsOf
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.price = container.decodeProtoDoubleIfPresent(forKey: .price) ?? 0
        self.previousClose = container.decodeProtoDoubleIfPresent(forKey: .previousClose) ?? 0
        self.changePercent = container.decodeProtoDoubleIfPresent(forKey: .changePercent) ?? 0
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? container.decode(String.self, forKey: .sessionDateIso))
        self.priceAsOf = try? container.decode(String.self, forKey: .priceAsOf)
    }

    func toDomain() -> ThemeMemberQuote {
        ThemeMemberQuote(
            price: price,
            previousClose: previousClose,
            changePercent: changePercent,
            sessionDateISO: sessionDateIso,
            priceAsOf: VicuProtoJSON.parseTimestamp(priceAsOf)
        )
    }
}

struct ThemeQuotesFrameDTO: Decodable, Sendable {
    let version: Int64
    let full: Bool
    let themes: [Entry]

    enum CodingKeys: String, CodingKey {
        case version
        case full
        case themes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decode(Int64.self, forKey: .version)
        self.full = try container.decode(Bool.self, forKey: .full)
        self.themes = try container.decodeIfPresent([Entry].self, forKey: .themes) ?? []
    }

    struct Entry: Decodable, Sendable {
        let slug: String
        let quote: Quote?
    }

    struct Quote: Decodable, Sendable {
        let changePercent: Double
        let advancers: Int
        let decliners: Int
        let unchanged: Int
        let quotedCount: Int
        let memberCount: Int
        let sessionDateIso: String?
        let priceAsOf: Int64?
        let updatedAt: Int64?

        enum CodingKeys: String, CodingKey {
            case changePercent = "change_percent"
            case advancers
            case decliners
            case unchanged
            case quotedCount = "quoted_count"
            case memberCount = "member_count"
            case sessionDateIso = "session_date_iso"
            case priceAsOf = "price_as_of"
            case updatedAt = "updated_at"
        }
    }

    static func decode(_ data: Data) throws -> ThemeQuotesFrame {
        try JSONDecoder().decode(ThemeQuotesFrameDTO.self, from: data).toDomain()
    }

    func toDomain() -> ThemeQuotesFrame {
        ThemeQuotesFrame(
            version: version,
            full: full,
            themes: themes.compactMap { entry in
                let slug = entry.slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !slug.isEmpty else { return nil }
                return ThemeQuotesFrame.Entry(slug: slug, quote: entry.quote?.toDomain())
            }
        )
    }
}

extension ThemeQuotesFrameDTO.Quote {
    func toDomain() -> ThemeQuoteSummary {
        ThemeQuoteSummary(
            changePercent: changePercent,
            advancers: advancers,
            decliners: decliners,
            unchanged: unchanged,
            quotedCount: quotedCount,
            memberCount: memberCount,
            sessionDateISO: VicuProtoJSON.nonEmptyString(sessionDateIso),
            priceAsOf: Self.date(priceAsOf),
            updatedAt: Self.date(updatedAt)
        )
    }

    private static func date(_ seconds: Int64?) -> Date? {
        guard let seconds, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}

struct ThemeDetailFrameDTO: Decodable, Sendable {
    let version: Int64
    let full: Bool
    let slug: String
    let removed: Bool?
    let quote: ThemeQuotesFrameDTO.Quote?
    let members: [Member]?

    struct Member: Decodable, Sendable {
        let symbol: String
        let quote: Quote?
    }

    struct Quote: Decodable, Sendable {
        let price: Double
        let previousClose: Double
        let changePercent: Double
        let sessionDateIso: String?
        let priceAsOf: Int64?

        enum CodingKeys: String, CodingKey {
            case price
            case previousClose = "previous_close"
            case changePercent = "change_percent"
            case sessionDateIso = "session_date_iso"
            case priceAsOf = "price_as_of"
        }

        func toDomain() -> ThemeMemberQuote {
            ThemeMemberQuote(
                price: price,
                previousClose: previousClose,
                changePercent: changePercent,
                sessionDateISO: VicuProtoJSON.nonEmptyString(sessionDateIso),
                priceAsOf: priceAsOf.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
            )
        }
    }

    static func decode(_ data: Data) throws -> ThemeDetailFrame {
        let dto = try JSONDecoder().decode(ThemeDetailFrameDTO.self, from: data)
        return ThemeDetailFrame(
            version: dto.version,
            full: dto.full,
            slug: dto.slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            removed: dto.removed ?? false,
            quote: dto.quote?.toDomain(),
            members: (dto.members ?? []).compactMap { member in
                let symbol = member.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard !symbol.isEmpty else { return nil }
                return ThemeDetailFrame.Member(symbol: symbol, quote: member.quote?.toDomain())
            }
        )
    }
}
