import Foundation
import SwiftUI

struct CompanySearchHit: Equatable, Sendable {
    let symbol: String
    let nameEn: String?
    let nameZh: String?
    let nameHk: String?
    let exchange: String?
    let isETF: Bool
    let isFractionable: Bool
    let marketCap: Double?
}

struct CompanyBrief: Equatable, Sendable {
    let symbol: String
    let nameEn: String?
    let nameZh: String?
    let sector: String?
    let tagline: String?
    let marketCap: Double?

    func displayName(locale: Locale) -> String? {
        if locale.language.languageCode?.identifier == "zh" {
            return nameZh ?? nameEn
        }
        return nameEn ?? nameZh
    }
}

struct AssetLogo: Codable, Equatable, Sendable {
    let symbol: String
    let defaultURL: URL
    let darkURL: URL?

    func url(for colorScheme: ColorScheme) -> URL {
        colorScheme == .dark ? darkURL ?? defaultURL : defaultURL
    }
}

enum CompanySearchScope: String, Sendable {
    case all = "COMPANY_SEARCH_SCOPE_UNSPECIFIED"
    case etf = "COMPANY_SEARCH_SCOPE_ETF"
    case fractionable = "COMPANY_SEARCH_SCOPE_FRACTIONABLE"
}

protocol VicuCompanyServicing: Sendable {
    func searchCompanies(
        query: String,
        scope: CompanySearchScope,
        symbols: [String],
        limit: Int,
        localeIdentifier: String
    ) async throws -> [CompanySearchHit]

    func batchGetCompanyBriefs(
        symbols: [String],
        localeIdentifier: String
    ) async throws -> [CompanyBrief]

    func batchGetAssetLogos(symbols: [String]) async throws -> [AssetLogo]

    func getAssetLogo(symbol: String) async throws -> AssetLogo?
}

extension VicuCompanyServicing {
    func batchGetAssetLogos(symbols: [String]) async throws -> [AssetLogo] {
        []
    }

    func getAssetLogo(symbol: String) async throws -> AssetLogo? {
        nil
    }

    func batchGetCompanyBriefs(
        symbols: [String],
        localeIdentifier: String
    ) async throws -> [CompanyBrief] {
        []
    }
}

struct VicuCompanyClient: VicuCompanyServicing {
    static let maxQueryLength = 64
    static let maxSymbolLength = 16
    static let maxRestrictedSymbols = 500
    static let maxBatchSymbols = 100

    let connect: VicuConnectTransport

    init(connect: VicuConnectTransport) {
        self.connect = connect
    }

    func searchCompanies(
        query: String,
        scope: CompanySearchScope,
        symbols: [String],
        limit: Int,
        localeIdentifier: String
    ) async throws -> [CompanySearchHit] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            return []
        }
        let clampedQuery = String(trimmedQuery.prefix(Self.maxQueryLength))

        let sanitizedSymbols: [String]
        if symbols.isEmpty {
            sanitizedSymbols = []
        } else {
            sanitizedSymbols = Self.sanitizeRestrictedSymbols(symbols)
            if sanitizedSymbols.isEmpty {
                return []
            }
        }

        let response: SearchCompaniesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Companies.searchCompanies,
            body: SearchCompaniesRequestDTO(
                query: clampedQuery,
                locale: localeIdentifier,
                scope: scope.rawValue,
                symbols: sanitizedSymbols,
                limit: limit
            ),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.hits.compactMap { $0.toDomain() }
    }

    func batchGetCompanyBriefs(
        symbols: [String],
        localeIdentifier: String
    ) async throws -> [CompanyBrief] {
        let sanitized = Self.sanitizeRestrictedSymbols(symbols)
        guard !sanitized.isEmpty else {
            return []
        }

        let batchSize = Self.maxBatchSymbols
        var briefs: [CompanyBrief] = []
        for start in stride(from: 0, to: sanitized.count, by: batchSize) {
            let batch = Array(sanitized[start..<min(start + batchSize, sanitized.count)])
            let response: BatchGetCompanyBriefsResponseDTO = try await connect.post(
                path: APIPaths.VicuServer.Companies.batchGetCompanyBriefs,
                body: BatchGetCompanyBriefsRequestDTO(
                    symbols: batch,
                    locale: localeIdentifier
                ),
                auth: .requiredAppSession,
                retryPolicy: .onStaleConnection
            )
            briefs.append(contentsOf: response.briefs.compactMap { $0.toDomain() })
        }
        return briefs
    }

    func batchGetAssetLogos(symbols: [String]) async throws -> [AssetLogo] {
        guard !symbols.isEmpty else { return [] }
        let response: BatchGetAssetLogosResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Companies.batchGetAssetLogos,
            body: ["symbols": symbols],
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return (response.logos ?? []).compactMap { $0.toDomain() }
    }

    func getAssetLogo(symbol: String) async throws -> AssetLogo? {
        let response: GetAssetLogoResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Companies.getAssetLogo,
            body: ["symbol": symbol],
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.logo?.toDomain()
    }

    static func sanitizeRestrictedSymbols(_ rawSymbols: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(rawSymbols.count, maxRestrictedSymbols))

        for raw in rawSymbols {
            let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
                .replacingOccurrences(of: "-", with: ".")
                .replacingOccurrences(of: "/", with: ".")
            guard (1...maxSymbolLength).contains(normalized.count),
                  let first = normalized.first,
                  first.isASCII && (first.isLetter || first.isNumber),
                  normalized.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }),
                  seen.insert(normalized).inserted
            else {
                continue
            }
            result.append(normalized)
            if result.count >= maxRestrictedSymbols {
                break
            }
        }
        return result
    }
}

