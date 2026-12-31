import Foundation

struct PositionCloseLimits: Sendable {
    let expectedSide: String
    let maxQty: String
    let positionKey: String
}

struct Holding: Codable, Hashable, Identifiable, Sendable {
    let assetID: String?
    let symbol: String
    let exchange: String?
    let assetClass: String?
    let assetMarginable: Bool?
    let quantity: String?
    let quantityAvailable: String?
    let averageEntryPrice: String?
    let side: String?
    var marketValue: String?
    let costBasis: String?
    var unrealizedPL: String?
    var unrealizedPLPC: String?
    var unrealizedIntradayPL: String?
    var unrealizedIntradayPLPC: String?
    var currentPrice: String?
    let lastDayPrice: String?
    var changeToday: String?
    var currency: String? = nil
    var nonstandard: Bool? = nil
    var repeatIndex: Int? = nil
    var positionKey: String? = nil
    var closeRestricted: Bool? = nil
    var contractMultiplier: String? = nil

    var id: String {
        let base = positionKey ?? assetID ?? symbol
        guard !isTradableBySymbol || repeatIndex != nil else { return base }
        return [
            base,
            isSideUnknown ? "unknown-side" : nil,
            nonstandard == true ? "nonstandard" : nil,
            closeRestricted == true ? "restricted" : nil,
            repeatIndex.map(String.init)
        ].compactMap { $0 }.joined(separator: "|")
    }
    var currencyCode: String { currency ?? "USD" }
    var assetCategory: PositionAssetCategory {
        PositionAssetCategory(position: self)
    }

    var isUSMarketTradable: Bool {
        guard !symbol.isNonUSMarketSymbol else {
            return false
        }
        if let rawExchange = exchange?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           ["HK", "SG", "SH", "SZ"].contains(rawExchange) {
            return false
        }
        return true
    }

    enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case symbol
        case exchange
        case assetClass = "asset_class"
        case assetMarginable = "asset_marginable"
        case quantity = "qty"
        case quantityAvailable = "qty_available"
        case averageEntryPrice = "avg_entry_price"
        case side
        case marketValue = "market_value"
        case costBasis = "cost_basis"
        case unrealizedPL = "unrealized_pl"
        case unrealizedPLPC = "unrealized_plpc"
        case unrealizedIntradayPL = "unrealized_intraday_pl"
        case unrealizedIntradayPLPC = "unrealized_intraday_plpc"
        case currentPrice = "current_price"
        case lastDayPrice = "lastday_price"
        case changeToday = "change_today"
        case currency
        case nonstandard
        case repeatIndex = "repeat_index"
        case positionKey = "position_key"
        case closeRestricted = "close_restricted"
        case contractMultiplier = "contract_multiplier"
    }
}

extension Array where Element == Holding {
    func inCurrency(_ currencyCode: String) -> [Holding] {
        filter { $0.currencyCode.caseInsensitiveCompare(currencyCode) == .orderedSame }
    }

    func numberingRepeats() -> [Holding] {
        var counts: [String: Int] = [:]
        return map { holding in
            let count = counts[holding.id, default: 0] + 1
            counts[holding.id] = count
            guard count > 1 else { return holding }
            var repeated = holding
            repeated.repeatIndex = count
            return repeated
        }
    }

    var tradingPosition: Holding? {
        guard let first else { return nil }
        guard contains(where: { $0.positionKey != nil }) else { return first }
        let available = filter(\.isTradableBySymbol)
        if available.count == 1 { return available[0] }
        var restricted = first
        restricted.closeRestricted = true
        return restricted
    }

    func current(_ holding: Holding) -> Holding? {
        if let match = first(where: { $0.id == holding.id }) {
            return match
        }
        guard holding.positionKey == nil else { return nil }
        let sameSymbol = filter {
            $0.positionKey == nil && $0.symbol.caseInsensitiveCompare(holding.symbol) == .orderedSame
                && ($0.nonstandard == true) == (holding.nonstandard == true)
                && ($0.closeRestricted == true) == (holding.closeRestricted == true)
        }
        return sameSymbol.count == 1 ? sameSymbol.first : nil
    }
}

enum PositionAssetCategory: String, CaseIterable, Identifiable, Sendable {
    case stock
    case etf
    case option
    case crypto

