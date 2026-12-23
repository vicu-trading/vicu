import Foundation
import OSLog
import Synchronization

enum RealtimeConnectionState: Equatable, Sendable {
    case idle
    case suspended
    case connecting
    case live
    case waiting(RealtimeFailure)
}

enum RealtimeEvent: Equatable, Sendable {
    case state(RealtimeConnectionState)
    case subscribed(RealtimeFeed)
    case refused(RealtimeFeed, reason: String)
    case frame(Data)
    case price(RealtimePrice)
}

final class RealtimeSubscription: Sendable {
    private let onCancel: Mutex<(@Sendable () -> Void)?>

    init(onCancel: @escaping @Sendable () -> Void) {
        self.onCancel = Mutex(onCancel)
    }

    deinit {
        cancel()
    }

    func cancel() {
        let action = onCancel.withLock { action in
            defer { action = nil }
            return action
        }
        action?()
    }
}

actor RealtimeConnection {
    struct Timing: Sendable {
        var firstReply: Duration = .seconds(15)
        var heartbeat: Duration = .seconds(20)
        var heartbeatReply: Duration = .seconds(15)
        var acknowledgement: Duration = .seconds(20)
        var stableAfter: Duration = .seconds(10)
    }

    private struct Consumer {
        let feeds: Set<RealtimeFeed>
        let receive: @Sendable (RealtimeEvent) -> Void
    }

    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "Realtime")

    private typealias Action = @Sendable (isolated RealtimeConnection) -> Void
    private nonisolated let actions: AsyncStream<Action>.Continuation

    private let transport: any RealtimeTransport
    private let policy: ReconnectPolicy
    private let timing: Timing

    private var consumers: [UUID: Consumer] = [:]
    private var registry = SubscriptionRegistry()
    private var state = RealtimeConnectionState.idle
    private var isSuspended = false
    private var loop: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var unansweredRetry: Task<Void, Never>?
    private var acknowledgements: [Int: Task<Void, Never>] = [:]
    private var socket: (any RealtimeSocket)?
    private var receivedCount = 0
    private var liveSince: ContinuousClock.Instant?

    init(transport: any RealtimeTransport, policy: ReconnectPolicy = ReconnectPolicy(), timing: Timing = Timing()) {
        self.transport = transport
        self.policy = policy
        self.timing = timing
        let (stream, continuation) = AsyncStream<Action>.makeStream()
        actions = continuation
        Task { [weak self] in
            for await action in stream {
                guard let self else { break }
                await action(self)
            }
        }
    }

    deinit {
        actions.finish()
    }

    nonisolated func subscribe(
        to feeds: Set<RealtimeFeed>,
        receive: @escaping @Sendable (RealtimeEvent) -> Void
    ) -> RealtimeSubscription {
        let id = UUID()
        enqueue { $0.add(id, Consumer(feeds: feeds, receive: receive)) }
        return RealtimeSubscription { [weak self] in
            self?.enqueue { $0.remove(id) }
        }
    }

    nonisolated func setSuspended(_ suspended: Bool) {
        enqueue {
            $0.isSuspended = suspended
            $0.reconcile()
        }
    }

    nonisolated func restart() {
        enqueue {
            $0.stop()
            $0.reconcile()
        }
    }

    private nonisolated func enqueue(_ action: @escaping Action) {
        actions.yield(action)
    }

    private func add(_ id: UUID, _ consumer: Consumer) {
        let request = registry.add(id, to: consumer.feeds)
        reconcile()
        consumers[id] = consumer
        consumer.receive(.state(state))
        send(request)
    }

    private func remove(_ id: UUID) {
        guard let consumer = consumers.removeValue(forKey: id) else { return }
        let released = registry.remove(id, from: consumer.feeds)
        if !released.isEmpty {
            send(.unsubscribe(released))
            cancelResolvedTimeouts()
        }
        reconcile()
    }

    private func reconcile() {
        guard !isSuspended, !registry.isEmpty else {
            stop()
            setState(isSuspended ? .suspended : .idle)
            return
        }
        guard loop == nil else { return }
        setState(.connecting)
        loop = Task { await run() }
    }

    private func stop() {
        loop?.cancel()
        loop = nil
        closeSocket()
    }

    private func closeSocket() {
        watchdog?.cancel()
        watchdog = nil
        unansweredRetry?.cancel()
        unansweredRetry = nil
        acknowledgements.values.forEach { $0.cancel() }
        acknowledgements.removeAll()
        socket?.close()
        socket = nil
        liveSince = nil
        registry.close()
    }

    private func run() async {
        var attempt = 0
        var hasRefreshedSession = false
        while !Task.isCancelled {
            setState(.connecting)
            var failure = await connect()
            guard !Task.isCancelled else { return }
            if let liveSince, ContinuousClock.now - liveSince >= timing.stableAfter {
                attempt = 0
                if ContinuousClock.now - liveSince >= policy.refusedDelay {
                    hasRefreshedSession = false
                }
            }
            closeSocket()
            setState(.waiting(failure))
            Self.logger.debug("connection ended: \(failure.message, privacy: .public)")

            if failure == .sessionExpired, !hasRefreshedSession {
                do {
                    try await transport.refreshSession()
                    hasRefreshedSession = true
                    continue
                } catch {
                    guard !Task.isCancelled else { return }
                    failure = RealtimeFailure(error)
                    setState(.waiting(failure))
                }
            }
            try? await Task.sleep(for: policy.delay(after: failure, attempt: attempt, jitter: .random(in: 0...1)))
            attempt += 1
        }
    }

    private func connect() async -> RealtimeFailure {
        do {
            let socket = try await transport.open()
            guard !Task.isCancelled else {
                socket.close()
                return .lost("")
            }
            self.socket = socket
            watchdog = Task { [receivedCount] in await watch(socket, initialCount: receivedCount) }
            send(.ping)
            send(registry.open())
            while true {
                let data = try await socket.receive()
                guard !Task.isCancelled else { return .lost("") }
                receivedCount += 1
                if state != .live {
                    liveSince = .now
                    setState(.live)
                }
                handle(RealtimeCodec.decode(data))
            }
        } catch {
            return RealtimeFailure(error)
        }
    }

    private func watch(_ socket: any RealtimeSocket, initialCount: Int) async {
        guard await receivesMessage(since: initialCount, within: timing.firstReply) else { return socket.close() }
        while !Task.isCancelled {
            try? await Task.sleep(for: timing.heartbeat)
            guard !Task.isCancelled else { return }
            let seen = receivedCount
            send(.ping)
            guard await receivesMessage(since: seen, within: timing.heartbeatReply) else { return socket.close() }
        }
    }

    private func receivesMessage(since seen: Int, within limit: Duration) async -> Bool {
        try? await Task.sleep(for: limit)
        return Task.isCancelled || receivedCount != seen
    }

    private func handle(_ message: RealtimeMessage) {
        switch message {
        case .subscribed(let feeds, let symbolLimit):
            for feed in feeds where registry.confirm(feed) {
                deliver(.subscribed(feed), to: feed)
            }
            cancelResolvedTimeouts()
            if let symbolLimit { send(registry.applySymbolLimit(symbolLimit)) }
        case .unsubscribed(let feeds):
            for feed in feeds { registry.released(feed) }
            if let first = feeds.first { send(registry.retryCapacityLimited(after: first)) }
        case .refused(let feed, let reason):
            guard registry.refuse(feed, capacityLimited: reason == "too many topics") else { return }
            cancelResolvedTimeouts()
            deliver(.refused(feed, reason: reason), to: feed)
        case .frame(let topic, let data):
            guard registry.isActive(.topic(topic)) else { return }
            deliver(.frame(data), to: .topic(topic))
        case .price(let price):
            guard registry.isActive(.symbol(price.symbol)) else { return }
            deliver(.price(price), to: .symbol(price.symbol))
        case .notice(let text):
            Self.logger.notice("server notice: \(text, privacy: .public)")
        case .other:
            break
        }
    }

    private func send(_ request: SubscriptionRequest?) {
        guard let request else { return }
        send(.subscribe(request.feeds))
        acknowledgements[request.id] = Task { [weak self, timing] in
            try? await Task.sleep(for: timing.acknowledgement)
            guard !Task.isCancelled else { return }
            await self?.expire(request)
        }
    }

    private func cancelResolvedTimeouts() {
        guard !acknowledgements.isEmpty else { return }
        let pending = registry.pendingRequestIDs
        for id in acknowledgements.keys where !pending.contains(id) {
            acknowledgements.removeValue(forKey: id)?.cancel()
        }
    }

    private func send(_ command: RealtimeCommand) {
        guard let socket else { return }
        RealtimeCodec.encode(command).forEach(socket.send)
    }

    private func expire(_ request: SubscriptionRequest) {
        acknowledgements[request.id] = nil
        let (retry, abandoned) = registry.expire(request)
        if !abandoned.isEmpty {
            send(.unsubscribe(abandoned))
            if unansweredRetry == nil {
                unansweredRetry = Task {
                    try? await Task.sleep(for: policy.refusedDelay)
                    guard !Task.isCancelled else { return }
                    unansweredRetry = nil
                    send(registry.retryUnanswered())
                }
            }
        }
        for feed in abandoned {
            deliver(.refused(feed, reason: "no answer"), to: feed)
        }
        send(retry)
    }

    private func deliver(_ event: RealtimeEvent, to feed: RealtimeFeed) {
        for id in registry.consumers(of: feed) {
            consumers[id]?.receive(event)
        }
    }

    private func setState(_ next: RealtimeConnectionState) {
        guard state != next else { return }
        state = next
        for consumer in consumers.values {
            consumer.receive(.state(next))
        }
    }
}
