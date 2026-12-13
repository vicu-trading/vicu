import AuthenticationServices
import SwiftUI

struct PasskeyLoginButton: View {
    @Environment(\.authorizationController) private var authorizationController
    @Environment(AppModel.self) private var app
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        Button {
            guard !busy, !app.isOAuthAuthorizing, !app.isStartingGuestSession else { return }
            busy = true
            Task { await perform() }
        } label: {
            LoginActionLabel(
                title: "passkey.login",
                symbol: "person.badge.key",
                isLoading: busy,
                errorMessage: errorMessage,
                retryTitle: "passkey.login_error"
            )
            .background(Color(.secondarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .disabled(busy || app.isOAuthAuthorizing || app.isStartingGuestSession)
        .accessibilityIdentifier("passkey.login")
        .onChange(of: app.isOAuthAuthorizing) { _, starting in
            if starting && !busy { errorMessage = nil }
        }
        .onChange(of: app.isStartingGuestSession) { _, starting in
            if starting { errorMessage = nil }
        }
    }

    private func perform() async {
        defer { busy = false }
        errorMessage = nil
        do {
            try await app.authenticateWithPasskey(
                using: PlatformPasskeys(controller: authorizationController)
            )
        } catch let error as ASAuthorizationError where error.code == .canceled {
            return
        } catch where error.isRequestCancellation {
            return
        } catch {
            errorMessage = app.credentialErrorMessage(for: error)
        }
    }
}

struct LoginActionLabel: View {
    let title: LocalizedStringKey
    var symbol: String? = nil
    let isLoading: Bool
    let errorMessage: String?
    let retryTitle: LocalizedStringKey
    var foreground: Color = .primary
    var height: CGFloat = 52

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                if isLoading {
                    ProgressView().tint(foreground)
                } else if errorMessage != nil {
                    Label(retryTitle, systemImage: "arrow.clockwise")
                        .padding(.horizontal, 12)
                } else if let symbol {
                    Label(title, systemImage: symbol)
                        .padding(.horizontal, 16)
                } else {
                    Text(title)
                        .padding(.horizontal, 16)
                }
            }
            .transaction { $0.animation = nil }
            .font(.headline.weight(.semibold))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isLoading || errorMessage == nil ? title : retryTitle)
            .accessibilityValue(isLoading ? Text("common.loading") : Text(verbatim: errorMessage ?? ""))
    }
}
