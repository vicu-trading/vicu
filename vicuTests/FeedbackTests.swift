import AVFAudio
import XCTest
@testable import vicu

final class FeedbackTests: XCTestCase {
    @MainActor
    func testRefreshSoundsOnceOnReleaseWithoutAdditionalHaptic() {
        let sink = useSharedRecorder(identity: "refresh")
        let state = VicuRefreshState()
        state.beginDrag(at: 0)
        state.endDrag(at: 40) {}
        XCTAssertTrue(sink.patterns.isEmpty)
        for _ in 0..<2 {
            state.beginDrag(at: 0)
            state.endDrag(at: 100) {}
        }
        XCTAssertEqual(sink.patterns.map(\.sound), [.tick])
        XCTAssertNil(sink.patterns.first?.haptic)
        XCTAssertTrue(FeedbackPreferences(sounds: false).silences(.pullRefresh))
    }

    @MainActor
    func testChartMotionContinuesBetweenDataPointsAndEndsOnRelease() {
        let sink = FeedbackRecorder()
        let feedback = AppFeedback(output: sink)
        let prefs = UserPreferences(storage: MemoryAppConfigurationStore())
        feedback.configure(prefs, active: true) { "chart" }
        let scrub = ChartScrubFeedback(feedback: feedback)
        scrub.move(to: 32, at: 0)
        scrub.move(to: 32.1, at: 0.06)
        scrub.move(to: 33, at: 0.12)
        scrub.move(to: 34, at: 0.13)
        scrub.move(to: 35, at: 0.18)
        scrub.move(to: 35, at: 0.4)
        XCTAssertEqual(sink.patterns.map(\.haptic), [.light, .scrub, .scrub])
        XCTAssertTrue(sink.patterns.allSatisfy { $0.sound == nil })
        scrub.end()
        scrub.end()
        XCTAssertEqual(sink.chartStops, 1)
        prefs[FeedbackPreferences.key].chartHaptics = false
        scrub.move(to: 36, at: 0.5)
        scrub.move(to: 44, at: 0.6)
        XCTAssertEqual(sink.patterns.count, 3)
    }

    func testAudioResources() throws {
        let durations: [FeedbackSound: TimeInterval] = [.tick: 0.06, .latch: 0.1, .glass: 0.36, .knock: 0.3]
        for tone in FeedbackSound.allCases {
            let url = try XCTUnwrap(tone.url)
            let player = try AVAudioPlayer(contentsOf: url)
            XCTAssertEqual(player.duration, try XCTUnwrap(durations[tone]), accuracy: 0.001)
            XCTAssertEqual(player.numberOfChannels, 1)
        }
    }

    func testSilentPreferencesCoverEveryEvent() {
        for event in FeedbackEvent.allCases {
            let pattern = FeedbackCatalog.pattern(for: event)
            let quiet = pattern.applying(.init(sounds: false))
            XCTAssertNil(quiet.sound)
            XCTAssertEqual(quiet.haptic, pattern.haptic)
            let still = pattern.applying(.init(haptics: false))
            XCTAssertNil(still.haptic)
            XCTAssertEqual(still.sound, pattern.sound)
            if pattern.sound != nil {
                XCTAssertGreaterThan(pattern.volume, 0)
                XCTAssertLessThanOrEqual(pattern.volume, 1)
            }
            var policy = FeedbackPolicy()
            XCTAssertNil(policy.resolve(event, settings: .init(sounds: false, haptics: false), at: 0))
        }
    }

    func testDetailPreferencesAreIndependent() {
        let settings = FeedbackPreferences(keypadSounds: false, chartHaptics: false, orderSounds: false)
        for event in [FeedbackEvent.keypadTap, .keypadDelete, .keypadClear, .orderFilled, .orderRejected, .orderSubmitted] {
            let pattern = FeedbackCatalog.pattern(for: event).applying(settings)
            XCTAssertNil(pattern.sound)
            XCTAssertNotNil(pattern.haptic)
        }
        for event in [FeedbackEvent.chartTick, .chartStart, .chartDay, .chartSnap] {
            let pattern = FeedbackCatalog.pattern(for: event).applying(settings)
            XCTAssertNil(pattern.haptic)
            XCTAssertNil(pattern.sound)
        }
        XCTAssertEqual(FeedbackCatalog.pattern(for: .favoriteAdded).applying(settings).sound, .tick)
        XCTAssertEqual(FeedbackCatalog.pattern(for: .selection).applying(settings).haptic, .selection)
    }

    @MainActor
    func testDefaultAndPersistedPreferences() async {
        let storage = MemoryAppConfigurationStore()
        let preferences = UserPreferences(storage: storage)
        let key = FeedbackPreferences.key
        XCTAssertEqual(preferences[key], .init(sounds: true, haptics: true, keypadSounds: true, chartHaptics: true, orderSounds: true))
        preferences[key].chartHaptics = false
        preferences[key].sounds = false
        preferences[key].strength = .medium
        let reopened = UserPreferences(storage: storage)
        XCTAssertEqual(reopened[key], .init(sounds: false, chartHaptics: false, strength: .medium))
    }

