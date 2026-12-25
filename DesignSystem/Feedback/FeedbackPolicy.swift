import Foundation

struct FeedbackPolicy {
    static let mergeWindow: TimeInterval = 0.12
    static let outcomeSpacing: TimeInterval = 0.42

    private var last: [FeedbackPattern.Group: TimeInterval] = [:]
    private var lastChart: FeedbackEvent?
    private var lastOrder: FeedbackEvent?

    mutating func resolve(_ event: FeedbackEvent, settings: FeedbackPreferences, at now: TimeInterval) -> FeedbackPattern? {
        var pattern = FeedbackCatalog.pattern(for: event).applying(settings)
        guard !pattern.isSilent else { return nil }
        let group = pattern.group
        let elapsed = now - (last[group] ?? -.infinity)
        switch group {
        case .order:
            if event == .orderPartial || event == .orderSubmitted || lastOrder == event {
                guard elapsed >= pattern.interval else { return nil }
            }
            lastOrder = event
        case .chart:
            let marksBoundary = lastChart == .chartTick && event != .chartTick
            guard marksBoundary || elapsed >= pattern.interval else { return nil }
            lastChart = event
        case .step:
            guard elapsed >= pattern.interval else { return nil }
            if elapsed < 0.15, pattern.haptic != nil { pattern.haptic = .micro }
        case .choice, .action, .keypad, .alert:
            guard elapsed >= pattern.interval else { return nil }
        }
        last[group] = now
        return pattern
    }

    func outcomeDelay(_ event: FeedbackEvent, at now: TimeInterval) -> TimeInterval? {
        guard let lastOrder, let played = last[.order] else { return 0 }
        let elapsed = now - played
        if event == lastOrder, elapsed < Self.mergeWindow { return nil }
        let spacing = FeedbackCatalog.pattern(for: lastOrder).sound == nil ? Self.mergeWindow : Self.outcomeSpacing
        return max(0, spacing - elapsed)
    }
}

struct OrderFeedbackPolicy {
    struct Key: Hashable, Sendable {
        let identityID: String
        let orderID: String
    }

    enum Request: Sendable {
        case submission, change
    }

    private struct Entry {
        var event: FeedbackEvent?
        var playedAt: TimeInterval?
        var systemSoundAt: TimeInterval?
        var amendment: AlpacaReplaceOrderRequest?
        var submissionSuperseded = false
    }

    static let capacity = 512
    static let notificationWindow: TimeInterval = 15
    static let freshness: TimeInterval = 60

    private var entries: [Key: Entry] = [:]
    private var keys: [Key] = []

    static func failure(_ error: Error, of request: Request) -> FeedbackEvent? {
        if error.isRequestCancellation { return nil }
        if error is OrderDraftError { return .warning }
        switch error as? BrokerError {
        case .brokerRejected: return request == .submission ? .orderRejected : .error
        case .oauthReconnectRequired, .unsupportedCapability: return .warning
        case .outcomeUnknown, nil: return .orderUnknown
        }
    }

    static func event(status: String?, submission: Bool = false) -> FeedbackEvent? {
        switch normalized(status) {
        case "fill", "filled": .orderFilled
        case "partial_fill", "partially_filled": .orderPartial
        case "canceled", "cancelled": .orderCanceled
        case "replaced": .orderReplaced
        case "rejected": .orderRejected
        default: submission && isWorking(status) ? .orderSubmitted : nil
        }
    }

    static func isWorking(_ status: String?) -> Bool {
        switch normalized(status) {
        case "new", "accepted", "accepted_for_bidding", "pending_new", "held", "pending_submit", "pending", "open": true
        default: false
        }
    }

    static func endsSubmission(_ status: String?) -> Bool {
        switch normalized(status) {
        case "expired", "done_for_day", "stopped", "suspended", "pending_cancel", "pending_replace": true
        default: false
        }
    }

    static func settled(_ earlier: String, _ later: String) -> String {
        progress(earlier) > progress(later) ? earlier : later
    }

    private static func progress(_ status: String) -> Int {
        switch normalized(status) {
        case "partial_fill", "partially_filled": 1
        case "fill", "filled", "canceled", "cancelled", "replaced", "rejected", "expired", "done_for_day": 2
        default: 0
        }
    }

    static func isFresh(_ changedAt: Date?, now: Date) -> Bool {
        guard let changedAt else { return true }
        return now.timeIntervalSince(changedAt) <= freshness
    }

    func hasRecord(of key: Key) -> Bool {
        entries[key]?.event != nil
    }

    mutating func record(_ event: FeedbackEvent, key: Key) -> Bool {
        if event == .orderSubmitted, entries[key]?.submissionSuperseded == true { return false }
        if let previous = entries[key]?.event {
            guard previous == .orderSubmitted || previous == .orderPartial,
                  event != previous, event != .orderSubmitted else { return false }
        }
        update(key) {
            $0.event = event
            $0.amendment = nil
        }
        return true
    }

    mutating func supersedeSubmission(_ key: Key, status: String?) {
        let cancelsAmendment = Self.endsSubmission(status) && Self.normalized(status) != "pending_replace"
        update(key) {
            $0.submissionSuperseded = true
            if cancelsAmendment { $0.amendment = nil }
        }
    }

    mutating func awaitReplacement(_ key: Key, request: AlpacaReplaceOrderRequest) {
        if let previous = entries[key]?.event, previous != .orderSubmitted && previous != .orderPartial { return }
        update(key) {
            $0.submissionSuperseded = true
            $0.amendment = request
        }
    }

    mutating func confirmReplacement(_ key: Key, order: AlpacaOrder) -> Bool {
        guard let request = entries[key]?.amendment, Self.isWorking(order.status), order.reflects(request) else {
            return false
        }
        update(key) { $0.amendment = nil }
        return true
    }

    mutating func cancelAmendments() {
        for key in keys where entries[key]?.amendment != nil { entries[key]?.amendment = nil }
    }

    mutating func notePlayed(_ key: Key, at now: TimeInterval) {
        update(key) { $0.playedAt = now }
    }

    mutating func noteSystemSound(_ key: Key, at now: TimeInterval) {
        update(key) { $0.systemSoundAt = now }
    }

    func playedRecently(_ key: Key, at now: TimeInterval) -> Bool {
        Self.isRecent(entries[key]?.playedAt, at: now)
    }

    func systemSoundedRecently(_ key: Key, at now: TimeInterval) -> Bool {
        Self.isRecent(entries[key]?.systemSoundAt, at: now)
    }

    private static func isRecent(_ moment: TimeInterval?, at now: TimeInterval) -> Bool {
        moment.map { now - $0 <= notificationWindow } ?? false
    }

    private static func normalized(_ status: String?) -> String? {
        status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private mutating func update(_ key: Key, _ change: (inout Entry) -> Void) {
        if entries[key] == nil {
            if keys.count >= Self.capacity { entries.removeValue(forKey: keys.removeFirst()) }
            keys.append(key)
        }
        change(&entries[key, default: Entry()])
    }
}

struct ForegroundOrderFeedback: Sendable {
    let identity: String
    let id: String
    let status: String?

    init?(category: String, userInfo: [AnyHashable: Any]) {
        let payload = userInfo["vicu"] as? [AnyHashable: Any] ?? userInfo
        guard category == NotificationPolicy.Category.orderStatus || payload["type"] as? String == "order",
              let identity = payload["identity_id"] as? String, !identity.isEmpty,
              let id = payload["order_id"] as? String, !id.isEmpty else { return nil }
        self.identity = identity
        self.id = id
        status = payload["event"] as? String ?? payload["status"] as? String
    }
}
