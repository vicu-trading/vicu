import Foundation

enum LiveReading: Sendable {
    case changing
    case settled
}

@MainActor
struct LiveResource<Frame: Sendable> {
    let topic: RealtimeTopic<Frame>
    let realtime: any RealtimeServicing
    var patience: Duration?
    var retryDelays: [Duration] = [.seconds(2), .seconds(4)]

    @discardableResult
    func follow(readsFirst: Bool = true, read: () async throws -> LiveReading) async throws -> LiveReading {
        if readsFirst, try await read() == .settled { return .settled }
        for await update in LiveUpdates(topic: topic, realtime: realtime, lifetime: patience) {
            if update.refusal != nil { break }
            guard update.isLive else { continue }
            if try await retrying(read) == .settled { return .settled }
        }
        try Task.checkCancellation()
        return try await retrying(read)
    }

    private func retrying(_ read: () async throws -> LiveReading) async throws -> LiveReading {
        for delay in retryDelays {
            do {
                return try await read()
            } catch where !error.isRequestCancellation && !Task.isCancelled {
                try await Task.sleep(for: delay)
            }
        }
        return try await read()
    }
}
