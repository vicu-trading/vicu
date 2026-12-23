import Foundation

extension RealtimeTopic where Frame == OptionQuoteFrame {
    static func option(contract: String) -> RealtimeTopic {
        RealtimeTopic("option:\(contract)") { try? JSONDecoder().decode(OptionQuoteFrame.self, from: $0) }
    }
}

struct OptionQuoteFrame: Decodable, Equatable, Sendable {
    let lastPrice: Decimal
    let previousClose: Decimal
    let impliedVolatility: Double?
    let date: Date?

    var referencePrice: Decimal? {
        [lastPrice, previousClose].first { $0 > 0 }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastPrice = try container.decode(Decimal.self, forKey: .lastPrice)
        previousClose = try container.decodeIfPresent(Decimal.self, forKey: .previousClose) ?? 0
        impliedVolatility = try container.decodeIfPresent(String.self, forKey: .impliedVolatility).flatMap(Double.init)
        date = try container.decodeIfPresent(Int64.self, forKey: .timestamp)
            .flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
    }

    private enum CodingKeys: String, CodingKey {
        case lastPrice = "last_done"
        case previousClose = "prev_close"
        case impliedVolatility = "implied_volatility"
        case timestamp
    }
}
