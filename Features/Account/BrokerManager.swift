import SwiftUI

extension VicuLinkedIdentity {
    func brokerSummary(_ locale: Locale) -> String {
        let name = brokerProvider.map { L10n.Broker.name($0, locale: locale) } ?? provider
        return [name, tradeEnvironment?.titleText(locale: locale), "••••" + subject.suffix(4)].compactMap { $0 }.joined(separator: " · ")
    }
}

extension VicuSession {
    var accountSummary: String {
        let parts = profile.email.split(separator: "@")
        guard parts.count == 2 else { return accountTitle }
        return "\(parts[0].prefix(1))•••@\(parts[1])"
    }
}

struct BrokerManager: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var choice: VicuLinkedIdentity?
    @State private var removing = false
    @State private var loading = false
    @State private var failed = false
    @State private var actionFailed = false
    @State private var lastLoginBlocked = false

    var body: some View {
        Group {
            if app.vicuSession?.connections.isEmpty == true {
                BrokerConnectSheet(embedded: true)
            } else {
                connectionList
            }
        }
        .task { await reload() }
        .alert("acct.brokerFail", isPresented: $actionFailed) {
            Button("acct.done", role: .cancel) {}
        }
        .alert("acct.lastLogin", isPresented: $lastLoginBlocked) {
            Button("acct.done", role: .cancel) {}
        }
        .navigationDestination(isPresented: Binding(
            get: { app.brokerConnectPrompt != nil || app.oauthReconnectPrompt != nil },
            set: { showing in
                if !showing {
                    app.dismissBrokerConnectSheet()
                    app.dismissOAuthReconnectSheet()
                }
            }
        )) {
            BrokerConnectSheet(embedded: true, prompt: app.oauthReconnectPrompt)
                .navigationBarBackButtonHidden(app.isOAuthAuthorizing)
        }
    }

    private var connectionList: some View {
        List {
            if let session = app.vicuSession, session.ready {
                Section {
                    ForEach(session.connections) { connection in
                        row(connection)
                    }
                    if failed {
                        Button("acct.stale") { Task { await reload() } }
                    }
                } header: {
                    HStack {
                        Text(verbatim: session.accountSummary)
                            .textCase(nil)
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                            .opacity(loading ? 1 : 0)
                            .accessibilityHidden(!loading)
                    }
                }
                Section {
                    if app.activeAccountContext != nil {
                        NavigationLink { BrokerSettingsView() } label: { Label("acct.diagnostics", systemImage: "waveform.path.ecg") }
                    }
                    Button {
                        app.presentBrokerConnectSheet()
                    } label: { Label("acct.addBroker", systemImage: "plus") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .disabled(app.isOAuthAuthorizing || loading)
        .navigationTitle("acct.brokers")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .alert(removing ? "acct.disconnect" : "acct.switch", isPresented: Binding(
            get: { choice != nil }, set: { if !$0 { choice = nil } }
        ), presenting: choice) { target in
            Button(removing ? "acct.disconnect" : target.tradeEnvironment == .live ? "acct.useLive" : "acct.usePaper",
                   role: removing ? .destructive : nil) {
                let unlink = removing
                Task { await perform(target, unlink: unlink) }
            }
            Button("acct.cancel", role: .cancel) {}
        } message: { target in
            Text(verbatim: confirmation(target))
        }
    }

    private func confirmation(_ target: VicuLinkedIdentity) -> String {
        var lines: [String] = []
        if !removing, let active = app.activeLinkedIdentity { lines.append(active.brokerSummary(locale) + " →") }
        lines.append(target.brokerSummary(locale))
        lines.append(L10n.string(removing ? "acct.removeHint" : "acct.switchHint", locale: locale))
        return lines.joined(separator: "\n")
    }

    private func row(_ identity: VicuLinkedIdentity) -> some View {
        let current = identity.id == app.activeAccountContext?.identityID
        return HStack {
            Button {
                if identity.oauthConnected {
                    removing = false
                    choice = identity
                } else {
                    app.presentOAuthReconnectSheet(provider: identity.brokerProvider, targetEnvironment: identity.tradeEnvironment, connection: identity)
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: identity.brokerSummary(locale)).monospacedDigit()
                    Text(current ? "acct.current" : identity.oauthConnected ? "acct.available" : "acct.reconnect")
                        .font(AppTypography.caption)
                        .foregroundStyle(identity.oauthConnected ? Color.secondary : AppTheme.ColorToken.warning)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(current)
            .accessibilityAddTraits(current ? .isSelected : [])
            if current {
                Image(systemName: "checkmark")
                    .accessibilityHidden(true)
            }
            Menu {
                Button("acct.disconnect", role: .destructive) { removing = true; choice = identity }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("acct.brokers")
        }
    }

    private func perform(_ identity: VicuLinkedIdentity, unlink: Bool) async {
        guard !app.isOAuthAuthorizing, let user = app.vicuSession,
              user.connections.contains(where: { $0.id == identity.id }) else { return }
        app.isOAuthAuthorizing = true
        defer { app.isOAuthAuthorizing = false }
        do {
            if unlink {
                let updated = try await app.services.account.connections(removing: identity.publicID ?? identity.id)
                app.purgeBrokerConnectionCaches(ownerID: user.userID, identity: identity, removeLocalWatchlists: true)
                if updated.connections.isEmpty {
                    app.services.configurationStore.removeValue(for: user.selectionKey)
                } else if app.services.configurationStore.optionalValue(for: user.selectionKey) == identity.id {
                    app.services.configurationStore.setValue("", for: user.selectionKey)
                }
                await app.applyRefreshedSession(updated)
            } else {
                try await app.selectBroker(identity)
            }
        } catch VicuServerError.connectError(_, "failed_precondition", _, _, _) where unlink {
            lastLoginBlocked = true
        } catch {
            actionFailed = true
        }
    }

    private func reload() async {
        guard !loading, !app.isOAuthAuthorizing else { return }
        loading = true
        defer { loading = false }
        do {
            let updated = try await app.services.account.connections()
            await app.applyRefreshedSession(updated)
            failed = false
        } catch { failed = true }
    }
}