    func testLegacySettingsPreserveOptOutsAndPreviousStrength() throws {
        let json = #"{"sounds":false,"haptics":false,"keypadSounds":false,"chartHaptics":false,"orderSounds":false}"#
        let settings = try JSONDecoder().decode(FeedbackPreferences.self, from: Data(json.utf8))
        XCTAssertEqual(settings, .init(sounds: false, haptics: false, keypadSounds: false,
                                       chartHaptics: false, orderSounds: false, strength: .light))
    }

    func testStrengthTiersStartAtThePreviousMaximumAndKeepRising() {
        let pulses: [FeedbackHaptic] = [.micro, .tick, .selection, .light, .firm]
        let previousMaximum: [HapticImpact] = [
            .init(weight: .light, intensity: 0.46), .init(weight: .medium, intensity: 0.72),
            .init(weight: .medium, intensity: 0.8), .init(weight: .medium, intensity: 0.9),
            .init(weight: .heavy, intensity: 1)
        ]
        XCTAssertEqual(pulses.map { $0.impact(at: .light) }, previousMaximum)
        func force(_ impact: HapticImpact) -> Double {
            Double(impact.weight.rawValue) * 10 + Double(impact.intensity) + impact.body
        }
        for strength in HapticStrength.allCases {
            let forces = pulses.map { force($0.impact(at: strength)) }
            XCTAssertEqual(forces, forces.sorted())
            XCTAssertEqual(Set(forces).count, forces.count)
        }
        for pulse in pulses + [.scrub] {
            let forces = HapticStrength.allCases.map { force(pulse.impact(at: $0)) }
            XCTAssertLessThan(forces[0], forces[1])
            XCTAssertLessThan(forces[1], forces[2])
            XCTAssertTrue(HapticStrength.allCases.allSatisfy { pulse.impact(at: $0).intensity <= 1 })
        }
        for strength in [HapticStrength.medium, .strong] {
            XCTAssertEqual(FeedbackHaptic.firm.sequence(at: strength)?.pulses, [.firm])
            XCTAssertEqual(FeedbackHaptic.success.sequence(at: strength)?.pulses, [.tick, .firm])
            XCTAssertEqual(FeedbackHaptic.warning.sequence(at: strength)?.pulses, [.firm, .tick])
            XCTAssertEqual(FeedbackHaptic.error.sequence(at: strength)?.pulses, [.firm, .tick, .firm])
            XCTAssertNil(FeedbackHaptic.selection.sequence(at: strength))
        }
        for pulse in [FeedbackHaptic.firm, .success, .warning, .error] {
            XCTAssertNil(pulse.sequence(at: .light))
        }
    }

    @MainActor
    func testStrengthAppliesToPreviewAndLiveFeedbackWithoutChangingAudio() async {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        let settings = UserPreferences(storage: MemoryAppConfigurationStore())
        engine.configure(settings, active: true) { "a" }
        for (index, strength) in HapticStrength.allCases.enumerated() {
            settings[FeedbackPreferences.key].strength = strength
            engine.preview(.selection)
            engine.preview(.saved)
            engine.emit(.saved, at: Double(index))
            let results = Array(sink.patterns.suffix(3))
            XCTAssertEqual(results.map(\.strength), [strength, strength, strength])
            XCTAssertEqual(results.map(\.sound), [nil, .glass, .glass])
            XCTAssertEqual(results.map(\.haptic), [.selection, .success, .success])
            XCTAssertEqual(results[1], results[2])
        }
        settings[FeedbackPreferences.key].haptics = false
        engine.preview(.selection)
        XCTAssertEqual(sink.patterns.count, 9)
    }

    func testChartThrottlingAndKeypadIndependence() {
        var policy = FeedbackPolicy()
        let settings = FeedbackPreferences()
        XCTAssertEqual(policy.resolve(.chartStart, settings: settings, at: 0)?.haptic, .light)
        XCTAssertNil(policy.resolve(.chartTick, settings: settings, at: 0.04))
        XCTAssertEqual(policy.resolve(.chartDay, settings: settings, at: 0.051)?.haptic, .tick)
        XCTAssertEqual(policy.resolve(.keypadTap, settings: settings, at: 0.052)?.sound, .tick)
        XCTAssertEqual(policy.resolve(.priceStep, settings: settings, at: 0.1)?.haptic, .tick)
        XCTAssertEqual(policy.resolve(.priceStep, settings: settings, at: 0.17)?.haptic, .micro)
        var ticks = 0
        for i in 0..<1200 {
            if policy.resolve(.chartTick, settings: settings, at: 1 + Double(i) / 120) != nil { ticks += 1 }
        }
        XCTAssertLessThanOrEqual(ticks, 200)
        XCTAssertGreaterThan(ticks, 160)
    }

