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
    let realtime: any RealtimeServicing
    var lifetime: Duration?

    func makeAsyncIterator() -> Iterator {
        let mailbox = LiveMailbox(topic: topic)
        let subscription = realtime.subscribe(to: [.topic(topic.name)]) { mailbox.receive($0) }
        if let lifetime {
            mailbox.close(after: lifetime)
        }
        return Iterator(mailbox: mailbox, signals: mailbox.signals.makeAsyncIterator(), subscription: subscription)
    }

    struct Iterator: AsyncIteratorProtocol {
        fileprivate let mailbox: LiveMailbox<Frame>
        fileprivate var signals: AsyncStream<Void>.Iterator
        fileprivate let subscription: RealtimeSubscription

        mutating func next() async -> LiveUpdate<Frame>? {
            await next(isolation: nil)
        }

        mutating func next(isolation actor: isolated (any Actor)?) async -> LiveUpdate<Frame>? {
            while await signals.next(isolation: actor) != nil {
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
            switch event {
            case .subscribed:
                state.update.isLive = true
                state.update.refusal = nil
                state.update.needsRead = state.update.needsRead || state.hasSubscribed
                state.hasSubscribed = true
            case .frame(let data):
                if let frame = topic.decode(data) {
                    state.update.frames.append(frame)
                } else {
                    state.update.needsRead = true
                }
            case .refused(_, let reason):
                state.update.isLive = false
                state.update.refusal = reason
            case .state(let connection):
                guard connection != .live, state.update.isLive else { return false }
                state.update.isLive = false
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

    func close(after lifetime: Duration) {
        Task { [signal] in
            try? await Task.sleep(for: lifetime)
            signal.finish()
        }
    }
}
