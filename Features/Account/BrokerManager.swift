import SwiftUI

extension VicuLinkedIdentity {
    func brokerSummary(_ locale: Locale) -> String {
        [brokerName(locale), tradeEnvironment?.titleText(locale: locale), "••••" + subject.suffix(4)].compactMap { $0 }.joined(separator: " · ")
    }
}

extension VicuLinkedIdentity {
    func brokerName(_ locale: Locale) -> String {
        brokerProvider.map { L10n.Broker.name($0, locale: locale) } ?? provider
    }

    func brokerAccountDetail(_ locale: Locale) -> String {
        [tradeEnvironment?.titleText(locale: locale), "••••" + subject.suffix(4)].compactMap { $0 }.joined(separator: " ")
    }
}

extension VicuSession {
    var accountSummary: String {
        let parts = profile.email.split(separator: "@")
        guard parts.count == 2 else { return accountTitle }
        return "\(parts[0].prefix(1))•••@\(parts[1])"
    }
}

private enum BrokerRoute: Hashable {
    case connect
    case detail(VicuLinkedIdentity)

    static func == (lhs: BrokerRoute, rhs: BrokerRoute) -> Bool {
        switch (lhs, rhs) {
        case (.connect, .connect): true
        case let (.detail(left), .detail(right)): left.id == right.id
        default: false
        }
    }

    func hash(into hasher: inout Hasher) {
        if case .detail(let identity) = self { hasher.combine(identity.id) }
    }
}

private enum BrokerAction {
    case use(VicuLinkedIdentity)
    case disconnect(VicuLinkedIdentity)

    var identity: VicuLinkedIdentity {
        switch self {
        case .use(let identity), .disconnect(let identity): identity
        }
    }

    var disconnects: Bool {
        if case .disconnect = self { true } else { false }
    }
}

