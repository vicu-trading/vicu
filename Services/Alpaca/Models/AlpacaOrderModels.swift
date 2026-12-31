import Foundation

struct AlpacaOrder: Codable, Identifiable, Sendable {
    let id: String
    let clientOrderID: String?
    let createdAt: String?
    let updatedAt: String?
    let submittedAt: String?
    let filledAt: String?
    let expiredAt: String?
    let canceledAt: String?
    let failedAt: String?
    let replacedAt: String?
    let replacedBy: String?
    let replaces: String?
    let assetID: String?
    let symbol: String
    let assetClass: String?
    let quantity: String?
    let filledQuantity: String?
    let filledAveragePrice: String?
    let notional: String?
    let orderClass: String?
    let orderType: String?
    let side: String?
    let type: String?
    let positionIntent: String?
    let timeInForce: String?
    let limitPrice: String?
    let stopPrice: String?
    let status: String?
    let extendedHours: Bool?
    let legs: [AlpacaOrder]?
    let trailPercent: String?
    let trailPrice: String?
    let highWaterMark: String?
    let subtag: String?
    let source: String?
    let expiresAt: String?
    var readOnly: Bool? = nil
    var nonstandard: Bool? = nil
    var contractMultiplier: String? = nil

    var rejectedAtSubmission: Bool {
        ["rejected", "failed"].contains(normalizedStatus ?? "")
    }

    var notionalMultiplier: Decimal? {
        guard assetClass?.lowercased() == "us_option" || symbol.count > 10 else { return 1 }
        if let value = NumberParser.decimal(from: contractMultiplier), value > 0 { return value }
        return nonstandard == true ? nil : 100
    }

    var summary: String {
        "\(side?.uppercased() ?? "ORDER") \(quantity ?? notional ?? "--") \(symbol) \(status ?? "")"
    }

    enum CodingKeys: String, CodingKey {
        case id
        case clientOrderID = "client_order_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case submittedAt = "submitted_at"
        case filledAt = "filled_at"
        case expiredAt = "expired_at"
        case canceledAt = "canceled_at"
        case failedAt = "failed_at"
        case replacedAt = "replaced_at"
        case replacedBy = "replaced_by"
        case replaces
        case assetID = "asset_id"
        case symbol
        case assetClass = "asset_class"
        case quantity = "qty"
        case filledQuantity = "filled_qty"
        case filledAveragePrice = "filled_avg_price"
        case notional
        case orderClass = "order_class"
        case orderType = "order_type"
        case side
        case type
        case positionIntent = "position_intent"
        case timeInForce = "time_in_force"
        case limitPrice = "limit_price"
        case stopPrice = "stop_price"
        case status
        case extendedHours = "extended_hours"
        case legs
        case trailPercent = "trail_percent"
        case trailPrice = "trail_price"
        case highWaterMark = "hwm"
        case subtag
        case source
        case expiresAt = "expires_at"
        case readOnly = "read_only"
        case nonstandard
        case contractMultiplier = "contract_multiplier"
    }
}

struct AlpacaTakeProfitRequest: Encodable, Equatable, Sendable {
    let limit_price: String
}

struct AlpacaStopLossRequest: Encodable, Equatable, Sendable {
    let stop_price: String
    let limit_price: String?
}

struct AlpacaOrderRequest: Encodable, Sendable {
    let symbol: String
    let qty: String?
    let notional: String?
    let side: String
    let type: String
    let position_intent: String?
    let time_in_force: String
    let limit_price: String?
    let stop_price: String?
    let trail_price: String?
    let trail_percent: String?
    let extended_hours: Bool?
    let client_order_id: String?
    let order_class: String?
    let take_profit: AlpacaTakeProfitRequest?
    let stop_loss: AlpacaStopLossRequest?
}

struct AlpacaReplaceOrderRequest: Encodable, Sendable {
    let qty: String?
    let notional: String?
    let time_in_force: String?
    let limit_price: String?
    let stop_price: String?
    let trail: String?
    let client_order_id: String?

    static func modify(
        field: AlpacaOrderPriceField,
        price: String?,
        quantity: String?,
        timeInForce: TimeInForce?
    ) -> AlpacaReplaceOrderRequest {
        AlpacaReplaceOrderRequest(
            qty: quantity,
            notional: nil,
            time_in_force: timeInForce?.rawValue,
            limit_price: field == .limitPrice ? price : nil,
            stop_price: field == .stopPrice ? price : nil,
            trail: field == .trail ? price : nil,
            client_order_id: nil
        )
    }
}

enum AlpacaOrderPriceField: String, Identifiable, Sendable {
    case limitPrice
    case stopPrice
    case trail

    var id: String { rawValue }

    func title(locale: Locale) -> String {
        switch self {
        case .limitPrice:
            L10n.string("orders.detail.limit_price", locale: locale)
        case .stopPrice:
            L10n.string("orders.detail.stop_price", locale: locale)
        case .trail:
            L10n.string("orders.detail.trail_price", locale: locale)
        }
    }

