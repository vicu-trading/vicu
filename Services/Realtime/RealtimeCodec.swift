import Foundation

enum RealtimeFeed: Hashable, Sendable {
    case topic(String)
    case symbol(String)

    static func quotes(for rawSymbol: String) -> RealtimeFeed? {
        let symbol = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard symbol.wholeMatch(of: /\.?[A-Z0-9][A-Z0-9.]{0,47}/) != nil else { return nil }
        return .symbol(symbol)
    }
}

struct RealtimePrice: Equatable, Sendable {
    let symbol: String
    let price: Double
    let date: Date?
}

enum RealtimeCommand: Equatable, Sendable {
    case ping
    case subscribe([RealtimeFeed])
    case unsubscribe([RealtimeFeed])
}

enum RealtimeMessage: Equatable, Sendable {
    case subscribed([RealtimeFeed])
    case unsubscribed([RealtimeFeed])
    case refused(RealtimeFeed, reason: String)
    case frame(topic: String, Data)
    case price(RealtimePrice)
    case notice(String)
    case other
}

enum RealtimeCodec {
    static func encode(_ command: RealtimeCommand) -> [String] {
        switch command {
        case .ping: encode([Outbound(action: "ping")])
        case .subscribe(let feeds): encode(outbound("subscribe", feeds))
        case .unsubscribe(let feeds): encode(outbound("unsubscribe", feeds))
        }
    }

    static func decode(_ data: Data) -> RealtimeMessage {
        guard let inbound = try? JSONDecoder().decode(Inbound.self, from: data) else { return .other }
        switch inbound.type {
        case "topic":
            guard let topic = inbound.topic else { return .other }
            return .frame(topic: topic, payload(of: data) ?? Data())
        case "topic_subscribed":
            return inbound.topic.map { .subscribed([.topic($0)]) } ?? .other
        case "topic_unsubscribed":
            return inbound.topic.map { .unsubscribed([.topic($0)]) } ?? .other
        case "unsubscribed":
            return .unsubscribed((inbound.symbols ?? []).compactMap(RealtimeFeed.quotes))
        case "subscribed":
            return .subscribed((inbound.symbols ?? []).compactMap(RealtimeFeed.quotes))
        case "snapshot":
            return inbound.snapshot?.resolved.map(RealtimeMessage.price) ?? .other
        case "quote":
            return inbound.quote?.resolved.map(RealtimeMessage.price) ?? .other
        case "error":
            let reason = inbound.message ?? ""
            guard let topic = inbound.topic, !topic.isEmpty else { return .notice(reason) }
            return .refused(.topic(topic), reason: reason)
        default:
            return .other
        }
    }

    private static func outbound(_ action: String, _ feeds: [RealtimeFeed]) -> [Outbound] {
        var topics: [String] = []
        var symbols: [String] = []
        for feed in feeds {
            switch feed {
            case .topic(let name): topics.append(name)
            case .symbol(let symbol): symbols.append(symbol)
            }
        }
        var frames = topics.sorted().map { Outbound(action: "\(action)_topic", topic: $0) }
        if !symbols.isEmpty {
            frames.append(Outbound(action: action, symbols: symbols.sorted()))
        }
        return frames
    }

    private static func encode(_ frames: [Outbound]) -> [String] {
        let encoder = JSONEncoder()
        return frames.compactMap { frame in
            (try? encoder.encode(frame)).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    private static func payload(of message: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              let payload = object["data"],
              JSONSerialization.isValidJSONObject(payload)
        else { return nil }
        return try? JSONSerialization.data(withJSONObject: payload)
    }
}

private struct Outbound: Encodable {
    let action: String
    var symbols: [String]?
    var topic: String?
}

private struct Inbound: Decodable {
    let type: String
    let topic: String?
    let message: String?
    let symbols: [String]?
    let snapshot: Quote?
    let quote: Quote?

    struct Quote: Decodable {
        let symbol: String?
        let lastDone: Double?
        let effectivePrice: Double?
        let timestamp: Int64?
        let effectiveTimestamp: Int64?

        enum CodingKeys: String, CodingKey {
            case symbol
            case lastDone = "last_done"
            case effectivePrice = "effective_price"
            case timestamp
            case effectiveTimestamp = "effective_timestamp"
        }

        var resolved: RealtimePrice? {
            guard case .symbol(let symbol)? = symbol.flatMap(RealtimeFeed.quotes),
                  let price = [effectivePrice, lastDone].compactMap(\.self).first(where: { $0 > 0 })
            else { return nil }
            let seconds = [effectiveTimestamp, timestamp].compactMap(\.self).first { $0 > 0 }
            return RealtimePrice(
                symbol: symbol,
                price: price,
                date: seconds.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            )
        }
    }
}
