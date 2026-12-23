import RxSwift
import XCTest
@testable import vicu

@MainActor
final class OrderUpdatesTests: XCTestCase {
    func testFramesAreCoalescedUntilTheyAreTaken() {
        let inbox = OrderUpdateInbox()
        inbox.receive(.subscribed)
        XCTAssertEqual(inbox.take(), OrderUpdateBatch())

        inbox.receive(.frame(Data(#"{"identity_id":"a","order_id":"1","status":"partially_filled","filled_quantity":"1"}"#.utf8)))
        inbox.receive(.frame(Data(#"{"identity_id":"a","order_id":"1","status":"canceled","filled_quantity":"1"}"#.utf8)))
        inbox.receive(.frame(Data(#"{"identity_id":"a","order_id":"2","status":"canceled","filled_quantity":"0"}"#.utf8)))
        inbox.receive(.frame(Data(#"{"identity_id":"b","order_id":"1","status":"filled","filled_quantity":"3"}"#.utf8)))
        let batch = inbox.take()

        XCTAssertEqual(batch.updates.count, 3)
        XCTAssertEqual(batch.updates["a:1"]?.status, "canceled")
        XCTAssertEqual(batch.updates["a:1"]?.hasFill, true)
        XCTAssertEqual(batch.updates["a:2"]?.hasFill, false)
        XCTAssertEqual(batch.updates["b:1"]?.status, "filled")
        XCTAssertEqual(batch.updates["b:1"]?.hasFill, true)
        XCTAssertFalse(batch.needsRefresh)
    }

    func testLostFramesAskForARefresh() {
        let inbox = OrderUpdateInbox()
        inbox.receive(.frame(Data(#"{"resync":true}"#.utf8)))
        XCTAssertTrue(inbox.take().needsRefresh)

        inbox.receive(.subscribed)
        XCTAssertFalse(inbox.take().needsRefresh)
        inbox.receive(.connection(.reconnecting("")))
        inbox.receive(.subscribed)
        XCTAssertTrue(inbox.take().needsRefresh)

        inbox.receive(.connection(.disconnected))
        XCTAssertTrue(inbox.isClosed)
        inbox.reopen()
        inbox.receive(.subscribed)
        XCTAssertTrue(inbox.take().needsRefresh)
    }

    func testTopicSignalWakesOnEventsAndFallsBackToPolling() async {
        let stream = TopicStream()
        let signal = TopicSignal(stream: stream, topic: "insight:NVDA")
        let clock = ContinuousClock()

        let polled = await clock.measure {
            await signal.wait(after: signal.count, live: .seconds(30), polling: .milliseconds(50))
        }
        XCTAssertLessThan(polled, .seconds(10))

        stream.events.onNext(.subscribed)
        XCTAssertTrue(signal.isLive)
        let seen = signal.count
        let woken = await clock.measure {
            async let waiting: Void = signal.wait(after: seen, live: .seconds(30), polling: .seconds(30))
            try? await Task.sleep(for: .milliseconds(50))
            stream.events.onNext(.frame(Data("{}".utf8)))
            await waiting
        }
        XCTAssertLessThan(woken, .seconds(10))

        stream.events.onNext(.connection(.disconnected))
        XCTAssertFalse(signal.isLive)

        let task = Task { await signal.wait(after: signal.count, live: .seconds(30), polling: .seconds(30)) }
        let cancelled = await clock.measure {
            try? await Task.sleep(for: .milliseconds(50))
            task.cancel()
            await task.value
        }
        XCTAssertLessThan(cancelled, .seconds(10))
        signal.stop()
    }
}

private final class TopicStream: VicuMarketStreaming, @unchecked Sendable {
    let events = PublishSubject<VicuMarketTopicEvent>()

    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent> { .empty() }
    func topic(_ name: String) -> Observable<VicuMarketTopicEvent> { events }
    func reset() {}
}
