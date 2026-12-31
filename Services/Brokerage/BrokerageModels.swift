import Foundation

struct BrokerageAccount: Sendable, Equatable {
    let identityID: String
    let provider: BrokerProvider?
    let environment: TradeEnvironment?
    let accountNumber: String
    let currency: String
    let netAssets: Decimal?
    let cash: Decimal?
    let buyingPower: Decimal?
    let longMarketValue: Decimal?
    let shortMarketValue: Decimal?
    let dayProfitLoss: Decimal?
    let unrealizedProfitLoss: Decimal?
    let initialMargin: Decimal?
    let maintenanceMargin: Decimal?
    let canTrade: Bool
    var precision: BrokerPrecision? = nil

    var hasMargin: Bool {
        [initialMargin, maintenanceMargin].contains { ($0 ?? 0) != 0 }
    }
}

struct BrokeragePortfolio: Sendable, Equatable {
    let account: BrokerageAccount
    let holdings: [Holding]
}

struct GetPortfolioRequestDTO: Encodable, Sendable {
    let identityId: String
}

struct GetPortfolioResponseDTO: Decodable, Sendable {
    let account: BrokerageAccountDTO?
    let holdings: [HoldingDTO]?

    var positions: [Holding] {
        (holdings ?? []).compactMap { $0.toModel() }.numberingRepeats()
    }
}

struct HoldingDTO: Decodable, Sendable {
    var symbol: String?
    var name: String?
    var assetClass: String?
    var market: String?
    var currency: String?
    var side: String?
    var quantity: String?
    var availableQuantity: String?
    var averageCost: String?
    var multiplier: String?
    var lastPrice: String?
    var previousClose: String?
    var marketValue: String?
    var costBasis: String?
    var unrealizedProfitLoss: String?
    var unrealizedProfitLossRatio: String?
    var dayProfitLoss: String?
    var dayChangeRatio: String?
    var nonstandard: Bool?
    var positionKey: String?
    var closeRestricted: Bool?

    func toModel() -> Holding? {
        guard let symbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines), !symbol.isEmpty else {
            return nil
        }
        let market = market?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return Holding(
            assetID: nil,
            symbol: symbol,
            exchange: (market?.isEmpty == false && market != "US") ? market : nil,
            assetClass: Self.assetClass(assetClass),
            assetMarginable: nil,
            quantity: VicuProtoJSON.canonicalDecimalString(quantity),
            quantityAvailable: VicuProtoJSON.canonicalDecimalString(availableQuantity),
            averageEntryPrice: VicuProtoJSON.canonicalDecimalString(averageCost),
            side: Self.side(side),
            marketValue: VicuProtoJSON.canonicalDecimalString(marketValue),
            costBasis: VicuProtoJSON.canonicalDecimalString(costBasis),
            unrealizedPL: VicuProtoJSON.canonicalDecimalString(unrealizedProfitLoss),
            unrealizedPLPC: VicuProtoJSON.canonicalDecimalString(unrealizedProfitLossRatio),
            unrealizedIntradayPL: VicuProtoJSON.canonicalDecimalString(dayProfitLoss),
            unrealizedIntradayPLPC: intradayRatio,
            currentPrice: VicuProtoJSON.canonicalDecimalString(lastPrice),
            lastDayPrice: VicuProtoJSON.canonicalDecimalString(previousClose),
            changeToday: VicuProtoJSON.canonicalDecimalString(dayChangeRatio),
            currency: currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().nilIfEmpty,
            nonstandard: nonstandard,
            positionKey: VicuProtoJSON.nonEmptyString(positionKey),
            closeRestricted: closeRestricted,
            contractMultiplier: VicuProtoJSON.canonicalDecimalString(multiplier)
        )
    }

    private var intradayRatio: String? {
        guard let dayPL = NumberParser.decimal(from: dayProfitLoss),
              let marketValue = NumberParser.decimal(from: marketValue) else {
            return nil
        }
        let base = abs(marketValue - dayPL)
        guard base != 0 else { return nil }
        return NSDecimalNumber(decimal: dayPL / base).stringValue
    }

    private static func assetClass(_ value: String?) -> String? {
        switch value {
        case "ASSET_CLASS_EQUITY": "us_equity"
        case "ASSET_CLASS_OPTION": "us_option"
        case "ASSET_CLASS_CRYPTO": "crypto"
        default: nil
        }
    }

    private static func side(_ value: String?) -> String {
        switch value {
        case "HOLDING_SIDE_LONG": "long"
        case "HOLDING_SIDE_SHORT": "short"
        default: Holding.unknownSide
        }
    }
}

struct BrokerageAccountDTO: Decodable, Sendable {
    var identityId: String?
    var provider: String?
    var env: String?
    var accountNumber: String?
    var currency: String?
    var netAssets: String?
    var cash: String?
    var buyingPower: String?
    var longMarketValue: String?
    var shortMarketValue: String?
    var dayProfitLoss: String?
    var unrealizedProfitLoss: String?
    var initialMargin: String?
    var maintenanceMargin: String?
    var canTrade: Bool?
    var precision: BrokerPrecisionDTO?

