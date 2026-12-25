import Foundation

enum LiveReading: Sendable {
    case changing
    case settled
}

@MainActor
struct LiveResource<Frame: Sendable> {
    let topic: RealtimeTopic<Frame>
    let realtime: any RealtimeSubscribing
    var patience: Duration?
    var retryDelays: [Duration] = [.seconds(2), .seconds(4)]

    @discardableResult
    func follow(readsFirst: Bool = true, read: () async throws -> LiveReading) async throws -> LiveReading {
        try Task.checkCancellation()
        if readsFirst, try await read() == .settled { return .settled }
        try Task.checkCancellation()
        var updates = LiveUpdates(topic: topic, realtime: realtime, lifetime: patience).makeAsyncIterator()
        let subscription = updates.subscription
        return try await withTaskCancellationHandler {
            defer { subscription.cancel() }
            while let update = await updates.next(isolation: MainActor.shared) {
                if update.refusal != nil { break }
                guard update.isLive else { continue }
                do {
                    if try await retrying(read, while: { updates.shouldRetryRead }) == .settled { return .settled }
                } catch where !Task.isCancelled && !updates.shouldRetryRead {
                    continue
                }
            }
            subscription.cancel()
            try Task.checkCancellation()
            return try await retrying(read)
        } onCancel: {
            subscription.cancel()
        }
    }

    func keepCurrent(read: () async throws -> Void) async {
        var updates = LiveUpdates(topic: topic, realtime: realtime).makeAsyncIterator()
        let subscription = updates.subscription
        await withTaskCancellationHandler {
            defer { subscription.cancel() }
            while let update = await updates.next(isolation: MainActor.shared) {
                guard update.isLive else { continue }
                _ = try? await retrying({ try await read(); return .changing }, while: { updates.shouldRetryRead })
            }
        } onCancel: {
            subscription.cancel()
        }
    }

    private func retrying(
        _ read: () async throws -> LiveReading,
        while shouldRetry: () -> Bool = { true }
    ) async throws -> LiveReading {
        for delay in retryDelays {
            try Task.checkCancellation()
            do {
                return try await read()
            } catch where !error.isRequestCancellation && !Task.isCancelled {
                guard shouldRetry() else { return .changing }
                try await Task.sleep(for: delay)
                guard shouldRetry() else { return .changing }
            }
        }
        try Task.checkCancellation()
        return try await read()
    }
}
