import Foundation
import XCTest
@testable import vicu

final class DevToolkitAccessTests: XCTestCase {
    private func makeSession(
        accountType: VicuAccountType = .registered,
        status: VicuAccountStatus = .active,
        entitlements: [String] = []
    ) -> VicuSession {
        let now = Date()
        var session = VicuSession(
            accessToken: "access",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "refresh",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "user-1",
            displayName: "Tester",
            accountType: accountType,
            hasPasskey: false,
            tier: .free,
            identities: []
        )
        session.profile.status = status
        session.profile.entitlements = entitlements
        return session
    }

    func testNilSessionDenied() {
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(nil))
    }

    func testGuestSessionDeniedEvenWithEntitlement() {
        let session = makeSession(accountType: .guest, status: .active, entitlements: ["dev_tools"])
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(session))
    }

    func testPendingActivationDeniedEvenWithEntitlement() {
        let session = makeSession(accountType: .registered, status: .pendingActivation, entitlements: ["dev_tools"])
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(session))
    }

    func testDisabledAccountDeniedEvenWithEntitlement() {
        let session = makeSession(accountType: .registered, status: .disabled, entitlements: ["dev_tools"])
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(session))
    }

    func testActiveRegisteredWithoutEntitlementDenied() {
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(makeSession(entitlements: [])))
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(makeSession(entitlements: ["pro_feature"])))
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(makeSession(entitlements: ["dev_tools_extra"])))
        XCTAssertFalse(DevToolkitAccess.hasEntitlement(makeSession(entitlements: ["DEV_TOOLS"])))
    }

    func testActiveRegisteredWithDevToolsAllowed() {
        let session = makeSession(entitlements: ["other", "dev_tools"])
        XCTAssertTrue(DevToolkitAccess.hasEntitlement(session))
    }

    func testDebugBuildGrantsDeveloperLevel() {
        XCTAssertEqual(DevToolkitAccess.level(for: nil), .developer)
        XCTAssertEqual(DevToolkitAccess.level(for: makeSession(accountType: .guest)), .developer)
    }

    @MainActor
    func testDiagnosticsCenterOrdersSectionsAndDropsEmptyItems() {
        let center = DiagnosticsCenter()
        center.register(id: "test.b", title: "B", order: 1_001) { [DiagnosticItem("k", "v")] }
        center.register(id: "test.a", title: "A", order: 1_000) { [DiagnosticItem("x", "   "), DiagnosticItem("y", "1")] }
        center.register(id: "test.empty", title: "E", order: 1_002) { [DiagnosticItem("z", "")] }
        let sections = center.sections()
        XCTAssertEqual(sections.map(\.id), ["test.a", "test.b"])
        XCTAssertEqual(sections.first?.items, [DiagnosticItem("y", "1")])
        XCTAssertTrue(center.report().contains("[A]\ny: 1"))
    }

    @MainActor
    func testDiagnosticsCenterKeepsMostRecentErrors() {
        let center = DiagnosticsCenter()
        for index in 0..<(DiagnosticsCenter.errorCapacity + 5) {
            center.recordError(message: "error \(index)", source: "test")
        }
        center.recordError(message: "   ", source: "test")
        XCTAssertEqual(center.recentErrors.count, DiagnosticsCenter.errorCapacity)
        XCTAssertEqual(center.recentErrors.first?.message, "error \(DiagnosticsCenter.errorCapacity + 4)")
    }

    @MainActor
    func testDiagnosticsCenterRedactsSensitiveDataInErrorsAndItems() {
        let center = DiagnosticsCenter()
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3OCJ9.abcDEF1234567890"
        let raw = "Failed for user@example.com at https://api.vicu.trading/v1/auth?token=secret123&code=999\nAuthorization: Bearer mySecretToken123456 \(jwt)"
        center.recordError(message: raw, source: "toast\ninjected")
        let recorded = try? XCTUnwrap(center.recentErrors.first)
        XCTAssertNotNil(recorded)
        if let recorded {
            XCTAssertFalse(recorded.message.contains("user@example.com"))
            XCTAssertFalse(recorded.message.contains("secret123"))
            XCTAssertFalse(recorded.message.contains("mySecretToken123456"))
            XCTAssertFalse(recorded.message.contains(jwt))
            XCTAssertFalse(recorded.message.contains("\n"))
            XCTAssertTrue(recorded.message.contains("[EMAIL]"))
            XCTAssertTrue(recorded.message.contains("https://api.vicu.trading"))
            XCTAssertFalse(recorded.message.contains("/v1/auth"))
            XCTAssertFalse(recorded.source.contains("\n"))
        }

        let uuid = "0195a8b2-1234-7abc-8def-1234567890ab"
        center.register(id: "test.account", title: "Account", order: 1) {
            [
                DiagnosticItem("id", uuid),
                DiagnosticItem("name", "alice@example.com"),
            ]
        }
        let items = center.sections().first?.items ?? []
        XCTAssertEqual(items, [DiagnosticItem("id", uuid), DiagnosticItem("name", "[EMAIL]")])
    }

    @MainActor
    func testDiagnosticsCenterCleansUpDeallocatedProviderAndTracksRevision() {
        final class MockProvider: DiagnosticsProviding {
            let diagnosticsID = "mock.provider"
            let diagnosticsTitle = "Mock"
            func diagnosticItems() -> [DiagnosticItem] { [DiagnosticItem("k", "v")] }
        }

        let center = DiagnosticsCenter()
        let initialRevision = center.registrationRevision
        var provider: MockProvider? = MockProvider()
        center.register(provider!)
        XCTAssertGreaterThan(center.registrationRevision, initialRevision)
        XCTAssertEqual(center.sections().count, 1)

        provider = nil
        XCTAssertTrue(center.sections().isEmpty)

        center.register(id: "mock.provider", title: "Replaced", order: 1) { [DiagnosticItem("k", "v2")] }
        XCTAssertEqual(center.sections().first?.items, [DiagnosticItem("k", "v2")])
    }
}