private struct SearchCompaniesRequestDTO: Encodable, Sendable {
    let query: String
    let locale: String
    let scope: String
    let symbols: [String]
    let limit: Int
}

struct SearchCompaniesResponseDTO: Decodable, Sendable {
    let hits: [CompanySearchHitDTO]

    enum CodingKeys: String, CodingKey {
        case hits
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.hits = try container.decodeIfPresent([CompanySearchHitDTO].self, forKey: .hits) ?? []
    }
}

struct CompanySearchHitDTO: Decodable, Sendable {
    let symbol: String?
    let nameEn: String?
    let nameZh: String?
    let nameHk: String?
    let exchange: String?
    let fractionable: Bool?
    let isEtf: Bool?
    let marketCap: Double?

    enum CodingKeys: String, CodingKey {
        case symbol
        case nameEn
        case nameZh
        case nameHk
        case exchange
        case fractionable
        case isEtf
        case marketCap
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        self.nameEn = try container.decodeIfPresent(String.self, forKey: .nameEn)
        self.nameZh = try container.decodeIfPresent(String.self, forKey: .nameZh)
        self.nameHk = try container.decodeIfPresent(String.self, forKey: .nameHk)
        self.exchange = try container.decodeIfPresent(String.self, forKey: .exchange)
        self.fractionable = try container.decodeIfPresent(Bool.self, forKey: .fractionable)
        self.isEtf = try container.decodeIfPresent(Bool.self, forKey: .isEtf)
        self.marketCap = container.decodeProtoDoubleIfPresent(forKey: .marketCap)
    }

    func toDomain() -> CompanySearchHit? {
        guard let symbol = VicuProtoJSON.nonEmptyString(symbol)?.uppercased() else {
            return nil
        }
        return CompanySearchHit(
            symbol: symbol,
            nameEn: VicuProtoJSON.nonEmptyString(nameEn),
            nameZh: VicuProtoJSON.nonEmptyString(nameZh),
            nameHk: VicuProtoJSON.nonEmptyString(nameHk),
            exchange: VicuProtoJSON.nonEmptyString(exchange)?.uppercased(),
            isETF: isEtf ?? false,
            isFractionable: fractionable ?? false,
            marketCap: marketCap
        )
    }
}

private struct BatchGetCompanyBriefsRequestDTO: Encodable, Sendable {
    let symbols: [String]
    let locale: String
}

private struct BatchGetCompanyBriefsResponseDTO: Decodable, Sendable {
    let briefs: [CompanyBriefDTO]

    enum CodingKeys: String, CodingKey {
        case briefs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.briefs = try container.decodeIfPresent([CompanyBriefDTO].self, forKey: .briefs) ?? []
    }
}

private struct CompanyBriefDTO: Decodable, Sendable {
    let symbol: String?
    let nameEn: String?
    let nameZh: String?
    let sector: String?
    let tagline: String?
    let marketCap: Double?

    enum CodingKeys: String, CodingKey {
        case symbol
        case nameEn
        case nameZh
        case sector
        case tagline
        case marketCap
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        self.nameEn = try container.decodeIfPresent(String.self, forKey: .nameEn)
        self.nameZh = try container.decodeIfPresent(String.self, forKey: .nameZh)
        self.sector = try container.decodeIfPresent(String.self, forKey: .sector)
        self.tagline = try container.decodeIfPresent(String.self, forKey: .tagline)
        self.marketCap = container.decodeProtoDoubleIfPresent(forKey: .marketCap)
    }

    func toDomain() -> CompanyBrief? {
        guard let symbol = VicuProtoJSON.nonEmptyString(symbol)?.uppercased() else {
            return nil
        }
        return CompanyBrief(
            symbol: symbol,
            nameEn: VicuProtoJSON.nonEmptyString(nameEn),
            nameZh: VicuProtoJSON.nonEmptyString(nameZh),
            sector: VicuProtoJSON.nonEmptyString(sector),
            tagline: VicuProtoJSON.nonEmptyString(tagline),
            marketCap: marketCap
        )
    }
}

private struct BatchGetAssetLogosResponseDTO: Decodable, Sendable {
    let logos: [AssetLogoDTO]?
}

private struct GetAssetLogoResponseDTO: Decodable, Sendable {
    let logo: AssetLogoDTO?
}

private struct AssetLogoDTO: Decodable, Sendable {
    let symbol: String?
    let defaultUrl: String?
    let darkUrl: String?

    func toDomain() -> AssetLogo? {
        guard let symbol = VicuProtoJSON.nonEmptyString(symbol)?.uppercased(),
              let defaultURL = Self.httpsURL(from: defaultUrl) else {
            return nil
        }
        return AssetLogo(
            symbol: symbol,
            defaultURL: defaultURL,
            darkURL: Self.httpsURL(from: darkUrl)
        )
    }

    private static func httpsURL(from raw: String?) -> URL? {
        guard let url = VicuProtoJSON.nonEmptyString(raw).flatMap(URL.init(string:)),
              url.scheme?.lowercased() == "https",
              let host = url.host(),
              !host.isEmpty else {
            return nil
        }
        return url
    }
}
