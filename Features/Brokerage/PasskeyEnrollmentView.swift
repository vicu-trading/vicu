import AuthenticationServices
import SwiftUI

struct PasskeyEnrollmentView: View {
    @Environment(AppModel.self) private var app
    @State private var signingOut = false

    var body: some View {
        VStack(spacing: 12) {
            ViewThatFits(in: .vertical) {
                Image(systemName: "person.badge.key.fill")
                    .font(AppTypography.pageTitle)
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                    .padding(.bottom, 12)
                Color.clear.frame(height: 0)
            }
            .accessibilityHidden(true)
            .layoutPriority(-1)

            Text("passkey.title")
                .font(AppTypography.pageTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let user = app.vicuSession {
                let trimmedName = user.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(verbatim: trimmedName.isEmpty ? user.accountSummary : trimmedName)
                    .font(AppTypography.rowValue)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text("passkey.explanation")
                .font(AppTypography.description)
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.75)

            PasskeyActionButton(enrolling: true)
                .disabled(signingOut)
            Button {
                signingOut = true
                Task {
                    await app.logoutVicuSession()
                    signingOut = false
                }
            } label: {
                Text("passkey.sign_out")
                    .font(AppTypography.control)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(signingOut || app.isOAuthAuthorizing)
            .accessibilityIdentifier("passkey.signOut")
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(AppTheme.ColorToken.pageBackground)
        .navigationTitle("passkey.security")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PasskeyActionButton: View {
    @Environment(\.authorizationController) private var authorizationController
    @Environment(AppModel.self) private var app
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var retry = false
    let enrolling: Bool

    var body: some View {
        Button {
            guard !busy, !app.isOAuthAuthorizing, !app.isStartingGuestSession else { return }
            busy = true
            Task { await perform() }
        } label: {
            LoginActionLabel(
                title: enrolling ? "passkey.create" : "passkey.login",
                symbol: "person.badge.key",
                isLoading: busy,
                errorMessage: errorMessage,
                retryTitle: enrolling ? "passkey.registration_error" : "passkey.login_error",
                foreground: foreground
            )
            .background(enrolling ? AppTheme.ColorToken.actionPrimary : Color(.secondarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .disabled(busy || app.isOAuthAuthorizing || app.isStartingGuestSession)
        .accessibilityIdentifier(enrolling ? "passkey.create" : "passkey.login")
        .onChange(of: app.isOAuthAuthorizing) { _, starting in
            if starting && !busy { errorMessage = nil }
        }
        .onChange(of: app.isStartingGuestSession) { _, starting in
            if starting { errorMessage = nil }
        }
    }

    private var foreground: Color {
        enrolling ? AppTheme.ColorToken.actionPrimaryForeground : .primary
    }

    private func perform() async {
        defer { busy = false }
        errorMessage = nil
        do {
            try await app.authenticateWithPasskey(
                using: PlatformPasskeys(controller: authorizationController), enrolling: enrolling, retry: retry
            )
            UserDefaults.standard.set(true, forKey: "vicu.passkey.usedOnDevice")
        } catch let error as ASAuthorizationError where error.code == .canceled {
            return
        } catch where error.isRequestCancellation {
            return
        } catch {
            retry = true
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
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isLoading || errorMessage == nil ? title : retryTitle)
            .accessibilityValue(isLoading ? Text("common.loading") : Text(verbatim: errorMessage ?? ""))
    }
}
