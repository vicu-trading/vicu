import SwiftUI

struct BrokerSettingsView: View {
    var body: some View {
        BrokerAccountSettingsView()
    }
}

struct BrokerOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    @State private var guestError: String?
    @State private var showsDevToolkit = false
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 40

    private var onboardingLegalConsentText: AttributedString {
        let raw = L10n.string("alpaca.onboarding_legal_consent", locale: locale)
        guard var attributed = try? AttributedString(markdown: raw) else {
            return AttributedString(raw)
        }
        for run in attributed.runs where run.link != nil {
            attributed[run.range].underlineStyle = .single
        }
        return attributed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { proxy in
                OnboardingHeroMark(size: proxy.size)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .layoutPriority(-1)
            .devToolkitUnlockGesture {
                if DevToolkitWindowController.existing?.isPresentingToolkit != true {
                    showsDevToolkit = true
                }
            }

            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    brandTitle
                    Text(L10n.BrokerSettings.onboardingHeadline)
                        .font(.system(size: min(headlineSize, 48), weight: .bold))
                        .tracking(-0.8)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                }
                .accessibilityElement(children: .combine)
                .padding(.vertical, 20)

                brandTitle.padding(.vertical, 8)
                Color.clear.frame(height: 0)
            }
            .padding(.horizontal, 24)

            VStack(spacing: 10) {
                if let notice = app.notice(on: .login) {
                    SurfaceNoticeRow(notice: notice)
                        .accessibilityIdentifier("notice.login")
                }

                actions

                Text(onboardingLegalConsentText)
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .tint(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .accessibilityIdentifier("onboarding.legalConsent")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 468)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .tint(.primary)
        .inAppWebSheet()
        .sheet(isPresented: $showsDevToolkit) {
            DevToolkitView()
                .overlay { AppToastOverlay() }
        }
    }

    private var brandTitle: some View {
        Text(L10n.BrokerSettings.onboardingTitle)
            .font(.title2.bold())
            .tracking(-0.4)
    }

    @ViewBuilder
    private var actions: some View {
        if let message = app.credentialMessage, !message.isEmpty {
            Text(verbatim: message).font(AppTypography.caption)
                .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary)
        }
        VStack(spacing: 4) {
            if app.authProviders.emailEnabled {
                EmailLoginButton { app.accessSheet = .email }
            }
            browseButton
            if app.canOfferPasskeyLogin {
                PasskeyLoginButton()
            }
        }

        if !SignInProvider.available(for: app.authProviders).isEmpty {
            ThirdPartyLoginRow()
                .padding(.bottom, 10)
        }
    }

    private var browseButton: some View {
        Button {
            Task {
                do {
                    try await app.startGuestSession()
                } catch {
                    guestError = error.isRequestCancellation ? nil : app.credentialErrorMessage(for: error)
                }
            }
        } label: {
            Color.clear.frame(height: 44)
                .overlay {
                    if app.isStartingGuestSession {
                        ProgressView()
                    } else {
                        Text(guestError == nil ? "acct.guestLogin" : "acct.shortRetry")
                            .font(AppTypography.detail)
                            .underline()
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(guestError == nil ? "acct.guestLogin" : "acct.shortRetry")
                .accessibilityValue(app.isStartingGuestSession ? Text("common.loading") : Text(verbatim: guestError ?? ""))
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .disabled(app.isStartingGuestSession || app.isOAuthAuthorizing)
        .onChange(of: app.isOAuthAuthorizing) { _, busy in
            if busy { guestError = nil }
        }
        .accessibilityIdentifier("onboarding.browseMarketsButton")
    }
}

struct LoginBrandMark: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var icon = AppIconChoice.current
    var progress: Double = 1

    var body: some View {
        VicuBrandMark(icon: icon, progress: progress)
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { icon = .current }
            }
    }
}

private struct OnboardingHeroMark: View {
    let size: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    var body: some View {
        let side = max(0, min(size.width, size.height))
        LoginBrandMark(progress: revealed || reduceMotion ? 1 : 0)
            .frame(width: side, height: side)
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .linear(duration: 1.08), value: revealed)
            .onAppear { revealed = true }
            .transaction { transaction in
                if reduceMotion { transaction.disablesAnimations = true }
            }
    }
}

