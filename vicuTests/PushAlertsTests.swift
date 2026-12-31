import SwiftUI
import UserNotifications
import XCTest
@testable import vicu

@MainActor
final class PushAlertsTests: XCTestCase {
    func testGrantingPermissionTurnsEverythingOn() async {
        let fixture = Fixture(status: .notDetermined, statusAfterPrompt: .authorized, preferences: PushAlertPreferences())

        await fixture.alerts.requestPermission()

        XCTAssertEqual(fixture.notifier.promptCount, 1)
        XCTAssertTrue(fixture.alerts.isActive(.signals))
        XCTAssertTrue(fixture.alerts.isActive(.orderUpdates))
        XCTAssertTrue(fixture.alerts.preferences.shortSignals)
        XCTAssertEqual(fixture.registrar.registerCount, 1)
    }

    func testDismissedReminderComesBackAfterPermissionWasGrantedAgain() async {
        let fixture = Fixture(status: .denied)
        let permissions = fixture.app.permissions
        await permissions.refresh(.notifications)
        XCTAssertTrue(permissions.showsReminder(for: .notifications, context: "signals"))

        permissions.dismissReminder(for: .notifications, context: "signals")
        XCTAssertFalse(permissions.showsReminder(for: .notifications, context: "signals"))
        XCTAssertTrue(permissions.showsReminder(for: .notifications, context: nil))

        fixture.notifier.status = .authorized
        await permissions.refreshTracked()
        XCTAssertFalse(permissions.showsReminder(for: .notifications, context: nil))
        fixture.notifier.status = .denied
        await permissions.refreshTracked()
        XCTAssertTrue(permissions.showsReminder(for: .notifications, context: "signals"))
    }

    func testAppModelLoadsStoredPushPreferencesWithoutRebuildingCoordinator() {
        let stored = PushAlertPreferences(signals: false, shortSignals: true, orderUpdates: false)
        let fixture = Fixture(status: .authorized, preferences: stored)
        XCTAssertEqual(fixture.alerts.preferences, stored)
    }

    func testPermissionCenterHandlesRequestlessPermissionAndTracking() async {
        let fixture = Fixture(status: .authorized)
        let permissions = fixture.app.permissions
        let statusBox = StatusBox(status: .notDetermined)
        let custom = AppPermission(
            id: "customRequestless",
            offTitle: "Off",
            offSystemImage: "exclamationmark.triangle",
            settingsPage: .app,
            settingsRow: AppPermission.SettingsRow(
                title: "Custom",
                systemImage: "gear",
                color: .gray,
                control: .toggle
            ),
            status: { _ in statusBox.status },
            request: nil
        )

        let notDeterminedOutcome = await permissions.request(custom)
        XCTAssertEqual(notDeterminedOutcome, .blocked)

        statusBox.status = .denied
        permissions.ensureTracked(custom)
        await permissions.refreshTracked()
        XCTAssertEqual(permissions.status(of: custom), .denied)
        let deniedOutcome = await permissions.request(custom)
        XCTAssertEqual(deniedOutcome, .blocked)

        statusBox.status = .granted
        await permissions.refreshTracked()
        XCTAssertEqual(permissions.status(of: custom), .granted)
        let grantedOutcome = await permissions.request(custom)
        XCTAssertEqual(grantedOutcome, .granted)
    }

    func testSceneDidBecomeActiveStillSyncsDeviceWhenAwaitingUpdateFails() async {
        let fixture = Fixture(
            status: .denied,
            preferences: PushAlertPreferences(signals: false, shortSignals: false, orderUpdates: true)
        )
        _ = try? await fixture.alerts.setEnabled(true, for: .signals)

        fixture.server.fails = true
        fixture.notifier.status = .authorized
        await fixture.alerts.sceneDidBecomeActive()
        do {
            _ = try await fixture.alerts.turnOn(.signals)
            XCTFail("Expected update failure")
        } catch {}

        XCTAssertEqual(fixture.registrar.registerCount, 1)
    }

