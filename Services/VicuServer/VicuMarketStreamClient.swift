import Foundation
import OSLog
import RxSwift

enum VicuMarketTopicEvent: Sendable {
    case connection(AssetRealtimeConnectionStatus)
    case subscribed
    case frame(Data)
}

protocol VicuMarketStreaming: Sendable {
    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent>
    func stream(symbols: [String]) -> Observable<AssetRealtimeEvent>
    func topic(_ name: String) -> Observable<VicuMarketTopicEvent>
    func setSuspended(_ suspended: Bool)
    func reset()
}

extension VicuMarketStreaming {
    func stream(symbol: String) -> Observable<AssetRealtimeEvent> {
        stream(symbol: symbol, includeDepth: false)
    }

    func stream(symbols: [String]) -> Observable<AssetRealtimeEvent> {
        Observable.merge(symbols.map { stream(symbol: $0, includeDepth: false) })
    }

    func setSuspended(_ suspended: Bool) {}
}

struct NoopVicuMarketStreamClient: VicuMarketStreaming {
    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent> {
        Observable.empty()
    }

    func topic(_ name: String) -> Observable<VicuMarketTopicEvent> {
        Observable.empty()
    }

    func reset() {}
}

final class VicuMarketStreamClient: VicuMarketStreaming, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "VicuMarketStream")

    private struct SubscriberEntry {
        let id: UUID
        let symbol: String
        let includeDepth: Bool
        let observer: AnyObserver<AssetRealtimeEvent>
    }

    private struct TopicSubscriberEntry {
        let id: UUID
        let topic: String
        let observer: AnyObserver<VicuMarketTopicEvent>
    }

    private struct DepthSignature: Equatable {
        let askPrice: Double?
        let askSize: Double?
        let bidPrice: Double?
        let bidSize: Double?
    }

    private struct OutboundFrame: Encodable {
        let action: String
        var symbols: [String]?
        var topic: String?
    }

    private struct InboundEnvelope: Decodable {
        struct SnapshotPayload: Decodable {
            let symbol: String?
            let lastDone: Double?
            let effectivePrice: Double?
            let timestamp: Int64?
            let effectiveTimestamp: Int64?

            enum CodingKeys: String, CodingKey {
                case symbol
                case lastDone = "last_done"
                case effectivePrice = "effective_price"
                case timestamp
                case effectiveTimestamp = "effective_timestamp"
            }
        }

        struct QuotePayload: Decodable {
            let symbol: String?
            let lastDone: Double?
            let effectivePrice: Double?
            let volume: Int64?
            let timestamp: Int64?
            let effectiveTimestamp: Int64?

            enum CodingKeys: String, CodingKey {
                case symbol
                case lastDone = "last_done"
                case effectivePrice = "effective_price"
                case volume
                case timestamp
                case effectiveTimestamp = "effective_timestamp"
            }
        }

        let type: String?
        let snapshot: SnapshotPayload?
        let quote: QuotePayload?
        let message: String?
        let topic: String?
    }

    private let connect: VicuConnectTransport
    private let urlSession: URLSession
    private let depthPollIntervalNanoseconds: UInt64
    private let lock = NSLock()
    private var subscribers: [UUID: SubscriberEntry] = [:]
    private var topicSubscribers: [UUID: TopicSubscriberEntry] = [:]
    private var subscribedTopics = Set<String>()
    private var activeTask: URLSessionWebSocketTask?
    private var receiveLoopTask: Task<Void, Never>?
    private var pingLoopTask: Task<Void, Never>?
    private var depthPollTask: Task<Void, Never>?
    private var subscribedSymbols = Set<String>()
    private var connectionGeneration = 0
    private var depthGeneration = 0
    private var isSuspended = false
    private var lastDepthBySymbol: [String: (signature: DepthSignature, quote: AlpacaRealtimeQuote)] = [:]

    init(
        connect: VicuConnectTransport,
        urlSession: URLSession = URLSession(configuration: .default),
        depthPollIntervalNanoseconds: UInt64 = 3_000_000_000
    ) {
        self.connect = connect
        self.urlSession = urlSession
        self.depthPollIntervalNanoseconds = depthPollIntervalNanoseconds
    }

    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent> {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else {
            return Observable.empty()
        }

        return Observable.create { [weak self] observer in
            guard let self else {
                observer.onCompleted()
                return Disposables.create()
            }

            let id = UUID()
            observer.onNext(.connection(.connecting))
            self.addSubscribers([(id: id, symbol: normalized, includeDepth: includeDepth, observer: observer)])

            return Disposables.create { [weak self] in
                self?.removeSubscribers(ids: [id])
            }
        }
    }

    func stream(symbols: [String]) -> Observable<AssetRealtimeEvent> {
        var seen = Set<String>()
        let normalized = symbols
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !normalized.isEmpty else {
            return Observable.empty()
        }

        return Observable.create { [weak self] observer in
            guard let self else {
                observer.onCompleted()
                return Disposables.create()
            }

            let ids = normalized.map { _ in UUID() }
            observer.onNext(.connection(.connecting))
            self.addSubscribers(zip(ids, normalized).map { (id: $0, symbol: $1, includeDepth: false, observer: observer) })

            return Disposables.create { [weak self] in
                self?.removeSubscribers(ids: ids)
            }
        }
    }

    func topic(_ name: String) -> Observable<VicuMarketTopicEvent> {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else {
            return Observable.empty()
        }

        return Observable.create { [weak self] observer in
            guard let self else {
                observer.onCompleted()
                return Disposables.create()
            }

            let id = UUID()
            observer.onNext(.connection(.connecting))
            self.addTopicSubscriber(TopicSubscriberEntry(id: id, topic: normalized, observer: observer))

            return Disposables.create { [weak self] in
                self?.removeTopicSubscriber(id: id)
            }
        }
    }

    func setSuspended(_ suspended: Bool) {
        if suspended {
            let (taskToCancel, depthTaskToCancel, hasSubscribers): (URLSessionWebSocketTask?, Task<Void, Never>?, Bool) = lock.withLock {
                guard !isSuspended else {
                    return (nil, nil, false)
                }
                isSuspended = true
                connectionGeneration += 1
                depthGeneration += 1
                subscribedSymbols.removeAll()
                subscribedTopics.removeAll()
                receiveLoopTask?.cancel()
                receiveLoopTask = nil
                pingLoopTask?.cancel()
                pingLoopTask = nil
                let depthTask = depthPollTask
                depthPollTask = nil
                let task = activeTask
                activeTask = nil
                let hasActive = !subscribers.isEmpty || !topicSubscribers.isEmpty
                return (task, depthTask, hasActive)
            }
            depthTaskToCancel?.cancel()
            taskToCancel?.cancel(with: .normalClosure, reason: nil)
            if hasSubscribers {
                broadcast(.connection(.disconnected))
            }
        } else {
            let (shouldStartSocket, shouldStartDepth): (Bool, Bool) = lock.withLock {
                guard isSuspended else {
                    return (false, false)
                }
                isSuspended = false
                let wantsSocket = !(subscribers.isEmpty && topicSubscribers.isEmpty)
                    && activeTask == nil
                    && receiveLoopTask == nil
                let wantsDepth = subscribers.values.contains(where: \.includeDepth)
                    && depthPollTask == nil
                return (wantsSocket, wantsDepth)
            }
            if shouldStartSocket {
                broadcast(.connection(.connecting))
                startSocketIfNeeded()
            }
            if shouldStartDepth {
                startDepthPollLoop()
            }
        }
    }

    func reset() {
        let (taskToCancel, depthTaskToCancel, hasSubscribers): (URLSessionWebSocketTask?, Task<Void, Never>?, Bool) = lock.withLock {
            connectionGeneration += 1
            depthGeneration += 1
            subscribedSymbols.removeAll()
            subscribedTopics.removeAll()
            lastDepthBySymbol.removeAll()
            receiveLoopTask?.cancel()
            receiveLoopTask = nil
            pingLoopTask?.cancel()
            pingLoopTask = nil
            let depthTask = depthPollTask
            depthPollTask = nil
            let task = activeTask
            activeTask = nil
            let hasActive = !subscribers.isEmpty || !topicSubscribers.isEmpty
            return (task, depthTask, hasActive)
        }
        depthTaskToCancel?.cancel()
        taskToCancel?.cancel(with: .normalClosure, reason: nil)
        if hasSubscribers {
            broadcast(.connection(.disconnected))
        }
    }

    private func addSubscribers(_ registrations: [(id: UUID, symbol: String, includeDepth: Bool, observer: AnyObserver<AssetRealtimeEvent>)]) {
        guard !registrations.isEmpty else {
            return
        }

        var shouldStartSocket = false
        var immediateTask: URLSessionWebSocketTask?
        var symbolsToSubscribe: [String] = []
        var shouldStartDepthPoll = false
        var cachedDepthEvents: [(AnyObserver<AssetRealtimeEvent>, AlpacaRealtimeQuote)] = []

        lock.lock()
        for entry in registrations {
            subscribers[entry.id] = SubscriberEntry(
                id: entry.id,
                symbol: entry.symbol,
                includeDepth: entry.includeDepth,
                observer: entry.observer
            )
            if entry.includeDepth, let cached = lastDepthBySymbol[entry.symbol]?.quote {
                cachedDepthEvents.append((entry.observer, cached))
            }
        }
        if isSuspended {
            lock.unlock()
            for (observer, quote) in cachedDepthEvents {
                observer.onNext(.quote(quote))
            }
            return
        }
        if activeTask == nil && receiveLoopTask == nil {
            shouldStartSocket = true
        } else if let task = activeTask {
            immediateTask = task
            for entry in registrations where subscribedSymbols.insert(entry.symbol).inserted {
                symbolsToSubscribe.append(entry.symbol)
            }
        }
        if registrations.contains(where: \.includeDepth), depthPollTask == nil {
            shouldStartDepthPoll = true
        }
        lock.unlock()

        for (observer, quote) in cachedDepthEvents {
            observer.onNext(.quote(quote))
        }

        if shouldStartSocket {
            startSocketIfNeeded()
        } else if let immediateTask {
            registrations.first?.observer.onNext(.connection(.live))
            if !symbolsToSubscribe.isEmpty {
                Task {
                    await self.sendFrame(OutboundFrame(action: "subscribe", symbols: symbolsToSubscribe), on: immediateTask)
                }
            }
        }

        if shouldStartDepthPoll {
            startDepthPollLoop()
        }
    }

    private func removeSubscribers(ids: [UUID]) {
        guard !ids.isEmpty else {
            return
        }

        var symbolsToUnsubscribe: [String] = []
        var shouldCloseAll = false
        var activeSocket: URLSessionWebSocketTask?
        var depthTaskToCancel: Task<Void, Never>?

        lock.lock()
        var candidateSymbols = Set<String>()
        for id in ids {
            if let removed = subscribers.removeValue(forKey: id) {
                candidateSymbols.insert(removed.symbol)
            }
        }
        for symbol in candidateSymbols {
            if !subscribers.values.contains(where: { $0.symbol == symbol }) && subscribedSymbols.remove(symbol) != nil {
                symbolsToUnsubscribe.append(symbol)
            }
            if !subscribers.values.contains(where: { $0.symbol == symbol && $0.includeDepth }) {
                lastDepthBySymbol.removeValue(forKey: symbol)
            }
        }
        if !subscribers.values.contains(where: \.includeDepth) {
            depthGeneration += 1
            depthTaskToCancel = depthPollTask
            depthPollTask = nil
        }
        activeSocket = activeTask
        shouldCloseAll = subscribers.isEmpty && topicSubscribers.isEmpty
        lock.unlock()

        depthTaskToCancel?.cancel()

        if shouldCloseAll {
            reset()
        } else if !symbolsToUnsubscribe.isEmpty, let activeSocket {
            Task {
                await self.sendFrame(OutboundFrame(action: "unsubscribe", symbols: symbolsToUnsubscribe), on: activeSocket)
            }
        }
    }

    private func addTopicSubscriber(_ entry: TopicSubscriberEntry) {
        var shouldStartSocket = false
        var immediateTask: URLSessionWebSocketTask?

        lock.lock()
        topicSubscribers[entry.id] = entry
        if isSuspended {
            lock.unlock()
            return
        }
        if activeTask == nil && receiveLoopTask == nil {
            shouldStartSocket = true
        } else if let task = activeTask {
            immediateTask = task
            subscribedTopics.insert(entry.topic)
        }
        lock.unlock()

        if shouldStartSocket {
            startSocketIfNeeded()
        } else if let immediateTask {
            entry.observer.onNext(.connection(.live))
            let topic = entry.topic
            Task {
                await self.sendFrame(OutboundFrame(action: "subscribe_topic", topic: topic), on: immediateTask)
            }
        }
    }

    private func removeTopicSubscriber(id: UUID) {
        var topicToUnsubscribe: String?
        var shouldCloseAll = false
        var activeSocket: URLSessionWebSocketTask?

        lock.lock()
        if let removed = topicSubscribers.removeValue(forKey: id) {
            let stillWanted = topicSubscribers.values.contains { $0.topic == removed.topic }
            if !stillWanted && subscribedTopics.remove(removed.topic) != nil {
                topicToUnsubscribe = removed.topic
            }
        }
        activeSocket = activeTask
        shouldCloseAll = subscribers.isEmpty && topicSubscribers.isEmpty
        lock.unlock()

        if shouldCloseAll {
            reset()
        } else if let topicToUnsubscribe, let activeSocket {
            Task {
                await self.sendFrame(OutboundFrame(action: "unsubscribe_topic", topic: topicToUnsubscribe), on: activeSocket)
            }
        }
    }

    private func isCurrentConnection(generation: Int) -> Bool {
        guard !Task.isCancelled else {
            return false
        }
        return lock.withLock {
            !isSuspended && connectionGeneration == generation && !(subscribers.isEmpty && topicSubscribers.isEmpty)
        }
    }

    private func startSocketIfNeeded() {
        let generation: Int? = lock.withLock {
            guard !isSuspended else {
                return nil
            }
            connectionGeneration += 1
            return connectionGeneration
        }
        guard let generation else {
            return
        }

        let loopTask = Task { [weak self] in
            guard let self else { return }
            await self.runConnectionLoop(generation: generation)
        }

        let accepted: Bool = lock.withLock {
            guard !isSuspended, connectionGeneration == generation else {
                return false
            }
            receiveLoopTask?.cancel()
            receiveLoopTask = loopTask
            return true
        }
        if !accepted {
            loopTask.cancel()
        }
    }

    private func runConnectionLoop(generation: Int) async {
        defer {
            let pingToCancel: Task<Void, Never>? = lock.withLock {
                guard connectionGeneration == generation else { return nil }
                receiveLoopTask = nil
                let ping = pingLoopTask
                pingLoopTask = nil
                activeTask = nil
                subscribedSymbols.removeAll()
                subscribedTopics.removeAll()
                return ping
            }
            pingToCancel?.cancel()
        }

        var backoffNanoseconds: UInt64 = 1_000_000_000
        var didReconnectImmediatelyAfterRefresh = false

        while !Task.isCancelled {
            guard isCurrentConnection(generation: generation) else {
                return
            }

            do {
                let signedRequest = try await connect.signedWebSocketUpgradeRequest()
                let wsTask = urlSession.webSocketTask(with: signedRequest)

                let accepted = lock.withLock { () -> (symbols: [String], topics: [String])? in
                    guard !isSuspended, connectionGeneration == generation, !(subscribers.isEmpty && topicSubscribers.isEmpty) else {
                        return nil
                    }
                    activeTask = wsTask
                    let symbols = Set(subscribers.values.map(\.symbol))
                    let topics = Set(topicSubscribers.values.map(\.topic))
                    subscribedSymbols = symbols
                    subscribedTopics = topics
                    return (symbols.sorted(), topics.sorted())
                }

                guard let accepted else {
                    wsTask.cancel(with: .normalClosure, reason: nil)
                    return
                }

                wsTask.resume()
                if !accepted.symbols.isEmpty {
                    await sendFrame(OutboundFrame(action: "subscribe", symbols: accepted.symbols), on: wsTask)
                }
                for topic in accepted.topics {
                    await sendFrame(OutboundFrame(action: "subscribe_topic", topic: topic), on: wsTask)
                }
                startPingLoop(for: wsTask, generation: generation)

                try await receiveMessages(from: wsTask, generation: generation) { [weak self] in
                    backoffNanoseconds = 1_000_000_000
                    didReconnectImmediatelyAfterRefresh = false
                    self?.broadcast(.connection(.live))
                }
            } catch VicuServerError.unauthenticatedSession {
                if isCurrentConnection(generation: generation) {
                    broadcast(.connection(.reconnecting(VicuServerError.unauthenticatedSession.localizedDescription)))
                }
                return
            } catch {
                if !isCurrentConnection(generation: generation) {
                    return
                }
                let (pingToCancel, failedTask): (Task<Void, Never>?, URLSessionWebSocketTask?) = lock.withLock {
                    guard connectionGeneration == generation else { return (nil, nil) }
                    let ping = pingLoopTask
                    pingLoopTask = nil
                    let task = activeTask
                    activeTask = nil
                    subscribedSymbols.removeAll()
                    subscribedTopics.removeAll()
                    return (ping, task)
                }
                pingToCancel?.cancel()
                let resolvedResponse = failedTask?.response as? HTTPURLResponse
                let needsSessionRefresh = Self.needsSessionRefresh(
                    statusCode: resolvedResponse?.statusCode,
                    closeCode: failedTask?.closeCode
                )
                failedTask?.cancel(with: .normalClosure, reason: nil)
                Self.logger.debug("Vicu market WS disconnected: \(error.localizedDescription, privacy: .public)")
                if resolvedResponse?.statusCode == 403 {
                    if isCurrentConnection(generation: generation) {
                        broadcast(.connection(.disconnected))
                    }
                    return
                } else if needsSessionRefresh {
                    var didRefresh = false
                    do {
                        _ = try await connect.sessionCoordinator.refreshSessionSingleFlight()
                        didRefresh = true
                    } catch VicuServerError.unauthenticatedSession {
                        if isCurrentConnection(generation: generation) {
                            broadcast(.connection(.reconnecting(VicuServerError.unauthenticatedSession.localizedDescription)))
                        }
                        return
                    } catch {
                        if !isCurrentConnection(generation: generation) {
                            return
                        }
                    }
                    guard isCurrentConnection(generation: generation) else {
                        return
                    }
                    broadcast(.connection(.reconnecting(error.localizedDescription)))
                    if didRefresh, !didReconnectImmediatelyAfterRefresh {
                        didReconnectImmediatelyAfterRefresh = true
                        continue
                    }
                    try? await Task.sleep(nanoseconds: backoffNanoseconds)
                    backoffNanoseconds = min(backoffNanoseconds * 2, 15_000_000_000)
                } else if resolvedResponse?.statusCode == 429 {
                    let retrySeconds = RetryAfterParser.parse(resolvedResponse?.value(forHTTPHeaderField: "Retry-After")) ?? 30
                    let delayNanos = max(backoffNanoseconds, UInt64(retrySeconds * 1_000_000_000))
                    broadcast(.connection(.reconnecting(L10n.API.rateLimited(locale: AppLocale.current))))
                    try? await Task.sleep(nanoseconds: delayNanos)
                    backoffNanoseconds = min(max(backoffNanoseconds * 2, delayNanos), 60_000_000_000)
                } else {
                    broadcast(.connection(.reconnecting(error.localizedDescription)))
                    try? await Task.sleep(nanoseconds: backoffNanoseconds)
                    backoffNanoseconds = min(backoffNanoseconds * 2, 15_000_000_000)
                }
            }
        }
    }

    static func needsSessionRefresh(statusCode: Int?, closeCode: URLSessionWebSocketTask.CloseCode?) -> Bool {
        statusCode == 401 || closeCode == .policyViolation
    }

    private func startPingLoop(for wsTask: URLSessionWebSocketTask, generation: Int) {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let stillActive = self.lock.withLock {
                    self.connectionGeneration == generation && self.activeTask === wsTask
                }
                guard stillActive else { return }
                await self.sendFrame(OutboundFrame(action: "ping"), on: wsTask)
            }
        }
        let accepted: Bool = lock.withLock {
            guard !isSuspended, connectionGeneration == generation, activeTask === wsTask else {
                return false
            }
            pingLoopTask?.cancel()
            pingLoopTask = task
            return true
        }
        if !accepted {
            task.cancel()
        }
    }

    private func receiveMessages(
        from wsTask: URLSessionWebSocketTask,
        generation: Int,
        onFirstMessage: () -> Void
    ) async throws {
        let decoder = JSONDecoder()
        var didReceiveFirstMessage = false
        while !Task.isCancelled {
            let isCurrent = lock.withLock {
                connectionGeneration == generation && activeTask === wsTask
            }
            guard isCurrent else { return }

            let message = try await wsTask.receive()
            if !didReceiveFirstMessage {
                didReceiveFirstMessage = true
                onFirstMessage()
            }
            let data: Data
            switch message {
            case .string(let text):
                data = Data(text.utf8)
            case .data(let raw):
                data = raw
            @unknown default:
                continue
            }

            guard let envelope = try? decoder.decode(InboundEnvelope.self, from: data) else {
                continue
            }

            switch envelope.type {
            case "snapshot":
                if let snap = envelope.snapshot,
                   let symbol = snap.symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                   !symbol.isEmpty {
                    let price = (snap.effectivePrice ?? 0) > 0 ? snap.effectivePrice : snap.lastDone
                    if let price, price > 0 {
                        let epoch = (snap.effectiveTimestamp ?? 0) > 0 ? snap.effectiveTimestamp : snap.timestamp
                        let ts = epoch.flatMap { $0 > 0 ? VicuProtoJSON.formatTimestamp(Date(timeIntervalSince1970: TimeInterval($0))) : nil }
                        emitTrade(symbol: symbol, price: price, timestamp: ts)
                    }
                }
            case "quote":
                if let q = envelope.quote,
                   let symbol = q.symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                   !symbol.isEmpty {
                    let price = (q.effectivePrice ?? 0) > 0 ? q.effectivePrice : q.lastDone
                    if let price, price > 0 {
                        let epoch = (q.effectiveTimestamp ?? 0) > 0 ? q.effectiveTimestamp : q.timestamp
                        let ts = epoch.flatMap { $0 > 0 ? VicuProtoJSON.formatTimestamp(Date(timeIntervalSince1970: TimeInterval($0))) : nil }
                        emitTrade(symbol: symbol, price: price, timestamp: ts)
                    }
                }
            case "topic":
                if let name = envelope.topic, let frame = Self.topicData(from: data) {
                    emit(.frame(frame), topic: name)
                }
            case "topic_subscribed":
                if let name = envelope.topic {
                    emit(.subscribed, topic: name)
                }
            case "error":
                Self.logger.debug("Vicu market WS error frame: \(envelope.message ?? "unknown", privacy: .public)")
            default:
                break
            }
        }
    }

    static func topicData(from message: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              let payload = object["data"],
              JSONSerialization.isValidJSONObject(payload)
        else {
            return nil
        }
        return try? JSONSerialization.data(withJSONObject: payload)
    }

    private func emit(_ event: VicuMarketTopicEvent, topic: String) {
        let observers: [AnyObserver<VicuMarketTopicEvent>] = lock.withLock {
            topicSubscribers.values.filter { $0.topic == topic }.map(\.observer)
        }
        for observer in observers {
            observer.onNext(event)
        }
    }

    private func sendFrame(_ frame: OutboundFrame, on wsTask: URLSessionWebSocketTask) async {
        guard let data = try? JSONEncoder().encode(frame),
              let text = String(data: data, encoding: .utf8)
        else {
            return
        }
        try? await wsTask.send(.string(text))
    }

    private func emitTrade(symbol: String, price: Double, timestamp: String?) {
        let matchingObservers: [AnyObserver<AssetRealtimeEvent>] = lock.withLock {
            subscribers.values.filter { $0.symbol == symbol }.map(\.observer)
        }
        guard !matchingObservers.isEmpty else { return }
        let trade = AlpacaRealtimeTrade(
            symbol: symbol,
            price: price,
            size: nil,
            exchange: nil,
            timestamp: timestamp,
            conditions: nil,
            tape: nil
        )
        for observer in matchingObservers {
            observer.onNext(.trade(trade))
        }
    }

    private func broadcast(_ event: AssetRealtimeEvent) {
        let (allObservers, topicObservers): ([AnyObserver<AssetRealtimeEvent>], [AnyObserver<VicuMarketTopicEvent>]) = lock.withLock {
            (subscribers.values.map(\.observer), topicSubscribers.values.map(\.observer))
        }
        for observer in allObservers {
            observer.onNext(event)
        }
        if case .connection(let status) = event {
            for observer in topicObservers {
                observer.onNext(.connection(status))
            }
        }
    }

    private func startDepthPollLoop() {
        let generation: Int? = lock.withLock {
            guard !isSuspended else {
                return nil
            }
            depthGeneration += 1
            return depthGeneration
        }
        guard let generation else {
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDepthPollLoop(generation: generation)
        }

        let accepted: Bool = lock.withLock {
            guard !isSuspended, depthGeneration == generation else {
                return false
            }
            depthPollTask?.cancel()
            depthPollTask = task
            return true
        }
        if !accepted {
            task.cancel()
        }
    }

    private func runDepthPollLoop(generation: Int) async {
        defer {
            lock.withLock {
                if depthGeneration == generation {
                    depthPollTask = nil
                }
            }
        }

        while !Task.isCancelled {
            let wantedSymbols: [String] = lock.withLock {
                guard !isSuspended, depthGeneration == generation else {
                    return []
                }
                return Array(Set(subscribers.values.filter(\.includeDepth).map(\.symbol))).sorted()
            }

            guard !wantedSymbols.isEmpty else {
                return
            }

            for symbol in wantedSymbols {
                let stillActive = lock.withLock {
                    !isSuspended &&
                        depthGeneration == generation &&
                        subscribers.values.contains { $0.symbol == symbol && $0.includeDepth }
                }
                guard stillActive, !Task.isCancelled else {
                    break
                }

                do {
                    let response: VicuDepthResponseDTO = try await connect.post(
                        path: APIPaths.VicuServer.Market.getDepth,
                        body: VicuSingleSymbolRequestDTO(symbol: symbol),
                        auth: .requiredAppSession,
                        retryPolicy: .onStaleConnection
                    )
                    let timestamp = VicuProtoJSON.formatTimestamp(connect.signer.clock.serverNow())
                    if let stockQuote = response.toBestStockQuote(symbol: symbol, timestamp: timestamp) {
                        emitDepthQuoteIfChanged(symbol: symbol, quote: stockQuote, generation: generation)
                    }
                } catch VicuServerError.unauthenticatedSession {
                    return
                } catch let serverError as VicuServerError where serverError.statusCode == 403 {
                    return
                } catch where error.isRequestCancellation {
                    return
                } catch let serverError as VicuServerError where serverError.isRateLimited {
                    let retrySeconds = serverError.retryAfterInterval ?? 30
                    try? await Task.sleep(nanoseconds: UInt64(retrySeconds * 1_000_000_000))
                    break
                } catch {
                    continue
                }
            }

            try? await Task.sleep(nanoseconds: depthPollIntervalNanoseconds)
        }
    }

    private func emitDepthQuoteIfChanged(
        symbol: String,
        quote: AlpacaStockQuote,
        generation: Int
    ) {
        let signature = DepthSignature(
            askPrice: quote.askPrice,
            askSize: quote.askSize,
            bidPrice: quote.bidPrice,
            bidSize: quote.bidSize
        )
        let realtimeQuote = AlpacaRealtimeQuote(
            symbol: symbol,
            askExchange: quote.askExchange,
            askPrice: quote.askPrice,
            askSize: quote.askSize,
            bidExchange: quote.bidExchange,
            bidPrice: quote.bidPrice,
            bidSize: quote.bidSize,
            conditions: quote.conditions,
            timestamp: quote.timestamp,
            tape: quote.tape
        )

        let matchingObservers: [AnyObserver<AssetRealtimeEvent>] = lock.withLock {
            guard depthGeneration == generation,
                  subscribers.values.contains(where: { $0.symbol == symbol && $0.includeDepth }),
                  lastDepthBySymbol[symbol]?.signature != signature
            else {
                return []
            }
            lastDepthBySymbol[symbol] = (signature, realtimeQuote)
            return subscribers.values.filter { $0.symbol == symbol }.map(\.observer)
        }

        for observer in matchingObservers {
            observer.onNext(.quote(realtimeQuote))
        }
    }
}
