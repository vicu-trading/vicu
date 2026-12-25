import Foundation
import Synchronization

struct RealtimeTopic<Frame: Sendable>: Sendable {
    let name: String
    let decode: @Sendable (Data) -> Frame?

    init(_ name: String, decode: @escaping @Sendable (Data) -> Frame?) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.decode = decode
    }
}

struct LiveUpdate<Frame: Sendable>: Sendable {
    var isLive = false
    var needsRead = false
    var frames: [Frame] = []
    var refusal: String?
}

struct LiveUpdates<Frame: Sendable>: AsyncSequence, Sendable {
    let topic: RealtimeTopic<Frame>
    let realtime: any RealtimeSubscribing
    var lifetime: Duration?

    func makeAsyncIterator() -> Iterator {
        let mailbox = LiveMailbox(topic: topic)
        let subscription = realtime.subscribe(to: [.topic(topic.name)]) { mailbox.receive($0) }
        let timer = lifetime.map { duration in
            Task {
                try? await Task.sleep(for: duration)
                guard !Task.isCancelled else { return }
                subscription.cancel()
                mailbox.finish()
            }
        }
        let lifetimeToken = RealtimeSubscription {
            timer?.cancel()
            subscription.cancel()
            mailbox.finish()
        }
        return Iterator(mailbox: mailbox, signals: mailbox.signals.makeAsyncIterator(), subscription: lifetimeToken)
    }

    struct Iterator: AsyncIteratorProtocol {
        fileprivate let mailbox: LiveMailbox<Frame>
        fileprivate var signals: AsyncStream<Void>.Iterator
        let subscription: RealtimeSubscription

        var shouldRetryRead: Bool { mailbox.shouldRetryRead }

        mutating func next() async -> LiveUpdate<Frame>? {
            await next(isolation: nil)
        }

        mutating func next(isolation actor: isolated (any Actor)?) async -> LiveUpdate<Frame>? {
            while !Task.isCancelled, await signals.next(isolation: actor) != nil, !Task.isCancelled {
                if let update = mailbox.take() { return update }
            }
            subscription.cancel()
            return nil
        }
    }
}

private final class LiveMailbox<Frame: Sendable>: Sendable {
    private struct State {
        var update = LiveUpdate<Frame>()
        var hasNews = false
        var hasSubscribed = false
        var finished = false
    }

    let signals: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private let topic: RealtimeTopic<Frame>
    private let state = Mutex(State())

    init(topic: RealtimeTopic<Frame>) {
        self.topic = topic
        (signals, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func receive(_ event: RealtimeEvent) {
        let hasNews = state.withLock { state in
            guard !state.finished else { return false }
            switch event {
            case .subscribed:
                state.update.isLive = true
                state.update.refusal = nil
                state.update.needsRead = state.update.needsRead || state.hasSubscribed
                state.hasSubscribed = true
            case .frame(let data):
                guard state.update.isLive else { return false }
                if state.update.frames.count >= 128 {
                    state.update.frames.removeAll()
                    state.update.needsRead = true
                }
                if let frame = topic.decode(data) {
                    state.update.frames.append(frame)
                } else {
                    state.update.needsRead = true
                }
            case .refused(_, let reason):
                state.update = LiveUpdate(refusal: reason)
            case .state(let connection):
                guard connection != .live else { return false }
                if connection != .connecting { state.hasSubscribed = true }
                guard state.update.isLive else { return false }
                state.update = LiveUpdate()
            case .price:
                return false
            }
            state.hasNews = true
            return true
        }
        if hasNews {
            signal.yield()
        }
    }

    var shouldRetryRead: Bool {
        state.withLock { !$0.finished && $0.update.isLive && !$0.hasNews }
    }

    func take() -> LiveUpdate<Frame>? {
        state.withLock { state in
            guard state.hasNews else { return nil }
            let update = state.update
            state.update.frames = []
            state.update.needsRead = false
            state.hasNews = false
            return update
        }
    }

    func finish() {
        state.withLock {
            $0.finished = true
            $0.hasNews = false
        }
        signal.finish()
    }
}
