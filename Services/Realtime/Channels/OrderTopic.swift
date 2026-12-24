import Foundation

extension RealtimeTopic where Frame == OrderUpdate {
    static let orders = RealtimeTopic("orders") { try? JSONDecoder().decode(OrderUpdate.self, from: $0) }
}

struct OrderUpdate: Decodable, Equatable, Sendable {
    let identityID: String
    let orderID: String
    let status: String
    private let hasFilledQuantity: Bool

    var hasFill: Bool {
        ["filled", "partially_filled"].contains(status) || hasFilledQuantity
    }

    var affectsBalances: Bool {
        hasFill || ["canceled", "expired", "rejected", "replaced"].contains(status)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identityID = try container.decode(String.self, forKey: .identityID)
        orderID = try container.decode(String.self, forKey: .orderID)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        hasFilledQuantity = try container.decodeIfPresent(String.self, forKey: .filledQuantity)
            .flatMap { Decimal(string: $0) }
            .map { $0 > 0 } ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case identityID = "identity_id"
        case orderID = "order_id"
        case status
        case filledQuantity = "filled_quantity"
    }
}
