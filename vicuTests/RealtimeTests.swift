import Foundation
import RxSwift
import Synchronization
import Testing
@testable import vicu

@Suite
struct ReconnectPolicyTests {
    private let policy = ReconnectPolicy()

    @Test
    func delaysGrowUpToTheLimitAndAreSpreadOut() {
        #expect(policy.delay(after: .lost(""), attempt: 0, jitter: 0) == .milliseconds(500))
        #expect(policy.delay(after: .lost(""), attempt: 0, jitter: 1) == .seconds(1))
        #expect(policy.delay(after: .lost(""), attempt: 3, jitter: 1) == .seconds(8))
        #expect(policy.delay(after: .lost(""), attempt: 500, jitter: 1) == .seconds(30))
    }

    @Test
    func refusalsWaitAtLeastAsLongAsTheServerAsked() {
        #expect(policy.delay(after: .rateLimited(retryAfter: .seconds(90)), attempt: 0, jitter: 0) == .seconds(90))
        #expect(policy.delay(after: .rateLimited(retryAfter: nil), attempt: 0, jitter: 0) == .seconds(30))
        #expect(policy.delay(after: .forbidden, attempt: 0, jitter: 0) == .seconds(60))
    }

    @Test
    func classifiesHowAConnectionEnded() {
        func failure(_ status: Int?, _ close: URLSessionWebSocketTask.CloseCode) -> RealtimeFailure {
            URLSessionRealtimeSocket.failure(statusCode: status, closeCode: close, retryAfter: "7", error: RealtimeFailure.lost("x"))
        }
        #expect(failure(101, .policyViolation) == .sessionExpired)
        #expect(failure(401, .invalid) == .sessionExpired)
        #expect(failure(403, .invalid) == .forbidden)
        #expect(failure(429, .invalid) == .rateLimited(retryAfter: .seconds(7)))
        #expect(failure(503, .invalid) == .lost("x"))
        #expect(failure(101, .goingAway) == .lost("x"))
        #expect(failure(nil, .invalid) == .lost("x"))
    }
}

@Suite
struct SubscriptionRegistryTests {
    @Test
    func sharesOneServerSubscriptionBetweenConsumers() {
        var registry = SubscriptionRegistry()
        let (first, second) = (UUID(), UUID())
        #expect(registry.add(first, to: [.symbol("AAPL")]) == nil)
        #expect(registry.open()?.feeds == [.symbol("AAPL")])
        #expect(registry.add(second, to: [.symbol("AAPL")]) == nil)
        #expect(registry.remove(first, from: [.symbol("AAPL")]).isEmpty)
        #expect(registry.remove(second, from: [.symbol("AAPL")]) == [.symbol("AAPL")])
        #expect(registry.isEmpty)
    }

    @Test
    func rejoiningWaitsForThePreviousReleaseAndReplaysForNewReaders() {
        var registry = SubscriptionRegistry()
        let topic = RealtimeFeed.topic("themes")
        let first = UUID()
        _ = registry.add(first, to: [topic])
        _ = registry.open()
        #expect(registry.remove(first, from: [topic]) == [topic])
        #expect(registry.add(UUID(), to: [topic])?.feeds == [topic])
        let staleConfirmation = registry.confirm(topic)
        let staleRefusal = registry.refuse(topic, capacityLimited: false)
        #expect(!staleConfirmation && !staleRefusal)
        registry.released(topic)
        registry.confirm(topic)
        #expect(registry.isActive(topic))
        #expect(registry.add(UUID(), to: [topic])?.feeds == [topic])
        let refused = registry.refuse(topic, capacityLimited: true)
        #expect(refused)
        #expect(registry.retryCapacityLimited(after: topic)?.feeds == [topic])
        registry.confirm(topic)
        #expect(registry.isActive(topic))
    }

    @Test
    func sharesTheSymbolLimitAndFillsVacancies() throws {
        var registry = SubscriptionRegistry()
        let reader = UUID()
        let symbols = Set((0...50).map { RealtimeFeed.symbol("S\($0)") })
        _ = registry.add(reader, to: symbols)
        let opened = registry.open()
        let requested = try #require(opened?.feeds)
        #expect(requested.count == 50)
        let first = try #require(requested.first)
        _ = registry.remove(reader, from: [first])
        registry.released(first)
        let next = registry.retryCapacityLimited(after: first)
        #expect(Set(next?.feeds ?? []) == symbols.subtracting(requested))
    }

