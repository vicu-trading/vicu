import AuthenticationServices
import SwiftUI

private extension VicuLinkedIdentity {
    func maskedEmailSummary(fallback: String) -> String {
        let candidate = [subject, label]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.contains("@") }
            ?? [label, subject]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            ?? ""
        let parts = candidate.split(separator: "@")
        if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
            return "\(parts[0].prefix(1))•••@\(parts[1])"
        }
        return candidate.isEmpty ? fallback : candidate
    }
}

struct AccountSignOutConfirmation: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        @Bindable var app = app
        return content
            .disabled(app.isSigningOut)
            .alert(L10n.VicuOAuth.logoutConfirmTitle, isPresented: $app.isConfirmingSignOut, presenting: app.vicuSession) { session in
                Button(L10n.VicuOAuth.logoutAction, role: .destructive) {
                    Task {
                        guard app.vicuSession?.userID == session.userID,
                              app.vicuSession?.accountType == session.accountType else { return }
                        await app.logoutVicuSession()
                    }
                }
                Button("acct.cancel", role: .cancel) {}
            } message: { session in
                if session.isGuest {
                    Text("acct.exitGuest")
                } else {
                    let summary = session.accountSummary
                    let detail = L10n.string("vicu_oauth.settings.logout_confirm_message", locale: locale)
                    Text(verbatim: summary.isEmpty ? detail : "\(summary)\n\(detail)")
                }
            }
    }
}

struct AccountProfileView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toast
    @Environment(\.locale) private var locale
    @State private var confirmDeletion = false
    @State private var busy = false

    var body: some View {
        List {
            if let user = app.vicuSession {
                let trimmedName = user.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                Section {
                    if !trimmedName.isEmpty {
                        Text(verbatim: trimmedName)
                    }
                    Text(verbatim: user.userID).font(AppTypography.caption).monospacedDigit().textSelection(.enabled)
                    if !user.profile.email.isEmpty {
                        Text(verbatim: user.accountSummary)
                    }
                }
                Section {
                    NavigationLink { AccountSecurityView() } label: { Label("acct.security", systemImage: "person.badge.key") }
                    NavigationLink { MembershipView() } label: {
                        LabeledContent("acct.membership", value: user.tier.displayTitle(locale: locale))
                    }
                }
                Section {
                    Button(L10n.VicuOAuth.logoutAction) { app.isConfirmingSignOut = true }
                }
                Section {
                    Button(L10n.VicuOAuth.deleteCloudAccountAction, role: .destructive) { confirmDeletion = true }
                }
            }
        }
        .disabled(busy || app.isOAuthAuthorizing)
        .navigationTitle("acct.title")
        .alert(L10n.VicuOAuth.deleteCloudAccountConfirmTitle, isPresented: $confirmDeletion) {
            Button(L10n.VicuOAuth.deleteCloudAccountConfirmButton, role: .destructive) {
                busy = true
                Task {
                    defer { busy = false }
                    do { try await app.deleteVicuAccount() }
                    catch { toast.showError(error, locale: locale) }
                }
            }
            Button("acct.cancel", role: .cancel) {}
        } message: {
            let summary = app.vicuSession?.accountSummary ?? ""
            let detail = L10n.string("vicu_oauth.settings.delete_account_confirm_message", locale: locale)
            Text(verbatim: summary.isEmpty ? detail : "\(summary)\n\(detail)")
        }
    }
}

struct MembershipView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        List {
            if let user = app.vicuSession {
                Section {
                    LabeledContent("acct.tier", value: user.tier.displayTitle(locale: locale))
                    if let end = user.profile.tierExpiresAt {
                        LabeledContent("acct.until") { Text(end, style: .date).monospacedDigit() }
                    }
                }
                Section("acct.benefits") {
                    if user.profile.entitlements.isEmpty { Text("acct.none").foregroundStyle(.secondary) }
                    ForEach(user.profile.entitlements, id: \.self) { name in
                        Label(name, systemImage: "checkmark")
                    }
                }
            }
        }
        .navigationTitle("acct.membership")
        .refreshable { await app.refreshVicuUserSessionSilently() }
        .task { await app.refreshVicuUserSessionSilently() }
    }
}