    func testFirstEnableAsksForPermissionAndRegistersTheDevice() async throws {
        let fixture = Fixture(status: .notDetermined, statusAfterPrompt: .authorized)

        let change = try await fixture.alerts.setEnabled(true, for: .signals)

        XCTAssertEqual(change, .applied)
        XCTAssertEqual(fixture.notifier.promptCount, 1)
        XCTAssertTrue(fixture.alerts.isActive(.signals))
        XCTAssertEqual(fixture.registrar.registerCount, 1)

        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }
        XCTAssertEqual(fixture.server.devices.first?.token, "abcd")
        fixture.registrar.tokenHandler?("abcd")
        await Task.yield()
        XCTAssertEqual(fixture.server.devices.count, 1)
    }

    func testOrderUpdatesKeepTheDeviceWhenSignalsAreTurnedOff() async throws {
        let fixture = Fixture(status: .authorized)
        _ = try await fixture.alerts.setEnabled(true, for: .signals)
        _ = try await fixture.alerts.setEnabled(true, for: .orderUpdates)
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }

        _ = try await fixture.alerts.setEnabled(false, for: .signals)
        XCTAssertTrue(fixture.alerts.isActive(.orderUpdates))
        XCTAssertEqual(fixture.registrar.unregisterCount, 0)

        _ = try await fixture.alerts.setEnabled(false, for: .orderUpdates)
        await fixture.wait { fixture.server.unregisterCount == 1 }
        XCTAssertEqual(fixture.registrar.unregisterCount, 1)
    }

    func testPreferencesStoredBeforeOrderUpdatesStillDecode() throws {
        let stored = Data(#"{"isEnabled":true,"includesShortSignals":true}"#.utf8)
        let decoded = try JSONDecoder().decode(PushAlertPreferences.self, from: stored)
        XCTAssertEqual(decoded, PushAlertPreferences(signals: true, shortSignals: true, orderUpdates: false))
    }

    func testDecliningKeepsAlertsOffAndNeverPromptsAgain() async throws {
        let fixture = Fixture(status: .notDetermined, statusAfterPrompt: .denied)

        let declined = try await fixture.alerts.setEnabled(true, for: .signals)
        XCTAssertEqual(declined, .declined)
        let retried = try await fixture.alerts.setEnabled(true, for: .signals)
        XCTAssertEqual(retried, .needsSystemSettings)

        XCTAssertEqual(fixture.notifier.promptCount, 1)
        XCTAssertFalse(fixture.alerts.isActive(.signals))
        XCTAssertFalse(fixture.server.preferences.signals)
        XCTAssertEqual(fixture.registrar.registerCount, 0)
    }

    func testReturningFromSettingsOnlyEnablesThroughThePresentedGate() async {
        let fixture = Fixture(status: .denied)
        fixture.app.notificationPreferences.isEnabled = false
        var gate: AppPermissionGate?
        fixture.app.changePushAlert(
            .signals, isEnabled: true, blocked: Binding(get: { gate }, set: { gate = $0 }), toastCenter: AppToastCenter()
        )
        await fixture.wait { gate != nil }
        XCTAssertFalse(fixture.app.notificationPreferences.isEnabled)
        fixture.notifier.status = .authorized
        await fixture.alerts.sceneDidBecomeActive()
        XCTAssertFalse(fixture.server.preferences.signals)
        gate?.onGranted?()
        await fixture.wait { fixture.alerts.wantsSignals }
        XCTAssertEqual(fixture.server.updates.count, 1)
        XCTAssertEqual(fixture.registrar.registerCount, 1)
    }

    func testPermissionGrantedAfterGivingUpDoesNotEnableAlerts() async throws {
        let fixture = Fixture(status: .denied)
        fixture.app.notificationPreferences.isEnabled = false
        let change = try await fixture.alerts.turnOn(.signals)
        XCTAssertEqual(change, .needsSystemSettings)

        fixture.notifier.status = .authorized
        await fixture.alerts.sceneDidBecomeActive()

        XCTAssertFalse(fixture.server.preferences.signals)
        XCTAssertFalse(fixture.app.notificationPreferences.isEnabled)
    }

    func testOnlyThreeDisabledDestinationsMuteAuthorizedNotifications() {
        for mask in 0..<8 {
            let status = AppPermissionStatus(
                .authorized,
                alerts: .enabled,
                style: mask & 1 == 0 ? .none : .banner,
                lockScreen: mask & 2 == 0 ? .disabled : .enabled,
                notificationCenter: mask & 4 == 0 ? .disabled : .enabled
            )
            XCTAssertEqual(status, mask == 0 ? .muted : .granted)
        }
        XCTAssertEqual(AppPermissionStatus(
            .provisional, alerts: .disabled, lockScreen: .disabled, notificationCenter: .disabled
        ), .granted)
    }

    func testMutedShowsGuideButKeepsDeviceUntilPermissionIsDenied() async throws {
        let fixture = Fixture(status: .authorized, preferences: PushAlertPreferences())
        await fixture.alerts.load()
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }
        fixture.notifier.muted = true
        await fixture.alerts.sceneDidBecomeActive()
        XCTAssertTrue(fixture.app.permissions.isDenied(.notifications))
        XCTAssertTrue(fixture.alerts.isActive(.orderUpdates))
        XCTAssertEqual(fixture.registrar.unregisterCount, 0)
        let status = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertEqual(status, .muted)
        fixture.notifier.status = .denied
        await fixture.alerts.sceneDidBecomeActive()
        await fixture.wait { fixture.server.unregisterCount == 1 }
    }

    func testBusyOrInvalidatedUpdateCannotEnableTheMasterSwitch() async throws {
        let fixture = Fixture(status: .authorized)
        fixture.app.notificationPreferences.isEnabled = false
        let (pause, resume) = AsyncStream.makeStream(of: Void.self)
        fixture.server.pause = pause
        let pending = Task { try await fixture.alerts.turnOn(.signals) }
        await fixture.wait { fixture.server.updates.count == 1 }
        let busy = try await fixture.alerts.turnOn(.orderUpdates)
        XCTAssertEqual(busy, .unavailable)
        XCTAssertFalse(fixture.app.notificationPreferences.isEnabled)
        fixture.app.vicuSession = nil
        fixture.alerts.sessionDidChange()
        resume.finish()
        let stale = try await pending.value
        XCTAssertEqual(stale, .unavailable)
        XCTAssertFalse(fixture.app.notificationPreferences.isEnabled)
        XCTAssertFalse(fixture.alerts.isUpdating)
        XCTAssertEqual(fixture.registrar.registerCount, 0)
    }

    func testUnconfirmedPreferenceDoesNotClearSignalDismissal() async throws {
        let fixture = Fixture(status: .authorized)
        fixture.app.notificationPreferences.isEnabled = false
        fixture.alerts.dismissSignalsOffReminder()
        fixture.server.ignoresUpdate = true
        do {
            _ = try await fixture.alerts.turnOn(.signals)
            XCTFail("Expected unconfirmed update to fail")
        } catch {
            XCTAssertEqual(error as? APIClientError, .invalidResponse)
        }
        XCTAssertFalse(fixture.alerts.showsSignalsOffReminder)
        XCTAssertFalse(fixture.app.notificationPreferences.isEnabled)
        fixture.server.ignoresUpdate = false
        _ = try await fixture.alerts.turnOn(.signals)
        XCTAssertEqual(fixture.registrar.registerCount, 1)
        fixture.app.notificationPreferences.isEnabled = false
        XCTAssertTrue(fixture.alerts.showsSignalsOffReminder)
    }

    func testOrderPromptRefreshesPermissionAndAvoidsAutomaticAuthorization() async {
        let fixture = Fixture(status: .authorized, preferences: PushAlertPreferences())
        let initial = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertNil(initial)
        fixture.notifier.status = .denied
        let denied = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertEqual(denied, .denied)
        fixture.notifier.status = .notDetermined
        let automatic = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertNil(automatic)
        fixture.app.notificationPreferences.tradeOrderSubmittedNotificationsEnabled = false
        let manual = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertEqual(manual, .notDetermined)
        XCTAssertEqual(fixture.notifier.promptCount, 0)
    }

    func testPromptAndSignalDismissalAreScopedToRegisteredUser() async {
        let fixture = Fixture(status: .authorized)
        fixture.app.notificationPreferences.isEnabled = false
        let original = fixture.alerts.sessionGeneration
        fixture.alerts.dismissSignalsOffReminder()
        fixture.alerts.markOrderUpdatesPromptShown(session: original)
        fixture.app.vicuSession?.userID = "other"
        fixture.alerts.sessionDidChange()
        fixture.alerts.markOrderUpdatesPromptShown(session: original)
        XCTAssertTrue(fixture.alerts.showsSignalsOffReminder)
        let other = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertEqual(other, .granted)
        fixture.app.vicuSession?.userID = "usr_test"
        fixture.alerts.sessionDidChange()
        XCTAssertFalse(fixture.alerts.showsSignalsOffReminder)
        let repeated = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertNil(repeated)
        fixture.app.vicuSession?.accountType = .guest
        fixture.alerts.sessionDidChange()
        XCTAssertFalse(fixture.alerts.showsSignalsOffReminder)
        let guest = await fixture.alerts.orderUpdatesPromptStatus()
        XCTAssertNil(guest)
    }

    func testSwitchShowsThePendingChangeUntilTheServerAnswers() async throws {
        let fixture = Fixture(status: .authorized, preferences: PushAlertPreferences())
        await fixture.alerts.load()
        let (pause, resume) = AsyncStream.makeStream(of: Void.self)
        fixture.server.pause = pause
        let pending = Task { try await fixture.alerts.setEnabled(false, for: .signals) }
        await fixture.wait { fixture.server.updates.count == 1 }

        XCTAssertFalse(fixture.alerts.isActive(.signals))
        XCTAssertTrue(fixture.alerts.preferences.signals)

        fixture.server.fails = true
        resume.finish()
        do {
            _ = try await pending.value
            XCTFail("Expected the update to fail")
        } catch {}
        XCTAssertTrue(fixture.alerts.isActive(.signals))
    }

    func testFailedUpdateRestoresTheSwitch() async {
        let fixture = Fixture(status: .authorized)
        fixture.server.fails = true

        do {
            _ = try await fixture.alerts.setEnabled(true, for: .signals)
            XCTFail("Expected the update to fail")
        } catch {}

        XCTAssertFalse(fixture.alerts.isActive(.signals))
        XCTAssertEqual(fixture.registrar.registerCount, 0)
    }

    func testTurningNotificationsOffStopsTheDevice() async throws {
        let fixture = Fixture(status: .authorized)
        _ = try await fixture.alerts.setEnabled(true, for: .signals)
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }

        fixture.app.notificationPreferences.isEnabled = false

        await fixture.wait { fixture.server.unregisterCount == 1 }
        XCTAssertEqual(fixture.registrar.unregisterCount, 1)
        XCTAssertTrue(fixture.server.preferences.signals)
    }

    func testFailedDeviceRemovalIsRetriedOnNextActivation() async {
        let fixture = Fixture(status: .authorized, preferences: PushAlertPreferences())
        await fixture.alerts.load()
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }
        fixture.server.fails = true
        fixture.app.notificationPreferences.isEnabled = false
        await fixture.wait {
            fixture.server.unregisterCount == 1 && !fixture.app.services.configurationStore.value(
                for: AppConfigurationKeys.Notifications.pushRegisteredUserID
            ).isEmpty
        }
        fixture.server.fails = false
        await fixture.alerts.sceneDidBecomeActive()
        await fixture.wait { fixture.server.unregisterCount == 2 }
    }

    func testTurningNotificationsBackOnRegistersAfterTheRemoval() async throws {
        let fixture = Fixture(status: .authorized)
        _ = try await fixture.alerts.setEnabled(true, for: .signals)
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }

        fixture.server.holdsUnregister = true
        fixture.app.notificationPreferences.isEnabled = false
        await fixture.wait { fixture.server.unregisterCount == 1 }
        fixture.app.notificationPreferences.isEnabled = true
        fixture.registrar.tokenHandler?("abcd")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(fixture.server.devices.count, 1)

        fixture.server.holdsUnregister = false
        await fixture.wait { fixture.server.devices.count == 2 }
    }

    func testSignOutDoesNotWaitForAStuckRequest() async throws {
        let fixture = Fixture(status: .authorized)
        fixture.app.pushAlerts = PushAlertsCoordinator(app: fixture.app, signOutPatience: .milliseconds(50))
        _ = try await fixture.alerts.setEnabled(true, for: .signals)
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }
        fixture.server.holdsUnregister = true

        await fixture.app.logoutVicuSession()

        XCTAssertNil(fixture.app.vicuSession)
        XCTAssertTrue(fixture.server.holdsUnregister)
        fixture.server.holdsUnregister = false
    }

    func testPermissionGrantedAfterDecliningFirstPromptDoesNotEnableAlerts() async throws {
        let fixture = Fixture(status: .notDetermined, statusAfterPrompt: .denied)
        let declined = try await fixture.alerts.setEnabled(true, for: .signals)
        XCTAssertEqual(declined, .declined)

        fixture.notifier.status = .authorized
        await fixture.alerts.sceneDidBecomeActive()

        XCTAssertFalse(fixture.server.preferences.signals)
    }

    func testColdLaunchNotificationRouteIsDeliveredWhenHandlerIsAttached() {
        let center = AppNotificationCenter()
        var received: [AppNotificationRoute] = []
        center.dispatchRoute(.signal(symbol: "NVDA", horizon: .medium))

        center.setResponseHandler { route in
            received.append(route)
        }
        XCTAssertEqual(received, [.signal(symbol: "NVDA", horizon: .medium)])

        center.setResponseHandler { route in
            received.append(route)
        }
        XCTAssertEqual(received.count, 1)
    }

    func testHintIgnoresDisconnectedAccountsAndFollowsTheirHoldings() async {
        func connection(_ id: String, connected: Bool) -> VicuLinkedIdentity {
            VicuLinkedIdentity(
                id: id, provider: "alpaca", subject: id, env: "live", label: "",
                createdAt: .now, lastLoginAt: .now, oauthConnected: connected
            )
        }
        let portfolio = HoldingsByAccount()
        let fixture = Fixture(
            status: .authorized,
            identities: [connection("live-1", connected: true), connection("stale-1", connected: false)],
            portfolio: portfolio
        )
        let signals = SymbolSignals(symbol: "BRK.B", asOfDate: "2026-12-21", signals: [makeSignal(.medium, barsHeld: 1)])
        func hint() -> SignalHint? { fixture.app.signalHint(symbol: "BRK.B", signals: signals, livePrice: nil) }

        await fixture.app.loadOtherAccountHoldings()
        XCTAssertNotNil(hint())

        portfolio.symbols = ["live-1": "BRKB"]
        await fixture.app.loadOtherAccountHoldings()
        XCTAssertNotNil(hint())

        await fixture.app.reloadOtherAccountHoldings(of: ["live-1", "stale-1"])
        XCTAssertNil(hint())
        XCTAssertNil(fixture.app.otherAccountHoldings["stale-1"])
    }

    func testHintChecksEveryConnectedAccount() async {
        func connection(_ id: String) -> VicuLinkedIdentity {
            VicuLinkedIdentity(
                id: id, provider: "alpaca", subject: id, env: "live", label: "",
                createdAt: .now, lastLoginAt: .now, oauthConnected: true
            )
        }
        let portfolio = HoldingsByAccount()
        let fixture = Fixture(
            status: .authorized, identities: [connection("one"), connection("two")], portfolio: portfolio
        )
        let signals = SymbolSignals(symbol: "NVDA", asOfDate: "2026-12-21", signals: [makeSignal(.medium, barsHeld: 1)])
        func hint() -> SignalHint? { fixture.app.signalHint(symbol: "NVDA", signals: signals, livePrice: nil) }

        XCTAssertNil(hint())
        await fixture.app.loadOtherAccountHoldings()
        XCTAssertNotNil(hint())

        fixture.app.otherAccountHoldings = [:]
        portfolio.symbols = ["two": "NVDA"]
        await fixture.app.loadOtherAccountHoldings()
        XCTAssertEqual(fixture.app.otherAccountHoldings.count, 2)
        XCTAssertNil(hint())
    }

    func testSignOutRemovesTheDevice() async throws {
        let fixture = Fixture(status: .authorized)
        _ = try await fixture.alerts.setEnabled(true, for: .signals)
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }

        await fixture.app.logoutVicuSession()

        XCTAssertEqual(fixture.server.unregisterCount, 1)
        XCTAssertEqual(fixture.registrar.unregisterCount, 1)
    }

    func testRemoteRoutes() {
        func route(_ payload: [String: String]) -> AppNotificationRoute? {
            AppNotificationRoute.route(categoryIdentifier: "", userInfo: ["aps": [:], "vicu": payload])
        }
        XCTAssertEqual(
            route(["type": "signal", "symbol": "NVDA", "horizon": "short"]),
            .signal(symbol: "NVDA", horizon: .short)
        )
        XCTAssertEqual(route(["type": "signals", "horizon": "medium"]), .watchlistSignals(horizon: .medium))
        XCTAssertEqual(
            route(["type": "order", "order_id": "o-1", "identity_id": "brk_a", "symbol": "NVDA"]),
            .orderDetail(orderID: "o-1", symbol: "NVDA", identityID: "brk_a")
        )
        XCTAssertNil(route(["type": "order", "identity_id": "brk_a"]))
        XCTAssertNil(route(["type": "test"]))
        XCTAssertNil(route(["type": "signal", "horizon": "medium"]))
    }

    func testPushEnvironmentFollowsTheProvisioningProfile() {
        func profile(_ value: String) -> Data {
            Data("\u{1}<key>aps-environment</key>\n\t\t<string>\(value)</string>".utf8)
        }
        XCTAssertEqual(PushEnvironment.environment(inProvisioningProfile: profile("development")), .sandbox)
        XCTAssertEqual(PushEnvironment.environment(inProvisioningProfile: profile("production")), .production)
        XCTAssertEqual(PushEnvironment.environment(inProvisioningProfile: nil), .production)
    }

    func testHintNeedsAFreshBuy() {
        func hint(
            _ signals: [SymbolSignal], price: Decimal? = nil, dismissed: [String] = []
        ) -> SignalHint? {
            SignalHint.resolve(
                signals: SymbolSignals(symbol: "NVDA", asOfDate: "2026-12-21", signals: signals),
                price: price, dismissedSignalIDs: dismissed
            )
        }
        let medium = makeSignal(.medium, barsHeld: 5)
        let short = makeSignal(.short, barsHeld: 2)

        XCTAssertEqual(hint([short, medium])?.horizon, .medium)
        XCTAssertEqual(hint([short, medium], dismissed: [medium.signalID])?.horizon, .short)
        XCTAssertNil(hint([medium], price: 89))
        XCTAssertNil(hint([medium], price: 90))
        XCTAssertNil(hint([makeSignal(.medium, barsHeld: 1, isWeekly: true)]))
        XCTAssertNil(hint([makeSignal(.medium, barsHeld: 6), makeSignal(.short, barsHeld: 3)]))
        XCTAssertNil(hint([makeSignal(.medium, barsHeld: 1, action: .hold)]))
    }

    private func makeSignal(_ horizon: SignalHorizon, barsHeld: Int, action: SignalAction = .buy, isWeekly: Bool = false) -> SymbolSignal {
        SymbolSignal(
            horizon: horizon, isAvailable: true, signalID: "sig-\(horizon.rawValue)", action: action,
            sinceDate: "2026-12-18", sincePrice: 100, barsHeld: barsHeld, gauge: 0.7, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: 90, isWeakening: false, positionLimit: nil,
            entryLimitPrice: nil, reasons: [], history: [], signalCount: 0, averageBars: 0, windowStartDate: "",
            analysisState: .unavailable, analysis: nil, isWeekly: isWeekly, lastClose: 104
        )
    }
}