    @Test
    func widensToTheLimitTheServerAnnounces() {
        var registry = SubscriptionRegistry()
        let symbols = Set((0..<80).map { RealtimeFeed.symbol("S\($0)") })
        _ = registry.add(UUID(), to: symbols)
        let requested = Set(registry.open()?.feeds ?? [])
        #expect(Set(registry.applySymbolLimit(200)?.feeds ?? []) == symbols.subtracting(requested))
        #expect(registry.applySymbolLimit(200) == nil)
        registry.close()
        let reopened = Set(registry.open()?.feeds ?? [])
        #expect(reopened.count == 50)
        #expect(Set(registry.applySymbolLimit(100)?.feeds ?? []) == symbols.subtracting(reopened))
    }

    @Test
    func asksAgainUntilItGivesUp() throws {
        var registry = SubscriptionRegistry()
        _ = registry.add(UUID(), to: [.topic("orders"), .topic("themes")])
        let opened = registry.open()
        var request = try #require(opened)
        registry.confirm(.topic("themes"))
        for _ in 1..<SubscriptionRegistry.maxAttempts {
            let outcome = registry.expire(request)
            #expect(outcome.abandoned.isEmpty)
            let repeated = registry.expire(request)
            #expect(repeated.retry == nil)
            request = try #require(outcome.retry)
            #expect(request.feeds == [.topic("orders")])
        }
        let last = registry.expire(request)
        #expect(last.retry == nil)
        #expect(last.abandoned == [.topic("orders")])

        registry.close()
        #expect(Set(registry.open()?.feeds ?? []) == [.topic("orders"), .topic("themes")])
    }
}

@Suite
struct RealtimeConnectionTests {
    private static let fast = ReconnectPolicy(firstDelay: .milliseconds(10), longestDelay: .milliseconds(20))
    private static let patient = RealtimeConnection.Timing()

