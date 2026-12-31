import Foundation
import SwiftUI

struct OrderDraft: Equatable, Sendable {
    var symbol = "AAPL"
    var side: OrderSide = .buy
    var orderType: OrderType = .market
    var timeInForce: TimeInForce = .day
    var quantityText = ""
    var notionalText = ""
    var limitPriceText = ""
    var extendedHours = false
    var positionIntent: OrderPositionIntent?
    var positionKey: String?
    var takeProfitStopLossEnabled = false
    var takeProfitPriceText = ""
    var stopLossPriceText = ""
    var allowsLedgerDustSweep = false
    var usesCryptoQuantity = false

    static func newClientOrderID() -> String {
        "vicu-\(UUID().uuidString.lowercased())"
    }

    var normalizedSymbol: String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    var estimatedNotional: Decimal? {
        NumberParser.decimal(from: notionalText)
    }

    var hasTakeProfitPrice: Bool {
        guard takeProfitStopLossEnabled else { return false }
        let normalized = NumberText.trimTrailingZeros(takeProfitPriceText)
        return (NumberParser.decimal(from: normalized) ?? 0) > 0
    }

    var hasStopLossPrice: Bool {
        guard takeProfitStopLossEnabled else { return false }
        let normalized = NumberText.trimTrailingZeros(stopLossPriceText)
        return (NumberParser.decimal(from: normalized) ?? 0) > 0
    }

