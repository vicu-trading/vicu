import AuthenticationServices
import SwiftUI

enum AccountRoute: String, Identifiable, Hashable {
    case signIn, broker, email, activation, linkEmail, verify, conflict

    var id: String { rawValue }
}

struct LoginMethods: View {
    @Environment(AppModel.self) private var app
    let broker: () -> Void
    let email: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Button(action: broker) {
                LoginActionLabel(title: "acct.brokerLogin", symbol: "building.columns", isLoading: false,
                                 errorMessage: nil, retryTitle: "acct.retry", foreground: AppTheme.ColorToken.actionPrimaryForeground)
                    .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                    .contentShape(Capsule())
            }
            .accessibilityIdentifier("acct.brokerLogin")
            Button(action: email) {
                LoginActionLabel(title: "acct.emailLogin", symbol: "envelope", isLoading: false, errorMessage: nil, retryTitle: "acct.retry")
                    .background(Color(.secondarySystemFill), in: Capsule())
                    .contentShape(Capsule())
            }
            .accessibilityIdentifier("acct.emailLogin")
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .disabled(app.isOAuthAuthorizing || app.isStartingGuestSession)
    }
}

struct AccountAction: View {
    @Environment(AppModel.self) private var app
    @Environment(\.isEnabled) private var enabled
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var retryTitle: LocalizedStringKey = "acct.retry"
    @State private var preserveErrorOnDisable = false
    let title: LocalizedStringKey
    var symbol: String?
    var primary = false
    var provider: SignInProvider?
    var conflict: (() -> Void)?
    var autoSubmit = false
    var autoSubmitNonce = UUID()
    var resetTrigger = ""
    var onBegin: (() -> Void)?
    let action: @MainActor () async throws -> Void

    private func submit() {
        guard !busy, !app.isOAuthAuthorizing, !app.isStartingGuestSession else { return }
        onBegin?()
        busy = true
        preserveErrorOnDisable = false
        errorMessage = nil
        retryTitle = "acct.retry"
        app.isOAuthAuthorizing = true
        Task {
            defer { busy = false; app.isOAuthAuthorizing = false }
            do {
                try await action()
            } catch let error as ASAuthorizationError where error.code == .canceled {
            } catch where error.isRequestCancellation || error is CancellationError {
            } catch {
                if let conflict, case VicuServerError.connectError(_, _, _, "ACCOUNT_EMAIL_CONFLICT", _) = error {
                    conflict()
                } else {
                    if case VicuServerError.connectError(_, _, _, let reason, _) = error {
                        switch reason {
                        case "VERIFICATION_CODE_INVALID": retryTitle = "acct.incorrect"
                        case "VERIFICATION_LOCKED", "VERIFICATION_EXPIRED": retryTitle = "acct.expiredCode"
                        case "VERIFICATION_COOLDOWN": retryTitle = "acct.wait"
                        default: break
                        }
                    }
                    preserveErrorOnDisable = true
                    errorMessage = app.credentialErrorMessage(for: error)
                }
            }
        }
    }

