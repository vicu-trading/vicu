import UserNotifications
import XCTest
@testable import vicu

@MainActor
final class SignalAlertsTests: XCTestCase {
    func testFirstEnableAsksForPermissionAndRegistersTheDevice() async throws {
        let fixture = Fixture(status: .notDetermined, statusAfterPrompt: .authorized)

        let change = try await fixture.alerts.setEnabled(true)

        XCTAssertEqual(change, .applied)
        XCTAssertEqual(fixture.notifier.promptCount, 1)
        XCTAssertTrue(fixture.alerts.isActive)
        XCTAssertEqual(fixture.registrar.registerCount, 1)

        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }
        XCTAssertEqual(fixture.server.devices.first?.token, "abcd")
        fixture.registrar.tokenHandler?("abcd")
        await Task.yield()
        XCTAssertEqual(fixture.server.devices.count, 1)
    }

    func testDecliningKeepsAlertsOffAndNeverPromptsAgain() async throws {
        let fixture = Fixture(status: .notDetermined, statusAfterPrompt: .denied)

        let declined = try await fixture.alerts.setEnabled(true)
        XCTAssertEqual(declined, .declined)
        let retried = try await fixture.alerts.setEnabled(true)
        XCTAssertEqual(retried, .needsSystemSettings)

        XCTAssertEqual(fixture.notifier.promptCount, 1)
        XCTAssertFalse(fixture.alerts.isActive)
        XCTAssertFalse(fixture.server.preferences.isEnabled)
        XCTAssertEqual(fixture.registrar.registerCount, 0)
    }

    func testReturningFromSettingsWithPermissionFinishesEnabling() async throws {
        let fixture = Fixture(status: .denied)
        _ = try await fixture.alerts.setEnabled(true)

        try await fixture.alerts.sceneDidBecomeActive()
        XCTAssertFalse(fixture.alerts.isActive)

        fixture.notifier.status = .authorized
        try await fixture.alerts.sceneDidBecomeActive()

        XCTAssertTrue(fixture.alerts.isActive)
        XCTAssertTrue(fixture.server.preferences.isEnabled)
        XCTAssertEqual(fixture.registrar.registerCount, 1)
    }

    func testPermissionGrantedAfterGivingUpDoesNotEnableAlerts() async throws {
        let fixture = Fixture(status: .denied)
        _ = try await fixture.alerts.setEnabled(true)
        fixture.alerts.abandonEnabling()

        fixture.notifier.status = .authorized
        try await fixture.alerts.sceneDidBecomeActive()

        XCTAssertFalse(fixture.server.preferences.isEnabled)
    }

    func testFailedUpdateRestoresTheSwitch() async {
        let fixture = Fixture(status: .authorized)
        fixture.server.fails = true

        do {
            _ = try await fixture.alerts.setEnabled(true)
            XCTFail("Expected the update to fail")
        } catch {}

        XCTAssertFalse(fixture.alerts.isActive)
        XCTAssertEqual(fixture.registrar.registerCount, 0)
    }

    func testTurningNotificationsOffStopsTheDevice() async throws {
        let fixture = Fixture(status: .authorized)
        _ = try await fixture.alerts.setEnabled(true)
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }

        fixture.app.notificationPreferences.isEnabled = false

        await fixture.wait { fixture.server.unregisterCount == 1 }
        XCTAssertEqual(fixture.registrar.unregisterCount, 1)
        XCTAssertTrue(fixture.server.preferences.isEnabled)
    }

    func testTurningNotificationsBackOnRegistersAfterTheRemoval() async throws {
        let fixture = Fixture(status: .authorized)
        _ = try await fixture.alerts.setEnabled(true)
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
        fixture.app.signalAlerts = SignalAlertsCoordinator(app: fixture.app, signOutPatience: .milliseconds(50))
        _ = try await fixture.alerts.setEnabled(true)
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
        let declined = try await fixture.alerts.setEnabled(true)
        XCTAssertEqual(declined, .declined)

        fixture.notifier.status = .authorized
        try await fixture.alerts.sceneDidBecomeActive()

        XCTAssertFalse(fixture.server.preferences.isEnabled)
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

    func testHintIgnoresDisconnectedAccountsAndTreatsExpiredCacheAsUnknown() async {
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

        fixture.app.otherAccountHoldings["live-1"] = OtherAccountHoldings(underlyings: [], loadedAt: .now.addingTimeInterval(-301))
        XCTAssertNil(hint())

        portfolio.symbols = ["live-1": "BRKB"]
        await fixture.app.loadOtherAccountHoldings()
        XCTAssertNil(hint())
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
        _ = try await fixture.alerts.setEnabled(true)
        fixture.registrar.tokenHandler?("abcd")
        await fixture.wait { fixture.server.devices.count == 1 }

        await fixture.app.logoutVicuSession()

        XCTAssertEqual(fixture.server.unregisterCount, 1)
        XCTAssertEqual(fixture.registrar.unregisterCount, 1)
        XCTAssertFalse(fixture.alerts.preferences.isEnabled)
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
    let server = RecordingNotificationsServer()
    let app: AppModel
    var alerts: SignalAlertsCoordinator { app.signalAlerts }

    init(
        status: UNAuthorizationStatus,
        statusAfterPrompt: UNAuthorizationStatus = .denied,
        identities: [VicuLinkedIdentity] = [],
        portfolio: (any PortfolioServicing)? = nil
    ) {
        notifier = PermissionNotifier(status: status, statusAfterPrompt: statusAfterPrompt)
        let now = Date()
        let session = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt", refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "usr_test", displayName: "Test", accountType: .registered, hasPasskey: false, identities: identities
        )
        app = AppModel(services: .testing(
            vicuSessionStore: InMemoryVicuSessionStore(initialSession: session),
            portfolio: portfolio,
            appNotifier: notifier,
            vicuNotifications: server,
            pushRegistrar: registrar
        ))
    }

    func wait(for condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition())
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
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization() async -> Bool {
        promptCount += 1
        status = statusAfterPrompt
        return status == .authorized
    }
    func notify(event: AlpacaActivityEvent, locale: Locale, preferences: AppNotificationPreferences, identityID: String?) async {}
    func notify(orderSubmitted order: AlpacaOrder, locale: Locale, preferences: AppNotificationPreferences, identityID: String?) async {}
    func notify(tradeEvent event: AlpacaTradeEvent, locale: Locale, preferences: AppNotificationPreferences, identityID: String?) async {}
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
    var holdsUnregister = false
    private(set) var devices: [PushDevice] = []
    private(set) var unregisterCount = 0
    private(set) var preferences = SignalAlertPreferences()

    func registerDevice(_ device: PushDevice) async throws { devices.append(device) }
    func unregisterDevice() async throws {
        unregisterCount += 1
        while holdsUnregister { await Task.detached { try? await Task.sleep(for: .milliseconds(10)) }.value }
    }
    func fetchSignalAlertPreferences() async throws -> SignalAlertPreferences { preferences }
    func updateSignalAlertPreferences(isEnabled: Bool?, includesShortSignals: Bool?) async throws -> SignalAlertPreferences {
        if fails { throw APIClientError.emptyResponse }
        preferences.isEnabled = isEnabled ?? preferences.isEnabled
        preferences.includesShortSignals = includesShortSignals ?? preferences.includesShortSignals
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
    func closeOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> AlpacaOrder {
        throw APIClientError.emptyResponse
    }
    func fetchPortfolioHistory(
        range: PortfolioHistoryRange, accountCreatedAt: String?, context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] { [] }
}