    @Test
    func reconnectsAndSubscribesAgain() async throws {
        let transport = FakeTransport()
        let connection = RealtimeConnection(transport: transport, policy: Self.fast, timing: Self.patient)
        let orders = EventLog(), quotes = EventLog()
        let ordersSubscription = connection.subscribe(to: [.topic("orders")], receive: orders.append)
        let quotesSubscription = connection.subscribe(to: [.symbol("AAPL")], receive: quotes.append)

        try await eventually { orders.has(.subscribed(.topic("orders"))) && quotes.has(.subscribed(.symbol("AAPL"))) }
        #expect(transport.sockets.count == 1)

        transport.sockets[0].deliver(#"{"type":"topic","topic":"orders","data":{"a":1}}"#)
        transport.sockets[0].deliver(#"{"type":"quote","quote":{"symbol":"AAPL","last_done":10,"timestamp":5,"trade_session":"pre_market"}}"#)
        let price = RealtimePrice(symbol: "AAPL", price: 10, date: Date(timeIntervalSince1970: 5))
        try await eventually { orders.has(.frame(Data(#"{"a":1}"#.utf8))) && quotes.has(.price(price)) }
        #expect(!orders.has(.price(price)))

        transport.sockets[0].fail(.lost("gone"))
        try await eventually { orders.count(.subscribed(.topic("orders"))) == 2 }
        #expect(orders.has(.state(.waiting(.lost("gone")))))
        #expect(transport.sockets.count == 2)
        #expect(transport.sockets[0].isClosed)

        quotesSubscription.cancel()
        try await eventually { transport.sockets[1].sent.contains { $0.contains(#""unsubscribe""#) } }
        ordersSubscription.cancel()
        try await eventually { transport.sockets[1].isClosed }
    }

    @Test
    func replacesAConnectionThatStopsAnswering() async throws {
        let transport = FakeTransport()
        var timing = Self.patient
        timing.firstReply = .milliseconds(200)
        timing.heartbeat = .milliseconds(20)
        timing.heartbeatReply = .milliseconds(200)
        let connection = RealtimeConnection(transport: transport, policy: Self.fast, timing: timing)
        let log = EventLog()
        let subscription = connection.subscribe(to: [.topic("themes")], receive: log.append)
        try await eventually { log.has(.state(.live)) }
        try await eventually { transport.sockets[0].sent.filter { $0.contains("ping") }.count >= 2 }
        #expect(transport.sockets.count == 1)

        transport.sockets[0].isSilent = true
        try await eventually { transport.sockets.count >= 2 && log.count(.state(.live)) >= 2 }
        subscription.cancel()
    }

    @Test
    func refreshesTheSessionOnceWhenTheServerEndsIt() async throws {
        let transport = FakeTransport()
        let connection = RealtimeConnection(transport: transport, policy: Self.fast, timing: Self.patient)
        let log = EventLog()
        let subscription = connection.subscribe(to: [.topic("orders")], receive: log.append)
        for round in 1...3 {
            try await eventually { transport.sockets.count == round && log.count(.state(.live)) == round }
            transport.sockets[round - 1].fail(.sessionExpired)
        }
        try await eventually { transport.sockets.count == 4 }
        #expect(transport.refreshCount == 1)
        subscription.cancel()
    }

    @Test
    func opensOnlyWhileActiveAndStartsOverForANewSession() async throws {
        let transport = FakeTransport()
        let connection = RealtimeConnection(transport: transport, policy: Self.fast, timing: Self.patient)
        let log = EventLog()
        connection.setSuspended(true)
        let subscription = connection.subscribe(to: [.topic("orders")], receive: log.append)
        connection.restart()
        try await eventually { log.has(.state(.suspended)) }
        #expect(transport.sockets.isEmpty)
        #expect(log.events.last == .state(.suspended))

        connection.setSuspended(false)
        try await eventually { log.has(.subscribed(.topic("orders"))) }
        connection.restart()
        try await eventually { log.count(.subscribed(.topic("orders"))) == 2 }
        #expect(transport.sockets.count == 2)
        #expect(transport.sockets[0].isClosed)

        connection.setSuspended(true)
        try await eventually { transport.sockets[1].isClosed && log.events.last == .state(.suspended) }
        subscription.cancel()
    }

    @Test
    func signingInEndsTheWaitForASession() async throws {
        let transport = FakeTransport()
        transport.openFailure = .sessionMissing
        let connection = RealtimeConnection(transport: transport, timing: Self.patient)
        let log = EventLog()
        let subscription = connection.subscribe(to: [.topic("orders")], receive: log.append)
        try await eventually { log.has(.state(.waiting(.sessionMissing))) }

        transport.openFailure = nil
        connection.restart()
        try await eventually { log.has(.subscribed(.topic("orders"))) }
        subscription.cancel()
    }

    @Test
    func reportsRefusedAndUnansweredSubscriptions() async throws {
        let transport = FakeTransport()
        transport.unansweredTopics = ["themes"]
        transport.refusedTopics = ["orders"]
        var timing = Self.patient
        timing.acknowledgement = .milliseconds(30)
        let connection = RealtimeConnection(transport: transport, policy: Self.fast, timing: timing)
        let log = EventLog()
        let subscription = connection.subscribe(to: [.topic("orders"), .topic("themes")], receive: log.append)
        try await eventually {
            log.has(.refused(.topic("orders"), reason: "unknown topic")) && log.has(.refused(.topic("themes"), reason: "no answer"))
        }
        let requests = transport.sockets[0].sent.filter { $0.contains(#""subscribe_topic""#) && $0.contains("themes") }
        #expect(transport.sockets[0].sent.contains { $0.contains("unsubscribe_topic") && $0.contains("themes") })
        #expect(requests.count == SubscriptionRegistry.maxAttempts)
        #expect(transport.sockets.count == 1)
        subscription.cancel()
    }
}

@Suite @MainActor
struct LiveResourceTests {
    private let realtime = StubRealtimeClient()
    private let topic = RealtimeTopic("orders") { try? JSONDecoder().decode([Int].self, from: $0) }

    @Test
    func updatesWaitForTheReaderAndAskForAReadAfterAGap() async throws {
        var updates = LiveUpdates(topic: topic, realtime: realtime).makeAsyncIterator()
        realtime.emit(.subscribed(.topic("orders")))
        var next = await updates.next()
        var update = try #require(next)
        #expect(update.isLive && !update.needsRead)

        realtime.emit(.frame(Data("[1]".utf8)))
        realtime.emit(.frame(Data("[2]".utf8)))
        next = await updates.next()
        update = try #require(next)
        #expect(update.frames == [[1], [2]] && !update.needsRead)

        realtime.emit(.frame(Data(#"{"resync":true}"#.utf8)))
        next = await updates.next()
        update = try #require(next)
        #expect(update.frames.isEmpty && update.needsRead)

        realtime.emit(.state(.waiting(.lost(""))))
        next = await updates.next()
        update = try #require(next)
        #expect(!update.isLive && !update.needsRead)

        realtime.emit(.subscribed(.topic("orders")))
        next = await updates.next()
        update = try #require(next)
        #expect(update.isLive && update.needsRead)
    }

    @Test
    func timeoutReleasesTheSubscriptionEvenWhileTheReaderIsBusy() async throws {
        var updates = LiveUpdates(topic: topic, realtime: realtime, lifetime: .milliseconds(30)).makeAsyncIterator()
        realtime.emit(.subscribed(.topic("orders")))
        try await eventually { realtime.consumerCount == 0 }
        let next = await updates.next()
        #expect(next == nil)
    }

    @Test
    func readsAgainOnEveryChangeUntilSettled() async throws {
        let resource = LiveResource(topic: topic, realtime: realtime, retryDelays: [.milliseconds(1)])
        var reads = 0
        let follow = Task {
            try await resource.follow {
                reads += 1
                if reads == 3 { throw URLError(.timedOut) }
                return reads == 5 ? .settled : .changing
            }
        }
        try await eventually { reads == 1 && realtime.consumerCount == 1 }
        realtime.emit(.subscribed(.topic("orders")))
        try await eventually { reads == 2 }
        realtime.emit(.frame(Data("[1]".utf8)))
        try await eventually { reads == 4 }
        realtime.emit(.state(.waiting(.lost(""))))
        realtime.emit(.subscribed(.topic("orders")))
        #expect(try await follow.value == .settled)
        #expect(reads == 5)
        #expect(realtime.consumerCount == 0)
    }

    @Test
    func keepsReadingOnEveryAnnouncementAndAfterFailures() async throws {
        let resource = LiveResource(topic: topic, realtime: realtime, retryDelays: [])
        var reads = 0
        let follow = Task {
            await resource.keepCurrent {
                reads += 1
                if reads == 2 { throw URLError(.timedOut) }
            }
        }
        try await eventually { realtime.consumerCount == 1 }
        #expect(reads == 0)
        realtime.emit(.subscribed(.topic("orders")))
        try await eventually { reads == 1 }
        realtime.emit(.frame(Data("{}".utf8)))
        try await eventually { reads == 2 }
        realtime.emit(.refused(.topic("orders"), reason: "no answer"))
        realtime.emit(.subscribed(.topic("orders")))
        try await eventually { reads == 3 }
        follow.cancel()
        await follow.value
        #expect(realtime.consumerCount == 0)
    }

    @Test
    func readsOnceMoreWhenItRunsOutOfPatienceOrIsRefused() async throws {
        var reads = 0
        let impatient = LiveResource(topic: topic, realtime: realtime, patience: .milliseconds(20))
        #expect(try await impatient.follow { reads += 1; return .changing } == .changing)
        #expect(reads == 2)

        let refused = Task {
            try await LiveResource(topic: topic, realtime: realtime).follow(readsFirst: false) { reads += 1; return .settled }
        }
        try await eventually { realtime.consumerCount == 1 }
        realtime.emit(.refused(.topic("orders"), reason: "unknown topic"))
        #expect(try await refused.value == .settled)
        #expect(reads == 3)
    }

    @Test
    func quotesCarryTheirBaselineAndTheRegularDay() throws {
        func price(_ json: String) -> RealtimePrice? {
            guard case .price(let price) = RealtimeCodec.decode(Data(json.utf8)) else { return nil }
            return price
        }
        let regular = try #require(price(#"{"type":"quote","quote":{"symbol":"AAPL","last_done":226,"open":220,"high":227,"low":219,"volume":9,"timestamp":1700000000,"trade_session":"regular","effective_prev_close":224}}"#))
        #expect(regular.previousClose == 224)
        #expect(regular.day?.close == 226 && regular.day?.open == 220)
        let extended = try #require(price(#"{"type":"quote","quote":{"symbol":"AAPL","last_done":228,"timestamp":1700000000,"trade_session":"pre_market"}}"#))
        #expect(extended.price == 228 && extended.previousClose == nil && extended.day == nil)
        let snapshot = try #require(price(#"{"type":"snapshot","snapshot":{"symbol":"AAPL","last_done":226,"effective_price":230,"effective_prev_close":226,"timestamp":1700000000}}"#))
        #expect(snapshot.price == 230 && snapshot.previousClose == 226 && snapshot.day?.close == 226)
    }

    @Test
    func holdingsFollowTheirQuotesAndOptionFrames() async throws {
        var adjusted = Holding.fixture(symbol: "AAPL261218C00210000", assetClass: "us_option")
        adjusted.nonstandard = true
        let unsided = Holding.fixture(symbol: "MSFT", side: Holding.unknownSide)
        let holdings = [
            Holding.fixture(symbol: "AAPL"), .fixture(symbol: "AAPL261218C00200000", assetClass: "us_option"), adjusted, unsided
        ]
        var updates: [HoldingPriceUpdate] = []
        let follow = Task {
            await HoldingPriceFeed(realtime: realtime, pace: .milliseconds(1)).follow(holdings) { updates.append($0) }
        }
        try await eventually { realtime.consumerCount == 2 }
        realtime.emit(.price(RealtimePrice(symbol: "AAPL", price: 230.1, date: nil, previousClose: 226)))
        try await eventually { updates.last?.prices == ["AAPL": Decimal(string: "230.1")!] }
        #expect(updates.last?.startsNewSession == false)
        realtime.emit(.frame(Data(#"{"symbol":"AAPL261218C00200000","last_done":0,"prev_close":3.45,"implied_volatility":"0.3","timestamp":0}"#.utf8)))
        try await eventually { updates.last?.prices == ["AAPL261218C00200000": Decimal(string: "3.45")!] }
        realtime.emit(.price(RealtimePrice(symbol: "AAPL", price: 231, date: nil, previousClose: 230)))
        try await eventually { updates.last?.startsNewSession == true }
        follow.cancel()
        await follow.value
        #expect(realtime.consumerCount == 0)
    }

    @Test
    func orderTopicReadsTheServersFrames() throws {
        let decode = RealtimeTopic.orders.decode
        let filled = try #require(decode(Data(#"{"identity_id":"a","order_id":"1","status":"canceled","filled_quantity":"1"}"#.utf8)))
        #expect(filled.identityID == "a" && filled.orderID == "1" && filled.hasFill)
        let canceled = try #require(decode(Data(#"{"identity_id":"a","order_id":"2","status":"canceled","filled_quantity":"0"}"#.utf8)))
        #expect(!canceled.hasFill)
        #expect(decode(Data(#"{"resync":true}"#.utf8)) == nil)
    }
}

final class StubRealtimeClient: RealtimeServicing {
    private let consumers = Mutex<[UUID: @Sendable (RealtimeEvent) -> Void]>([:])

    var consumerCount: Int { consumers.withLock(\.count) }

    func subscribe(
        to feeds: Set<RealtimeFeed>,
        receive: @escaping @Sendable (RealtimeEvent) -> Void
    ) -> RealtimeSubscription {
        let id = UUID()
        consumers.withLock { $0[id] = receive }
        return RealtimeSubscription { [weak self] in
            _ = self?.consumers.withLock { $0.removeValue(forKey: id) }
        }
    }

    func emit(_ event: RealtimeEvent) {
        consumers.withLock { Array($0.values) }.forEach { $0(event) }
    }

    func quotes(symbols: [String], includesDepth: Bool) -> Observable<AssetRealtimeEvent> { .empty() }
    func setSuspended(_ suspended: Bool) {}
    func restart() {}
}

private extension Holding {
    static func fixture(symbol: String, assetClass: String = "us_equity", side: String = "long") -> Holding {
        Holding(
            assetID: nil, symbol: symbol, exchange: nil, assetClass: assetClass, assetMarginable: nil,
            quantity: "1", quantityAvailable: "1", averageEntryPrice: nil, side: side, marketValue: "100",
            costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil, unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil, currentPrice: nil, lastDayPrice: nil, changeToday: nil
        )
    }
}

private final class EventLog: Sendable {
    private let storage = Mutex<[RealtimeEvent]>([])

    var events: [RealtimeEvent] { storage.withLock { $0 } }

    @Sendable func append(_ event: RealtimeEvent) { storage.withLock { $0.append(event) } }
    func has(_ event: RealtimeEvent) -> Bool { events.contains(event) }
    func count(_ event: RealtimeEvent) -> Int { events.filter { $0 == event }.count }
}

private final class FakeTransport: RealtimeTransport {
    private struct State {
        var sockets: [FakeSocket] = []
        var refreshCount = 0
        var openFailure: RealtimeFailure?
        var unansweredTopics: Set<String> = []
        var refusedTopics: Set<String> = []
    }

    private let state = Mutex(State())

    var sockets: [FakeSocket] { state.withLock(\.sockets) }
    var refreshCount: Int { state.withLock(\.refreshCount) }
    var openFailure: RealtimeFailure? {
        get { state.withLock(\.openFailure) }
        set { state.withLock { $0.openFailure = newValue } }
    }
    var unansweredTopics: Set<String> {
        get { state.withLock(\.unansweredTopics) }
        set { state.withLock { $0.unansweredTopics = newValue } }
    }
    var refusedTopics: Set<String> {
        get { state.withLock(\.refusedTopics) }
        set { state.withLock { $0.refusedTopics = newValue } }
    }

    func open() async throws -> any RealtimeSocket {
        try state.withLock { state in
            if let failure = state.openFailure { throw failure }
            let socket = FakeSocket(unanswered: state.unansweredTopics, refused: state.refusedTopics)
            state.sockets.append(socket)
            return socket
        }
    }

    func refreshSession() async throws {
        state.withLock { $0.refreshCount += 1 }
    }
}

private final class FakeSocket: RealtimeSocket {
    private struct State {
        var sent: [String] = []
        var inbound: [Result<Data, RealtimeFailure>] = []
        var waiter: CheckedContinuation<Data, any Error>?
        var isClosed = false
        var isSilent = false
    }

    private let state = Mutex(State())
    private let unanswered: Set<String>
    private let refused: Set<String>

    init(unanswered: Set<String>, refused: Set<String>) {
        self.unanswered = unanswered
        self.refused = refused
    }

    var sent: [String] { state.withLock(\.sent) }
    var isClosed: Bool { state.withLock(\.isClosed) }
    var isSilent: Bool {
        get { state.withLock(\.isSilent) }
        set { state.withLock { $0.isSilent = newValue } }
    }

    func send(_ text: String) {
        let isSilent = state.withLock { state in
            state.sent.append(text)
            return state.isSilent
        }
        guard !isSilent,
              let command = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { return }
        switch command["action"] as? String {
        case "ping":
            deliver(#"{"type":"pong"}"#)
        case "subscribe":
            let symbols = (command["symbols"] as? [String] ?? []).map { "\"\($0)\"" }.joined(separator: ",")
            deliver(#"{"type":"subscribed","symbols":[\#(symbols)]}"#)
        case "unsubscribe_topic":
            guard let topic = command["topic"] as? String else { return }
            deliver(#"{"type":"topic_unsubscribed","topic":"\#(topic)"}"#)
        case "subscribe_topic":
            guard let topic = command["topic"] as? String, !unanswered.contains(topic) else { return }
            deliver(refused.contains(topic)
                ? #"{"type":"error","topic":"\#(topic)","message":"unknown topic"}"#
                : #"{"type":"topic_subscribed","topic":"\#(topic)"}"#)
        default:
            break
        }
    }

    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let ready: Result<Data, RealtimeFailure>? = state.withLock { state in
                guard state.inbound.isEmpty else { return state.inbound.removeFirst() }
                state.waiter = continuation
                return nil
            }
            if let ready {
                continuation.resume(with: ready.mapError { $0 as any Error })
            }
        }
    }

    func close() {
        let wasClosed = state.withLock { state in
            defer { state.isClosed = true }
            return state.isClosed
        }
        if !wasClosed { fail(.lost("closed")) }
    }

    func deliver(_ text: String) { push(.success(Data(text.utf8))) }
    func fail(_ failure: RealtimeFailure) { push(.failure(failure)) }

    private func push(_ result: Result<Data, RealtimeFailure>) {
        let waiter = state.withLock { state -> CheckedContinuation<Data, any Error>? in
            guard let waiter = state.waiter else {
                state.inbound.append(result)
                return nil
            }
            state.waiter = nil
            return waiter
        }
        waiter?.resume(with: result.mapError { $0 as any Error })
    }
}

private struct ConditionTimedOut: Error {}

@MainActor
func eventually(
    _ condition: @MainActor () -> Bool
) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        guard ContinuousClock.now < deadline else { throw ConditionTimedOut() }
        try await Task.sleep(for: .milliseconds(5))
    }
}