    var body: some View {
        Button(action: submit) {
            if let provider {
                ZStack {
                    Circle().fill(Color(.secondarySystemFill))
                    if busy {
                        ProgressView()
                    } else if errorMessage != nil {
                        Image(systemName: "arrow.clockwise").font(.title3)
                    } else {
                        switch provider {
                        case .apple:
                            Image("SignInApple")
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 24, height: 24)
                        case .github:
                            Image("SignInGitHub")
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 24, height: 24)
                        case .google:
                            Image("SignInGoogle")
                                .renderingMode(.original)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 22, height: 22)
                        }
                    }
                }
                .foregroundStyle(.primary)
                .frame(width: 52, height: 52)
                .contentShape(Circle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(busy ? Text("common.loading") : errorMessage == nil ? Text("") : Text("acct.shortRetry"))
            } else {
                LoginActionLabel(title: title, symbol: symbol, isLoading: busy, errorMessage: errorMessage,
                                 retryTitle: retryTitle, foreground: primary ? AppTheme.ColorToken.actionPrimaryForeground : .primary)
                    .background(primary ? AppTheme.ColorToken.actionPrimary : AppTheme.ColorToken.groupedSurface, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .opacity(enabled || busy || errorMessage != nil ? 1 : 0.42)
        .onChange(of: autoSubmit, initial: true) { _, submitNow in
            if submitNow && enabled { submit() }
        }
        .onChange(of: autoSubmitNonce) { _, _ in
            if autoSubmit && enabled { submit() }
        }
        .disabled(busy || app.isOAuthAuthorizing || app.isStartingGuestSession)
        .onChange(of: resetTrigger) { _, _ in
            if !busy {
                preserveErrorOnDisable = false
                errorMessage = nil
            }
        }
        .onChange(of: enabled) { _, isEnabled in
            if !isEnabled && !busy {
                if preserveErrorOnDisable {
                    preserveErrorOnDisable = false
                } else {
                    errorMessage = nil
                }
            }
        }
        .onChange(of: app.isOAuthAuthorizing || app.isStartingGuestSession) { _, active in
            if active && !busy {
                preserveErrorOnDisable = false
                errorMessage = nil
            }
        }
    }
}

struct ThirdPartyLoginRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.authorizationController) private var controller
    var conflict: (() -> Void)?

    var body: some View {
        let providers = SignInProvider.available(for: app.authProviders)
        if !providers.isEmpty {
            HStack(spacing: 22) {
                ForEach(providers) { provider in
                    AccountAction(title: title(provider), provider: provider,
                                  conflict: conflict ?? { app.accessSheet = .conflict }) {
                        try await app.authenticateProvider(provider, controller: controller)
                    }
                    .accessibilityIdentifier("onboarding." + provider.rawValue)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func title(_ provider: SignInProvider) -> LocalizedStringKey {
        switch provider {
        case .apple: "acct.apple"
        case .google: "acct.google"
        case .github: "acct.github"
        }
    }
}

extension AppModel {
    func authenticateProvider(_ provider: SignInProvider, controller: AuthorizationController) async throws {
        let previous = vicuSession
        guard previous == nil || previous?.isGuest == true else { throw CancellationError() }
        let proof = try await provider.proof(app: self, linking: false, controller: controller)
        guard previous?.userID == vicuSession?.userID else { throw CancellationError() }
        let next = try await services.account.signIn(.provider(proof), deviceName: UIDevice.current.name, continuing: previous?.userID)
        await applyAuthenticatedSession(next, environment: environment, previousSession: previous)
    }
}

struct EmailCodeField: View {
    @Binding var code: String
    let focused: FocusState<Bool>.Binding

    static func digits(_ input: String) -> String {
        String(input.filter { $0.isASCII && $0.isNumber }.prefix(6))
    }

    var body: some View {
        let digits = Array(code)
        TextField("", text: Binding(get: { code }, set: { code = Self.digits($0) }))
            .textContentType(.oneTimeCode)
            .keyboardType(.numberPad)
            .focused(focused)
            .autocorrectionDisabled()
            .foregroundStyle(.clear)
            .tint(.clear)
            .frame(height: 56)
            .accessibilityLabel("acct.code")
            .accessibilityIdentifier("acct.emailCode")
            .overlay {
                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in
                        let active = focused.wrappedValue && digits.count == i
                        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                        Text(verbatim: i < digits.count ? String(digits[i]) : "")
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(AppTheme.ColorToken.groupedSurface, in: shape)
                            .overlay {
                                if active { shape.strokeBorder(AppTheme.ColorToken.brandText, lineWidth: 1.5) }
                            }
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .privacySensitive()
    }
}

struct AccountAccess: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var step: AccountRoute
    @State private var history: [AccountRoute] = []
    @State private var email = ""
    @State private var code = ""
    @FocusState private var editingEmail: Bool
    @FocusState private var editingCode: Bool
    private let mandatory: Bool

    init(route: AccountRoute, mandatory: Bool = false) {
        self.mandatory = mandatory
        _step = State(initialValue: route)
    }

    private var activeRoute: AccountRoute {
        history.last ?? step
    }

    private var detents: Set<PresentationDetent> {
        if activeRoute == .broker { return [.large] }
        let tall = step == .signIn || activeRoute == .verify
        return [.height(tall ? 464 : 344), .large]
    }

    private var language: String { app.appLanguage.locale.language.languageCode?.identifier == "zh" ? "zh-CN" : "en" }
    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validEmail: Bool {
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !address.contains(where: \.isWhitespace)
    }

    var body: some View {
        NavigationStack(path: $history) {
            page(step)
                .navigationDestination(for: AccountRoute.self) { route in page(route) }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .alert("acct.linkUnavailable", isPresented: Binding(
            get: { app.accessSheet != nil && app.showInvalidEmailLink },
            set: { app.showInvalidEmailLink = $0 }
        )) {
            Button("acct.done", role: .cancel) {}
        } message: {
            Text("acct.useLatestMail")
        }
        .inAppWebSheet()
        .interactiveDismissDisabled(app.isOAuthAuthorizing)
        .onAppear {
            if let pending = app.currentEmailChallenge {
                email = pending.address
                if step != .signIn && history.isEmpty && step != .conflict { history = [.verify] }
            }
        }
        .onChange(of: history.count) { old, new in
            if new < old {
                code = ""
                app.pendingEmailLink = nil
            }
        }
        .onChange(of: app.pendingEmailLink, initial: true) { _, link in
            guard link != nil else { return }
            routeToPendingVerificationIfNeeded()
        }
        .onChange(of: app.pendingEmailLinkNonce) { _, _ in
            guard app.pendingEmailLink != nil else { return }
            routeToPendingVerificationIfNeeded()
        }
        .onDisappear {
            app.pendingEmailLink = nil
        }
    }

    private func routeToPendingVerificationIfNeeded() {
        guard let pending = app.emailChallenge, activeRoute != .verify else { return }
        email = pending.address
        history = step == .signIn ? [.email, .verify] : [.verify]
    }

    private func page(_ route: AccountRoute) -> some View {
        VStack(spacing: 12) {
            if app.isCredentialBootstrapComplete {
                content(route)
            } else {
                ProgressView()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: 460)
        .padding(.horizontal, route == .broker ? 0 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.ColorToken.pageBackground)
        .navigationTitle(title(for: route))
        .navigationBarBackButtonHidden(app.isOAuthAuthorizing)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if mandatory {
                ToolbarItem(placement: .topBarLeading) {
                    Button("passkey.sign_out") {
                        Task { await app.logoutVicuSession() }
                    }
                    .disabled(app.isOAuthAuthorizing)
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton(isDisabled: app.isOAuthAuthorizing)
                }
            }
            if activeRoute == .verify && route == .verify {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("acct.done") { editingCode = false }
                }
            }
        }
    }

    private func title(for step: AccountRoute) -> LocalizedStringKey {
        switch step {
        case .broker: "acct.brokerLogin"
        case .email: "acct.emailLogin"
        case .signIn: "acct.enter"
        case .linkEmail: "acct.addEmail"
        case .activation, .verify: "acct.verify"
        case .conflict: "acct.title"
        }
    }

    @ViewBuilder private func content(_ route: AccountRoute) -> some View {
        switch route {
        case .signIn:
            choices
        case .broker:
            BrokerConnectSheet(embedded: true)
        case .email, .linkEmail, .activation:
            emailEntry(route)
        case .verify:
            if let pending = app.emailChallenge { verification(pending) }
        case .conflict:
            Text("acct.conflict").multilineTextAlignment(.center)
            Button("acct.done") {
                if mandatory { self.step = .activation } else { dismiss() }
            }.frame(minHeight: 44)
        }
    }

    @ViewBuilder private var choices: some View {
        GeometryReader { geometry in
            let expansion = min(1, max(0, (geometry.size.height - 400) / 300))
            ViewThatFits(in: .vertical) {
                choicesLayout(
                    markSize: 72 + 40 * expansion,
                    markBottom: 22 + 18 * expansion,
                    providersTop: 24 + 8 * expansion,
                    footerSpacer: 18,
                    footerBottom: 12
                )
                choicesLayout(
                    markSize: 44,
                    markBottom: 12,
                    providersTop: 14,
                    footerSpacer: 8,
                    footerBottom: 8
                )
                choicesLayout(
                    markSize: 0,
                    markBottom: 0,
                    providersTop: 12,
                    footerSpacer: 6,
                    footerBottom: 6
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func choicesLayout(
        markSize: CGFloat,
        markBottom: CGFloat,
        providersTop: CGFloat,
        footerSpacer: CGFloat,
        footerBottom: CGFloat
    ) -> some View {
        let hasProviders = !SignInProvider.available(for: app.authProviders).isEmpty
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if markSize > 0 {
                VicuBrandMark()
                    .frame(width: markSize, height: markSize)
                    .accessibilityHidden(true)
                    .padding(.bottom, markBottom)
            }
            LoginMethods(broker: { move(to: .broker) }, email: {
                move(to: .email)
                if let pending = app.currentEmailChallenge {
                    email = pending.address
                    move(to: .verify)
                }
            })
            if hasProviders {
                ThirdPartyLoginRow(conflict: { move(to: .conflict) })
                    .padding(.top, providersTop)
            }
            Spacer(minLength: footerSpacer)
            Text("acct.noMerge")
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, footerBottom)
        }
    }

    @ViewBuilder private func emailEntry(_ route: AccountRoute) -> some View {
        TextField("acct.email", text: editable($email))
            .keyboardType(.emailAddress).textContentType(.emailAddress)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .focused($editingEmail)
            .padding(.horizontal, 16).frame(height: 52)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface))
            .submitLabel(.done).onSubmit { editingEmail = false }
            .task {
                if activeRoute == route {
                    editingEmail = true
                }
            }
        Text(route == .email ? "acct.autoCreate" : "acct.emailHint")
            .font(AppTypography.description).foregroundStyle(.secondary).multilineTextAlignment(.center)
        AccountAction(title: "acct.sendCode", primary: true, resetTrigger: email, onBegin: { editingEmail = false }) {
            if let pending = app.currentEmailChallenge,
               pending.address.caseInsensitiveCompare(address) == .orderedSame,
               pending.resendSeconds(at: app.services.sessionCoordinator.signer.clock.serverNow()) > 0 {
                move(to: .verify)
                return
            }
            try await send(to: address)
            move(to: .verify)
        }
        .disabled(!validEmail)
        .accessibilityIdentifier("acct.emailContinue")
    }

    private func editable(_ value: Binding<String>) -> Binding<String> {
        Binding(get: { value.wrappedValue }, set: { if !app.isOAuthAuthorizing { value.wrappedValue = $0 } })
    }

    private func verification(_ pending: EmailChallenge) -> some View {
        let linking = app.vicuSession?.accountType == .registered
        let link = app.pendingEmailLink
        return VStack(spacing: 12) {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 8) {
                    Image(systemName: "envelope.open")
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(AppTheme.ColorToken.brandText)
                        .accessibilityHidden(true)
                    Text("acct.sent").font(AppTypography.rowMeta).foregroundStyle(.secondary)
                    Text(verbatim: pending.address).font(AppTypography.rowValue).lineLimit(1).truncationMode(.middle)
                    Text(linking ? "acct.linkInstructions" : "acct.signInInstructions")
                        .font(AppTypography.rowMeta).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
                Text(verbatim: pending.address).font(AppTypography.rowMeta).lineLimit(1).truncationMode(.middle)
                Color.clear.frame(height: 0)
            }
            EmailCodeField(code: editable($code), focused: $editingCode)
                .padding(.bottom, 12)
                .layoutPriority(1)
                .onChange(of: code) { _, _ in app.pendingEmailLink = nil }
            AccountAction(
                title: "acct.continue",
                primary: true,
                conflict: {
                    app.emailChallenge = nil
                    history.removeAll()
                    self.step = .conflict
                },
                autoSubmit: link != nil,
                autoSubmitNonce: app.pendingEmailLinkNonce,
                resetTrigger: code,
                onBegin: { editingCode = false }
            ) {
                let previous = app.vicuSession
                let proof = link.map { AccountSignIn.emailLink(pending, $0) } ?? .email(pending, code: code)
                let result: VicuSession
                do {
                    result = try await app.services.account.signIn(
                        proof, deviceName: UIDevice.current.name, continuing: previous?.userID
                    )
                } catch {
                    if case VicuServerError.connectError(_, _, _, let reason, _) = error {
                        switch reason {
                        case "VERIFICATION_EXPIRED", "VERIFICATION_LOCKED", "VERIFICATION_CODE_INVALID", "ACCOUNT_EMAIL_CONFLICT":
                            app.pendingEmailLink = nil
                        default:
                            break
                        }
                    }
                    throw error
                }
                app.emailChallenge = nil
                if previous?.ready == true {
                    await app.applyRefreshedSession(result)
                    dismiss()
                } else {
                    await app.applyAuthenticatedSession(result, environment: app.environment, previousSession: previous)
                }
            }
            .disabled(link == nil && code.count != 6)
            .layoutPriority(1)
            .accessibilityIdentifier("acct.verifyCode")
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let seconds = pending.resendSeconds(at: app.services.sessionCoordinator.signer.clock.serverNow())
                if seconds > 0 {
                    Text("acct.resendIn \(seconds)").monospacedDigit().foregroundStyle(.secondary).frame(height: 52)
                } else {
                    AccountAction(title: "acct.resend") { try await send(to: pending.address) }
                }
            }
            .font(AppTypography.rowMeta)
        }
        .id(pending.id)
        .task(id: pending.id) {
            if app.pendingEmailLink == nil {
                editingCode = true
            }
        }
    }

    private func send(to address: String) async throws {
        let owner = app.vicuSession?.userID
        let response = try await app.services.account.requestEmailCode(address: address, language: language, continuing: owner)
        guard app.vicuSession?.userID == owner else { throw CancellationError() }
        app.emailChallenge = response
        code = ""
    }

    private func move(to route: AccountRoute) {
        editingEmail = false
        editingCode = false
        code = ""
        history.append(route)
    }
}