    func requestPayload(
        clientOrderID: String? = nil,
        precision: BrokerPrecision = AppPrecision.current
    ) throws -> AlpacaOrderRequest {
        let cleanSymbol = normalizedSymbol
        guard !cleanSymbol.isEmpty else {
            throw OrderDraftError.missingSymbol
        }

        let category = PositionAssetCategory(symbol: cleanSymbol)
        let isOptionContract = category == .option
        let maxQuantityScale: Int
        if isOptionContract {
            maxQuantityScale = 0
        } else if usesCryptoQuantity || category == .crypto {
            maxQuantityScale = BrokerPrecision.cryptoQuantityDecimals
        } else {
            maxQuantityScale = allowsLedgerDustSweep ? BrokerPrecision.maxShareQuantityDecimals : max(0, precision.shareQuantityDecimals)
        }
        let quantity = Self.normalizedSizeText(quantityText)
        let notional = Self.normalizedSizeText(notionalText)
        let limitPrice = orderType.requiresLimitPrice ? NumberText.trimTrailingZeros(limitPriceText) : ""

        guard !quantity.isEmpty || !notional.isEmpty else {
            throw OrderDraftError.missingSize
        }

        if !quantity.isEmpty, !notional.isEmpty {
            throw OrderDraftError.conflictingSize
        }

        if !quantity.isEmpty {
            try Self.requirePositiveDecimal(quantity, error: .invalidQuantity)
            if takeProfitStopLossEnabled,
               orderType == .limit,
               !extendedHours,
               (timeInForce == .day || timeInForce == .gtc),
               Self.isFractionalQuantityText(quantity) {
                throw OrderDraftError.takeProfitStopLossRequiresWholeShares
            }
            try Self.requireValidStockQuantity(quantity, maxFractionDigits: maxQuantityScale)
        }

        if !notional.isEmpty {
            try Self.requirePositiveDecimal(notional, error: .invalidNotional)
            if timeInForce != .day {
                throw OrderDraftError.notionalRequiresDay
            }
        }

        if orderType.requiresLimitPrice, limitPrice.isEmpty {
            throw OrderDraftError.missingLimitPrice
        }

        if !limitPrice.isEmpty {
            try Self.requirePositiveDecimal(limitPrice, error: .invalidLimitPrice)
            try Self.requireValidPriceIncrement(
                limitPrice,
                isOption: isOptionContract,
                precision: precision,
                error: .invalidLimitPriceIncrement
            )
        }

        if extendedHours, orderType != .limit || !(timeInForce == .day || timeInForce == .gtc) {
            throw OrderDraftError.extendedHoursRequiresLimitDayOrGTC
        }

        var orderClass: String?
        var takeProfitRequest: AlpacaTakeProfitRequest?
        var stopLossRequest: AlpacaStopLossRequest?

        if takeProfitStopLossEnabled {
            guard orderType == .limit else {
                throw OrderDraftError.takeProfitStopLossRequiresLimitOrder
            }

            guard !extendedHours else {
                throw OrderDraftError.takeProfitStopLossIncompatibleWithExtendedHours
            }

            guard timeInForce == .day || timeInForce == .gtc else {
                throw OrderDraftError.takeProfitStopLossRequiresDayOrGTC
            }

            if !notional.isEmpty || Self.isFractionalQuantityText(quantity) {
                throw OrderDraftError.takeProfitStopLossRequiresWholeShares
            }

            let takeProfitText = NumberText.trimTrailingZeros(takeProfitPriceText)
            let stopLossText = NumberText.trimTrailingZeros(stopLossPriceText)

            guard !takeProfitText.isEmpty || !stopLossText.isEmpty else {
                throw OrderDraftError.missingTakeProfitOrStopLoss
            }

            let limitPriceValue = NumberParser.decimal(from: limitPrice)

            if !takeProfitText.isEmpty {
                try Self.requirePositiveDecimal(takeProfitText, error: .invalidTakeProfitPrice)
                try Self.requireValidPriceIncrement(
                    takeProfitText,
                    isOption: isOptionContract,
                    precision: precision,
                    error: .invalidTakeProfitPriceIncrement
                )
                if let limitPriceValue, let takeProfitValue = NumberParser.decimal(from: takeProfitText) {
                    switch side {
                    case .buy:
                        guard takeProfitValue > limitPriceValue else {
                            throw OrderDraftError.takeProfitMustBeAboveLimitPrice
                        }
                    case .sell:
                        guard takeProfitValue < limitPriceValue else {
                            throw OrderDraftError.takeProfitMustBeBelowLimitPrice
                        }
                    }
                }
                takeProfitRequest = AlpacaTakeProfitRequest(limit_price: takeProfitText)
            }

            if !stopLossText.isEmpty {
                try Self.requirePositiveDecimal(stopLossText, error: .invalidStopLossPrice)
                try Self.requireValidPriceIncrement(
                    stopLossText,
                    isOption: isOptionContract,
                    precision: precision,
                    error: .invalidStopLossPriceIncrement
                )
                if let limitPriceValue, let stopLossValue = NumberParser.decimal(from: stopLossText) {
                    switch side {
                    case .buy:
                        guard stopLossValue < limitPriceValue else {
                            throw OrderDraftError.stopLossMustBeBelowLimitPrice
                        }
                    case .sell:
                        guard stopLossValue > limitPriceValue else {
                            throw OrderDraftError.stopLossMustBeAboveLimitPrice
                        }
                    }
                }
                stopLossRequest = AlpacaStopLossRequest(stop_price: stopLossText, limit_price: nil)
            }

            if takeProfitRequest != nil, stopLossRequest != nil {
                orderClass = "bracket"
            } else {
                orderClass = "oto"
            }
        }

        return AlpacaOrderRequest(
            symbol: cleanSymbol,
            qty: NumberText.nilIfEmpty(quantity),
            notional: NumberText.nilIfEmpty(notional),
            side: side.rawValue,
            type: orderType.rawValue,
            position_intent: positionIntent?.rawValue,
            time_in_force: timeInForce.rawValue,
            limit_price: NumberText.nilIfEmpty(limitPrice),
            stop_price: nil,
            trail_price: nil,
            trail_percent: nil,
            extended_hours: extendedHours ? true : nil,
            client_order_id: NumberText.nilIfEmpty(clientOrderID ?? ""),
            order_class: orderClass,
            take_profit: takeProfitRequest,
            stop_loss: stopLossRequest
        )
    }

    private static func isFractionalQuantityText(_ text: String) -> Bool {
        guard let value = NumberParser.decimal(from: text) else {
            return false
        }
        return AppPrecision.truncate(value, scale: 0) != value
    }

    private static func requirePositiveDecimal(_ text: String, error: OrderDraftError) throws {
        guard let value = NumberParser.decimal(from: text), value > 0 else {
            throw error
        }
    }

