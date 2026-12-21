import SwiftUI

struct DevToolkitUnlockGesture: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var taps: [ContinuousClock.Instant] = []
    @State private var unlockTrigger = 0

    func body(content: Content) -> some View {
        if DevToolkitAccess.isAllowed(app.vicuSession) {
            content
                .contentShape(Rectangle())
                .simultaneousGesture(
                    TapGesture().onEnded {
                        let now = ContinuousClock.now
                        taps = taps.filter { now - $0 < .seconds(2) } + [now]
                        guard taps.count >= 5 else { return }
                        taps = []
                        if DevToolkitStore.shared.registerUnlockTap() {
                            unlockTrigger += 1
                        }
                    }
                )
                .sensoryFeedback(.success, trigger: unlockTrigger)
        } else {
            content
        }
    }
}

extension View {
    func devToolkitUnlockGesture() -> some View {
        modifier(DevToolkitUnlockGesture())
    }
}

#if DEBUG
extension AppModel {
    func devLogin(email: String, loginBaseURL: URL) async throws {
        guard !isOAuthAuthorizing else {
            throw APIClientError.cancelled
        }
        let previous = vicuSession
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }
        let session = try await services.vicuAuth.devLogin(email: email, loginBaseURL: loginBaseURL)
        let target = session.environmentHoldingBrokerAccount(preferring: environment)
        await applyAuthenticatedSession(session, environment: target, previousSession: previous)
    }
}

enum DevLaunchLogin {
    @MainActor
    private static var didRun = false

    @MainActor
    static func runIfRequested(toastCenter: AppToastCenter) async {
        guard !didRun else { return }
        didRun = true
        let argumentValues = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        guard let email = (argumentValues["VicuDevLogin"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !email.isEmpty
        else { return }
        DevToolkitStore.shared.isEnabled = true
        do {
            try await DevToolkitStore.shared.devLogin(email: email)
            toastCenter.show("已登录 \(email)")
        } catch {
            toastCenter.showError(error)
        }
    }
}
#endif