struct BrokerManager: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var detail: VicuLinkedIdentity?
    @State private var action: BrokerAction?
    @State private var loading = false
    @State private var failed = false

    private var connections: [VicuLinkedIdentity] {
        app.vicuSession?.connections ?? []
    }

    private var showsConnectForm: Bool {
        app.brokerConnectPrompt != nil || app.oauthReconnectPrompt != nil
    }

    private var fitsHalfSheet: Bool {
        connections.count == 1 && !showsConnectForm && !dynamicTypeSize.isAccessibilitySize
    }

    private var route: Binding<BrokerRoute?> {
        Binding(
            get: { showsConnectForm ? .connect : detail.map(BrokerRoute.detail) },
            set: { next in
                guard next == nil else { return }
                detail = nil
                app.dismissBrokerConnectSheet()
                app.dismissOAuthReconnectSheet()
            }
        )
    }

    var body: some View {
        Group {
            if app.vicuSession?.connections.isEmpty == true {
                BrokerConnectSheet(embedded: true)
            } else {
                connectionList
            }
        }
        .task { await reload() }
        .navigationDestination(item: route) { route in
            switch route {
            case .connect:
                BrokerConnectSheet(embedded: true, prompt: app.oauthReconnectPrompt)
                    .navigationBarBackButtonHidden(app.isOAuthAuthorizing)
            case .detail(let identity):
                BrokerConnectionDetailView(snapshot: identity) { detail = nil }
            }
        }
        .presentationDetents(fitsHalfSheet ? [.medium, .large] : [.large])
    }

    private var connectionList: some View {
        List {
            if let session = app.vicuSession, session.ready {
                let currentID = app.activeAccountContext?.identityID
                let current = session.connections.filter { $0.id == currentID }
                let others = session.connections.filter { $0.id != currentID }
                if !current.isEmpty {
                    Section {
                        ForEach(current) { row($0, isCurrent: true) }
                    } header: {
                        if !others.isEmpty { Text("acct.current") }
                    }
                }
                if !others.isEmpty {
                    Section("acct.switchTo") {
                        ForEach(others) { row($0, isCurrent: false) }
                    }
                }
                Section {
                    if failed {
                        Button { Task { await reload() } } label: {
                            HStack {
                                Text("acct.stale")
                                Spacer(minLength: 8)
                                if loading { ProgressView().accessibilityLabel("common.loading") }
                            }
                        }
                        .disabled(loading)
                    }
                    Button {
                        app.presentBrokerConnectSheet()
                    } label: {
                        Label("acct.addBroker", systemImage: "plus")
                            .foregroundStyle(AppTheme.ColorToken.brandText)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .disabled(app.isOAuthAuthorizing)
        .navigationTitle("acct.brokers")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .brokerAction($action)
    }

    private func row(_ identity: VicuLinkedIdentity, isCurrent: Bool) -> some View {
        HStack(spacing: 4) {
            if isCurrent {
                BrokerConnectionRow(identity: identity, isCurrent: true)
            } else {
                Button { use(identity) } label: {
                    BrokerConnectionRow(identity: identity, isCurrent: false)
                }
                .buttonStyle(.plain)
            }
            Button { detail = identity } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("acct.connectionDetail")
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 8))
    }

    private func use(_ identity: VicuLinkedIdentity) {
        if identity.oauthConnected {
            action = .use(identity)
        } else {
            app.reconnectBroker(identity)
        }
    }

    private func reload() async {
        guard !loading, !app.isOAuthAuthorizing else { return }
        loading = true
        defer { loading = false }
        do {
            let updated = try await app.services.account.connections()
            guard !app.isOAuthAuthorizing else { return }
            await app.applyRefreshedSession(updated)
            failed = false
        } catch where error.isRequestCancellation {
            return
        } catch {
            failed = true
        }
    }
}

private struct BrokerConnectionRow: View {
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var markSize: CGFloat = 36
    let identity: VicuLinkedIdentity
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let provider = identity.brokerProvider {
                BrokerMark(provider: provider, size: min(markSize, 52))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: identity.brokerName(locale))
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(.primary)
                Text(verbatim: identity.brokerAccountDetail(locale))
                    .font(AppTypography.rowMeta)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if !identity.oauthConnected {
                    Label("acct.reconnect", systemImage: "exclamationmark.triangle")
                        .labelStyle(.titleAndIcon)
                        .font(AppTypography.rowMeta)
                        .foregroundStyle(AppTheme.ColorToken.warning)
                }
            }
            Spacer(minLength: 8)
            if isCurrent {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

private struct BrokerConnectionDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var action: BrokerAction?
    let snapshot: VicuLinkedIdentity
    let onDisconnect: () -> Void

    private var identity: VicuLinkedIdentity {
        app.vicuSession?.connections.first { $0.id == snapshot.id } ?? snapshot
    }

    private var isCurrent: Bool {
        identity.id == app.activeAccountContext?.identityID
    }

    private var status: LocalizedStringKey {
        guard identity.oauthConnected else { return "acct.authExpired" }
        return isCurrent ? "acct.current" : "acct.connected"
    }

    var body: some View {
        List {
            Section {
                AccountIdentityHeader(title: identity.brokerName(locale)) {
                    if let provider = identity.brokerProvider {
                        BrokerMark(provider: provider, size: 64)
                    }
                } details: {
                    Text(verbatim: identity.brokerAccountDetail(locale))
                }
            }
            Section {
                LabeledContent("acct.status") {
                    Text(status)
                        .foregroundStyle(identity.oauthConnected ? Color.secondary : AppTheme.ColorToken.warning)
                }
                LabeledContent("acct.connectedOn") {
                    Text(identity.createdAt, format: .dateTime.year().month().day()).monospacedDigit()
                }
            }
            Section {
                if !identity.oauthConnected || identity.brokerProvider == .longbridge {
                    Button("acct.reconnect") { app.reconnectBroker(identity) }
                }
                if identity.oauthConnected && !isCurrent {
                    Button("acct.available") { action = .use(identity) }
                }
                if isCurrent {
                    NavigationLink("acct.diagnostics") { BrokerSettingsView() }
                }
            }
            Section {
                Button("acct.disconnect", role: .destructive) { action = .disconnect(identity) }
            }
        }
        .listStyle(.insetGrouped)
        .disabled(app.isOAuthAuthorizing)
        .navigationTitle("acct.connectionDetail")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(app.isOAuthAuthorizing)
        .brokerAction($action, onDisconnect: onDisconnect)
    }
}

struct AccountIdentityHeader<Mark: View, Details: View>: View {
    let title: String
    @ViewBuilder let mark: Mark
    @ViewBuilder let details: Details

    var body: some View {
        VStack(spacing: 4) {
            mark.padding(.bottom, 8)
            Text(verbatim: title)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .accessibilityAddTraits(.isHeader)
            details
                .font(AppTypography.rowMeta)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

private struct BrokerActionModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Binding var action: BrokerAction?
    @State private var actionFailed = false
    @State private var lastLoginBlocked = false
    let onDisconnect: () -> Void

    func body(content: Content) -> some View {
        content
            .alert(action?.disconnects == true ? "acct.disconnect" : "acct.switch", isPresented: Binding(
                get: { action != nil }, set: { if !$0 { action = nil } }
            ), presenting: action) { target in
                Button(confirmTitle(target), role: target.disconnects ? .destructive : nil) {
                    Task { await perform(target) }
                }
                Button("acct.cancel", role: .cancel) {}
            } message: { target in
                Text(verbatim: message(target))
            }
            .alert("acct.brokerFail", isPresented: $actionFailed) {
                Button("acct.done", role: .cancel) {}
            }
            .alert("acct.lastLogin", isPresented: $lastLoginBlocked) {
                Button("acct.done", role: .cancel) {}
            }
    }

    private func confirmTitle(_ target: BrokerAction) -> LocalizedStringKey {
        guard !target.disconnects else { return "acct.disconnect" }
        return target.identity.tradeEnvironment == .live ? "acct.useLive" : "acct.usePaper"
    }

    private func message(_ target: BrokerAction) -> String {
        var lines: [String] = []
        if !target.disconnects, let active = app.activeLinkedIdentity { lines.append(active.brokerSummary(locale) + " →") }
        lines.append(target.identity.brokerSummary(locale))
        lines.append(L10n.string(target.disconnects ? "acct.removeHint" : "acct.switchHint", locale: locale))
        return lines.joined(separator: "\n")
    }

    private func perform(_ target: BrokerAction) async {
        guard !app.isOAuthAuthorizing else { return }
        app.isOAuthAuthorizing = true
        defer { app.isOAuthAuthorizing = false }
        do {
            switch target {
            case .use(let identity):
                try await app.selectBroker(identity)
            case .disconnect(let identity):
                if try await app.disconnectBroker(identity) { onDisconnect() }
            }
        } catch VicuServerError.connectError(_, "failed_precondition", _, _, _) where target.disconnects {
            lastLoginBlocked = true
        } catch {
            actionFailed = true
        }
    }
}

private extension View {
    func brokerAction(_ action: Binding<BrokerAction?>, onDisconnect: @escaping () -> Void = {}) -> some View {
        modifier(BrokerActionModifier(action: action, onDisconnect: onDisconnect))
    }
}

private extension AppModel {
    func reconnectBroker(_ identity: VicuLinkedIdentity) {
        presentOAuthReconnectSheet(
            provider: identity.brokerProvider,
            targetEnvironment: identity.tradeEnvironment,
            connection: identity
        )
    }

    func disconnectBroker(_ identity: VicuLinkedIdentity) async throws -> Bool {
        guard let user = vicuSession, user.connections.contains(where: { $0.id == identity.id }) else { return false }
        if WatchlistsStore.hasUnsyncedBrokerWatchlists(identity: identity, ownerID: user.userID, services: services) {
            await watchlistsStore.load(app: self, forceReload: true)
        }
        let updated = try await services.account.connections(removing: identity.publicID ?? identity.id)
        if WatchlistsStore.hasUnsyncedBrokerWatchlists(identity: identity, ownerID: user.userID, services: services) {
            WatchlistsStore.preserveUnsyncedBrokerWatchlists(identity: identity, ownerID: user.userID, services: services)
        }
        purgeBrokerConnectionCaches(ownerID: user.userID, identity: identity, removeLocalWatchlists: true)
        if updated.connections.isEmpty {
            services.configurationStore.removeValue(for: user.selectionKey)
        } else if services.configurationStore.optionalValue(for: user.selectionKey) == identity.id {
            services.configurationStore.setValue("", for: user.selectionKey)
        }
        await applyRefreshedSession(updated)
        return true
    }
}