    func title(for order: AlpacaOrder, locale: Locale) -> String {
        if self == .trail,
           order.trailPrice?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
           !(order.trailPercent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return L10n.string("orders.detail.trail_percent", locale: locale)
        }
        return title(locale: locale)
    }

    func currentValue(in order: AlpacaOrder) -> String? {
        switch self {
        case .limitPrice:
            order.limitPrice
        case .stopPrice:
            order.stopPrice
        case .trail:
            order.trailPrice ?? order.trailPercent
        }
    }
}

extension AlpacaOrder {
    static func navigationPlaceholder(id: String, symbol: String?) -> AlpacaOrder {
        let normalizedSymbol = symbol?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let displaySymbol: String
        if let normalizedSymbol, !normalizedSymbol.isEmpty {
            displaySymbol = normalizedSymbol
        } else {
            displaySymbol = "--"
        }
        return AlpacaOrder(
            id: id,
            clientOrderID: nil,
            createdAt: nil,
            updatedAt: nil,
            submittedAt: nil,
            filledAt: nil,
            expiredAt: nil,
            canceledAt: nil,
            failedAt: nil,
            replacedAt: nil,
            replacedBy: nil,
            replaces: nil,
            assetID: nil,
            symbol: displaySymbol,
            assetClass: nil,
            quantity: nil,
            filledQuantity: nil,
            filledAveragePrice: nil,
            notional: nil,
            orderClass: nil,
            orderType: nil,
            side: nil,
            type: nil,
            positionIntent: nil,
            timeInForce: nil,
            limitPrice: nil,
            stopPrice: nil,
            status: nil,
            extendedHours: nil,
            legs: nil,
            trailPercent: nil,
            trailPrice: nil,
            highWaterMark: nil,
            subtag: nil,
            source: nil,
            expiresAt: nil
        )
    }

    var isUSMarketTradable: Bool {
        !symbol.isNonUSMarketSymbol
    }

    var isReplaced: Bool {
        normalizedStatus == "replaced" || isSupersededByReplacement
    }

    var isReadOnly: Bool { readOnly == true || nonstandard == true }

    var supportsCancellation: Bool {
        !isReadOnly && isCancellableByStatus
    }

    var isWorkingReadOnly: Bool {
        isReadOnly && isCancellableByStatus
    }

    private var isCancellableByStatus: Bool {
        guard isUSMarketTradable,
              !isSupersededByReplacement,
              let status = normalizedStatus else {
            return false
        }

        return Self.cancellableStatuses.contains(status)
    }

    var supportsPriceReplacement: Bool {
        guard !isReadOnly,
              isUSMarketTradable,
              !isMultiLegOptionOrder,
              editablePriceField != nil,
              !isNotionalOrder,
              !isSupersededByReplacement,
              let status = normalizedStatus else {
            return false
        }

        return Self.replaceableStatuses.contains(status)
    }

    var editablePriceField: AlpacaOrderPriceField? {
        switch normalizedType {
        case "limit":
            .limitPrice
        case "stop":
            .stopPrice
        case "stop_limit":
            limitPrice == nil && stopPrice != nil ? .stopPrice : .limitPrice
        case "trailing_stop":
            .trail
        default:
            nil
        }
    }

    var outcomeDate: Date? {
        let moment: String? = switch normalizedStatus {
        case "filled": filledAt
        case "canceled": canceledAt
        case "rejected": failedAt
        case "replaced": replacedAt
        default: nil
        }
        return AlpacaDateParser.date(moment ?? updatedAt)
    }

    func confirmsReplacement(_ request: AlpacaReplaceOrderRequest) -> Bool {
        (OrderFeedbackPolicy.isWorking(status) || normalizedStatus == "partially_filled") && reflects(request)
    }

    func reflects(_ request: AlpacaReplaceOrderRequest) -> Bool {
        if let wanted = request.time_in_force, wanted.lowercased() != timeInForce?.lowercased() { return false }
        if let wanted = request.client_order_id, wanted != clientOrderID { return false }
        return [
            (request.qty, quantity), (request.notional, notional),
            (request.limit_price, limitPrice), (request.stop_price, stopPrice),
            (request.trail, trailPrice ?? trailPercent)
        ].allSatisfy { wanted, actual in
            guard let wanted else { return true }
            guard let expected = NumberParser.decimal(from: wanted) else { return false }
            return NumberParser.decimal(from: actual) == expected
        }
    }

    private static let cancellableStatuses: Set<String> = [
        "accepted",
        "accepted_for_bidding",
        "new",
        "pending_new",
        "partially_filled",
        "held",
        "stopped",
        "suspended",
        "calculated"
    ]

    private static let replaceableStatuses: Set<String> = [
        "new",
        "partially_filled",
        "held"
    ]

    private var normalizedType: String {
        (type ?? orderType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var normalizedStatus: String? {
        let value = status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return value.isEmpty ? nil : value
    }

    private var isSupersededByReplacement: Bool {
        let hasReplacedBy = !(replacedBy?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasReplacedAt = !(replacedAt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasReplacedBy || hasReplacedAt
    }

    private var isNotionalOrder: Bool {
        guard let notional else {
            return false
        }

        return !notional.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
