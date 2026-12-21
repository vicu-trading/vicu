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

    func testDebugIsAllowedAlwaysTrue() {
        XCTAssertTrue(DevToolkitAccess.isAllowed(nil))
        XCTAssertTrue(DevToolkitAccess.isAllowed(makeSession(accountType: .guest)))
    }
}