@MainActor
private final class Fixture {
    let notifier: PermissionNotifier
    let registrar = RecordingRegistrar()
    let server: RecordingNotificationsServer
    let app: AppModel
    var alerts: PushAlertsCoordinator { app.pushAlerts }

    init(
        status: UNAuthorizationStatus,
        statusAfterPrompt: UNAuthorizationStatus = .denied,
        identities: [VicuLinkedIdentity] = [],
        portfolio: (any PortfolioServicing)? = nil,
        preferences: PushAlertPreferences = PushAlertPreferences(signals: false, shortSignals: false, orderUpdates: false)
    ) {
        server = RecordingNotificationsServer(preferences: preferences)
        notifier = PermissionNotifier(status: status, statusAfterPrompt: statusAfterPrompt)
        let now = Date()
        let session = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt", refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "usr_test", displayName: "Test", accountType: .registered, hasPasskey: false, identities: identities
        )
        let services = AppServices.testing(
            vicuSessionStore: InMemoryVicuSessionStore(initialSession: session),
            portfolio: portfolio,
            appNotifier: notifier,
            vicuNotifications: server,
            pushRegistrar: registrar
        )
        services.configurationStore.setValue(
            preferences, for: AppConfigurationKeys.Notifications.pushAlerts(userID: session.userID)
        )
        app = AppModel(services: services)
    }

    func wait(for condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition())
    }
}