    func testOrderSemantics() {
        for status in ["new", "accepted", "pending_new", "pending_cancel", "pending_replace", "expired", "unknown"] {
            XCTAssertNil(OrderFeedbackPolicy.event(status: status))
        }
        XCTAssertEqual(OrderFeedbackPolicy.event(status: "new", submission: true), .orderSubmitted)
        XCTAssertEqual(OrderFeedbackPolicy.event(status: "filled", submission: true), .orderFilled)
        XCTAssertEqual(OrderFeedbackPolicy.event(status: "partial_fill"), .orderPartial)
        XCTAssertEqual(OrderFeedbackPolicy.event(status: "rejected"), .orderRejected)
        XCTAssertEqual(OrderFeedbackPolicy.event(status: "cancelled"), .orderCanceled)
        XCTAssertEqual(OrderFeedbackPolicy.event(status: "replaced"), .orderReplaced)
        XCTAssertNil(FeedbackCatalog.pattern(for: .orderUnknown).sound)
        XCTAssertEqual(FeedbackCatalog.pattern(for: .orderUnknown).haptic, .warning)
        XCTAssertEqual(FeedbackCatalog.pattern(for: .orderRejected).sound, .knock)
    }

    func testOnlyExplicitRejectionProducesRejectionFeedback() {
        let refusal = BrokerError.brokerRejected(message: "Rejected")
        XCTAssertEqual(OrderFeedbackPolicy.failure(refusal, of: .submission), .orderRejected)
        XCTAssertEqual(OrderFeedbackPolicy.failure(refusal, of: .change), .error)
        for request in [OrderFeedbackPolicy.Request.submission, .change] {
            XCTAssertEqual(OrderFeedbackPolicy.failure(BrokerError.outcomeUnknown, of: request), .orderUnknown)
            XCTAssertEqual(OrderFeedbackPolicy.failure(URLError(.timedOut), of: request), .orderUnknown)
            XCTAssertNil(OrderFeedbackPolicy.failure(CancellationError(), of: request))
        }
        XCTAssertNil(OrderFeedbackPolicy.event(status: nil, submission: true))
        XCTAssertNil(OrderFeedbackPolicy.event(status: "pending_replace", submission: true))
    }

