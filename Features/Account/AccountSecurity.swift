import AuthenticationServices
import SwiftUI

private extension VicuLinkedIdentity {
    func maskedEmailSummary(fallback: String) -> String {
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = [trimmedSubject, trimmedLabel].first { $0.contains("@") }
        if let candidate {
            let parts = candidate.split(separator: "@")
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                return "\(parts[0].prefix(1))•••@\(parts[1])"
            }
            return candidate
        }
        let providerPrefix = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() + ":"
        if !trimmedLabel.isEmpty,
           trimmedLabel != trimmedSubject,
           !trimmedLabel.lowercased().hasPrefix(providerPrefix) {
            return trimmedLabel
        }
        return fallback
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
                    AccountIdentityHeader(title: user.accountTitle) {
                        AppAccountAvatar(size: 76, iconSize: 76)
                    } details: {
                        AppCopyableIdentifier(
                            value: user.userID,
                            accessibilityLabel: "acct.userID",
                            font: AppTypography.rowMeta.monospacedDigit(),
                            minHeight: 44
                        )
                        .padding(.vertical, -10)
                        if !user.profile.email.isEmpty {
                            Text(verbatim: user.accountSummary)
                        }
                    }
                }
                Section {
                    NavigationLink { AccountSecurityView() } label: { Label("acct.security", systemImage: "person.badge.key") }
                    NavigationLink { MembershipView() } label: {
                        LabeledContent {
                            Text(verbatim: user.tier.displayTitle(locale: locale))
                        } label: {
                            Label("acct.membership", systemImage: "star")
                        }
                    }
                }
                Section {
                    Button(L10n.VicuOAuth.logoutAction) { app.isConfirmingSignOut = true }
                    Button(L10n.VicuOAuth.deleteCloudAccountAction, role: .destructive) { confirmDeletion = true }
                }
            }
        }
        .disabled(busy || app.isOAuthAuthorizing)
        .listStyle(.insetGrouped)
        .globalNotice()
        .navigationTitle("acct.title")
        .navigationBarTitleDisplayMode(.inline)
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
        .globalNotice()
        .navigationTitle("acct.membership")
        .vicuRefreshable { await app.refreshVicuUserSessionSilently() }
        .task { await app.refreshVicuUserSessionSilently() }
    }
}

