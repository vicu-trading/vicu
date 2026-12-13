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
                Section {
                    Text(verbatim: user.accountTitle).font(AppTypography.rowTitle).monospacedDigit().textSelection(.enabled)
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
    @Environment(\.locale) private var locale
    @State private var keys: [AccountPasskey] = []
    @State private var loaded = false
    @State private var loading = false
    @State private var failed = false
    @State private var revision = 0
    @State private var pending: Method?
    @State private var failures: [Method: String] = [:]
    @State private var completed = 0

    private enum Method: Hashable {
        case passkey, provider(SignInProvider)
    }

    var body: some View {
        List {
            if let user = app.vicuSession {
                passkeySection(user)
                methodSection(user)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("acct.security")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: completed)
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func passkeySection(_ user: VicuSession) -> some View {
        Section("acct.keys") {
            if loaded {
                ForEach(keys) { key in
                    NavigationLink {
                        PasskeyDetailView(id: key.id, keys: $keys) { revision += 1 }
                    } label: {
                        PasskeyRow(key: key)
                    }
                }
            } else if !failed {
                ForEach(0..<user.profile.passkeyCount, id: \.self) { _ in
                    PasskeyRow(key: .placeholder)
                        .redacted(reason: .placeholder)
                        .accessibilityLabel("common.loading")
                }
            }
            if failed {
                Button("acct.stale") { Task { await reload() } }
                    .disabled(loading)
            }
            if app.authProviders.passkeyEnabled {
                actionButton(.passkey) {
                    try await app.services.account.registerPasskey(using: PlatformPasskeys(controller: controller))
                } label: {
                    Label { Text("acct.addKey") } icon: { SecurityRowIcon("plus") }
                        .foregroundStyle(AppTheme.ColorToken.brandText)
                }
            }
        }
    }

    private func methodSection(_ user: VicuSession) -> some View {
        Section("acct.methods") {
            Button { app.showsBrokerManager = true } label: {
                MethodRow(title: "acct.broker", value: brokerNames(user)) {
                    SecurityRowIcon("building.columns")
                } accessory: {
                    if user.connections.isEmpty {
                        Text("acct.connect").foregroundStyle(AppTheme.ColorToken.brandText)
                    } else {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .disabled(app.isOAuthAuthorizing)

            if let identity = user.loginIdentities.first(where: { $0.provider == "email" }) {
                identityLink(identity, title: "acct.email", summary: identity.maskedEmailSummary(fallback: user.accountSummary)) {
                    SecurityRowIcon("envelope")
                }
            } else {
                Button { app.accessSheet = .linkEmail } label: {
                    MethodRow(title: "acct.email", value: nil) {
                        SecurityRowIcon("envelope")
                    } accessory: {
                        Text("acct.link").foregroundStyle(AppTheme.ColorToken.brandText)
                    }
                }
                .disabled(app.isOAuthAuthorizing)
            }

            ForEach(SignInProvider.allCases) { provider in
                if let identity = user.loginIdentities.first(where: { $0.provider == provider.rawValue }) {
                    identityLink(identity, title: LocalizedStringKey(provider.title), summary: identity.maskedEmailSummary(fallback: "")) {
                        SecurityRowIcon(provider)
                    }
                } else if SignInProvider.available(for: app.authProviders).contains(provider) {
                    linkButton(provider, user: user)
                }
            }
        }
    }

    private func identityLink<Icon: View>(
        _ identity: VicuLinkedIdentity,
        title: LocalizedStringKey,
        summary: String,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let mark = icon()
        return NavigationLink {
            SignInMethodDetailView(identity: identity, title: title, summary: summary)
        } label: {
            MethodRow(title: title, value: summary.isEmpty ? nil : summary) { mark } accessory: { EmptyView() }
        }
    }

    private func linkButton(_ provider: SignInProvider, user: VicuSession) -> some View {
        actionButton(.provider(provider)) {
            let proof = try await provider.proof(app: app, linking: true, controller: controller)
            guard app.vicuSession?.userID == user.userID else { throw CancellationError() }
            return try await app.services.account.link(proof)
        } label: {
            Label {
                Text(verbatim: provider.title).foregroundStyle(.primary)
            } icon: {
                SecurityRowIcon(provider).foregroundStyle(.primary)
            }
        }
    }

    private func actionButton<RowLabel: View>(
        _ method: Method,
        action: @escaping @MainActor () async throws -> VicuSession,
        @ViewBuilder label: () -> RowLabel
    ) -> some View {
        let title = label()
        return Button { perform(method, action) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    title
                    if let failure = failures[method] {
                        Text(verbatim: failure)
                            .font(AppTypography.detail)
                            .foregroundStyle(AppTheme.ColorToken.negative)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if pending == method {
                    ProgressView().accessibilityLabel("common.loading")
                } else if failures[method] != nil {
                    Text("acct.shortRetry").foregroundStyle(AppTheme.ColorToken.brandText)
                } else if case .provider = method {
                    Text("acct.link").foregroundStyle(AppTheme.ColorToken.brandText)
                }
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .disabled(app.isOAuthAuthorizing && pending != method)
        .allowsHitTesting(pending == nil)
    }

    private func brokerNames(_ user: VicuSession) -> String? {
        let linked = Set(user.connections.compactMap(\.brokerProvider))
        let names = BrokerProvider.allCases.filter(linked.contains).map { L10n.Broker.name($0, locale: locale) }
        return names.isEmpty ? nil : names.formatted(.list(type: .and, width: .narrow).locale(locale))
    }

    private func perform(_ method: Method, _ action: @escaping @MainActor () async throws -> VicuSession) {
        guard pending == nil, !app.isOAuthAuthorizing else { return }
        pending = method
        failures = [:]
        app.isOAuthAuthorizing = true
        Task {
            defer {
                pending = nil
                app.isOAuthAuthorizing = false
            }
            do {
                await app.applyRefreshedSession(try await action())
                completed += 1
                if method == .passkey {
                    revision += 1
                    await reload()
                }
            } catch {
                if case VicuServerError.connectError(_, _, _, "ACCOUNT_EMAIL_CONFLICT", _) = error {
                    app.accessSheet = .conflict
                } else if let message = app.signInMethodFailure(error) {
                    failures[method] = message
                    AccessibilityNotification.Announcement(message).post()
                }
            }
        }
    }

    private func reload() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        while !Task.isCancelled {
            let started = revision
            do {
                try await app.refreshVicuUserSession()
                let fetched = try await app.services.account.passkeys()
                guard started == revision else { continue }
                keys = fetched
                loaded = true
                failed = false
            } catch {
                if !Task.isCancelled, !error.isRequestCancellation { failed = true }
            }
            return
        }
    }
}

private extension AppModel {
    func signInMethodFailure(_ error: Error) -> String? {
        if error is CancellationError || error.isRequestCancellation { return nil }
        if let failure = error as? PasskeyRegistrationError {
            return failure.message(locale: appLanguage.locale)
        }
        if let failure = error as? ASAuthorizationError {
            return failure.code == .canceled ? nil : L10n.string("acct.linkFailed", locale: appLanguage.locale)
        }
        if case VicuServerError.connectError(_, _, _, "ACCOUNT_IDENTITY_IN_USE", _) = error {
            return L10n.string("acct.identityInUse", locale: appLanguage.locale)
        }
        return credentialErrorMessage(for: error)
    }
}

private extension AccountPasskey {
    static let placeholder = AccountPasskey(id: "", name: "iCloud Keychain", createdAt: "2026-01-01T00:00:00Z", lastUsedAt: nil)

    var title: String {
        VicuProtoJSON.nonEmptyString(name) ?? "Passkey"
    }
}

private struct SecurityRowIcon: View {
    enum Source {
        case symbol(String), provider(SignInProvider)
    }

    let source: Source
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1

    init(_ symbol: String) { source = .symbol(symbol) }
    init(_ provider: SignInProvider) { source = .provider(provider) }

    var body: some View {
        artwork
            .frame(width: 24 * unit, height: 24 * unit)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var artwork: some View {
        switch source {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 15.5 * unit)).imageScale(.large)
        case .provider(.apple):
            mark("SignInApple", mode: .template, size: 28)
        case .provider(.google):
            mark("SignInGoogle", mode: .original, size: 22)
        case .provider(.github):
            mark("SignInGitHub", mode: .template, size: 20)
        }
    }

    private func mark(_ name: String, mode: Image.TemplateRenderingMode, size: CGFloat) -> some View {
        Image(name).renderingMode(mode).resizable().scaledToFit().frame(width: size * unit, height: size * unit)
    }
}

private struct PasskeyRow: View {
    let key: AccountPasskey

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: key.title).lineLimit(1)
                if let date = VicuProtoJSON.parseTimestamp(key.lastUsedAt) {
                    dateLine("acct.used", date)
                } else if let date = VicuProtoJSON.parseTimestamp(key.createdAt) {
                    dateLine("acct.created", date)
                }
            }
        } icon: {
            SecurityRowIcon("person.badge.key").foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    private func dateLine(_ title: LocalizedStringKey, _ date: Date) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Text(date, style: .date).monospacedDigit()
        }
        .font(AppTypography.detail)
        .foregroundStyle(.secondary)
    }
}

private struct MethodRow<Icon: View, Accessory: View>: View {
    let title: LocalizedStringKey
    let value: String?
    @ViewBuilder let icon: Icon
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 8) {
            Label {
                Text(title).foregroundStyle(.primary)
            } icon: {
                icon.foregroundStyle(.primary)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let value {
                Text(verbatim: value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            accessory
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct PasskeyDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: String
    @Binding var keys: [AccountPasskey]
    let onChange: () -> Void
    @State private var name = ""
    @State private var renaming = false
    @State private var confirming = false
    @State private var busy = false
    @State private var failure: String?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var removable: Bool {
        keys.count > 1 || app.vicuSession?.canSignInWithoutPasskey(
            availableProviders: SignInProvider.available(for: app.authProviders)
        ) == true
    }

    var body: some View {
        List {
            if let key = keys.first(where: { $0.id == id }) {
                Section {
                    LabeledContent("acct.name", value: key.title)
                    if let date = VicuProtoJSON.parseTimestamp(key.createdAt) {
                        LabeledContent("acct.created") { Text(date, style: .date).monospacedDigit() }
                    }
                    if let date = VicuProtoJSON.parseTimestamp(key.lastUsedAt) {
                        LabeledContent("acct.used") { Text(date, style: .date).monospacedDigit() }
                    }
                }
                Section {
                    Button("acct.rename") {
                        name = key.title
                        renaming = true
                    }
                }
                RemovalSection(title: "acct.deleteKey", removable: removable, busy: busy, failure: failure) {
                    confirming = true
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("acct.key")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .disabled(busy)
        .alert("acct.rename", isPresented: $renaming) {
            TextField("acct.name", text: $name)
            Button("acct.done") {
                let value = trimmedName
                perform {
                    try await app.services.account.renamePasskey(id, name: value)
                    onChange()
                    if let index = keys.firstIndex(where: { $0.id == id }) { keys[index].name = value }
                }
            }
            .disabled(trimmedName.isEmpty || trimmedName.unicodeScalars.count > 128)
            Button("acct.cancel", role: .cancel) {}
        }
        .alert("acct.removePasskeyConfirm", isPresented: $confirming) {
            Button("acct.deleteKey", role: .destructive) {
                perform {
                    try await app.services.account.deletePasskey(id)
                    onChange()
                    dismiss()
                    keys.removeAll { $0.id == id }
                }
            }
            Button("acct.cancel", role: .cancel) {}
        } message: {
            Text(verbatim: keys.first { $0.id == id }?.title ?? "")
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy, !app.isOAuthAuthorizing else { return }
        busy = true
        failure = nil
        app.isOAuthAuthorizing = true
        Task {
            defer {
                busy = false
                app.isOAuthAuthorizing = false
            }
            do { try await action() } catch { failure = app.signInMethodFailure(error) }
        }
    }
}

private struct SignInMethodDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let identity: VicuLinkedIdentity
    let title: LocalizedStringKey
    let summary: String
    @State private var confirming = false
    @State private var busy = false
    @State private var failure: String?

    private var removable: Bool {
        app.vicuSession?.canUnlinkLoginIdentity(
            identity, availableProviders: SignInProvider.available(for: app.authProviders)
        ) == true
    }

    var body: some View {
        List {
            Section {
                if !summary.isEmpty {
                    LabeledContent("acct.account", value: summary)
                }
                LabeledContent("acct.linkedOn") { Text(identity.createdAt, style: .date).monospacedDigit() }
                LabeledContent("acct.lastSignIn") { Text(identity.lastLoginAt, style: .date).monospacedDigit() }
            }
            RemovalSection(title: "acct.unlink", removable: removable, busy: busy, failure: failure) {
                confirming = true
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .disabled(busy)
        .alert("acct.unlinkConfirm", isPresented: $confirming) {
            Button("acct.unlink", role: .destructive, action: unlink)
            Button("acct.cancel", role: .cancel) {}
        } message: {
            Text(verbatim: summary)
        }
    }

    private func unlink() {
        guard !busy, !app.isOAuthAuthorizing else { return }
        busy = true
        failure = nil
        app.isOAuthAuthorizing = true
        Task {
            defer {
                busy = false
                app.isOAuthAuthorizing = false
            }
            do {
                let updated = try await app.services.account.unlinkLogin(identity.id)
                dismiss()
                await app.applyRefreshedSession(updated)
            } catch {
                failure = app.signInMethodFailure(error)
            }
        }
    }
}

private struct RemovalSection: View {
    let title: LocalizedStringKey
    let removable: Bool
    let busy: Bool
    let failure: String?
    let action: () -> Void

    var body: some View {
        Section {
            Button(role: .destructive, action: action) {
                HStack {
                    Text(title)
                    Spacer()
                    if busy { ProgressView().accessibilityLabel("common.loading") }
                }
            }
            .disabled(!removable)
        } footer: {
            if let failure {
                Text(verbatim: failure).foregroundStyle(AppTheme.ColorToken.negative)
            } else if !removable {
                Text("acct.lastLogin")
            }
        }
    }
}
