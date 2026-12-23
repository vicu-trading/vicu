import Foundation

enum AssetRealtimeConnectionStatus: Equatable, Sendable {
    case connecting
    case authenticating
    case subscribing
    case live
    case reconnecting(String)
    case disconnected
    case failed(String)

    var title: String {
        switch self {
        case .connecting:
            "Connecting"
        case .authenticating:
            "Authenticating"
        case .subscribing:
            "Subscribing"
        case .live:
            "Live"
        case .reconnecting:
            "Reconnecting"
        case .disconnected:
            "Offline"
        case .failed:
            "Unavailable"
        }
    }
}

struct RealtimeInterruption {
    private var isInterrupted = false

    mutating func ends(with status: AssetRealtimeConnectionStatus) -> Bool {
        switch status {
        case .reconnecting, .disconnected:
            isInterrupted = true
            return false
        case .live:
            defer { isInterrupted = false }
            return isInterrupted
        case .connecting, .authenticating, .subscribing, .failed:
            return false
        }
    }
}

enum AssetRealtimeEvent: Sendable {
    case connection(AssetRealtimeConnectionStatus)
    case trade(AlpacaRealtimeTrade)
    case quote(AlpacaRealtimeQuote)
    case minuteBar(AlpacaRealtimeBar)
    case updatedBar(AlpacaRealtimeBar)
    case dailyBar(AlpacaRealtimeBar)
    case status(AlpacaRealtimeTradingStatus)
}

enum AlpacaRealtimeChannel: String, CaseIterable, Hashable, Sendable {
    case trades
    case quotes
    case bars
    case updatedBars
    case dailyBars
    case statuses

    static let assetDetail: Set<AlpacaRealtimeChannel> = [
        .trades,
        .quotes,
        .bars,
        .updatedBars,
        .dailyBars,
        .statuses
    ]

    static let quoteOnly: Set<AlpacaRealtimeChannel> = [.quotes]
    static let tradeQuote: Set<AlpacaRealtimeChannel> = [.trades, .quotes]
}

struct AlpacaRealtimeTrade: Sendable, Equatable {
    let symbol: String
    let price: Double?
    let size: Double?
    let exchange: String?
    let timestamp: String?
    let conditions: [String]?
    let tape: String?
    var previousClose: Double? = nil
}

struct AlpacaRealtimeQuote: Sendable, Equatable {
    let symbol: String
    let askExchange: String?
    let askPrice: Double?
    let askSize: Double?
    let bidExchange: String?
    let bidPrice: Double?
    let bidSize: Double?
    let conditions: [String]?
    let timestamp: String?
    let tape: String?

    var spread: Double? {
        guard let askPrice, let bidPrice else {
            return nil
        }

        return max(0, askPrice - bidPrice)
    }
}

struct AlpacaRealtimeBar: Sendable, Equatable {
    let symbol: String
    let open: Double?
    let high: Double?
    let low: Double?
    let close: Double?
    let volume: Double?
    let vwap: Double?
    let tradeCount: Double?
    let timestamp: String?

    var marketBar: AlpacaMarketBar {
        AlpacaMarketBar(
            symbol: symbol,
            open: open,
            high: high,
            low: low,
            close: close,
            volume: volume,
            vwap: vwap,
            tradeCount: tradeCount,
            timestamp: timestamp
        )
    }
}

struct AlpacaRealtimeTradingStatus: Sendable, Equatable {
    let symbol: String
    let statusCode: String?
    let statusMessage: String?
    let reasonCode: String?
    let reasonMessage: String?
    let timestamp: String?
    let tape: String?
}

struct AlpacaActivityEvent: Decodable, Identifiable, Equatable, Sendable {
    let accountID: String
    let at: String?
    let eventID: String
    let activityType: String
    let activitySubtype: String?
    let refID: String
    let status: String?
    let executedAt: String?
    let settleDate: String?
    let quantity: String?
    let price: String?
    let netAmount: String?
    let currency: String?
    let swapRate: String?
    let swapFeeBps: String?
    let previousID: String?
    let details: [String: AlpacaActivityDetailsValue]

    var id: String { eventID }

    var symbol: String? {
        detailsString("symbol")
            ?? detailsString("new_symbol")
            ?? detailsString("old_symbol")
            ?? detailsString("underlying_symbol")
    }

    var side: String? {
        detailsString("side")
    }

    var orderID: String? {
        detailsString("order_id")
    }

    var executionType: String? {
        detailsString("execution_type")
    }

    var occurredAt: Date? {
        AlpacaDateParser.date(executedAt) ?? AlpacaDateParser.date(at) ?? AlpacaDateParser.date(settleDate)
    }

