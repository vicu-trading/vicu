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

@Observable
@MainActor
private final class AccountDialogs {
    struct Confirmation {
        let title: Text
        let button: Text
        let message: String
        let action: @MainActor () -> Void
    }

    struct Rename: Identifiable {
        let id = UUID()
        let name: String
        let submit: @MainActor (String) -> Void
    }

    var confirmation: Confirmation?
    var rename: Rename?

    func clear() {
        confirmation = nil
        rename = nil
    }
}

private struct PasskeyRenameSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var name: String
    let request: AccountDialogs.Rename
    let expandsForKeyboard: Bool

    init(request: AccountDialogs.Rename, expandsForKeyboard: Bool) {
        self.expandsForKeyboard = expandsForKeyboard
        self.request = request
        _name = State(initialValue: request.name)
    }

    var body: some View {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        AppActionSheetContainer(
            title: L10n.string("acct.rename", locale: locale),
            minHeight: 240,
            fallbackHeight: 260,
            allowsLargeDetent: expandsForKeyboard
        ) {
            VStack(spacing: 20) {
                TextField(L10n.string("acct.name", locale: locale), text: $name)
                    .focused($focused)
                    .padding()
                    .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 18))
                AppSheetActionButton(
                    title: L10n.string("acct.done", locale: locale),
                    isEnabled: !value.isEmpty && value.unicodeScalars.count <= 128
                ) {
                    request.submit(value)
                    dismiss()
                }
            }
            .padding(.vertical)
        }
        .onAppear { focused = true }
    }
}

private struct AccountDialogHost: ViewModifier {
    @Environment(\.expandsShortInputSheet) private var expandsShortInputSheet
    @Environment(\.locale) private var locale
    @Environment(AppModel.self) private var app
    @State private var dialogs = AccountDialogs()

    func body(content: Content) -> some View {
        content
            .environment(dialogs)
            .onChange(of: app.vicuSession?.userID) { dialogs.clear() }
            .onChange(of: app.selectedTab) { dialogs.clear() }
            .sheet(item: $dialogs.rename) { request in
                PasskeyRenameSheet(request: request, expandsForKeyboard: expandsShortInputSheet)
            }
            .alert(dialogs.confirmation?.title ?? Text(""), isPresented: Binding(
                get: { dialogs.confirmation != nil },
                set: { if !$0 { dialogs.confirmation = nil } }
            ), presenting: dialogs.confirmation) { confirmation in
                Button(role: .destructive, action: confirmation.action) { confirmation.button }
                Button(L10n.string("acct.cancel", locale: locale), role: .cancel) {}
            } message: { confirmation in
                if !confirmation.message.isEmpty {
                    Text(verbatim: confirmation.message)
                }
            }
    }
}