struct AccountSecurityView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.authorizationController) private var controller
    @State private var keys: [AccountPasskey] = []
    @State private var failed = false
    @State private var loading = false
    @State private var removal: Removal?
    @State private var rename: AccountPasskey?
    @State private var name = ""
    @State private var rejected = false

    private nonisolated static func passkeyDisplayTitle(_ key: AccountPasskey) -> String {
        key.name
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? "Passkey · " + key.id.suffix(4)
    }

    private enum Removal {
        case key(AccountPasskey), identity(VicuLinkedIdentity, displayTitle: String)

        var alertTitle: LocalizedStringKey {
            switch self {
            case .key:
                "acct.removePasskeyConfirm"
            case .identity:
                "acct.removeConfirm"
            }
        }

        var title: String {
            switch self {
            case .key(let key):
                AccountSecurityView.passkeyDisplayTitle(key)
            case .identity(_, let displayTitle):
                displayTitle
            }
        }
    }

    var body: some View {
        List {
            if let user = app.vicuSession {
                passkeys
                identities(user)
            }
        }
        .navigationTitle("acct.security")
        .disabled(app.isOAuthAuthorizing || loading)
        .task { await reload() }
        .refreshable { await reload() }
        .alert("acct.rename", isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } }), presenting: rename) { key in
            TextField("acct.name", text: $name)
            Button("acct.done") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await update { try await app.services.account.renamePasskey(key.id, name: value) } }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 128)
            Button("acct.cancel", role: .cancel) {}
        }
        .alert(
            removal?.alertTitle ?? "acct.removeConfirm",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            presenting: removal
        ) { target in
            Button("acct.remove", role: .destructive) {
                Task {
                    await update {
                        switch target {
                        case .key(let key):
                            guard keys.count > 1 else { throw APIClientError.invalidResponse }
                            try await app.services.account.deletePasskey(key.id)
                        case .identity(let item, _):
                            let result = try await app.services.account.unlinkLogin(item.id)
                            await app.applyRefreshedSession(result)
                        }
                    }
                }
            }
            Button("acct.cancel", role: .cancel) {}
        } message: { target in
            Text(verbatim: target.title)
        }
        .alert("acct.rejected", isPresented: $rejected) { Button("acct.done", role: .cancel) {} }
    }

    private var passkeys: some View {
        Section {
            ForEach(keys) { key in
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: Self.passkeyDisplayTitle(key))
                        if let date = VicuProtoJSON.parseTimestamp(key.createdAt) {
                            HStack { Text("acct.created"); Text(date, style: .date) }
                                .font(AppTypography.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        if let date = VicuProtoJSON.parseTimestamp(key.lastUsedAt) {
                            HStack { Text("acct.used"); Text(date, style: .date) }
                                .font(AppTypography.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Spacer()
                    Menu {
                        Button("acct.rename") { name = key.name ?? ""; rename = key }
                        Button("acct.remove", role: .destructive) { removal = .key(key) }
                            .disabled(keys.count < 2 || failed)
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("acct.keys")
                }
            }
            if loading && (keys.isEmpty || failed) {
                ProgressView()
            } else if failed {
                Button("acct.stale") { Task { await reload() } }
            }
            if app.authProviders.passkeyEnabled {
                AccountAction(title: "acct.addKey", symbol: "plus") {
                    let updated = try await app.services.account.registerPasskey(using: PlatformPasskeys(controller: controller))
                    await app.applyRefreshedSession(updated)
                    await reload()
                }
            }
        } header: { Text("acct.keys") } footer: {
            if keys.count == 1 { Text("acct.lastKey") }
        }
    }

    private func identities(_ user: VicuSession) -> some View {
        Section {
            if let emailIdentity = user.loginIdentities.first(where: { $0.provider == "email" }) {
                let summary = emailIdentity.maskedEmailSummary(fallback: user.accountSummary)
                HStack {
                    LabeledContent("acct.email", value: summary)
                    identityMenu(emailIdentity, displayTitle: summary, user: user)
                }
                .swipeActions {
                    if canUnlink(emailIdentity, user: user) {
                        Button("acct.remove", role: .destructive) {
                            removal = .identity(emailIdentity, displayTitle: summary)
                        }
                    }
                }
            } else {
                Button("acct.addEmail") { app.accessSheet = .linkEmail }
            }
            ForEach(user.loginIdentities.filter { $0.provider != "email" }) { item in
                let providerTitle = SignInProvider(rawValue: item.provider)?.title ?? item.provider
                HStack {
                    Label(providerTitle, systemImage: "checkmark")
                    Spacer()
                    identityMenu(item, displayTitle: providerTitle, user: user)
                }
                .swipeActions {
                    if canUnlink(item, user: user) {
                        Button("acct.remove", role: .destructive) {
                            removal = .identity(item, displayTitle: providerTitle)
                        }
                    }
                }
            }
            ForEach(SignInProvider.available(for: app.authProviders).filter { candidate in
                !user.loginIdentities.contains { $0.provider == candidate.rawValue }
            }) { provider in
                AccountAction(title: LocalizedStringKey(provider.title), symbol: "plus", conflict: { app.accessSheet = .conflict }) {
                    let proof = try await provider.proof(app: app, linking: true, controller: controller)
                    guard app.vicuSession?.userID == user.userID else { throw CancellationError() }
                    let updated = try await app.services.account.link(proof)
                    await app.applyRefreshedSession(updated)
                }
            }
        } header: { Text("acct.methods") } footer: { Text("acct.lastLogin") }
    }

    private func identityMenu(_ item: VicuLinkedIdentity, displayTitle: String, user: VicuSession) -> some View {
        let removable = canUnlink(item, user: user)
        return Menu {
            Button("acct.remove", role: .destructive) {
                removal = .identity(item, displayTitle: displayTitle)
            }
            .disabled(!removable)
            if !removable {
                Text("acct.lastLogin")
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("acct.methods")
    }

    private func canUnlink(_ item: VicuLinkedIdentity, user: VicuSession) -> Bool {
        user.canUnlinkLoginIdentity(item, availableProviders: SignInProvider.available(for: app.authProviders))
    }

    private func update(_ action: () async throws -> Void) async {
        guard !app.isOAuthAuthorizing else { return }
        app.isOAuthAuthorizing = true
        defer { app.isOAuthAuthorizing = false }
        do { try await action() } catch { rejected = true }
        await reload()
    }

    private func reload() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            try await app.refreshVicuUserSession()
            keys = try await app.services.account.passkeys()
            failed = false
        } catch { failed = true }
    }
}