private final class StatusBox: @unchecked Sendable {
    var status: AppPermissionStatus

    init(status: AppPermissionStatus) {
        self.status = status
    }
}

private final class PermissionNotifier: AppNotifying, @unchecked Sendable {
    var status: UNAuthorizationStatus
    let statusAfterPrompt: UNAuthorizationStatus
    private(set) var promptCount = 0

    init(status: UNAuthorizationStatus, statusAfterPrompt: UNAuthorizationStatus) {
        self.status = status
        self.statusAfterPrompt = statusAfterPrompt
    }

    func prepare(locale: Locale) async {}
    var muted = false
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func permissionStatus() async -> AppPermissionStatus {
        muted && status == .authorized ? .muted : AppPermissionStatus(status)
    }
    func requestAuthorization() async -> Bool {
        promptCount += 1
        status = statusAfterPrompt
        return status == .authorized
    }
    func notify(orderSubmitted order: AlpacaOrder, locale: Locale, preferences: AppNotificationPreferences, identityID: String?) async {}
    func deliver(_ payload: NotificationPayload, locale: Locale) async {}
}

@MainActor
private final class RecordingRegistrar: PushRegistering {
    var tokenHandler: ((String) -> Void)?
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0

    func register() { registerCount += 1 }
    func unregister() { unregisterCount += 1 }
}

