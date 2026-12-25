import SwiftUI

@MainActor
final class AppFeedback {
    private struct Outcome {
        let event: FeedbackEvent
        var key: OrderFeedbackPolicy.Key?
    }

    static var shared = AppFeedback(output: FeedbackEngine())
    private static let submissionDelay: Duration = .milliseconds(280)

    private let output: any FeedbackOutput
    private var preferences: UserPreferences?
    private var policy = FeedbackPolicy()
    private var orders = OrderFeedbackPolicy()
    private var pending: [OrderFeedbackPolicy.Key: Task<Void, Never>] = [:]
    private var outcomes: [Outcome] = []
    private var outcomeTask: Task<Void, Never>?
    private var isActive = false
    private var currentIdentity: () -> String? = { nil }

    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(output: any FeedbackOutput) {
        self.output = output
    }

    static func play(_ event: FeedbackEvent) {
        shared.emit(event)
    }

    func configure(_ preferences: UserPreferences, active: Bool, currentIdentity: @escaping () -> String?) {
        self.currentIdentity = currentIdentity
        self.preferences = preferences
        setActive(active)
    }

    func setActive(_ active: Bool) {
        isActive = active
        if active {
            prepare()
        } else {
            cancelPending()
            output.suspend()
        }
    }

    func prepare() {
        guard isActive, let settings = preferences?[FeedbackPreferences.key] else { return }
        output.prepare(sounds: settings.sounds, haptics: settings.haptics)
    }

    func prepareHaptics() {
        guard isActive, preferences?[FeedbackPreferences.key].haptics == true else { return }
        output.prepareHaptics()
    }

    func cancelPending() {
        for task in pending.values { task.cancel() }
        pending.removeAll()
        outcomeTask?.cancel()
        outcomeTask = nil
        outcomes.removeAll()
    }

    func emit(_ event: FeedbackEvent, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard isActive else { return }
        if FeedbackCatalog.pattern(for: event).group == .order {
            announce(Outcome(event: event), at: now)
        } else {
            deliver(Outcome(event: event), at: now)
        }
    }

    func preview(_ event: FeedbackEvent) {
        guard isActive, let settings = preferences?[FeedbackPreferences.key] else { return }
        let pattern = FeedbackCatalog.pattern(for: event).applying(settings)
        guard !pattern.isSilent else { return }
        output.play(pattern)
    }

    func handleNotification(_ feedback: ForegroundOrderFeedback) -> Bool {
        guard isActive, feedback.identity == currentIdentity() else { return false }
        let key = OrderFeedbackPolicy.Key(identityID: feedback.identity, orderID: feedback.id)
        if OrderFeedbackPolicy.event(status: feedback.status) != nil {
            order(identityID: feedback.identity, id: feedback.id, status: feedback.status)
        }
        let isQueued = outcomes.contains { $0.key == key }
        if isQueued || orders.playedRecently(key, at: uptime) { return true }
        orders.noteSystemSound(key, at: uptime)
        return false
    }

    func order(
        identityID: String, id: String, status: String?, submission: Bool = false,
        changedAt: Date? = nil, now: Date = Date()
    ) {
        guard let key = key(identityID: identityID, id: id) else { return }
        if OrderFeedbackPolicy.endsSubmission(status) {
            cancelSubmission(key)
            return
        }
        if OrderFeedbackPolicy.isWorking(status), !submission, orders.confirmReplacement(key) {
            announce(Outcome(event: .orderReplaced, key: key), at: uptime)
            return
        }
        guard let event = OrderFeedbackPolicy.event(status: status, submission: submission),
              orders.record(event, key: key) else { return }
        cancelSubmission(key)
        guard isActive, OrderFeedbackPolicy.isFresh(changedAt, now: now) else { return }
        guard event == .orderSubmitted else {
            announce(Outcome(event: event, key: key), at: uptime)
            return
        }
        pending[key] = Task { [weak self] in
            try? await Task.sleep(for: Self.submissionDelay)
            guard !Task.isCancelled, let self else { return }
            pending[key] = nil
            announce(Outcome(event: .orderSubmitted, key: key), at: uptime)
        }
    }

    func orderAmended(identityID: String, id: String, isConfirmed: Bool) {
        guard let key = key(identityID: identityID, id: id) else { return }
        if isConfirmed {
            announce(Outcome(event: .orderReplaced, key: key), at: uptime)
        } else {
            orders.awaitReplacement(key)
        }
    }

    func holdSubmission(identityID: String, id: String, for status: String) {
        guard OrderFeedbackPolicy.event(status: status) != nil,
              let key = key(identityID: identityID, id: id) else { return }
        cancelSubmission(key)
    }

    func isTracking(identityID: String, id: String) -> Bool {
        key(identityID: identityID, id: id).map(orders.hasRecord(of:)) ?? false
    }

    private func key(identityID: String, id: String) -> OrderFeedbackPolicy.Key? {
        guard identityID == currentIdentity(), !id.isEmpty, !identityID.isEmpty else { return nil }
        return .init(identityID: identityID, orderID: id)
    }

    private func cancelSubmission(_ key: OrderFeedbackPolicy.Key) {
        pending.removeValue(forKey: key)?.cancel()
    }

    private func announce(_ outcome: Outcome, at now: TimeInterval) {
        guard isActive, preferences?[FeedbackPreferences.key].silences(outcome.event) == false else { return }
        guard let delay = policy.outcomeDelay(outcome.event, at: now),
              !outcomes.contains(where: { $0.event == outcome.event }) else {
            if let key = outcome.key { orders.notePlayed(key, at: now) }
            return
        }
        if delay == 0, outcomeTask == nil {
            deliver(outcome, at: now)
            return
        }
        outcomes.append(outcome)
        guard outcomeTask == nil else { return }
        outcomeTask = Task { [weak self] in
            while let next = self?.outcomes.first?.event {
                let delay = self.flatMap { $0.policy.outcomeDelay(next, at: $0.uptime) } ?? 0
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                deliver(outcomes.removeFirst(), at: uptime)
            }
            self?.outcomeTask = nil
        }
    }

    private func deliver(_ outcome: Outcome, at now: TimeInterval) {
        guard isActive, let settings = preferences?[FeedbackPreferences.key] else { return }
        if let key = outcome.key, key.identityID != currentIdentity() { return }
        guard var pattern = policy.resolve(outcome.event, settings: settings, at: now) else { return }
        if let key = outcome.key {
            if orders.systemSoundedRecently(key, at: now) { pattern.sound = nil }
            orders.notePlayed(key, at: now)
        }
        guard !pattern.isSilent else { return }
        output.play(pattern)
    }
}

extension View {
    func appFeedback<Value: Equatable>(
        _ event: FeedbackEvent,
        trigger: Value,
        when condition: @escaping (Value, Value) -> Bool = { _, _ in true }
    ) -> some View {
        onChange(of: trigger) { old, new in
            if condition(old, new) { AppFeedback.play(event) }
        }
    }
}

@MainActor
extension Binding where Value: Equatable & Sendable {
    func withFeedback(_ event: FeedbackEvent) -> Binding<Value> {
        Binding(
            get: { wrappedValue },
            set: { next in
                if wrappedValue != next { AppFeedback.play(event) }
                wrappedValue = next
            }
        )
    }
}