    enum CodingKeys: String, CodingKey {
        case accountID = "account_id"
        case at
        case eventID = "event_id"
        case activityType = "activity_type"
        case activitySubtype = "activity_subtype"
        case refID = "ref_id"
        case status
        case executedAt = "executed_at"
        case settleDate = "settle_date"
        case quantity = "qty"
        case price
        case netAmount = "net_amount"
        case currency
        case swapRate = "swap_rate"
        case swapFeeBps = "swap_fee_bps"
        case previousID = "previous_id"
        case details
    }

    private func detailsString(_ key: String) -> String? {
        guard let value = details[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }

        return value
    }
}

struct AlpacaTradeEvent: Decodable, Identifiable, Equatable, Sendable {
    let accountID: String?
    let at: String?
    let eventID: String?
    let eventULID: String?
    let event: String
    let timestamp: String?
    let order: AlpacaOrder
    let price: String?
    let quantity: String?
    let positionQuantity: String?
    let executionID: String?
    let previousExecutionID: String?

    var id: String {
        cursorID ?? [normalizedEvent, order.id, timestamp ?? at ?? ""].joined(separator: ":")
    }

    var cursorID: String? {
        eventULID ?? eventID
    }

    static func == (lhs: AlpacaTradeEvent, rhs: AlpacaTradeEvent) -> Bool {
        lhs.id == rhs.id
            && lhs.normalizedEvent == rhs.normalizedEvent
            && lhs.order.id == rhs.order.id
    }

    var normalizedEvent: String {
        event.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    enum CodingKeys: String, CodingKey {
        case accountID = "account_id"
        case at
        case eventID = "event_id"
        case eventULID = "event_ulid"
        case event
        case timestamp
        case order
        case price
        case quantity = "qty"
        case positionQuantity = "position_qty"
        case executionID = "execution_id"
        case previousExecutionID = "previous_execution_id"
    }

    init(
        accountID: String? = nil,
        at: String? = nil,
        eventID: String? = nil,
        eventULID: String? = nil,
        event: String,
        timestamp: String? = nil,
        order: AlpacaOrder,
        price: String? = nil,
        quantity: String? = nil,
        positionQuantity: String? = nil,
        executionID: String? = nil,
        previousExecutionID: String? = nil
    ) {
        self.accountID = accountID
        self.at = at
        self.eventID = eventID
        self.eventULID = eventULID
        self.event = event
        self.timestamp = timestamp
        self.order = order
        self.price = price
        self.quantity = quantity
        self.positionQuantity = positionQuantity
        self.executionID = executionID
        self.previousExecutionID = previousExecutionID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accountID = try container.decodeFlexibleStringIfPresent(forKey: .accountID)
        at = try container.decodeFlexibleStringIfPresent(forKey: .at)
        eventID = try container.decodeFlexibleStringIfPresent(forKey: .eventID)
        eventULID = try container.decodeFlexibleStringIfPresent(forKey: .eventULID)
        event = try container.decode(String.self, forKey: .event)
        timestamp = try container.decodeFlexibleStringIfPresent(forKey: .timestamp)
        order = try container.decode(AlpacaOrder.self, forKey: .order)
        price = try container.decodeFlexibleStringIfPresent(forKey: .price)
        quantity = try container.decodeFlexibleStringIfPresent(forKey: .quantity)
        positionQuantity = try container.decodeFlexibleStringIfPresent(forKey: .positionQuantity)
        executionID = try container.decodeFlexibleStringIfPresent(forKey: .executionID)
        previousExecutionID = try container.decodeFlexibleStringIfPresent(forKey: .previousExecutionID)
    }
}

enum AlpacaActivityDetailsValue: Decodable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: AlpacaActivityDetailsValue])
    case array([AlpacaActivityDetailsValue])
    case null

    var stringValue: String? {
        switch self {
        case .string(let value):
            value
        case .number(let value):
            String(value)
        case .bool(let value):
            value ? "true" : "false"
        case .object, .array, .null:
            nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode([String: AlpacaActivityDetailsValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([AlpacaActivityDetailsValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported activity details value."
            )
        }
    }
}

private extension KeyedDecodingContainer {
    func decodeFlexibleStringIfPresent(forKey key: Key) throws -> String? {
        guard contains(key), try !decodeNil(forKey: key) else {
            return nil
        }

        if let value = try? decode(String.self, forKey: key) {
            return value
        }

        if let value = try? decode(Int.self, forKey: key) {
            return String(value)
        }

        if let value = try? decode(Double.self, forKey: key) {
            return String(value)
        }

        return nil
    }
}
