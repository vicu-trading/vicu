import Foundation

struct SubscriptionRequest: Equatable, Sendable {
    let id: Int
    let feeds: [RealtimeFeed]
}

struct SubscriptionRegistry {
    static let maxAttempts = 3

    private enum Phase: Equatable {
        case inactive
        case requested(id: Int, attempt: Int)
        case active
        case refused
    }

    private struct Entry {
        var consumers: Set<UUID> = []
        var phase = Phase.inactive
    }

    private var entries: [RealtimeFeed: Entry] = [:]
    private var isOpen = false
    private var lastRequestID = 0

    var isEmpty: Bool { entries.isEmpty }

    func consumers(of feed: RealtimeFeed) -> Set<UUID> {
        entries[feed]?.consumers ?? []
    }

    mutating func open() -> SubscriptionRequest? {
        isOpen = true
        return request(Array(entries.keys), attempt: 1)
    }

    mutating func close() {
        isOpen = false
        for feed in entries.keys {
            entries[feed]?.phase = .inactive
        }
    }

    mutating func add(_ consumer: UUID, to feeds: Set<RealtimeFeed>) -> SubscriptionRequest? {
        for feed in feeds {
            entries[feed, default: Entry()].consumers.insert(consumer)
        }
        guard isOpen else { return nil }
        return request(feeds.filter(needsRequest), attempt: 1)
    }

    mutating func remove(_ consumer: UUID, from feeds: Set<RealtimeFeed>) -> [RealtimeFeed] {
        var released: [RealtimeFeed] = []
        for feed in feeds {
            guard var entry = entries[feed], entry.consumers.remove(consumer) != nil else { continue }
            guard entry.consumers.isEmpty else {
                entries[feed] = entry
                continue
            }
            entries[feed] = nil
            if isOpen, entry.phase != .refused {
                released.append(feed)
            }
        }
        return released
    }

    mutating func confirm(_ feed: RealtimeFeed) {
        entries[feed]?.phase = .active
    }

    mutating func refuse(_ feed: RealtimeFeed) {
        entries[feed]?.phase = .refused
    }

    mutating func expire(_ request: SubscriptionRequest) -> (retry: SubscriptionRequest?, abandoned: [RealtimeFeed]) {
        var attempt = 0
        let unanswered = request.feeds.filter { feed in
            guard case .requested(request.id, let current)? = entries[feed]?.phase else { return false }
            attempt = current
            return true
        }
        guard attempt >= Self.maxAttempts else {
            return (self.request(unanswered, attempt: attempt + 1), [])
        }
        unanswered.forEach { refuse($0) }
        return (nil, unanswered)
    }

    private func needsRequest(_ feed: RealtimeFeed) -> Bool {
        if case .topic = feed { return true }
        return switch entries[feed]?.phase {
        case .active, .requested: false
        case .inactive, .refused, nil: true
        }
    }

    private mutating func request(_ feeds: some Collection<RealtimeFeed>, attempt: Int) -> SubscriptionRequest? {
        guard !feeds.isEmpty else { return nil }
        lastRequestID += 1
        for feed in feeds {
            entries[feed]?.phase = .requested(id: lastRequestID, attempt: attempt)
        }
        return SubscriptionRequest(id: lastRequestID, feeds: Array(feeds))
    }
}