struct AccountSignOutConfirmation: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        @Bindable var app = app
        return content
            .modifier(AccountDialogHost())
            .disabled(app.isSigningOut)
            .alert(L10n.VicuOAuth.logoutConfirmTitle, isPresented: $app.isConfirmingSignOut, presenting: app.vicuSession) { session in
                Button(L10n.VicuOAuth.logoutAction, role: .destructive) {
                    Task {
                        guard app.vicuSession?.userID == session.userID,
                              app.vicuSession?.accountType == session.accountType else { return }
                        await app.logoutVicuSession()
                    }
                }
                Button(L10n.string("acct.cancel", locale: locale), role: .cancel) {}
            } message: { session in
                if session.isGuest {
                    Text(L10n.string("acct.exitGuest", locale: locale))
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
    @Environment(AccountDialogs.self) private var dialogs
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
                            accessibilityLabel: LocalizedStringKey(L10n.string("acct.userID", locale: locale)),
                            font: AppTypography.rowMeta.monospacedDigit()
                        )
                        .padding(.vertical, -10)
                        if !user.profile.email.isEmpty {
                            Text(verbatim: user.accountSummary)
                        }
                    }
                }
                Section {
                    NavigationLink { AccountSecurityView() } label: { Label(L10n.string("acct.security", locale: locale), systemImage: "person.badge.key") }
                    NavigationLink { MembershipView() } label: {
                        LabeledContent {
                            Text(verbatim: user.tier.displayTitle(locale: locale))
                        } label: {
                            Label(L10n.string("acct.membership", locale: locale), systemImage: "star")
                        }
                    }
                }
                Section {
                    Button(L10n.VicuOAuth.logoutAction) { app.isConfirmingSignOut = true }
                    Button(L10n.VicuOAuth.deleteCloudAccountAction, role: .destructive) { confirmDeletion(of: user) }
                }
            }
        }
        .disabled(busy || app.isOAuthAuthorizing)
        .listStyle(.insetGrouped)
        .globalNotice()
        .navigationTitle(L10n.string("acct.title", locale: locale))
        .detailListMargins()
        .adaptiveDetailTitle()
        .verticalBarsDisabled()
    }

    private func confirmDeletion(of user: VicuSession) {
        let summary = user.accountSummary
        let detail = L10n.string("vicu_oauth.settings.delete_account_confirm_message", locale: locale)
        dialogs.confirmation = .init(
            title: Text(L10n.VicuOAuth.deleteCloudAccountConfirmTitle),
            button: Text(L10n.VicuOAuth.deleteCloudAccountConfirmButton),
            message: summary.isEmpty ? detail : "\(summary)\n\(detail)"
        ) {
            guard app.vicuSession?.userID == user.userID, !busy else { return }
            busy = true
            Task {
                defer { busy = false }
                do { try await app.deleteVicuAccount() }
                catch { toast.showError(error, locale: locale) }
            }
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
                    LabeledContent(L10n.string("acct.tier", locale: locale), value: user.tier.displayTitle(locale: locale))
                    if let end = user.profile.tierExpiresAt {
                        LabeledContent(L10n.string("acct.until", locale: locale)) { Text(end, style: .date).monospacedDigit() }
                    }
                }
                Section(L10n.string("acct.benefits", locale: locale)) {
                    if user.profile.entitlements.isEmpty { Text(L10n.string("acct.none", locale: locale)).foregroundStyle(.secondary) }
                    ForEach(user.profile.entitlements, id: \.self) { name in
                        Label(name, systemImage: "checkmark")
                    }
                }
            }
        }
        .globalNotice()
        .navigationTitle(L10n.string("acct.membershipTitle", locale: locale))
        .detailListMargins()
        .adaptiveDetailTitle()
        .verticalBarsDisabled()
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
        .navigationTitle(L10n.string("acct.security", locale: locale))
        .detailListMargins()
        .adaptiveDetailTitle()
        .verticalBarsDisabled()
        .appFeedback(.completed, trigger: completed)
        .task { await reload() }
        .vicuRefreshable { await reload() }
    }

    private func passkeySection(_ user: VicuSession) -> some View {
        Section(L10n.string("acct.keys", locale: locale)) {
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
                        Text(L10n.string("acct.stale", locale: locale))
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
                    Label { Text(L10n.string("acct.addKey", locale: locale)) } icon: { SecurityRowIcon("plus") }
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
                MethodRow(title: Text(L10n.string("acct.broker", locale: locale)), value: brokerNames(user)) {
                    SecurityRowIcon("building.columns")
                } accessory: {
                    if user.connections.isEmpty {
                        Text(L10n.string("acct.connect", locale: locale)).foregroundStyle(.primary)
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
        Section(L10n.string("acct.methods", locale: locale)) {
            if let identity = user.loginIdentities.first(where: { $0.provider == "email" }) {
                identityLink(
                    identity,
                    title: Text(L10n.string("acct.email", locale: locale)),
                    navigationTitle: L10n.string("acct.email", locale: locale),
                    summary: identity.maskedEmailSummary(fallback: user.accountSummary)
                ) {
                    SecurityRowIcon("envelope")
                }
            } else if app.authProviders.emailEnabled {
                Button {
                    failures = [:]
                    app.accessSheet = .linkEmail
                } label: {
                    MethodRow(title: Text(L10n.string("acct.email", locale: locale)), value: nil) {
                        SecurityRowIcon("envelope")
                    } accessory: {
                        Text(L10n.string("acct.link", locale: locale)).foregroundStyle(.primary)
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

    private func actionTrailingKey(for method: Method) -> String? {
        if pending == method {
            return nil
        }
        if failures[method] != nil {
            return L10n.string("acct.shortRetry", locale: locale)
        }
        if case .provider = method {
            return L10n.string("acct.link", locale: locale)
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
    @Environment(\.locale) private var locale
    let key: AccountPasskey

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: key.title).lineLimit(1)
                if let date = VicuProtoJSON.parseTimestamp(key.lastUsedAt) {
                    dateLine(L10n.string("acct.used", locale: locale), date)
                } else if let date = VicuProtoJSON.parseTimestamp(key.createdAt) {
                    dateLine(L10n.string("acct.created", locale: locale), date)
                }
            }
        } icon: {
            SecurityRowIcon("person.badge.key").foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    private func dateLine(_ title: String, _ date: Date) -> some View {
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
        Label {
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 8) {
                        title.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        if let value {
                            Text(verbatim: value)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        accessory
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 8)
                        accessory
                    }
                    if let value {
                        Text(verbatim: value)
                            .font(AppTypography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .foregroundStyle(.primary)
        } icon: {
            icon.foregroundStyle(.primary)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct PasskeyDetailView: View {
    @Environment(\.locale) private var locale
    private enum Activity {
        case renaming, deleting
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var snapshot: AccountPasskey
    @Binding var keys: [AccountPasskey]
    let onChange: () -> Void
    @Environment(AccountDialogs.self) private var dialogs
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
                LabeledContent(L10n.string("acct.name", locale: locale), value: key.title)
                if let date = VicuProtoJSON.parseTimestamp(key.createdAt) {
                    LabeledContent(L10n.string("acct.created", locale: locale)) { Text(date, style: .date).monospacedDigit() }
                }
                if let date = VicuProtoJSON.parseTimestamp(key.lastUsedAt) {
                    LabeledContent(L10n.string("acct.used", locale: locale)) { Text(date, style: .date).monospacedDigit() }
                }
            }
            Section {
                Button {
                    dialogs.rename = .init(name: key.title, submit: rename)
                } label: {
                    HStack {
                        Text(L10n.string("acct.rename", locale: locale))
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
                title: L10n.string("acct.deleteKey", locale: locale),
                removable: removable,
                busy: activity == .deleting,
                failure: deleteFailure
            ) {
                dialogs.confirmation = .init(
                    title: Text(L10n.string("acct.removePasskeyConfirm", locale: locale)),
                    button: Text(L10n.string("acct.deleteKey", locale: locale)),
                    message: key.title,
                    action: removeKey
                )
            }
        }
        .listStyle(.insetGrouped)
        .globalNotice()
        .navigationTitle(L10n.string("acct.key", locale: locale))
        .detailListMargins()
        .adaptiveDetailTitle()
        .verticalBarsDisabled()
        .navigationBarBackButtonHidden(activity != nil)
        .disabled(activity != nil)
    }

    private func rename(_ value: String) {
        guard !value.isEmpty, value.unicodeScalars.count <= 128 else { return }
        perform(.renaming) {
            try await app.services.account.renamePasskey(id, name: value)
            snapshot.name = value
            if let index = keys.firstIndex(where: { $0.id == id }) { keys[index].name = value }
            onChange()
        }
    }

    private func removeKey() {
        guard removable else { return }
        perform(.deleting) {
            try await app.services.account.deletePasskey(id)
            keys.removeAll { $0.id == id }
            await app.syncPasskeyCount(keys.count)
            onChange()
            dismiss()
            Task { await app.refreshVicuUserSessionSilently() }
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
    @Environment(\.locale) private var locale
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let identity: VicuLinkedIdentity
    let navigationTitle: String
    let summary: String
    let onUnlinked: () -> Void
    @Environment(AccountDialogs.self) private var dialogs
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
                    LabeledContent(L10n.string("acct.account", locale: locale), value: summary)
                }
                LabeledContent(L10n.string("acct.linkedOn", locale: locale)) { Text(identity.createdAt, style: .date).monospacedDigit() }
                LabeledContent(L10n.string("acct.lastSignIn", locale: locale)) { Text(identity.lastLoginAt, style: .date).monospacedDigit() }
            }
            RemovalSection(title: L10n.string("acct.unlink", locale: locale), removable: removable, busy: busy, failure: failure) {
                dialogs.confirmation = .init(
                    title: Text(L10n.string("acct.unlinkConfirm", locale: locale)),
                    button: Text(L10n.string("acct.unlink", locale: locale)),
                    message: summary,
                    action: unlink
                )
            }
        }
        .listStyle(.insetGrouped)
        .globalNotice()
        .navigationTitle(navigationTitle)
        .detailListMargins()
        .adaptiveDetailTitle()
        .verticalBarsDisabled()
        .navigationBarBackButtonHidden(busy)
        .disabled(busy)
    }

    private func unlink() {
        guard removable, !busy, !app.isOAuthAuthorizing else { return }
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
    @Environment(\.locale) private var locale
    let title: String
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
                Text(L10n.string("acct.lastLogin", locale: locale))
            }
        }
    }
}