private final class RecordingNotificationsServer: VicuNotificationsServicing, @unchecked Sendable {
    var fails = false
    var ignoresUpdate = false
    var pause: AsyncStream<Void>?
    private(set) var updates: [PushAlertUpdate] = []
    var holdsUnregister = false
    private(set) var devices: [PushDevice] = []
    private(set) var unregisterCount = 0
    private(set) var preferences: PushAlertPreferences

    init(preferences: PushAlertPreferences) { self.preferences = preferences }

    func registerDevice(_ device: PushDevice) async throws { devices.append(device) }
    func unregisterDevice() async throws {
        unregisterCount += 1
        if fails { throw APIClientError.emptyResponse }
        while holdsUnregister { await Task.detached { try? await Task.sleep(for: .milliseconds(10)) }.value }
    }
    func fetchPreferences() async throws -> PushAlertPreferences { preferences }
    func updatePreferences(_ update: PushAlertUpdate) async throws -> PushAlertPreferences {
        updates.append(update)
        if let pause { for await _ in pause {} }
        if fails { throw APIClientError.emptyResponse }
        if ignoresUpdate { return preferences }
        preferences = preferences.applying(update)
        return preferences
    }
}

private final class HoldingsByAccount: PortfolioServicing, @unchecked Sendable {
    var symbols: [String: String] = [:]

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount { throw APIClientError.emptyResponse }
    func fetchPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio { throw APIClientError.emptyResponse }
    func fetchPositions(context: ActiveAccountContext) async throws -> [Holding] {
        guard let symbol = symbols[context.identityID] else { return [] }
        return [Holding(
            assetID: nil, symbol: symbol, exchange: nil, assetClass: "us_equity", assetMarginable: nil, quantity: "1",
            quantityAvailable: nil, averageEntryPrice: nil, side: nil, marketValue: nil, costBasis: nil,
            unrealizedPL: nil, unrealizedPLPC: nil, unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil,
            currentPrice: nil, lastDayPrice: nil, changeToday: nil
        )]
    }
    func closeOpenPosition(symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?, context: ActiveAccountContext) async throws -> AlpacaOrder {
        throw APIClientError.emptyResponse
    }
    func fetchPortfolioHistory(
        range: PortfolioHistoryRange, accountCreatedAt: String?, context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] { [] }
}