    func toModel() -> BrokerageAccount {
        let resolvedProvider = Self.provider(provider)
        return BrokerageAccount(
            identityID: identityId ?? "",
            provider: resolvedProvider,
            environment: Self.environment(env),
            accountNumber: accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            currency: currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().nilIfEmpty ?? "USD",
            netAssets: NumberParser.decimal(from: netAssets),
            cash: NumberParser.decimal(from: cash),
            buyingPower: NumberParser.decimal(from: buyingPower),
            longMarketValue: NumberParser.decimal(from: longMarketValue),
            shortMarketValue: NumberParser.decimal(from: shortMarketValue),
            dayProfitLoss: NumberParser.decimal(from: dayProfitLoss),
            unrealizedProfitLoss: NumberParser.decimal(from: unrealizedProfitLoss),
            initialMargin: NumberParser.decimal(from: initialMargin),
            maintenanceMargin: NumberParser.decimal(from: maintenanceMargin),
            canTrade: canTrade ?? false,
            precision: precision?.toModel(for: resolvedProvider)
        )
    }

    fileprivate static func provider(_ value: String?) -> BrokerProvider? {
        guard let value else { return nil }
        return BrokerProvider(rawValue: value.replacingOccurrences(of: "BROKER_PROVIDER_", with: "").lowercased())
    }

    private static func environment(_ value: String?) -> TradeEnvironment? {
        guard let value else { return nil }
        return TradeEnvironment(rawValue: value.replacingOccurrences(of: "ACCOUNT_ENV_", with: "").lowercased())
    }
}

struct GetInstrumentRequestDTO: Encodable, Sendable {
    let symbol: String
}

struct GetInstrumentResponseDTO: Decodable, Sendable {
    let instrument: BrokerageInstrumentDTO?
}

struct BrokerageInstrumentDTO: Decodable, Sendable {
    var symbol: String?
    var name: String?
    var exchange: String?
    var assetClass: String?
    var active: Bool?

    func toAlpacaAsset() -> AlpacaAsset {
        let normalizedSymbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        let isActive = active ?? false
        return AlpacaAsset(
            id: normalizedSymbol,
            assetClass: Self.assetClass(assetClass),
            exchange: exchange?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            symbol: normalizedSymbol,
            name: name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            status: isActive ? "active" : "inactive",
            tradable: isActive,
            marginable: nil,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: nil,
            easyToBorrow: nil,
            borrowStatus: nil,
            fractionable: nil,
            attributes: nil
        )
    }

    private static func assetClass(_ value: String?) -> String? {
        switch value {
        case "ASSET_CLASS_EQUITY": "us_equity"
        case "ASSET_CLASS_OPTION": "us_option"
        case "ASSET_CLASS_CRYPTO": "crypto"
        default: nil
        }
    }
}

struct ListBrokersRequestDTO: Encodable, Sendable {}

struct ListBrokersResponseDTO: Decodable, Sendable {
    struct Broker: Decodable, Sendable {
        let provider: String?
        let connectable: Bool?
    }

    let brokers: [Broker]?

    var connectableBrokers: [BrokerProvider] {
        (brokers ?? []).filter { $0.connectable == true }.compactMap { BrokerageAccountDTO.provider($0.provider) }
    }
}

struct GetBrokerPrecisionsRequestDTO: Encodable, Sendable {}

struct GetBrokerPrecisionsResponseDTO: Decodable, Sendable {
    let precisions: [BrokerPrecisionEntryDTO]?
}

struct BrokerPrecisionEntryDTO: Decodable, Sendable {
    var provider: String?
    var precision: BrokerPrecisionDTO?

    func toEntry() -> (BrokerProvider, BrokerPrecision)? {
        guard let brokerProvider = BrokerageAccountDTO.provider(provider),
              let precision else {
            return nil
        }
        return (brokerProvider, precision.toModel(for: brokerProvider))
    }
}

struct BrokerPrecisionDTO: Decodable, Sendable {
    var shareQuantityDecimals: Int?
    var equityPriceDecimals: Int?
    var subDollarPriceDecimals: Int?
    var optionPriceDecimals: Int?
    var moneyDecimals: Int?
    var percentDecimals: Int?

    func toModel(for provider: BrokerProvider? = nil) -> BrokerPrecision {
        let fallback = BrokerPrecision.defaultPrecision(for: provider)
        return BrokerPrecision(
            shareQuantityDecimals: shareQuantityDecimals ?? fallback.shareQuantityDecimals,
            equityPriceDecimals: equityPriceDecimals ?? fallback.equityPriceDecimals,
            subDollarPriceDecimals: subDollarPriceDecimals ?? fallback.subDollarPriceDecimals,
            optionPriceDecimals: optionPriceDecimals ?? fallback.optionPriceDecimals,
            moneyDecimals: moneyDecimals ?? fallback.moneyDecimals,
            percentDecimals: percentDecimals ?? fallback.percentDecimals
        ).normalized()
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
