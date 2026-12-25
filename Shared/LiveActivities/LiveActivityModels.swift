import ActivityKit
import Foundation

enum OrderActivitySide: String, Codable, Hashable, Sendable {
    case buy
    case sell
    case other

    init(rawSide: String?) {
        switch rawSide?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "buy":
            self = .buy
        case "sell":
            self = .sell
        default:
            self = .other
        }
    }
}

enum OrderActivityPhase: String, Codable, Hashable, Sendable {
    case submitted
    case working
    case partiallyFilled
    case cancelRequested
    case filled
    case canceled
    case rejected
    case expired
    case replaced

    var isTerminal: Bool {
        switch self {
        case .filled, .canceled, .rejected, .expired, .replaced:
            true
        case .submitted, .working, .partiallyFilled, .cancelRequested:
            false
        }
    }
}

struct OrderActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var phase: OrderActivityPhase
        var statusTitle: String
        var detailLine: String
        var fillProgress: Double
        var fillRatioText: String
        var asOfText: String
        var actionTitle: String?
        var additionalOrdersText: String?
        var allowsCancellation: Bool
    }

    let orderID: String
    let symbol: String
    let side: OrderActivitySide
    let sideLabel: String
    let orderTypeLabel: String
}

struct SessionActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var phaseTitle: String
        var phaseSymbol: String
        var countdownLabel: String
        var sessionStart: Date
        var transitionAt: Date
        var cycleStart: Date
        var cycleEnd: Date
        var segments: [SessionActivitySegment]
        var summaryText: String?
        var summaryDirection: MarketDirection?
        var market: MarketColorMode?
        var trailingText: String?
    }

    let marketName: String
}

struct SessionActivitySegment: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let weight: Double
    let isActive: Bool
}
