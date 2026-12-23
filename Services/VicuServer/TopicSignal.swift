import Foundation
import RxSwift

@MainActor
final class TopicSignal {
    private(set) var isLive = false
    private(set) var count = 0

    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var subscription: (any Disposable)?

    init(stream: any VicuMarketStreaming, topic: String) {
        subscription = stream.topic(topic)
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] event in
                MainActor.assumeIsolated {
                    self?.receive(event)
                }
            })
    }

    func stop() {
        subscription?.dispose()
        subscription = nil
        isLive = false
        wakeAll()
    }

    func wait(after seen: Int, live: Duration, polling: Duration) async {
        guard seen == count, !Task.isCancelled else { return }
        let id = UUID()
        let limit = isLive ? live : polling
        let timer = Task { [weak self] in
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            self?.wake(id)
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if seen != count || Task.isCancelled {
                    continuation.resume()
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.wake(id)
            }
        }
        timer.cancel()
    }

    private func receive(_ event: VicuMarketTopicEvent) {
        switch event {
        case .subscribed, .frame:
            isLive = true
            count += 1
            wakeAll()
        case .connection(.live):
            break
        case .connection:
            guard isLive else { return }
            isLive = false
            count += 1
            wakeAll()
        }
    }

    private func wake(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume()
    }

    private func wakeAll() {
        let waiting = waiters.values
        waiters.removeAll()
        for continuation in waiting {
            continuation.resume()
        }
    }
}
