import Foundation
import Observation

struct CachedNotices: Codable, Sendable {
    let scope: NoticeScope
    let version: String
    let savedAt: Date
    let feed: AppNoticeFeed
}

@MainActor
@Observable
final class NoticeStore {
    enum Phase {
        case loading
        case loaded
        case failed
    }

    var showsKeyboard = false
    private static let cacheLifetime: TimeInterval = 3600
    private static let retryPolicy = ReconnectPolicy()
    private(set) var phase = Phase.loading
    private(set) var scopeRevision = 0
    private var active: [AppNotice] = []
    private var dismissedIDs: [String] = []
    #if DEBUG
    var samples: [AppNotice] = [] {
        didSet { dismissedSamples.removeAll() }
    }
    private var dismissedSamples: Set<String> = []
    #endif

    @ObservationIgnored private let service: any VicuNoticeServicing
    @ObservationIgnored private let configurationStore: any AppConfigurationStoring
    @ObservationIgnored private let fallbackNow: @Sendable () -> Date
    @ObservationIgnored private var cacheDeadline: ContinuousClock.Instant?
    @ObservationIgnored private var anchor: (server: Date, instant: ContinuousClock.Instant)?
    @ObservationIgnored private var scope: NoticeScope?
    @ObservationIgnored private var suspended = true
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var nextStart: Date?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var scheduledRead: Task<Void, Never>?
    @ObservationIgnored private var request: Task<AppNoticeFeed, Error>?
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    init(
        service: any VicuNoticeServicing,
        configurationStore: any AppConfigurationStoring,
        now: @escaping @Sendable () -> Date
    ) {
        self.service = service
        self.configurationStore = configurationStore
        fallbackNow = now
    }

    private var now: Date {
        guard let anchor else { return fallbackNow() }
        let elapsed = anchor.instant.duration(to: .now).components
        return anchor.server.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }

    var notices: [AppNotice] {
        #if DEBUG
        if !samples.isEmpty { return samples }
        #endif
        return active
    }

    func isDismissed(_ notice: AppNotice) -> Bool {
        guard notice.isDismissible else { return false }
        #if DEBUG
        if !samples.isEmpty { return dismissedSamples.contains(notice.dismissalID) }
        #endif
        return dismissedIDs.contains(notice.dismissalID)
    }

    func dismiss(_ notice: AppNotice) {
        guard let scope, notice.surfaces.contains(.home), notice.isDismissible,
              notices.contains(notice), !isDismissed(notice) else { return }
        #if DEBUG
        if !samples.isEmpty {
            dismissedSamples.insert(notice.dismissalID)
            return
        }
        #endif
        dismissedIDs = Array((dismissedIDs + [notice.dismissalID]).suffix(200))
        configurationStore.setValue(dismissedIDs, for: scope.dismissalKey)
    }

    func suspend() {
        suspended = true
        generation += 1
        request?.cancel()
        request = nil
        refreshing?.cancel()
        refreshing = nil
        expiry?.cancel()
        scheduledRead?.cancel()
    }

    func switchScope(to next: NoticeScope?) {
        guard scope != next else { return }
        suspend()
        scope = next
        scopeRevision += 1
        cacheDeadline = nil
        anchor = nil
        active = []
        nextStart = nil
        phase = .loading
        dismissedIDs = []
        guard let next else { return }
        dismissedIDs = configurationStore.value(for: next.dismissalKey)
        let key = AppConfigurationKeys.Notices.lastFeed
        guard let cached = configurationStore.value(for: key) else { return }
        let age = Date.now.timeIntervalSince(cached.savedAt)
        guard cached.scope == next, cached.version == VicuNoticeClient.version, (0..<Self.cacheLifetime).contains(age) else {
            configurationStore.removeValue(for: key)
            return
        }
        cacheDeadline = .now + .seconds(Self.cacheLifetime - age)
        if let serverTime = cached.feed.serverTime {
            anchor = (serverTime.addingTimeInterval(age), .now)
        }
        let date = now
        active = cached.feed.notices.filter { !$0.hasEnded(at: date) }
        nextStart = cached.feed.nextStartsAt
    }

    func resume(_ scope: NoticeScope) {
        switchScope(to: scope)
        suspended = false
        if let cacheDeadline, cacheDeadline <= .now {
            self.cacheDeadline = nil
            active = []
            phase = .loading
            configurationStore.removeValue(for: AppConfigurationKeys.Notices.lastFeed)
        }
        scheduleExpiry()
        scheduleStart(for: scope, refreshing: true)
    }

    func load(for scope: NoticeScope) async throws {
        refreshing?.cancel()
        refreshing = nil
        if phase == .failed { phase = .loading }
        do {
            try await read(for: scope)
        } catch {
            if refreshing == nil { refresh(for: scope, after: error) }
            throw error
        }
    }

    func refresh(for scope: NoticeScope, after failure: (any Error)? = nil) {
        guard self.scope == scope, !suspended else { return }
        refreshing?.cancel()
        refreshing = Task { [weak self] in
            var failure = failure
            var attempt = 0
            while !Task.isCancelled {
                if let failure {
                    let delay = Self.retryPolicy.delay(after: RealtimeFailure(failure), attempt: attempt, jitter: .random(in: 0...1))
                    attempt += 1
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled else { return }
                }
                do {
                    try await self?.read(for: scope)
                    self?.refreshing = nil
                    return
                } catch {
                    failure = error
                }
            }
        }
    }

    private func read(for scope: NoticeScope) async throws {
        try Task.checkCancellation()
        guard self.scope == scope, !suspended else { throw CancellationError() }
        generation += 1
        let current = generation
        request?.cancel()
        let task = Task { [service] in try await service.fetchActiveNotices(for: scope) }
        request = task
        defer { if generation == current { request = nil } }
        do {
            let feed = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            guard current == generation else { throw CancellationError() }
            cacheDeadline = .now + .seconds(Self.cacheLifetime)
            anchor = feed.serverTime.map { ($0, .now) }
            let date = now
            let items = feed.notices.filter { !$0.hasEnded(at: date) }
            if active != items { active = items }
            nextStart = feed.nextStartsAt
            phase = .loaded
            let cache = CachedNotices(scope: scope, version: VicuNoticeClient.version, savedAt: .now, feed: feed)
            configurationStore.setValue(cache, for: AppConfigurationKeys.Notices.lastFeed)
            scheduleExpiry()
            scheduleStart(for: scope, refreshing: false)
        } catch {
            guard generation == current else { throw CancellationError() }
            if !Task.isCancelled { phase = .failed }
            throw error
        }
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        let date = now
        if active.contains(where: { $0.hasEnded(at: date) }) {
            active.removeAll { $0.hasEnded(at: date) }
        }
        guard let end = active.compactMap(\.endsAt).min() else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.01, end.timeIntervalSince(date))))
            guard !Task.isCancelled else { return }
            self?.scheduleExpiry()
        }
    }

    private func scheduleStart(for scope: NoticeScope, refreshing: Bool) {
        scheduledRead?.cancel()
        guard let nextStart else { return }
        let delay = nextStart.timeIntervalSince(now)
        guard !refreshing || delay > 0 else { return }
        scheduledRead = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, delay) + .random(in: 0.1...1)))
            guard !Task.isCancelled else { return }
            self?.refresh(for: scope)
        }
    }
}