    @MainActor
    func testExpiredOrderAndAccountSwitchCancelQueuedSounds() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        let identity = FeedbackIdentity()
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { identity.id }
        engine.order(identityID: "a", id: "1", status: "new", submission: true)
        engine.order(identityID: "a", id: "1", status: "expired")
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(sink.patterns.isEmpty)
        engine.order(identityID: "a", id: "2", status: "new", submission: true)
        identity.id = "b"
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(sink.patterns.isEmpty)
    }

    func testDuplicateAndOutOfOrderUpdatesAreScopedToAccount() {
        var policy = OrderFeedbackPolicy()
        let key = OrderFeedbackPolicy.Key(identityID: "a", orderID: "7")
        XCTAssertTrue(policy.record(.orderSubmitted, key: key))
        XCTAssertTrue(policy.record(.orderPartial, key: key))
        XCTAssertFalse(policy.record(.orderPartial, key: key))
        XCTAssertFalse(policy.record(.orderSubmitted, key: key))
        XCTAssertTrue(policy.record(.orderFilled, key: key))
        XCTAssertFalse(policy.record(.orderFilled, key: key))
        XCTAssertFalse(policy.record(.orderSubmitted, key: key))
        XCTAssertFalse(policy.record(.orderPartial, key: key))
        XCTAssertTrue(policy.record(.orderFilled, key: .init(identityID: "b", orderID: "7")))
    }

    @MainActor
    func testNotificationAndStreamCoalesceWithImmediateFill() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "a" }
        engine.order(identityID: "a", id: "1", status: "new", submission: true)
        let notification = try XCTUnwrap(ForegroundOrderFeedback(category: "", userInfo: [
            "vicu": ["type": "order", "identity_id": "a", "order_id": "1", "status": "filled"]
        ]))
        XCTAssertTrue(engine.handleNotification(notification))
        engine.order(identityID: "a", id: "1", status: "filled")
        engine.order(identityID: "b", id: "1", status: "canceled")
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(sink.patterns, [FeedbackCatalog.pattern(for: .orderFilled)])
        XCTAssertNil(ForegroundOrderFeedback(category: NotificationPolicy.Category.orderSubmitted, userInfo: [
            "order_id": "1", "identity_id": "a", "status": "filled"
        ]))
        XCTAssertNil(ForegroundOrderFeedback(category: "", userInfo: [
            "vicu": ["type": "signal", "identity_id": "a", "order_id": "1", "status": "filled"]
        ]))
    }

    @MainActor
    func testBackgroundAndSettingsPreventDelayedPlayback() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        let settings = UserPreferences(storage: MemoryAppConfigurationStore())
        engine.configure(settings, active: true) { "a" }
        engine.order(identityID: "a", id: "1", status: "new", submission: true)
        engine.setActive(false)
        engine.emit(.favoriteAdded)
        engine.setActive(true)
        engine.order(identityID: "a", id: "2", status: "new", submission: true)
        settings[FeedbackPreferences.key].sounds = false
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(sink.patterns.map(\.haptic), [.firm])
        XCTAssertNil(sink.patterns.first?.sound)
    }

    @MainActor
    func testPreviewNeverSuppressesRealOrderAndRespectsPreferences() async {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        let settings = UserPreferences(storage: MemoryAppConfigurationStore())
        engine.configure(settings, active: true) { "a" }
        settings[FeedbackPreferences.key].orderSounds = false
        engine.preview(.orderRejected)
        settings[FeedbackPreferences.key].orderSounds = true
        engine.order(identityID: "a", id: "1", status: "rejected")
        settings[FeedbackPreferences.key].haptics = false
        settings[FeedbackPreferences.key].sounds = false
        engine.preview(.saved)
        XCTAssertEqual(sink.patterns.map(\.sound), [nil, .knock])
        XCTAssertEqual(sink.patterns.map(\.haptic), [.error, .error])
    }

    func testAudioIsCleanAndCompletionCarriesBrightness() throws {
        for tone in FeedbackSound.allCases {
            let samples = try samples(of: tone)
            let peak = samples.map(abs).max() ?? 0
            XCTAssertGreaterThan(peak, 0.1)
            XCTAssertLessThan(peak, 0.5)
            XCTAssertLessThan(abs(try XCTUnwrap(samples.first)), 0.01)
            XCTAssertLessThan(abs(try XCTUnwrap(samples.last)), 0.01)
        }
        let glass = try samples(of: .glass)
        let bright = zip(glass.dropFirst(), glass).reduce(Float.zero) { $0 + pow($1.0 - $1.1, 2) }
        let total = glass.reduce(Float.zero) { $0 + $1 * $1 }
        XCTAssertGreaterThan(bright / total, 0.008)
    }

    func testUnknownStrengthFallsBackAndSettingsRoundTrip() throws {
        let unknown = try JSONDecoder().decode(FeedbackPreferences.self, from: Data(#"{"strength":"extreme","sounds":false}"#.utf8))
        XCTAssertEqual(unknown, .init(sounds: false))
        XCTAssertEqual(try JSONDecoder().decode(FeedbackPreferences.self, from: Data("{}".utf8)), .init())
        for strength in HapticStrength.allCases {
            let value = FeedbackPreferences(sounds: false, orderSounds: false, strength: strength)
            XCTAssertEqual(try JSONDecoder().decode(FeedbackPreferences.self, from: JSONEncoder().encode(value)), value)
        }
    }

    func testChartBoundaryFollowsATickWithoutWaiting() {
        var policy = FeedbackPolicy()
        let settings = FeedbackPreferences()
        XCTAssertNotNil(policy.resolve(.chartTick, settings: settings, at: 1))
        XCTAssertEqual(policy.resolve(.chartDay, settings: settings, at: 1.01)?.haptic, .tick)
        XCTAssertNil(policy.resolve(.chartDay, settings: settings, at: 1.02))
        XCTAssertNil(policy.resolve(.chartTick, settings: settings, at: 1.03))
    }

    func testSettledStatusKeepsTheResult() {
        XCTAssertEqual(OrderFeedbackPolicy.settled("filled", "open"), "filled")
        XCTAssertEqual(OrderFeedbackPolicy.settled("open", "partially_filled"), "partially_filled")
        XCTAssertEqual(OrderFeedbackPolicy.settled("partially_filled", "canceled"), "canceled")
        XCTAssertEqual(OrderFeedbackPolicy.settled("pending_replace", "open"), "open")
    }

    func testOldestOrderRecordIsForgottenFirst() {
        var policy = OrderFeedbackPolicy()
        func key(_ index: Int) -> OrderFeedbackPolicy.Key { .init(identityID: "a", orderID: "\(index)") }
        for index in 0...OrderFeedbackPolicy.capacity {
            XCTAssertTrue(policy.record(.orderFilled, key: key(index)))
        }
        XCTAssertFalse(policy.hasRecord(of: key(0)))
        XCTAssertTrue(policy.hasRecord(of: key(1)))
        XCTAssertFalse(policy.record(.orderFilled, key: key(OrderFeedbackPolicy.capacity)))
    }

    @MainActor
    func testStatuslessPushIsMutedOnlyWhenTheAppAlreadyAnnouncedTheResult() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        let settings = UserPreferences(storage: MemoryAppConfigurationStore())
        engine.configure(settings, active: true) { "a" }
        engine.order(identityID: "a", id: "1", status: "filled")
        XCTAssertTrue(engine.handleNotification(try push("1")))
        XCTAssertFalse(engine.handleNotification(try push("2")))
        XCTAssertFalse(engine.handleNotification(try push("1", identity: "b")))
        try await Task.sleep(for: .milliseconds(450))
        engine.order(identityID: "a", id: "2", status: "canceled")
        XCTAssertEqual(sink.patterns.map(\.sound), [.glass, nil])
        XCTAssertEqual(sink.patterns.map(\.haptic), [.success, .success])

        settings[FeedbackPreferences.key] = .init(sounds: false, haptics: false)
        engine.order(identityID: "a", id: "3", status: "filled")
        XCTAssertFalse(engine.handleNotification(try push("3")))
        XCTAssertEqual(sink.patterns.count, 2)
    }

    @MainActor
    func testResultsFromEarlierStaySilentAndAreNotReplayed() async {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "a" }
        let now = Date()
        engine.order(identityID: "a", id: "1", status: "filled", changedAt: now.addingTimeInterval(-3600), now: now)
        engine.order(identityID: "a", id: "1", status: "filled", changedAt: now, now: now)
        XCTAssertTrue(sink.patterns.isEmpty)
        engine.order(identityID: "a", id: "2", status: "filled", changedAt: now.addingTimeInterval(-2), now: now)
        XCTAssertEqual(sink.patterns.map(\.sound), [.glass])
    }

    @MainActor
    func testSimultaneousResultsAreSpacedAndIdenticalOnesMerged() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "a" }
        engine.order(identityID: "a", id: "1", status: "filled")
        engine.order(identityID: "a", id: "2", status: "filled")
        engine.order(identityID: "a", id: "3", status: "rejected")
        engine.order(identityID: "a", id: "4", status: "canceled")
        XCTAssertEqual(sink.patterns.map(\.sound), [.glass])
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(sink.patterns.map(\.sound), [.glass, .knock, .latch])
    }

    @MainActor
    func testQueuedResultsAreDroppedWhenLeavingTheAccountOrApp() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        let identity = FeedbackIdentity()
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { identity.id }
        engine.order(identityID: "a", id: "1", status: "filled")
        engine.order(identityID: "a", id: "2", status: "rejected")
        identity.id = "b"
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertEqual(sink.patterns.count, 1)
        engine.order(identityID: "b", id: "3", status: "filled")
        engine.order(identityID: "b", id: "4", status: "rejected")
        engine.setActive(false)
        engine.setActive(true)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertEqual(sink.patterns.map(\.sound), [.glass, .glass])
    }

    @MainActor
    func testInPlaceAmendmentConfirmsOnceAndKeepsTheLaterFill() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "a" }
        let orders = FeedbackOrdersService()
        let request = AlpacaReplaceOrderRequest.modify(field: .limitPrice, price: "11", quantity: "1", timeInForce: nil)
        try orders.set("1", status: "open", at: .now)
        let old = try XCTUnwrap(orders.orders["1"])
        engine.orderAmended(identityID: "a", replacement: old, request: request)
        engine.order(identityID: "a", id: "1", status: "open")
        engine.orderUpdated(identityID: "a", order: old, now: .now)
        try orders.set("1", status: "open", at: .now.addingTimeInterval(-3600), limit: "11")
        engine.orderUpdated(identityID: "a", order: try XCTUnwrap(orders.orders["1"]), now: .now)
        XCTAssertTrue(sink.patterns.isEmpty)
        try orders.set("1", status: "open", at: .now, limit: "11.00")
        let updated = try XCTUnwrap(orders.orders["1"])
        engine.orderUpdated(identityID: "a", order: updated, now: .now)
        engine.orderUpdated(identityID: "a", order: updated, now: .now)
        XCTAssertEqual(sink.patterns.map(\.sound), [.latch])
        try await Task.sleep(for: .milliseconds(450))
        engine.order(identityID: "a", id: "1", status: "filled")
        XCTAssertEqual(sink.patterns.map(\.sound), [.latch, .glass])
    }

    @MainActor
    func testCanceledOrBackgroundedAmendmentDoesNotAnnounceLater() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "a" }
        let orders = FeedbackOrdersService()
        let request = AlpacaReplaceOrderRequest.modify(field: .limitPrice, price: "11", quantity: nil, timeInForce: nil)
        for id in ["1", "2"] {
            try orders.set(id, status: "pending_replace", at: .now)
            engine.orderAmended(identityID: "a", replacement: try XCTUnwrap(orders.orders[id]), request: request)
            if id == "1" {
                engine.order(identityID: "a", id: id, status: "pending_cancel")
            } else {
                engine.setActive(false)
                engine.setActive(true)
            }
            try orders.set(id, status: "open", at: .now, limit: "11")
            engine.orderUpdated(identityID: "a", order: try XCTUnwrap(orders.orders[id]), now: .now)
        }
        XCTAssertTrue(sink.patterns.isEmpty)
    }

    @MainActor
    func testResultSupersedesQueuedSubmissionAndLateAcknowledgment() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "a" }
        engine.order(identityID: "a", id: "1", status: "rejected")
        engine.order(identityID: "a", id: "2", status: "new", submission: true)
        engine.holdSubmission(identityID: "a", id: "3", for: "pending_cancel")
        engine.order(identityID: "a", id: "3", status: "new", submission: true)
        try await Task.sleep(for: .milliseconds(330))
        engine.order(identityID: "a", id: "2", status: "filled")
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(sink.patterns.map(\.sound), [.knock, .glass])
    }

    @MainActor
    func testMergedQueueRetainsOtherOrdersWhenOneFinishes() async throws {
        let sink = FeedbackRecorder()
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "a" }
        engine.order(identityID: "a", id: "1", status: "rejected")
        for id in ["2", "3"] { engine.order(identityID: "a", id: id, status: "new", submission: true) }
        try await Task.sleep(for: .milliseconds(330))
        engine.order(identityID: "a", id: "2", status: "filled")
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(sink.patterns.map(\.sound), [.knock, .latch, .glass])
    }

    @MainActor
    func testLiveFillWaitsForConfirmedOrderDetail() async throws {
        let sink = useSharedRecorder(identity: "id-1")
        let orders = FeedbackOrdersService()
        let app = makeApp(orders: orders)
        let frame = try update("1", "filled")
        try orders.set("1", status: "new", at: .now)
        await app.applyOrderUpdates(.init(isLive: true, frames: [frame]))
        XCTAssertTrue(sink.patterns.isEmpty)
        try orders.set("1", status: "filled", at: .now)
        await app.applyOrderUpdates(.init(isLive: true, frames: [frame]))
        XCTAssertEqual(sink.patterns.map(\.sound), [.glass])
    }

    @MainActor
    func testLiveOrderUpdateIsAnnouncedAfterItsStatusIsVisible() async throws {
        let sink = useSharedRecorder(identity: "id-1")
        let orders = FeedbackOrdersService()
        let app = makeApp(orders: orders)
        try orders.set("1", status: "filled", at: .now)
        var visible: [String?] = []
        sink.onPlay = { visible.append(app.portfolio.orders.first { $0.id == "1" }?.status) }
        await app.applyOrderUpdates(.init(isLive: true, frames: [try update("1", "partially_filled")]))
        XCTAssertEqual(visible, ["filled"])
        XCTAssertEqual(sink.patterns.map(\.sound), [.glass])

        try orders.set("2", status: "filled", at: .now.addingTimeInterval(-7200))
        await app.applyOrderUpdates(.init(isLive: true, frames: [try update("2", "filled")]))
        try orders.set("3", status: "filled", at: .now)
        await app.applyOrderUpdates(.init(isLive: false, frames: [try update("3", "filled")]))
        await app.applyOrderUpdates(.init(isLive: true, frames: [try update("4", "filled", identity: "id-2")]))
        XCTAssertEqual(sink.patterns.count, 1)
    }

    @MainActor
    func testAmendmentAndRefusalsUseTheirOwnFeedback() async throws {
        let sink = useSharedRecorder(identity: "id-1")
        let orders = FeedbackOrdersService()
        let app = makeApp(orders: orders)
        try orders.set("1", status: "new", at: .now, limit: "10.50")
        let order = try XCTUnwrap(orders.orders["1"])
        let request = AlpacaReplaceOrderRequest(
            qty: nil, notional: nil, time_in_force: nil, limit_price: "10.5", stop_price: nil, trail: nil, client_order_id: nil
        )
        _ = try await app.replaceOrder(order, request: request)
        XCTAssertEqual(sink.patterns.map(\.sound), [.latch])

        orders.failure = BrokerError.brokerRejected(message: "too late")
        do {
            try await app.cancelOrder(order)
            XCTFail("the refusal was swallowed")
        } catch { XCTAssertEqual(error as? BrokerError, .brokerRejected(message: "too late")) }
        XCTAssertEqual(sink.patterns.map(\.haptic), [.success, .error])
        XCTAssertNil(sink.patterns.last?.sound)
    }

    @MainActor
    func testReplacementEventuallyAcceptsBrokerValuesAndExpiresMissingRows() throws {
        let clock = ContinuousClock.now
        let request = AlpacaReplaceOrderRequest(
            qty: nil, notional: nil, time_in_force: nil, limit_price: "10.5", stop_price: nil, trail: nil, client_order_id: nil
        )
        let service = FeedbackOrdersService()
        try service.set("1", status: "pending_replace", at: .now, limit: "10.5")
        let pending = try XCTUnwrap(service.orders["1"])
        try service.set("1", status: "new", at: .now)
        let unchanged = try XCTUnwrap(service.orders["1"])
        var portfolio = PortfolioState()
        portfolio.orders = [pending]
        portfolio.pendingReplacements["1"] = PendingOrderReplacement(request: request, now: clock)
        var missing = portfolio
        missing.applyOrders([], now: clock)
        XCTAssertEqual(missing.orders.first?.normalizedStatus, "pending_replace")
        missing.applyOrders([], now: clock.advanced(by: .seconds(10)))
        XCTAssertTrue(missing.orders.isEmpty)
        XCTAssertTrue(missing.pendingReplacements.isEmpty)
        portfolio.applyOrders([unchanged], now: clock.advanced(by: .seconds(10)))
        XCTAssertEqual(portfolio.orders.first?.normalizedStatus, "new")
        XCTAssertEqual(portfolio.orders.first?.limitPrice, "10")
        XCTAssertTrue(portfolio.pendingReplacements.isEmpty)
        XCTAssertFalse(unchanged.confirmsReplacement(request))
        for status in ["canceled", "cancelled", "filled", "expired", "rejected", "pending_replace"] {
            try service.set("1", status: status, at: .now, limit: "10.50")
            XCTAssertFalse(try XCTUnwrap(service.orders["1"]).confirmsReplacement(request))
        }
        try service.set("1", status: "new", at: .now, limit: "10.50")
        XCTAssertTrue(try XCTUnwrap(service.orders["1"]).confirmsReplacement(request))
    }

    @MainActor
    func testDetailsArrivingDuringListRefreshPreserveOtherOrders() throws {
        func order(_ id: String, day: Int, status: String = "new") throws -> AlpacaOrder {
            try JSONDecoder().decode(AlpacaOrder.self, from: JSONEncoder().encode([
                "id": id, "symbol": "AAPL", "status": status, "submitted_at": "2026-12-0\(day)T15:00:00Z"
            ]))
        }
        var portfolio = PortfolioState()
        portfolio.orders = [
            try order("old", day: 1, status: "filled"),
            try order("missing", day: 3),
            try order("placed", day: 9)
        ]
        portfolio.applyOrders(
            [try order("a", day: 8), try order("removed", day: 6), try order("b", day: 4), try order("old", day: 1)],
            preserving: ["old", "missing", "removed", "placed"]
        )
        XCTAssertEqual(portfolio.orders.map(\.id), ["placed", "a", "b", "missing", "old"])
        XCTAssertEqual(portfolio.orders.last?.status, "filled")

        let request = AlpacaReplaceOrderRequest(
            qty: nil, notional: nil, time_in_force: nil, limit_price: "10.5", stop_price: nil, trail: nil, client_order_id: nil
        )
        portfolio.pendingReplacements["b"] = PendingOrderReplacement(request: request)
        portfolio.applyOrders([try order("a", day: 8), try order("old", day: 1)])
        XCTAssertEqual(portfolio.orders.map(\.id), ["a", "b", "old"])
    }

    func testOnlyRequestsThatMayHaveArrivedAreUnknown() {
        func server(_ status: Int) -> VicuServerError {
            .connectError(statusCode: status, code: nil, message: "", reason: nil, metadata: [:])
        }
        let unknown: [Error] = [
            BrokerError.outcomeUnknown, CancellationError(), APIClientError.cancelled, APIClientError.invalidResponse,
            APIClientError.decodingFailed(type: "", message: ""), APIClientError.transport(URLError(.timedOut)),
            URLError(.networkConnectionLost), server(500), server(503), server(504)
        ]
        for error in unknown { XCTAssertTrue(error.isWriteOutcomeUnknown, "\(error)") }
        let settled: [Error] = [
            BrokerError.brokerRejected(message: ""), OrderDraftError.conflictingSize, APIClientError.underlying(""),
            APIClientError.transport(URLError(.notConnectedToInternet)), URLError(.cannotConnectToHost),
            VicuServerError.unauthenticatedSession, server(401), server(404), server(409), server(429)
        ]
        for error in settled { XCTAssertFalse(error.isWriteOutcomeUnknown, "\(error)") }
    }

    @MainActor
    func testRefusalSettlesTheOrderOnlyWhereItsIDIsRemembered() async throws {
        func submit(_ provider: BrokerProvider, failingWith error: Error) async -> TradeSubmitResult {
            let app = makeApp(orders: FeedbackOrdersService(), provider: provider, trade: RefusingTradeService(error: error))
            app.environment = .paper
            return await app.submit(OrderDraft(), clientOrderID: "id", confirmedEnvironment: .paper)
        }
        let refusal = BrokerError.brokerRejected(message: "no")
        guard case .rejected = await submit(.webull, failingWith: refusal) else {
            return XCTFail("a final refusal kept its order id")
        }
        guard case .failure = await submit(.alpaca, failingWith: refusal) else {
            return XCTFail("a refused repeat says nothing about the first order")
        }
        let offline = APIClientError.transport(URLError(.notConnectedToInternet))
        guard case .failure = await submit(.webull, failingWith: offline) else {
            return XCTFail("an unsent order was reported as unknown")
        }
    }

    @MainActor
    func testUnconfirmedTradeReusesItsIDWithinOneAccountAndSession() {
        struct Draft: Identifiable { let id: String }
        let clock = ContinuousClock.now
        let state = TradeReviewState<Draft>()
        func present(_ id: String, scope: String = "a", session: Int = 1, matching: String? = nil) -> String? {
            state.present(Draft(id: id), scope: scope, session: session) { $0.id == matching }
            return state.snapshot?.id
        }
        let first = Draft(id: "first")
        _ = present("first")
        state.record(.uncertain(""), for: first, startedAt: clock)
        XCTAssertEqual(present("second", matching: "first"), "first")
        XCTAssertEqual(state.unconfirmed(for: first)?.mayRetry(at: clock.advanced(by: .seconds(30))), true)
        XCTAssertEqual(state.unconfirmed(for: first)?.mayRetry(at: clock.advanced(by: .seconds(600))), false)
        state.record(.failure(""), for: first, startedAt: clock)
        XCTAssertNotNil(state.unconfirmed(for: first))

        let edited = Draft(id: "edited")
        XCTAssertEqual(present("edited"), "edited")
        state.record(.uncertain(""), for: edited, startedAt: clock)
        XCTAssertEqual(present("next", matching: "first"), "first")
        state.record(.rejected(""), for: edited, startedAt: clock)
        XCTAssertEqual(present("next", matching: "first"), "first")
        XCTAssertEqual(present("next", matching: "edited"), "next")
        state.record(.rejected(""), for: first, startedAt: clock)
        XCTAssertEqual(present("next", matching: "first"), "next")

        state.record(.uncertain(""), for: first, startedAt: clock)
        XCTAssertEqual(present("other", scope: "b", matching: "first"), "other")
        XCTAssertNil(state.unconfirmed(for: first))
        state.record(.uncertain(""), for: first, startedAt: clock)
        XCTAssertEqual(present("later", scope: "b", session: 2, matching: "first"), "later")
        XCTAssertNil(state.unconfirmed(for: first))
    }

    @MainActor
    func testPendingReplacementWaitsForMatchingPushOrManualRead() async throws {
        let request = AlpacaReplaceOrderRequest(
            qty: nil, notional: nil, time_in_force: nil, limit_price: "10.5", stop_price: nil, trail: nil, client_order_id: nil
        )
        let sink = useSharedRecorder(identity: "id-1")
        let orders = FeedbackOrdersService()
        let app = makeApp(orders: orders, provider: .webull)
        try orders.set("1", status: "new", at: .now)
        let order = try XCTUnwrap(orders.orders["1"])
        try orders.set("1", status: "pending_replace", at: .now, limit: "10.50")
        _ = try await app.replaceOrder(order, request: request)
        XCTAssertTrue(sink.patterns.isEmpty)
        XCTAssertEqual(orders.reads, 0)
        try orders.set("1", status: "new", at: .now)
        let stale = try await app.fetchOrderDetail(orderID: "1")
        XCTAssertEqual(stale.normalizedStatus, "pending_replace")
        XCTAssertEqual(stale.limitPrice, "10.50")
        try orders.set("1", status: "new", at: .now, limit: "10.50")
        await app.applyOrderUpdates(.init(isLive: true, frames: [try update("1", "new")]))
        XCTAssertEqual(app.portfolio.orders.first?.normalizedStatus, "new")
        XCTAssertEqual(app.portfolio.orders.first?.limitPrice, "10.50")
        XCTAssertTrue(app.portfolio.pendingReplacements.isEmpty)
        XCTAssertEqual(sink.patterns.map(\.sound), [.latch])
    }

    @MainActor
    private func useSharedRecorder(identity: String) -> FeedbackRecorder {
        let sink = FeedbackRecorder()
        let previous = AppFeedback.shared
        let engine = AppFeedback(output: sink)
        engine.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { identity }
        AppFeedback.shared = engine
        addTeardownBlock { @MainActor in AppFeedback.shared = previous }
        return sink
    }

    @MainActor
    private func makeApp(
        orders: FeedbackOrdersService, provider: BrokerProvider = .alpaca, trade: (any TradeServicing)? = nil
    ) -> AppModel {
        let app = AppModel(services: .testing(orders: orders, trade: trade))
        let context = ActiveAccountContext(
            environment: .paper, brokerProvider: provider, identityID: "id-1", brokerAccountID: "acct-1", displayLabel: "1234"
        )
        app.activeAccountContext = context
        app.brokerRuntime.activate(context, precision: app.activeBrokerPrecision)
        app.hasCredentials = true
        return app
    }

    private func push(_ id: String, identity: String = "a") throws -> ForegroundOrderFeedback {
        try XCTUnwrap(ForegroundOrderFeedback(category: "", userInfo: [
            "vicu": ["type": "order", "identity_id": identity, "order_id": id, "symbol": "AAPL"]
        ]))
    }

    private func update(_ id: String, _ status: String, identity: String = "id-1") throws -> OrderUpdate {
        try JSONDecoder().decode(OrderUpdate.self, from: JSONEncoder().encode([
            "identity_id": identity, "order_id": id, "status": status
        ]))
    }

    private func samples(of tone: FeedbackSound) throws -> [Float] {
        let file = try AVAudioFile(forReading: XCTUnwrap(tone.url))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData)[0]
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}

