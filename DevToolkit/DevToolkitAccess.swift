import Foundation

enum DevToolkitAccess {
    enum Level: Equatable {
        case diagnostics
        case developer
    }

    static let entitlement = "dev_tools"

    static func level(for session: VicuSession?) -> Level {
        #if DEBUG
        .developer
        #else
        hasEntitlement(session) ? .developer : .diagnostics
        #endif
    }

    static func hasEntitlement(_ session: VicuSession?) -> Bool {
        guard let session, session.ready else { return false }
        return session.profile.entitlements.contains(entitlement)
    }
}

enum DevToolkitKeys {
    #if DEBUG
    static let enabled = "devToolkit.enabled"
    #else
    static let enabled = "devToolkit.diagEnabled"
    #endif
    static let floatingEntry = "devToolkit.floatingEntry"
    static let capsuleY = "devToolkit.capsuleY"
    static let capsuleLeading = "devToolkit.capsuleLeading"
}