    var id: String { rawValue }

    var title: String {
        title(locale: AppLocale.current)
    }

    func title(locale: Locale) -> String {
        switch self {
        case .stock:
            L10n.PositionCategory.title(self, locale: locale)
        case .etf:
            L10n.PositionCategory.title(self, locale: locale)
        case .option:
            L10n.PositionCategory.title(self, locale: locale)
        case .crypto:
            L10n.PositionCategory.title(self, locale: locale)
        }
    }

    var systemImage: String {
        switch self {
        case .stock:
            AppIcon.Position.stock
        case .etf:
            AppIcon.Position.etf
        case .option:
            AppIcon.Position.option
        case .crypto:
            AppIcon.Position.crypto
        }
    }

    var emptyTitle: String {
        emptyTitle(locale: AppLocale.current)
    }

    func emptyTitle(locale: Locale) -> String {
        switch self {
        case .stock:
            L10n.PositionCategory.emptyTitle(self, locale: locale)
        case .etf:
            L10n.PositionCategory.emptyTitle(self, locale: locale)
        case .option:
            L10n.PositionCategory.emptyTitle(self, locale: locale)
        case .crypto:
            L10n.PositionCategory.emptyTitle(self, locale: locale)
        }
    }

    init(symbol: String, assetClass: String? = nil) {
        let normalizedAssetClass = assetClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().replacingOccurrences(of: " ", with: "")

        if normalizedAssetClass.contains("crypto") || normalizedSymbol.contains("/") {
            self = .crypto
            return
        }

        if normalizedAssetClass.contains("option") || Self.looksLikeOptionSymbol(normalizedSymbol) {
            self = .option
            return
        }

        if normalizedAssetClass.contains("etf") || Self.knownETFSymbols.contains(normalizedSymbol) {
            self = .etf
            return
        }

        self = .stock
    }

    fileprivate init(position: Holding) {
        self.init(symbol: position.symbol, assetClass: position.assetClass)
    }

    private static func looksLikeOptionSymbol(_ symbol: String) -> Bool {
        guard symbol.count >= 15 else {
            return false
        }

        let contractSuffix = symbol.suffix(15)
        let date = contractSuffix.prefix(6)
        let type = contractSuffix.dropFirst(6).prefix(1)
        let strike = contractSuffix.suffix(8)

        return date.allSatisfy(\.isNumber)
            && (type == "C" || type == "P")
            && strike.allSatisfy(\.isNumber)
    }

    private static let knownETFSymbols: Set<String> = [
        "ARKK", "BIL", "BOXX", "DIA", "EEM", "EFA", "GLD", "HYG", "IAU", "ICLN",
        "IEF", "IJH", "IWM", "IYR", "KWEB", "LQD", "MBB", "QQQ", "SCHD", "SHV",
        "SHY", "SLV", "SMH", "SOXX", "SPY", "TLT", "TQQQ", "UNG", "USO", "VEA",
        "VGT", "VNQ", "VOO", "VTI", "VTV", "VUG", "VXUS", "XBI", "XLE", "XLF",
        "XLK", "XLU", "XLY"
    ]
}

extension String {
    var isNonUSMarketSymbol: Bool {
        let normalized = trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return [".HK", ".SG", ".SH", ".SZ"].contains { normalized.hasSuffix($0) }
    }
}

extension Holding {
    static let unknownSide = "unknown"

    var isSideUnknown: Bool { side == Self.unknownSide }

    var isTradableBySymbol: Bool { !isSideUnknown && nonstandard != true && closeRestricted != true }

    var isClosable: Bool {
        guard isTradableBySymbol, repeatIndex == nil else { return false }
        if positionKey != nil, assetCategory == .option {
            guard let available = NumberParser.decimal(from: quantityAvailable), available != 0 else { return false }
        }
        return true
    }

    var isShort: Bool {
        switch side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "short": true
        case "long", Self.unknownSide: false
        default: (NumberParser.decimal(from: quantity) ?? 0) < 0
        }
    }

    var signedQuantity: Decimal? {
        guard !isSideUnknown else { return nil }
        return NumberParser.decimal(from: quantity).map { isShort ? -abs($0) : abs($0) }
    }
}
