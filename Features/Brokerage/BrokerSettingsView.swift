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

private struct OnboardingHeroMark: View {
    private static let visualBottom: CGFloat = 489

    private static let designWidth: CGFloat = 500
    private static let topLeft = CGPoint(x: 86, y: 120)
    private static let bottom = CGPoint(x: 250, y: 420)
    private static let topRight = CGPoint(x: 414, y: 120)
    private static let lineWidth: CGFloat = 137.5

    private let unit: CGFloat

    init(size: CGSize) {
        unit = max(0, min(size.width / Self.designWidth, size.height / Self.visualBottom))
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dipProgress: CGFloat = 0
    @State private var rallyProgress: CGFloat = 0

    var body: some View {
        let size = CGSize(width: Self.designWidth * unit, height: Self.visualBottom * unit)
        let style = StrokeStyle(lineWidth: Self.lineWidth * unit, lineCap: .round)

        ZStack {
            bar(from: Self.topLeft, to: Self.bottom)
                .trim(from: 0, to: dipProgress)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 1.0, green: 0.271, blue: 0.227),
                            Color(red: 0.882, green: 0.114, blue: 0.282)
                        ],
                        startPoint: unitPoint(Self.topLeft),
                        endPoint: unitPoint(Self.bottom)
                    ),
                    style: style
                )

            rallyBar
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard dipProgress == 0 else { return }
            if reduceMotion {
                dipProgress = 1
                rallyProgress = 1
            } else {
                withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.55).delay(0.1)) {
                    dipProgress = 1
                }
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.7).delay(0.6)) {
                    rallyProgress = 1
                }
            }
        }
    }

    private func bar(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: start.x * unit, y: start.y * unit))
        path.addLine(to: CGPoint(x: end.x * unit, y: end.y * unit))
        return path
    }

    @ViewBuilder
    private var rallyBar: some View {
        let shape = OnboardingMarkBar(
            start: scaled(Self.bottom),
            end: scaled(Self.topRight),
            lineWidth: Self.lineWidth * unit,
            progress: rallyProgress
        )
        if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(
                    .regular.tint(Color(red: 0.063, green: 0.725, blue: 0.506).opacity(0.78)),
                    in: shape
                )
        } else {
            shape.fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.020, green: 0.588, blue: 0.412).opacity(0.92),
                        Color(red: 0.063, green: 0.725, blue: 0.506).opacity(0.90),
                        Color(red: 0.204, green: 0.827, blue: 0.600).opacity(0.92)
                    ],
                    startPoint: unitPoint(Self.bottom),
                    endPoint: unitPoint(Self.topRight)
                )
            )
        }
    }

    private func scaled(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * unit, y: point.y * unit)
    }

    private func unitPoint(_ point: CGPoint) -> UnitPoint {
        UnitPoint(x: point.x / Self.designWidth, y: point.y / Self.visualBottom)
    }
}

private struct OnboardingMarkBar: Shape {
    let start: CGPoint
    let end: CGPoint
    let lineWidth: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard progress > 0 else { return Path() }
        var line = Path()
        line.move(to: start)
        line.addLine(to: CGPoint(
            x: start.x + (end.x - start.x) * progress,
            y: start.y + (end.y - start.y) * progress
        ))
        return line.strokedPath(StrokeStyle(lineWidth: lineWidth, lineCap: .round))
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
    @State private var provider: BrokerProvider = .alpaca
    @State private var selectedEnvironment: TradeEnvironment?
    @State private var errorMessage: String?
    @State private var mismatch = false
    @State private var successTrigger = 0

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
                errorMessage = nil
                provider = newProvider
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
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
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
        .sensoryFeedback(.selection, trigger: provider)
        .sensoryFeedback(.selection, trigger: activeEnvironment)
        .sensoryFeedback(.success, trigger: successTrigger)
        .alert("acct.mismatch", isPresented: $mismatch) {
            Button("acct.done") { app.dismissOAuthReconnectSheet() }
        }
    }

    private var authorizationContent: some View {
        VStack(spacing: 12) {
            if let session = app.vicuSession, session.ready {
                Text(verbatim: session.accountSummary).font(AppTypography.caption).foregroundStyle(Color(.secondaryLabel))
            }
            authorizeStep(prompt?.provider ?? provider)
        }
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    private func authorizeStep(_ provider: BrokerProvider) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 0) {
                if let prompt {
                    HStack {
                        BrokerMark(provider: prompt.provider, size: 36)
                        Text(L10n.Broker.name(prompt.provider, locale: locale))
                        Spacer()
                        Text(prompt.environment.titleText(locale: locale))
                        if let label = prompt.currentAccountLabel { Text(verbatim: label).monospacedDigit() }
                    }
                    .font(AppTypography.control).padding(16)
                } else {
                    Picker(L10n.Broker.brokerLabel, selection: providerBinding) {
                        ForEach(BrokerProvider.allCases) { broker in
                            Text(L10n.Broker.name(broker, locale: locale)).tag(broker)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(app.isOAuthAuthorizing)
                    .padding(12)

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
                successTrigger += 1
                if app.pendingPaperAccountPrompt == nil {
                    toastCenter.show(app.connectedAccountToastMessage(for: environment, provider: provider, locale: locale))
                }
                if embedded {
                    if app.brokerConnectPrompt != nil {
                        app.dismissBrokerConnectSheet()
                    } else if prompt == nil {
                        dismiss()
                    }
                } else if prompt == nil {
                    dismiss()
                }
            case .failure(let message):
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

        BasicLayout(navigationTitle, titleDisplayMode: .inline, style: .form) {
            if let context = app.activeAccountContext {
                Section {
                    BrokerAccountHeader(
                        provider: context.brokerProvider,
                        environment: context.environment,
                        accountLabel: app.activeLinkedIdentity?.accountIDLabel ?? context.displayLabel,
                        locale: locale
                    )
                }

                accountSection(context)
            }

        }
        .tint(.primary)
        .refreshable {
            guard app.vicuSession != nil else { return }
            do {
                try await app.refreshVicuUserSession()
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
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
                .foregroundStyle(AppTheme.ColorToken.brandText)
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

        BasicLayout(L10n.BrokerSettings.connectionDetails, titleDisplayMode: .inline, style: .form) {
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
                    Task { await app.testSavedConnection() }
                } label: {
                    HStack {
                        Text(L10n.BrokerSettings.recheckConnection)
                            .foregroundStyle(AppTheme.ColorToken.brandText)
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
        .tint(.primary)
        .sensoryFeedback(.success, trigger: diagnostics?.checkedAt) { _, _ in
            diagnostics?.succeeded == true
        }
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
