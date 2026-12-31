import SwiftUI

extension VicuLinkedIdentity {
    func brokerName(_ locale: Locale) -> String {
        brokerProvider.map { L10n.Broker.name($0, locale: locale) } ?? provider
    }

    func brokerAccountDetail(_ locale: Locale) -> String {
        let account = brokerProvider?.namesAccountsByType == true ? accountIDLabel : "••••" + subject.suffix(4)
        return [tradeEnvironment?.titleText(locale: locale), account].compactMap { $0 }.joined(separator: " ")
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

private enum BrokerAction: Equatable {
    case use(VicuLinkedIdentity)
    case disconnect(VicuLinkedIdentity)

    static func == (lhs: BrokerAction, rhs: BrokerAction) -> Bool {
        lhs.identity.id == rhs.identity.id && lhs.disconnects == rhs.disconnects
    }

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
    let usesRegularWidth: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.adaptiveProfile) private var profile
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 60
    @State private var detail: VicuLinkedIdentity?
    @State private var listIsExpanded = false
    @State private var action: BrokerAction?
    @State private var loading = false
    @State private var failed = false

    private var connections: [VicuLinkedIdentity] {
        app.vicuSession?.connections ?? []
    }

    private var showsConnectForm: Bool {
        app.brokerConnectPrompt != nil || app.oauthReconnectPrompt != nil
    }

    private var listTitle: LocalizedStringKey {
        if app.currentBrokerConnection == nil { return "acct.chooseAccount" }
        return connections.count > 1 ? "acct.switchAccount" : "more.section.brokerage"
    }

    private var fitsHalfSheet: Bool {
        connections.count <= 3 && !showsConnectForm && !dynamicTypeSize.isAccessibilitySize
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
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton(isDisabled: app.isOAuthAuthorizing)
                    }
                }
        }
        .presentationDetents([preferredDetent, .large], selection: sheetDetent)
    }

    private var content: some View {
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
    }

    private var preferredDetent: PresentationDetent {
        guard fitsHalfSheet, detail == nil, !failed, !connections.isEmpty else { return .large }
        guard usesRegularWidth else { return .medium }
        return .height(profile.listSheetHeight(rows: connections.count, rowHeight: rowHeight))
    }

    private var sheetDetent: Binding<PresentationDetent> {
        Binding {
            listIsExpanded ? .large : preferredDetent
        } set: { detent in
            guard preferredDetent != .large else { return }
            listIsExpanded = detent == .large
        }
    }

    private var connectionList: some View {
        List {
            if let session = app.vicuSession, session.ready {
                let currentID = app.currentBrokerConnection?.id
                Section {
                    ForEach(session.connections) { row($0, isCurrent: $0.id == currentID) }
                }
                if failed {
                    Section {
                        Button { Task { await reload() } } label: {
                            HStack {
                                Text("acct.stale")
                                Spacer(minLength: 8)
                                if loading { ProgressView().accessibilityLabel("common.loading") }
                            }
                        }
                        .disabled(loading)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .disabled(app.isOAuthAuthorizing)
        .globalNotice()
        .navigationTitle(listTitle)
        .navigationBarTitleDisplayMode(.inline)
        .vicuRefreshable { await reload() }
        .brokerAction($action)
    }

    private func row(_ identity: VicuLinkedIdentity, isCurrent: Bool) -> some View {
        HStack(spacing: 4) {
            if isCurrent && identity.oauthConnected {
                BrokerConnectionRow(identity: identity, isCurrent: true)
            } else {
                Button { use(identity) } label: {
                    BrokerConnectionRow(identity: identity, isCurrent: isCurrent, offersReconnect: true)
                }
                .buttonStyle(.plain)
            }
            Button { detail = identity } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .foregroundStyle(.primary)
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

struct BrokerConnectionRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var markSize: CGFloat = 36
    let identity: VicuLinkedIdentity
    var isCurrent = false
    var offersReconnect = false

    var body: some View {
        Group {
            if offersReconnect && !identity.oauthConnected && !dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    row(inlineReconnect: true)
                    row(inlineReconnect: false)
                }
            } else {
                row(inlineReconnect: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var reconnectLabel: some View {
        Text("acct.reconnect")
            .font(AppTypography.rowMeta)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .accessibilityHidden(true)
    }

    private func row(inlineReconnect: Bool) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let trailsCheckmark = !stacked && identity.oauthConnected
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if let provider = identity.brokerProvider {
                BrokerMark(provider: provider, size: min(markSize, 52))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: identity.brokerName(locale))
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(.primary)
                    if isCurrent && !trailsCheckmark { checkmark }
                }
                .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: identity.brokerAccountDetail(locale))
                    .font(AppTypography.rowMeta)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !identity.oauthConnected {
                    HStack(spacing: 4) {
                        if !stacked {
                            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                        }
                        Text("acct.authExpired")
                            .lineLimit(stacked ? 2 : nil)
                            .minimumScaleFactor(0.75)
                    }
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(AppTheme.ColorToken.warning)
                    if offersReconnect && !inlineReconnect {
                        reconnectLabel
                    }
                }
            }
            if inlineReconnect {
                Spacer(minLength: 8)
                reconnectLabel
            } else if isCurrent && trailsCheckmark {
                Spacer(minLength: 8)
                checkmark
            }
        }
    }
}

struct BrokerActionLabel: View {
    @ScaledMetric(relativeTo: .body) private var markSize: CGFloat = 36
    let title: LocalizedStringKey
    let systemImage: String
    var detail: LocalizedStringKey?

    var body: some View {
        let size = min(markSize, 52)
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .frame(width: size, height: size)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
                .accessibilityHidden(true)
            let name = Text(title).font(AppTypography.rowTitle)
            if let detail {
                AdaptiveLabelValue {
                    name
                } value: {
                    Text(detail)
                        .font(AppTypography.rowMeta)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            } else {
                name
            }
        }
        .foregroundStyle(.primary)
        .frame(minHeight: 48)
    }
}

struct BrokerConnectionDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var action: BrokerAction?
    let snapshot: VicuLinkedIdentity
    var onDisconnect: (() -> Void)?

    private var identity: VicuLinkedIdentity {
        app.vicuSession?.connections.first { $0.id == snapshot.id } ?? snapshot
    }

    private var isCurrent: Bool {
        identity.id == app.activeAccountContext?.identityID
    }

    private var offersReconnect: Bool {
        guard identity.oauthConnected else { return true }
        return identity.brokerProvider.map {
            app.services.brokers.isEnabled(.reauthorizationWhileConnected, for: $0)
        } ?? false
    }

    private var status: LocalizedStringKey {
        guard identity.oauthConnected else { return "acct.authExpired" }
        return isCurrent ? "acct.current" : "acct.connected"
    }

    var body: some View {
        AdaptiveFormColumns {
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
        } secondary: {
            Section {
                if offersReconnect {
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
        .disabled(app.isOAuthAuthorizing)
        .globalNotice()
        .navigationTitle("acct.connectionDetail")
        .detailListMargins()
        .adaptiveDetailTitle()
        .navigationBarBackButtonHidden(app.isOAuthAuthorizing)
        .brokerAction($action, onDisconnect: onDisconnect ?? { dismiss() })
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
    @State private var displayedAction: BrokerAction?
    @State private var actionFailed = false
    let onDisconnect: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: action, initial: true) { _, next in
                if let next { displayedAction = next }
            }
            .alert(Text(verbatim: title), isPresented: Binding(
                get: { action != nil }, set: { if !$0 { action = nil } }
            ), presenting: action) { target in
                Button(target.disconnects ? "acct.disconnect" : "acct.confirm", role: target.disconnects ? .destructive : nil) {
                    Task { await perform(target) }
                }
                Button("acct.cancel", role: .cancel) {}
            } message: { target in
                Text(verbatim: message(target))
            }
            .alert("acct.brokerFail", isPresented: $actionFailed) {
                Button("acct.done", role: .cancel) {}
            }
    }

    private var title: String {
        switch action ?? displayedAction {
        case .use(let identity):
            L10n.format("acct.switchTo", locale: locale, identity.brokerName(locale))
        case .disconnect, nil:
            L10n.string("acct.disconnect", locale: locale)
        }
    }

    private func message(_ target: BrokerAction) -> String {
        guard target.disconnects else { return target.identity.brokerAccountDetail(locale) }
        return [
            target.identity.brokerName(locale),
            target.identity.brokerAccountDetail(locale),
            L10n.string("acct.removeHint", locale: locale)
        ].joined(separator: "\n")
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

enum BrokerAccessPrompt {
    case signIn, connect, choose, expired

    var title: LocalizedStringKey {
        switch self {
        case .signIn: "acct.enter"
        case .connect: "acct.addBroker"
        case .choose, .expired: "acct.chooseAccount"
        }
    }

    var compactTitle: LocalizedStringKey {
        switch self {
        case .choose, .expired: "acct.chooseAccountShort"
        case .signIn, .connect: title
        }
    }

    func detail(guestMessage: LocalizedStringKey) -> LocalizedStringKey {
        switch self {
        case .signIn: guestMessage
        case .connect: "acct.connectHint"
        case .choose: "acct.chooseHint"
        case .expired: "acct.expired"
        }
    }
}

extension AppModel {
    var brokerAccessPrompt: BrokerAccessPrompt {
        if isGuestSession { return .signIn }
        guard vicuSession?.connections.isEmpty == false else { return .connect }
        return expiredOAuthIdentity == nil ? .choose : .expired
    }

    var currentBrokerConnection: VicuLinkedIdentity? {
        guard let id = activeAccountContext?.identityID ?? expiredOAuthIdentity?.id else { return nil }
        return vicuSession?.connections.first { $0.id == id }
    }

    fileprivate func reconnectBroker(_ identity: VicuLinkedIdentity) {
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