    static func normalizedSizeText(_ text: String) -> String {
        let normalized = NumberText.trimTrailingZeros(text)
        guard let value = NumberParser.decimal(from: normalized), value == 0 else {
            return normalized
        }
        return ""
    }

    private static func requireValidStockQuantity(_ text: String, maxFractionDigits: Int) throws {
        guard !text.isEmpty else {
            throw OrderDraftError.invalidQuantityFormat
        }

        let bytes = Array(text.utf8)
        var index = 0

        if bytes[index] == UInt8(ascii: "0") {
            index += 1
            if index < bytes.count, bytes[index] != UInt8(ascii: ".") {
                throw OrderDraftError.invalidQuantityFormat
            }
        } else if bytes[index] >= UInt8(ascii: "1"), bytes[index] <= UInt8(ascii: "9") {
            index += 1
            while index < bytes.count, bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                index += 1
            }
        } else {
            throw OrderDraftError.invalidQuantityFormat
        }

        if index < bytes.count {
            guard maxFractionDigits > 0, bytes[index] == UInt8(ascii: ".") else {
                throw OrderDraftError.invalidQuantityFormat
            }
            index += 1
            let fractionStart = index
            while index < bytes.count, bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                index += 1
            }
            let fractionCount = index - fractionStart
            guard index == bytes.count, fractionCount >= 1, fractionCount <= maxFractionDigits else {
                throw OrderDraftError.invalidQuantityFormat
            }
        }
    }

    private static func requireValidPriceIncrement(
        _ text: String,
        isOption: Bool = false,
        precision: BrokerPrecision = AppPrecision.current,
        error: OrderDraftError
    ) throws {
        guard let value = NumberParser.decimal(from: text) else {
            throw error
        }

        let fractionLength: Int
        if let decimalSeparatorIndex = text.firstIndex(of: ".") {
            fractionLength = text[text.index(after: decimalSeparatorIndex)...].count
        } else {
            fractionLength = 0
        }

        let maxAllowed = precision.priceDecimals(
            for: value,
            category: isOption ? .option : .stock
        )
        if fractionLength > maxAllowed {
            throw error
        }
    }
}

enum OrderSide: String, CaseIterable, Identifiable, Sendable {
    case buy
    case sell

    var id: String { rawValue }

    func titleText(locale: Locale) -> String {
        switch self {
        case .buy:
            L10n.Order.sideBuyText(locale: locale)
        case .sell:
            L10n.Order.sideSellText(locale: locale)
        }
    }

    var tradeActionTint: Color {
        switch self {
        case .buy:
            AppTheme.ColorToken.positive
        case .sell:
            AppTheme.ColorToken.negative
        }
    }
}

enum OrderPositionIntent: String, CaseIterable, Identifiable, Sendable {
    case buyToOpen = "buy_to_open"
    case buyToClose = "buy_to_close"
    case sellToOpen = "sell_to_open"
    case sellToClose = "sell_to_close"

    var isClosing: Bool { self == .buyToClose || self == .sellToClose }

    var id: String { rawValue }

    var side: OrderSide {
        switch self {
        case .buyToOpen, .buyToClose:
            .buy
        case .sellToOpen, .sellToClose:
            .sell
        }
    }

    var title: String {
        switch self {
        case .buyToOpen:
            "Buy to Open"
        case .buyToClose:
            "Buy to Close"
        case .sellToOpen:
            "Sell to Open"
        case .sellToClose:
            "Sell to Close"
        }
    }

    var shortTitle: String {
        switch self {
        case .buyToOpen:
            "Buy Open"
        case .buyToClose:
            "Buy Close"
        case .sellToOpen:
            "Sell Open"
        case .sellToClose:
            "Sell Close"
        }
    }
}

enum OrderType: String, CaseIterable, Identifiable, Sendable {
    case market
    case limit

    var id: String { rawValue }

    func titleText(locale: Locale) -> String {
        switch self {
        case .market:
            L10n.Order.typeMarketText(locale: locale)
        case .limit:
            L10n.Order.typeLimitText(locale: locale)
        }
    }

    var requiresLimitPrice: Bool {
        self == .limit
    }
}

