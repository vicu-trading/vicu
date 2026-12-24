import Foundation

struct SubscriptionRequest: Equatable, Sendable {
    let id: Int
    let feeds: [RealtimeFeed]
}

struct SubscriptionRegistry {
    static let maxAttempts = 3
    private static let defaultSymbolLimit = 50

    private enum Phase: Equatable {
        case inactive
        case requested(id: Int, attempt: Int)
        case active
        case refused
        case capacityLimited
        case unanswered
    }

    private struct Entry {
        var consumers: Set<UUID> = []
        var phase = Phase.inactive
    }

    private var entries: [RealtimeFeed: Entry] = [:]
    private var pendingReleases: [RealtimeFeed: Int] = [:]
    private var isOpen = false
    private var lastRequestID = 0
    private var symbolLimit = Self.defaultSymbolLimit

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
        pendingReleases.removeAll()
        symbolLimit = Self.defaultSymbolLimit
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
            switch entry.phase {
            case .requested, .active:
                pendingReleases[feed, default: 0] += 1
                released.append(feed)
            case .inactive, .refused, .capacityLimited, .unanswered:
                break
            }
        }
        return released
    }

    mutating func released(_ feed: RealtimeFeed) {
        guard let count = pendingReleases[feed] else { return }
        pendingReleases[feed] = count > 1 ? count - 1 : nil
    }

    func isActive(_ feed: RealtimeFeed) -> Bool {
        entries[feed]?.phase == .active
    }

    var pendingRequestIDs: Set<Int> {
        Set(entries.values.compactMap {
            guard case .requested(let id, _) = $0.phase else { return nil }
            return id
        })
    }

    @discardableResult
    mutating func confirm(_ feed: RealtimeFeed) -> Bool {
        guard pendingReleases[feed] == nil, case .requested? = entries[feed]?.phase else { return false }
        entries[feed]?.phase = .active
        return true
    }

    mutating func refuse(_ feed: RealtimeFeed, capacityLimited: Bool) -> Bool {
        guard pendingReleases[feed] == nil, case .requested? = entries[feed]?.phase else { return false }
        entries[feed]?.phase = capacityLimited ? .capacityLimited : .refused
        return true
    }

    mutating func retryCapacityLimited(after release: RealtimeFeed) -> SubscriptionRequest? {
        let waiting = entries.keys.filter { feed in
            guard entries[feed]?.phase == .capacityLimited else { return false }
            switch (release, feed) {
            case (.topic, .topic), (.symbol, .symbol): return true
            default: return false
            }
        }
        return request(waiting, attempt: 1)
    }

    mutating func applySymbolLimit(_ limit: Int) -> SubscriptionRequest? {
        guard limit > 0, limit != symbolLimit else { return nil }
        symbolLimit = limit
        return request(entries.keys.filter { feed in
            guard case .symbol = feed else { return false }
            return entries[feed]?.phase == .capacityLimited
        }, attempt: 1)
    }

    mutating func retryUnanswered() -> SubscriptionRequest? {
        request(entries.keys.filter { entries[$0]?.phase == .unanswered }, attempt: 1)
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
        for feed in unanswered {
            entries[feed]?.phase = .unanswered
            pendingReleases[feed, default: 0] += 1
        }
        return (nil, unanswered)
    }

    private func needsRequest(_ feed: RealtimeFeed) -> Bool {
        switch entries[feed]?.phase {
        case .requested: return false
        case .active:
            if case .topic = feed { return true }
            return false
        case .inactive, .refused, .capacityLimited, .unanswered, nil: return true
        }
    }

    private mutating func request(_ feeds: some Collection<RealtimeFeed>, attempt: Int) -> SubscriptionRequest? {
        guard !feeds.isEmpty else { return nil }
        var selected = Array(feeds)
        if attempt == 1 {
            var slots = symbolLimit
            for (feed, entry) in entries {
                guard case .symbol = feed else { continue }
                switch entry.phase {
                case .active, .requested: slots -= 1
                default: break
                }
            }
            if selected.count > slots {
                selected.sort { lhs, rhs in
                    switch (lhs, rhs) {
                    case (.symbol(let a), .symbol(let b)): return a < b
                    case (.topic, .symbol): return true
                    default: return false
                    }
                }
            }
            selected.removeAll { feed in
                guard case .symbol = feed else { return false }
                guard slots > 0 else {
                    entries[feed]?.phase = .capacityLimited
                    return true
                }
                slots -= 1
                return false
            }
        }
        guard !selected.isEmpty else { return nil }
        lastRequestID += 1
        for feed in selected {
            entries[feed]?.phase = .requested(id: lastRequestID, attempt: attempt)
        }
        return SubscriptionRequest(id: lastRequestID, feeds: selected)
    }
}