private struct RefusingTradeService: TradeServicing {
    let error: Error
    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount { throw error }
    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> Holding? { throw error }
    func submitOrder(_ draft: OrderDraft, clientOrderID: String?, context: ActiveAccountContext) async throws -> AlpacaOrder {
        throw error
    }
}

private final class FeedbackOrdersService: OrdersServicing, @unchecked Sendable {
    var orders: [String: AlpacaOrder] = [:]
    var failure: Error?
    var reads = 0
    var onRead: (Int) -> Void = { _ in }

    func set(_ id: String, status: String, at date: Date, limit: String = "10") throws {
        let stamp = date.ISO8601Format()
        orders[id] = try JSONDecoder().decode(AlpacaOrder.self, from: JSONEncoder().encode([
            "id": id, "symbol": "AAPL", "status": status, "type": "limit", "side": "buy", "qty": "1",
            "limit_price": limit, "filled_at": stamp, "updated_at": stamp
        ]))
    }

    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] { Array(orders.values) }
    func fetchSymbolOrders(
        symbol: String, after: Date?, limit: Int, context: ActiveAccountContext
    ) async throws -> [AlpacaOrder] { [] }
    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        reads += 1
        onRead(reads)
        return try stored(id)
    }
    private func stored(_ id: String) throws -> AlpacaOrder {
        guard let order = orders[id] else { throw APIClientError.emptyResponse }
        return order
    }
    func cancelOrder(id: String, context: ActiveAccountContext) async throws {
        if let failure { throw failure }
    }
    func replaceOrder(
        id: String, request: AlpacaReplaceOrderRequest, context: ActiveAccountContext
    ) async throws -> AlpacaOrder { try stored(id) }
}

@MainActor
private final class FeedbackIdentity {
    var id = "a"
}

@MainActor
final class FeedbackRecorder: FeedbackOutput {
    var patterns: [FeedbackPattern] = []
    var chartStops = 0
    func stopChart() { chartStops += 1 }
    func prepare(sounds: Bool, haptics: Bool) {}
    func prepareHaptics() {}
    var onPlay: () -> Void = {}
    func play(_ pattern: FeedbackPattern) {
        patterns.append(pattern)
        onPlay()
    }
    func suspend() {}
}