struct BrokerConnectSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @State private var longbridgeNetworkNoticeConfirmed = false
    var embedded = false
    var prompt: OAuthReconnectPrompt?
    @State private var selectedProvider: BrokerProvider = .alpaca
    @State private var selectedEnvironment: TradeEnvironment?
    @State private var errorMessage: String?
    @State private var mismatch = false

    private var provider: BrokerProvider {
        let choices = app.connectableBrokers
        return choices.contains(selectedProvider) ? selectedProvider : choices.first ?? selectedProvider
    }

    static func defaultEnvironment(for provider: BrokerProvider, session: VicuSession?) -> TradeEnvironment {
        session?.connections.contains(where: {
            $0.brokerProvider == provider && $0.tradeEnvironment == .live
        }) == true ? .paper : .live
    }

    private var activeEnvironment: TradeEnvironment {
        prompt?.environment ?? selectedEnvironment ?? Self.defaultEnvironment(for: provider, session: app.vicuSession)
    }

    private var environmentBinding: Binding<TradeEnvironment> {
        Binding(
            get: { activeEnvironment },
            set: { newEnv in
                guard newEnv != activeEnvironment, !app.isOAuthAuthorizing else { return }
                AppFeedback.play(.selection)
                errorMessage = nil
                selectedEnvironment = newEnv
            }
        )
    }

    private var providerBinding: Binding<BrokerProvider> {
        Binding(
            get: { provider },
            set: { newProvider in
                guard newProvider != provider else { return }
                AppFeedback.play(.selection)
                errorMessage = nil
                selectedProvider = newProvider
            }
        )
    }

    var body: some View {
        let title = if prompt != nil {
            L10n.string("acct.reconnect", locale: locale)
        } else {
            L10n.VicuOAuth.disclosureTitle(locale: locale)
        }
        Group {
            if embedded {
                ScrollView {
                    authorizationContent
                        .pagePadding()
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(AppTheme.ColorToken.pageBackground)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                AppActionSheetContainer(title: title, isSubmitting: app.isOAuthAuthorizing,
                                        minHeight: 320, maxHeight: 780, fallbackHeight: 460,
                                        allowsLargeDetent: true) {
                    authorizationContent
                }
            }
        }
        .task {
            guard prompt == nil else { return }
            await app.refreshConnectableBrokers()
        }
        .alert("acct.mismatch", isPresented: $mismatch) {
            Button("acct.done") { app.dismissOAuthReconnectSheet() }
        }
    }

    private var authorizationContent: some View {
        VStack(spacing: 12) {
            if let session = app.vicuSession, session.ready {
                Text(verbatim: session.accountSummary).font(AppTypography.caption).foregroundStyle(Color(.secondaryLabel))
            }
            if prompt == nil && app.connectableBrokers.isEmpty && app.isLoadingConnectableBrokers {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else if prompt == nil && app.connectableBrokers.isEmpty {
                ContentUnavailableView {
                    if app.failedToLoadConnectableBrokers {
                        Label("broker.connect.load_failed", systemImage: "exclamationmark.triangle")
                    } else {
                        Label("broker.connect.none", systemImage: "building.columns")
                    }
                } actions: {
                    Button("vicu_oauth.retry") {
                        Task { await app.refreshConnectableBrokers() }
                    }
                }
            } else {
                authorizeStep(prompt?.provider ?? provider)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    private func authorizeStep(_ provider: BrokerProvider) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                if let prompt {
                    HStack(spacing: 12) {
                        BrokerMark(provider: prompt.provider, size: 36)
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(L10n.Broker.name(prompt.provider, locale: locale))
                                    .fixedSize()
                                Spacer(minLength: 8)
                                Text(prompt.environment.titleText(locale: locale))
                                    .fixedSize()
                                if let label = prompt.currentAccountLabel {
                                    Text(verbatim: label).monospacedDigit().fixedSize()
                                }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L10n.Broker.name(prompt.provider, locale: locale))
                                Text(prompt.environment.titleText(locale: locale))
                                if let label = prompt.currentAccountLabel {
                                    Text(verbatim: label).monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(AppTypography.control).padding(16)
                } else {
                    if app.connectableBrokers.count > 2 {
                        pickerRow(title: L10n.Broker.brokerLabel) { providerPicker }
                    } else {
                        providerPicker
                            .pickerStyle(.segmented)
                            .disabled(app.isOAuthAuthorizing)
                            .padding(12)
                    }

                    if provider.authorizableEnvironments.count > 1 {
                        AppSheetDivider().padding(.horizontal, 16)
                        pickerRow(title: L10n.BrokerSettings.accountType) {
                            Picker(L10n.BrokerSettings.accountType, selection: environmentBinding) {
                                ForEach(provider.authorizableEnvironments) { env in
                                    Text(env.title).tag(env)
                                }
                            }
                        }
                    }
                }
            }
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )

            Text(L10n.Broker.disclosureGrant(provider, locale: locale))
                .font(AppTypography.detail)
                .foregroundStyle(Color(.secondaryLabel))
                .lineSpacing(AppTypography.secondaryLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 0) {
                DisclosureScopeRow(systemImage: "doc.text", text: L10n.VicuOAuth.disclosureScopeRead)
                AppSheetDivider()
                DisclosureScopeRow(systemImage: "arrow.left.arrow.right", text: L10n.VicuOAuth.disclosureScopeTrade)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )

            if provider == .longbridge {
                LongbridgeNetworkNotice(isConfirmed: $longbridgeNetworkNoticeConfirmed, isDisabled: app.isOAuthAuthorizing)

                AppSheetWarningBanner(
                    message: L10n.Broker.longbridgeLiveAccountHint(locale: locale),
                    systemImage: "info.circle",
                    tint: .secondary
                )
            }

            Text(disclaimer(for: provider))
                .font(AppTypography.caption)
                .foregroundStyle(Color(.secondaryLabel))
                .tint(Color(.secondaryLabel))
                .lineSpacing(AppTypography.secondaryLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)

            Group {
                Button {
                    authorize(provider)
                } label: {
                    LoginActionLabel(
                        title: prompt == nil ? L10n.VicuOAuth.disclosureAllow : L10n.VicuOAuth.reconnectAction,
                        isLoading: app.isOAuthAuthorizing,
                        errorMessage: errorMessage,
                        retryTitle: "vicu_oauth.retry",
                        foreground: AppTheme.ColorToken.actionPrimaryForeground,
                        height: 50
                    )
                    .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .disabled(app.isOAuthAuthorizing || (provider == .longbridge && !longbridgeNetworkNoticeConfirmed))
                .opacity(provider == .longbridge && !longbridgeNetworkNoticeConfirmed ? 0.4 : 1)
                .accessibilityIdentifier("oauth.disclosure.allow")
            }
            .padding(.top, 4)
        }
    }

    private var providerPicker: some View {
        Picker(L10n.Broker.brokerLabel, selection: providerBinding) {
            ForEach(app.connectableBrokers) { broker in
                Text(L10n.Broker.name(broker, locale: locale)).tag(broker)
            }
        }
    }

    private func pickerRow(title: LocalizedStringKey, @ViewBuilder picker: () -> some View) -> some View {
        HStack {
            Text(title)
                .font(AppTypography.rowTitle)
                .foregroundStyle(.primary)

            Spacer(minLength: 12)

            picker()
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(.secondary)
                .disabled(app.isOAuthAuthorizing)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
    }

    private func disclaimer(for provider: BrokerProvider) -> AttributedString {
        let raw = L10n.Broker.disclosureDisclaimer(provider, locale: locale)
        guard var attributed = try? AttributedString(markdown: raw) else {
            return AttributedString(raw)
        }
        for run in attributed.runs where run.link != nil {
            attributed[run.range].underlineStyle = .single
        }
        return attributed
    }

    private func authorize(_ provider: BrokerProvider) {
        guard prompt != nil || app.connectableBrokers.contains(provider) else { return }
        Task {
            let targetEnv = provider.authorizableEnvironments.contains(activeEnvironment) ? activeEnvironment : .live
            let target = BrokerOAuthTarget(provider: provider, environment: targetEnv)
            let result: CredentialConnectResult
            if let prompt {
                result = await app.reconnectOAuth(prompt)
            } else {
                result = await app.connectBroker(target)
            }
            switch result {
            case .success(let environment):
                let choosesAccount = app.pendingBrokerAccountChoice
                if choosesAccount {
                    toastCenter.show(L10n.Credentials.connected(to: L10n.Broker.name(provider, locale: locale), locale: locale))
                } else if app.pendingPaperAccountPrompt == nil {
                    toastCenter.show(app.connectedAccountToastMessage(for: environment, provider: provider, locale: locale))
                }
                if embedded {
                    app.pendingBrokerAccountChoice = false
                    if app.brokerConnectPrompt != nil {
                        app.dismissBrokerConnectSheet()
                    } else if prompt == nil, !choosesAccount {
                        dismiss()
                    }
                } else if prompt == nil {
                    dismiss()
                }
            case .failure(let message):
                AppFeedback.play(.error)
                errorMessage = message
                if message == L10n.string("acct.mismatch", locale: locale) { mismatch = true }
            case .cancelled:
                errorMessage = nil
            }
        }
    }
}

private struct BrokerAccountSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    private var isAnyAuthBusy: Bool {
        app.credentialsStatus.isTesting || app.isOAuthAuthorizing
    }

    var body: some View {
        let navigationTitle = app.activeBrokerDisplayName(locale: locale).map { LocalizedStringKey($0) }
            ?? L10n.Broker.brokerLabel

        BasicLayout(navigationTitle, titleDisplayMode: .inline, style: .list) {
            AdaptiveFormColumns {
                if let context = app.activeAccountContext {
                    Section {
                        BrokerAccountHeader(
                            provider: context.brokerProvider,
                            environment: context.environment,
                            accountLabel: app.activeLinkedIdentity?.accountIDLabel ?? context.displayLabel,
                            locale: locale
                        )
                    }
                }
            } secondary: {
                if let context = app.activeAccountContext {
                    accountSection(context)
                }
            } refresh: {
                guard app.vicuSession != nil else { return }
                do {
                    try await app.refreshVicuUserSession()
                } catch where error.isRequestCancellation {
                    return
                } catch {
                    toastCenter.showError(error, locale: locale)
                }
            }
        }
        .tint(.primary)
        .task {
            await app.refreshVicuUserSessionSilently()
        }
    }

    private func accountSection(_ context: ActiveAccountContext) -> some View {
        Section {
            BrokerInfoRow(L10n.Broker.brokerLabel, systemImage: "building.columns") {
                Text(L10n.Broker.name(context.brokerProvider, locale: locale))
            }

            BrokerInfoRow(L10n.BrokerSettings.accountTypeRow, systemImage: "person.text.rectangle") {
                Text(context.environment.titleText(locale: locale))
            }

            if let authorizedAt = app.activeLinkedIdentity?.lastLoginAt {
                BrokerInfoRow(L10n.BrokerSettings.authorizedAt, systemImage: "checkmark.shield") {
                    Text(authorizedAt.formatted(.dateTime.year().month().day().locale(locale)))
                        .monospacedDigit()
                }
            }

            connectionRow

            if connectionNeedsRecheck {
                recheckButton
            }
        }
    }

    private var connectionRow: some View {
        NavigationLink {
            ConnectionDetailsView()
        } label: {
            BrokerInfoRow(L10n.BrokerSettings.connection, systemImage: "antenna.radiowaves.left.and.right") {
                ConnectionSummary(status: app.credentialsStatus, diagnostics: app.connectionDiagnostics)
            }
        }
        .accessibilityIdentifier("broker.connection")
    }

    private var connectionNeedsRecheck: Bool {
        if let diagnostics = app.connectionDiagnostics {
            return !diagnostics.succeeded
        }
        switch app.credentialsStatus {
        case .failed, .untested:
            return true
        case .missing, .testing, .connected:
            return false
        }
    }

    private var recheckButton: some View {
        Button {
            recheckConnection()
        } label: {
            Text(L10n.BrokerSettings.recheckConnection)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(isAnyAuthBusy)
    }

    private func recheckConnection() {
        Task {
            await app.testSavedConnection()
        }
    }

}

private struct BrokerAccountHeader: View {
    let provider: BrokerProvider
    let environment: TradeEnvironment
    let accountLabel: String
    let locale: Locale

    private var title: String {
        let brokerName = L10n.Broker.name(provider, locale: locale)
        guard provider.environments.count > 1 else { return brokerName }
        return "\(brokerName) \(environment.titleText(locale: locale))"
    }

    var body: some View {
        VStack(spacing: 6) {
            BrokerMark(provider: provider, size: 52)
                .padding(.bottom, 6)

            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text(L10n.BrokerSettings.accountIDFormat(accountLabel, locale: locale))
                .font(AppTypography.rowMeta.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct ConnectionSummary: View {
    @Environment(\.locale) private var locale

    let status: CredentialsStatus
    let diagnostics: ConnectionDiagnostics?

    var body: some View {
        if let diagnostics {
            Group {
                if diagnostics.succeeded {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(verbatim: "\(L10n.BrokerSettings.connectionOKText(locale: locale)) · \(AppFormatter.latency(milliseconds: diagnostics.latencyMilliseconds))")
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                } else {
                    failedLabel
                }
            }
            .opacity(status.isTesting ? 0.4 : 1)
            .animation(.easeOut(duration: 0.15), value: status.isTesting)
        } else {
            switch status {
            case .testing:
                Text(L10n.BrokerSettings.connectionChecking)
                    .foregroundStyle(.secondary)
            case .failed:
                failedLabel
            case .missing, .untested, .connected:
                Text(L10n.BrokerSettings.connectionUnchecked)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var failedLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .accessibilityHidden(true)
            Text(L10n.BrokerSettings.connectionFailed)
        }
        .foregroundStyle(AppTheme.ColorToken.negative)
    }
}

private struct ConnectionDetailsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let diagnostics = app.connectionDiagnostics
        let isTesting = app.credentialsStatus.isTesting

        BasicLayout(L10n.BrokerSettings.connectionDetails, titleDisplayMode: .inline, style: .list) {
            AdaptiveFormColumns {
                Section {
                    BrokerInfoRow(L10n.BrokerSettings.result, systemImage: "checkmark.circle") {
                        resultText(diagnostics)
                            .opacity(isTesting ? 0.4 : 1)
                    }
                    BrokerInfoRow(L10n.BrokerSettings.latency, systemImage: "timer") {
                        Text(AppFormatter.latency(milliseconds: diagnostics?.latencyMilliseconds))
                            .monospacedDigit()
                            .opacity(isTesting ? 0.4 : 1)
                    }
                    BrokerInfoRow(L10n.BrokerSettings.httpStatus, systemImage: "number") {
                        Text(AppFormatter.httpStatus(diagnostics?.httpStatusCode))
                            .monospacedDigit()
                            .opacity(isTesting ? 0.4 : 1)
                    }
                    BrokerInfoRow(L10n.BrokerSettings.checkedAt, systemImage: "clock") {
                        Text(AppFormatter.time(diagnostics?.checkedAt))
                            .monospacedDigit()
                            .opacity(isTesting ? 0.4 : 1)
                    }
                } footer: {
                    if let message = diagnostics?.failureMessage, !message.isEmpty {
                        Text(message)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: isTesting)
            } secondary: {
                Section {
                    Text(diagnostics?.endpoint ?? AppModel.connectionCheckEndpoint)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } header: {
                    Text(L10n.BrokerSettings.endpoint)
                }

                Section {
                    Button {
                        Task { await recheck() }
                    } label: {
                        HStack {
                            Text(L10n.BrokerSettings.recheckConnection)
                                .foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            ProgressView()
                                .controlSize(.small)
                                .opacity(isTesting ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(isTesting || app.activeAccountContext == nil)
                }
            }
        }
        .tint(.primary)
    }

    private func recheck() async {
        let previous = app.connectionDiagnostics?.checkedAt
        await app.testSavedConnection()
        guard let diagnostics = app.connectionDiagnostics, diagnostics.checkedAt != previous else { return }
        AppFeedback.play(diagnostics.succeeded ? .completed : .error)
    }

    @ViewBuilder
    private func resultText(_ diagnostics: ConnectionDiagnostics?) -> some View {
        switch diagnostics?.succeeded {
        case true:
            Text(L10n.BrokerSettings.success)
        case false:
            Text(L10n.BrokerSettings.failed)
                .foregroundStyle(AppTheme.ColorToken.negative)
        case nil:
            Text(verbatim: AppFormatter.placeholder)
        }
    }
}

private struct BrokerInfoRow<Value: View>: View {
    let title: LocalizedStringKey
    let systemImage: String?
    private let value: Value

    init(_ title: LocalizedStringKey, systemImage: String? = nil, @ViewBuilder value: () -> Value) {
        self.title = title
        self.systemImage = systemImage
        self.value = value()
    }

    var body: some View {
        LabeledContent {
            value
                .font(AppTypography.rowTitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        } label: {
            if let systemImage {
                Label {
                    titleText
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            } else {
                titleText
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title)
            .font(AppTypography.rowTitle)
            .foregroundStyle(.primary)
    }
}

#Preview {
    let app = AppModel()
    NavigationStack {
        BrokerSettingsView()
            .environment(app)
            .environment(app.brokerRuntime)
            .environment(AppToastCenter())
    }
}