struct AccountSecurityView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.authorizationController) private var controller
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var keys: [AccountPasskey] = []
    @State private var loaded = false
    @State private var loading = false
    @State private var reloadRequested = false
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
                if app.authProviders.passkeyEnabled || failed || (loaded ? !keys.isEmpty : user.profile.passkeyCount > 0) {
                    passkeySection(user)
                }
                methodSection(user)
                brokerageSection(user)
            }
        }
        .listStyle(.insetGrouped)
        .globalNotice()
        .navigationTitle("acct.security")
        .navigationBarTitleDisplayMode(.inline)
        .appFeedback(.completed, trigger: completed)
        .task { await reload() }
        .vicuRefreshable { await reload() }
    }

    private func passkeySection(_ user: VicuSession) -> some View {
        Section("acct.keys") {
            if loaded {
                ForEach(keys) { key in
                    NavigationLink {
                        PasskeyDetailView(
                            id: key.id,
                            initialKey: key,
                            keys: $keys,
                            onChange: {
                                revision += 1
                                completed += 1
                            }
                        )
                    } label: {
                        PasskeyRow(key: key)
                    }
                }
            } else if !failed {
                ForEach(0..<max(0, user.profile.passkeyCount), id: \.self) { _ in
                    PasskeyRow(key: .placeholder)
                        .redacted(reason: .placeholder)
                        .accessibilityLabel("common.loading")
                }
            }
            if failed {
                Button { Task { await reload() } } label: {
                    HStack {
                        Text("acct.stale")
                        Spacer(minLength: 8)
                        if loading {
                            ProgressView().accessibilityLabel("common.loading")
                        }
                    }
                }
                .disabled(loading)
            }
            if app.authProviders.passkeyEnabled {
                actionButton(.passkey) {
                    try await app.services.account.registerPasskey(using: PlatformPasskeys(controller: controller))
                } label: {
                    Label { Text("acct.addKey") } icon: { SecurityRowIcon("plus") }
                        .foregroundStyle(.primary)
                }
            }
        }
    }

    private func brokerageSection(_ user: VicuSession) -> some View {
        Section {
            Button {
                failures = [:]
                app.showsBrokerManager = true
            } label: {
                MethodRow(title: Text("acct.broker"), value: brokerNames(user)) {
                    SecurityRowIcon("building.columns")
                } accessory: {
                    if user.connections.isEmpty {
                        Text("acct.connect").foregroundStyle(.primary)
                    } else {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .disabled(app.isOAuthAuthorizing)
        }
    }

    private func methodSection(_ user: VicuSession) -> some View {
        Section("acct.methods") {
            if let identity = user.loginIdentities.first(where: { $0.provider == "email" }) {
                identityLink(
                    identity,
                    title: Text("acct.email"),
                    navigationTitle: String(localized: "acct.email", locale: locale),
                    summary: identity.maskedEmailSummary(fallback: user.accountSummary)
                ) {
                    SecurityRowIcon("envelope")
                }
            } else if app.authProviders.emailEnabled {
                Button {
                    failures = [:]
                    app.accessSheet = .linkEmail
                } label: {
                    MethodRow(title: Text("acct.email"), value: nil) {
                        SecurityRowIcon("envelope")
                    } accessory: {
                        Text("acct.link").foregroundStyle(.primary)
                    }
                }
                .disabled(app.isOAuthAuthorizing)
            }

            ForEach(SignInProvider.allCases) { provider in
                if let identity = user.loginIdentities.first(where: { $0.provider == provider.rawValue }) {
                    identityLink(
                        identity,
                        title: Text(verbatim: provider.title),
                        navigationTitle: provider.title,
                        summary: identity.maskedEmailSummary(fallback: "")
                    ) {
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
        title: Text,
        navigationTitle: String,
        summary: String,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let mark = icon()
        return NavigationLink {
            SignInMethodDetailView(identity: identity, navigationTitle: navigationTitle, summary: summary) {
                completed += 1
            }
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
        let trailingKey = actionTrailingKey(for: method)
        return Button { perform(method, action) } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            title
                            Spacer(minLength: 0)
                            if pending == method {
                                ProgressView().accessibilityLabel("common.loading")
                            }
                        }
                        if let failure = failures[method] {
                            Text(verbatim: failure)
                                .font(AppTypography.detail)
                                .foregroundStyle(AppTheme.ColorToken.negative)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let trailingKey {
                            Text(trailingKey).foregroundStyle(.primary)
                        }
                    }
                } else {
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
                        } else if let trailingKey {
                            Text(trailingKey).foregroundStyle(.primary)
                        }
                    }
                }
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .disabled(app.isOAuthAuthorizing && pending != method)
        .allowsHitTesting(pending == nil)
    }

    private func actionTrailingKey(for method: Method) -> LocalizedStringKey? {
        if pending == method {
            return nil
        }
        if failures[method] != nil {
            return "acct.shortRetry"
        }
        if case .provider = method {
            return "acct.link"
        }
        return nil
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
                await app.applyRefreshedSession(try await action(), loginReplaced: method == .passkey)
                completed += 1
                if method == .passkey {
                    revision += 1
                    await reload()
                }
            } catch {
                if case VicuServerError.connectError(_, _, _, "ACCOUNT_EMAIL_CONFLICT", _) = error {
                    app.accessSheet = .conflict
                } else if let message = app.signInMethodFailure(error, operation: .link) {
                    failures[method] = message
                    AccessibilityNotification.Announcement(message).post()
                }
            }
        }
    }

    private func reload() async {
        if loading {
            reloadRequested = true
            return
        }
        loading = true
        defer { loading = false }
        while !Task.isCancelled {
            reloadRequested = false
            let started = revision
            await app.refreshAuthProviders()
            do {
                try await app.refreshVicuUserSession()
                let fetched = try await app.services.account.passkeys()
                if reloadRequested || started != revision { continue }
                keys = fetched
                loaded = true
                failed = false
                return
            } catch {
                if reloadRequested || started != revision { continue }
                if !Task.isCancelled, !error.isRequestCancellation { failed = true }
                return
            }
        }
    }
}

private enum SecurityActionOperation {
    case link, remove, rename
}

private extension AppModel {
    func signInMethodFailure(_ error: Error, operation: SecurityActionOperation) -> String? {
        if error is CancellationError || error.isRequestCancellation { return nil }
        if let failure = error as? PasskeyRegistrationError {
            return failure.message(locale: appLanguage.locale)
        }
        let locale = appLanguage.locale
        if let failure = error as? ASAuthorizationError {
            return failure.code == .canceled ? nil : L10n.string("acct.linkFailed", locale: locale)
        }
        if case let VicuServerError.connectError(statusCode, code, _, reason, _) = error {
            if let serverError = error as? VicuServerError, serverError.isRateLimited {
                return L10n.API.rateLimited(locale: locale)
            }
            if reason == "ACCOUNT_IDENTITY_IN_USE" {
                return L10n.string("acct.identityInUse", locale: locale)
            }
            switch operation {
            case .link:
                if code == "unavailable" || statusCode >= 500 {
                    return L10n.API.serviceUnavailable(locale: locale)
                }
                return L10n.string("acct.linkFailed", locale: locale)
            case .remove:
                switch code {
                case "failed_precondition":
                    return L10n.string("acct.lastLogin", locale: locale)
                case "unavailable":
                    return L10n.API.serviceUnavailable(locale: locale)
                case "not_found":
                    return L10n.API.resourceUnavailable(locale: locale)
                default:
                    return statusCode >= 500
                        ? L10n.API.serviceUnavailable(locale: locale)
                        : L10n.API.requestRejected(locale: locale)
                }
            case .rename:
                switch code {
                case "unavailable":
                    return L10n.API.serviceUnavailable(locale: locale)
                case "not_found":
                    return L10n.API.resourceUnavailable(locale: locale)
                default:
                    return statusCode >= 500
                        ? L10n.API.serviceUnavailable(locale: locale)
                        : L10n.API.requestRejected(locale: locale)
                }
            }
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

    private var scale: CGFloat { min(unit, 1.45) }

    var body: some View {
        artwork
            .frame(width: 24 * scale, height: 24 * scale)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var artwork: some View {
        switch source {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 15.5 * scale)).imageScale(.large)
        case .provider(.apple):
            mark("SignInApple", mode: .template, size: 28)
        case .provider(.google):
            mark("SignInGoogle", mode: .original, size: 22)
        case .provider(.github):
            mark("SignInGitHub", mode: .template, size: 20)
        }
    }

    private func mark(_ name: String, mode: Image.TemplateRenderingMode, size: CGFloat) -> some View {
        Image(name).renderingMode(mode).resizable().scaledToFit().frame(width: size * scale, height: size * scale)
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: Text
    let value: String?
    @ViewBuilder let icon: Icon
    @ViewBuilder let accessory: Accessory

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Label {
                            title.foregroundStyle(.primary)
                        } icon: {
                            icon.foregroundStyle(.primary)
                        }
                        Spacer(minLength: 8)
                        accessory
                    }
                    if let value {
                        Text(verbatim: value)
                            .font(AppTypography.detail)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Label {
                        title.foregroundStyle(.primary)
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
            }
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct PasskeyDetailView: View {
    private enum Activity {
        case renaming, deleting
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var snapshot: AccountPasskey
    @Binding var keys: [AccountPasskey]
    let onChange: () -> Void
    @State private var name = ""
    @State private var showingRename = false
    @State private var confirming = false
    @State private var activity: Activity?
    @State private var renameFailure: String?
    @State private var deleteFailure: String?

    init(id: String, initialKey: AccountPasskey, keys: Binding<[AccountPasskey]>, onChange: @escaping () -> Void) {
        self.id = id
        self._snapshot = State(initialValue: initialKey)
        self._keys = keys
        self.onChange = onChange
    }

    private var currentKey: AccountPasskey {
        keys.first(where: { $0.id == id }) ?? snapshot
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var removable: Bool {
        keys.count > 1 || app.vicuSession?.canSignInWithoutPasskey(
            availableProviders: SignInProvider.available(for: app.authProviders),
            emailEnabled: app.authProviders.emailEnabled
        ) == true
    }

    var body: some View {
        let key = currentKey
        List {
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
                Button {
                    name = key.title
                    showingRename = true
                } label: {
                    HStack {
                        Text("acct.rename")
                        Spacer()
                        if activity == .renaming {
                            ProgressView().accessibilityLabel("common.loading")
                        }
                    }
                }
            } footer: {
                if let renameFailure {
                    Text(verbatim: renameFailure).foregroundStyle(AppTheme.ColorToken.negative)
                }
            }
            RemovalSection(
                title: "acct.deleteKey",
                removable: removable,
                busy: activity == .deleting,
                failure: deleteFailure
            ) {
                confirming = true
            }
        }
        .listStyle(.insetGrouped)
        .globalNotice()
        .navigationTitle("acct.key")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(activity != nil)
        .disabled(activity != nil)
        .alert("acct.rename", isPresented: $showingRename) {
            TextField("acct.name", text: $name)
            Button("acct.done") {
                let value = trimmedName
                perform(.renaming) {
                    try await app.services.account.renamePasskey(id, name: value)
                    snapshot.name = value
                    if let index = keys.firstIndex(where: { $0.id == id }) { keys[index].name = value }
                    onChange()
                }
            }
            .disabled(trimmedName.isEmpty || trimmedName.unicodeScalars.count > 128)
            Button("acct.cancel", role: .cancel) {}
        }
        .alert("acct.removePasskeyConfirm", isPresented: $confirming) {
            Button("acct.deleteKey", role: .destructive) {
                perform(.deleting) {
                    try await app.services.account.deletePasskey(id)
                    keys.removeAll { $0.id == id }
                    await app.syncPasskeyCount(keys.count)
                    onChange()
                    dismiss()
                    Task { await app.refreshVicuUserSessionSilently() }
                }
            }
            Button("acct.cancel", role: .cancel) {}
        } message: {
            Text(verbatim: key.title)
        }
    }

    private func perform(_ next: Activity, _ action: @escaping @MainActor () async throws -> Void) {
        guard activity == nil, !app.isOAuthAuthorizing else { return }
        activity = next
        if next == .renaming {
            renameFailure = nil
        } else {
            deleteFailure = nil
        }
        app.isOAuthAuthorizing = true
        Task {
            defer {
                activity = nil
                app.isOAuthAuthorizing = false
            }
            do {
                try await action()
            } catch {
                let operation: SecurityActionOperation = next == .renaming ? .rename : .remove
                let message = app.signInMethodFailure(error, operation: operation)
                if next == .renaming {
                    renameFailure = message
                } else {
                    deleteFailure = message
                }
                if let message {
                    AccessibilityNotification.Announcement(message).post()
                }
            }
        }
    }
}

private struct SignInMethodDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let identity: VicuLinkedIdentity
    let navigationTitle: String
    let summary: String
    let onUnlinked: () -> Void
    @State private var confirming = false
    @State private var busy = false
    @State private var failure: String?

    private var removable: Bool {
        app.vicuSession?.canUnlinkLoginIdentity(
            identity,
            availableProviders: SignInProvider.available(for: app.authProviders),
            emailEnabled: app.authProviders.emailEnabled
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
        .globalNotice()
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .disabled(busy)
        .alert("acct.unlinkConfirm", isPresented: $confirming) {
            Button("acct.unlink", role: .destructive, action: unlink)
            Button("acct.cancel", role: .cancel) {}
        } message: {
            if !summary.isEmpty {
                Text(verbatim: summary)
            }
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
                onUnlinked()
                dismiss()
                await app.applyRefreshedSession(updated)
            } catch {
                let message = app.signInMethodFailure(error, operation: .remove)
                failure = message
                if let message {
                    AccessibilityNotification.Announcement(message).post()
                }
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