enum TimeInForce: String, CaseIterable, Identifiable, Sendable {
    case day
    case gtc
    case opg
    case cls
    case ioc
    case fok

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
}

enum OrderDraftError: LocalizedError {
    case missingSymbol
    case missingSize
    case conflictingSize
    case invalidQuantity
    case invalidQuantityFormat
    case invalidNotional
    case missingLimitPrice
    case invalidLimitPrice
    case invalidLimitPriceIncrement
    case notionalRequiresDay
    case extendedHoursRequiresLimitDayOrGTC
    case takeProfitStopLossRequiresLimitOrder
    case takeProfitStopLossIncompatibleWithExtendedHours
    case takeProfitStopLossRequiresDayOrGTC
    case takeProfitStopLossRequiresWholeShares
    case missingTakeProfitOrStopLoss
    case invalidTakeProfitPrice
    case invalidTakeProfitPriceIncrement
    case takeProfitMustBeAboveLimitPrice
    case takeProfitMustBeBelowLimitPrice
    case invalidStopLossPrice
    case invalidStopLossPriceIncrement
    case stopLossMustBeBelowLimitPrice
    case stopLossMustBeAboveLimitPrice

    var errorDescription: String? {
        errorDescription(locale: AppLocale.current)
    }

    func errorDescription(locale: Locale) -> String {
        switch self {
        case .missingSymbol:
            L10n.Order.missingSymbol(locale: locale)
        case .missingSize:
            L10n.Order.missingSize(locale: locale)
        case .conflictingSize:
            L10n.Order.conflictingSize(locale: locale)
        case .invalidQuantity:
            L10n.Order.invalidQuantity(locale: locale)
        case .invalidQuantityFormat:
            L10n.Order.invalidQuantityFormat(locale: locale)
        case .invalidNotional:
            L10n.Order.invalidNotional(locale: locale)
        case .missingLimitPrice:
            L10n.Order.missingLimitPrice(locale: locale)
        case .invalidLimitPrice:
            L10n.Order.invalidLimitPrice(locale: locale)
        case .invalidLimitPriceIncrement:
            L10n.Order.invalidLimitPriceIncrement(locale: locale)
        case .notionalRequiresDay:
            L10n.Order.notionalRequiresDay(locale: locale)
        case .extendedHoursRequiresLimitDayOrGTC:
            L10n.Order.extendedHoursRequiresLimitDayOrGTC(locale: locale)
        case .takeProfitStopLossRequiresLimitOrder:
            L10n.Order.takeProfitStopLossRequiresLimitOrder(locale: locale)
        case .takeProfitStopLossIncompatibleWithExtendedHours:
            L10n.Order.takeProfitStopLossIncompatibleWithExtendedHours(locale: locale)
        case .takeProfitStopLossRequiresDayOrGTC:
            L10n.Order.takeProfitStopLossRequiresDayOrGTC(locale: locale)
        case .takeProfitStopLossRequiresWholeShares:
            L10n.Order.takeProfitStopLossRequiresWholeShares(locale: locale)
        case .missingTakeProfitOrStopLoss:
            L10n.Order.missingTakeProfitOrStopLoss(locale: locale)
        case .invalidTakeProfitPrice:
            L10n.Order.invalidTakeProfitPrice(locale: locale)
        case .invalidTakeProfitPriceIncrement:
            L10n.Order.invalidTakeProfitPriceIncrement(locale: locale)
        case .takeProfitMustBeAboveLimitPrice:
            L10n.Order.takeProfitMustBeAboveLimitPrice(locale: locale)
        case .takeProfitMustBeBelowLimitPrice:
            L10n.Order.takeProfitMustBeBelowLimitPrice(locale: locale)
        case .invalidStopLossPrice:
            L10n.Order.invalidStopLossPrice(locale: locale)
        case .invalidStopLossPriceIncrement:
            L10n.Order.invalidStopLossPriceIncrement(locale: locale)
        case .stopLossMustBeBelowLimitPrice:
            L10n.Order.stopLossMustBeBelowLimitPrice(locale: locale)
        case .stopLossMustBeAboveLimitPrice:
            L10n.Order.stopLossMustBeAboveLimitPrice(locale: locale)
        }
    }
}
