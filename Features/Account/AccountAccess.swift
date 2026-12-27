import AuthenticationServices
import SwiftUI

enum AccountRoute: String, Identifiable, Hashable {
    case signIn, email, activation, linkEmail, verify, conflict

    var id: String { rawValue }
}

struct EmailLoginButton: View {
    @Environment(AppModel.self) private var app
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LoginActionLabel(title: "acct.emailLogin", symbol: "envelope", isLoading: false,
                             errorMessage: nil, retryTitle: "acct.retry", foreground: AppTheme.ColorToken.actionPrimaryForeground)
                .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .disabled(app.isOAuthAuthorizing || app.isStartingGuestSession)
        .accessibilityIdentifier("acct.emailLogin")
    }
}

struct AccountAction: View {
    @Environment(AppModel.self) private var app
    @Environment(\.isEnabled) private var enabled
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var retryTitle: LocalizedStringKey = "acct.retry"
    @State private var preserveErrorOnDisable = false
    @State private var activeTaskID: UUID?
    @State private var activeTask: Task<Void, Never>?
    let title: LocalizedStringKey
    var symbol: String?
    var primary = false
    var provider: SignInProvider?
    var conflict: (() -> Void)?
    var autoSubmit = false
    var autoSubmitNonce: UUID? = nil
    var submitTrigger = 0
    var resetTrigger = ""
    var cancelOnReset = false
    var cancelsOnDisappear = false
    var onBegin: (() -> Void)?
    var inlineRetryTitle: LocalizedStringKey?
    var inlineErrorMessage: ((Error) -> String)?
    var onFailure: ((Error, String) -> Void)?
    let action: @MainActor () async throws -> Void

    static func cooldownTitle(_ retryAfter: String?) -> LocalizedStringKey {
        guard let seconds = retryAfter.flatMap({ Int($0) }), seconds > 0 else { return "acct.wait" }
        return seconds < 60 ? "acct.waitSeconds \(seconds)" : "acct.waitMinutes \((seconds - 1) / 60 + 1)"
    }

    private func cancelInFlight() {
        guard activeTaskID != nil else { return }
        activeTaskID = nil
        activeTask?.cancel()
        activeTask = nil
        busy = false
        app.isOAuthAuthorizing = false
    }

    private func submit() {
        guard !busy, !app.isOAuthAuthorizing, !app.isStartingGuestSession else { return }
        onBegin?()
        let taskID = UUID()
        activeTaskID = taskID
        busy = true
        preserveErrorOnDisable = false
        errorMessage = nil
        retryTitle = "acct.retry"
        app.isOAuthAuthorizing = true
        activeTask = Task {
            defer {
                if activeTaskID == taskID {
                    activeTaskID = nil
                    activeTask = nil
                    busy = false
                    app.isOAuthAuthorizing = false
                }
            }
            do {
                try await action()
            } catch let error as ASAuthorizationError where error.code == .canceled {
            } catch where error.isRequestCancellation || error is CancellationError {
            } catch {
                guard activeTaskID == taskID, !Task.isCancelled else { return }
                if let conflict, case VicuServerError.connectError(_, _, _, "ACCOUNT_EMAIL_CONFLICT", _) = error {
                    conflict()
                } else {
                    if case VicuServerError.connectError(_, _, _, let reason, let metadata) = error {
                        switch reason {
                        case "VERIFICATION_CODE_INVALID": retryTitle = "acct.incorrect"
                        case "VERIFICATION_LOCKED", "VERIFICATION_EXPIRED": retryTitle = "acct.expiredCode"
                        case "VERIFICATION_COOLDOWN": retryTitle = Self.cooldownTitle(metadata["retry_after"])
                        case "ACCOUNT_IDENTITY_IN_USE": retryTitle = "acct.identityInUse"
                        default: break
                        }
                    }
                    preserveErrorOnDisable = true
                    let message = inlineErrorMessage?(error) ?? app.credentialErrorMessage(for: error)
                    AppFeedback.play(.error)
                    errorMessage = message
                    onFailure?(error, message)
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
                                 retryTitle: inlineRetryTitle ?? retryTitle, foreground: primary ? AppTheme.ColorToken.actionPrimaryForeground : .primary)
                    .background(primary ? AppTheme.ColorToken.actionPrimary : AppTheme.ColorToken.groupedSurface, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .opacity(enabled || busy || errorMessage != nil ? 1 : 0.42)
        .onChange(of: autoSubmit, initial: true) { _, submitNow in
            if submitNow && enabled { submit() }
        }
        .onChange(of: autoSubmitNonce) { _, nonce in
            if nonce != nil && autoSubmit && enabled { submit() }
        }
        .onChange(of: submitTrigger) { _, _ in
            if enabled { submit() }
        }
        .disabled(busy || app.isOAuthAuthorizing || app.isStartingGuestSession)
        .onChange(of: resetTrigger) { _, _ in
            if cancelOnReset && busy {
                cancelInFlight()
                preserveErrorOnDisable = false
                errorMessage = nil
            } else if !busy {
                preserveErrorOnDisable = false
                errorMessage = nil
            }
        }
        .onDisappear {
            if cancelsOnDisappear {
                cancelInFlight()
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
        if next.ready, vicuSession?.userID == next.userID { AppFeedback.play(.authenticated) }
    }
}

private struct EmailCodeInput: UIViewRepresentable {
    @Binding var code: String
    @Binding var focused: Bool
    let isLocked: Bool

    final class Coordinator: NSObject, UITextFieldDelegate {
        var input: EmailCodeInput

        init(_ input: EmailCodeInput) { self.input = input }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !input.focused { input.focused = true }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if input.focused { input.focused = false }
        }

        @objc func changed(_ field: UITextField) {
            let accepted = input.isLocked ? input.code : EmailCodeField.digits(field.text ?? "")
            if field.text != accepted { field.text = accepted }
            if input.code != accepted { input.code = accepted }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.keyboardType = .numberPad
        field.textContentType = .oneTimeCode
        field.textColor = .clear
        field.tintColor = .clear
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.input = self
        if field.text != code { field.text = code }
        guard focused != field.isFirstResponder else { return }
        Task { @MainActor [weak field] in
            guard let field, field.window != nil, focused != field.isFirstResponder else { return }
            if focused { field.becomeFirstResponder() } else { field.resignFirstResponder() }
        }
    }
}

struct EmailCodeField: View {
    @Binding var code: String
    let isLocked: Bool
    @Binding var focused: Bool

    static func digits(_ input: String) -> String {
        String(input.lazy.filter { $0.isASCII && $0.isNumber }.prefix(6))
    }

    var body: some View {
        let digits = Array(code)
        EmailCodeInput(code: $code, focused: $focused, isLocked: isLocked)
            .frame(height: 56)
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    .accessibilityHidden(true)
            }
            .accessibilityLabel("acct.code")
            .accessibilityIdentifier("acct.emailCode")
            .overlay {
                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in
                        let active = focused && digits.count == i
                        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                        Text(verbatim: i < digits.count ? String(digits[i]) : "")
                            .font(.title2.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(AppTheme.ColorToken.groupedSurface, in: shape)
                            .overlay {
                                if active { shape.strokeBorder(Color.primary, lineWidth: 1.5) }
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

private final class GhostCompletionTextField: UITextField {
    private let completionLabel = UILabel()
    private var hasUserOverriddenInputMode = false
    var completionText = "" {
        didSet {
            if oldValue != completionText { updateCompletion() }
        }
    }

    override var text: String? {
        didSet { updateCompletion() }
    }

    override var textInputMode: UITextInputMode? {
        if !hasUserOverriddenInputMode, let english = Self.englishInputMode {
            return english
        }
        return super.textInputMode
    }

    private static var englishInputMode: UITextInputMode? {
        let modes = UITextInputMode.activeInputModes
        return modes.first { $0.primaryLanguage?.caseInsensitiveCompare("en-US") == .orderedSame }
            ?? modes.first {
                guard let language = $0.primaryLanguage?.lowercased() else { return false }
                return language == "en" || language.hasPrefix("en-") || language.hasPrefix("en_")
            }
    }

    override var font: UIFont? {
        didSet { updateCompletion() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        completionLabel.isUserInteractionEnabled = false
        completionLabel.isAccessibilityElement = false
        completionLabel.lineBreakMode = .byClipping
        completionLabel.textColor = .secondaryLabel
        completionLabel.isHidden = true
        addSubview(completionLabel)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInputModeDidChange),
            name: UITextInputMode.currentInputModeDidChangeNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            hasUserOverriddenInputMode = false
        }
        return resigned
    }

    @objc private func handleInputModeDidChange() {
        guard isFirstResponder, let preferred = Self.englishInputMode else { return }
        if super.textInputMode != preferred {
            hasUserOverriddenInputMode = true
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateCompletion()
    }

    func updateCompletion() {
        guard !completionText.isEmpty,
              markedTextRange == nil,
              let current = text,
              !current.isEmpty else {
            completionLabel.isHidden = true
            return
        }

        let activeFont = font ?? .preferredFont(forTextStyle: .body)
        let rect = isFirstResponder ? editingRect(forBounds: bounds) : textRect(forBounds: bounds)
        let fallbackX = rect.minX + (current as NSString).size(withAttributes: [.font: activeFont]).width
        let startX: CGFloat

        if isFirstResponder {
            guard let range = selectedTextRange,
                  range.isEmpty,
                  offset(from: beginningOfDocument, to: range.end) == current.utf16.count else {
                completionLabel.isHidden = true
                return
            }
            let caret = caretRect(for: range.end)
            if !caret.isNull, !caret.isInfinite, caret.origin.x.isFinite, caret.minX > rect.minX {
                startX = caret.minX
            } else {
                startX = fallbackX
            }
        } else {
            startX = fallbackX
        }

        let completionWidth = (completionText as NSString).size(withAttributes: [.font: activeFont]).width
        guard startX >= rect.minX - 1, startX + completionWidth <= rect.maxX else {
            completionLabel.isHidden = true
            return
        }

        completionLabel.font = activeFont
        completionLabel.textColor = .secondaryLabel
        completionLabel.text = completionText
        completionLabel.frame = CGRect(x: startX, y: rect.minY, width: ceil(completionWidth), height: rect.height)
        completionLabel.isHidden = false
    }
}

private struct EmailAddressInput: UIViewRepresentable {
    @Binding var email: String
    @Binding var focused: Bool
    @Binding var composing: Bool
    let placeholder: String
    let completion: String
    let submit: () -> Void

    final class Coordinator: NSObject, UITextFieldDelegate {
        var input: EmailAddressInput

        init(_ input: EmailAddressInput) { self.input = input }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !input.focused { input.focused = true }
            (textField as? GhostCompletionTextField)?.updateCompletion()
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if input.focused { input.focused = false }
            if input.composing { input.composing = false }
            (textField as? GhostCompletionTextField)?.updateCompletion()
        }

        func textFieldDidChangeSelection(_ textField: UITextField) {
            (textField as? GhostCompletionTextField)?.updateCompletion()
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if textField.markedTextRange != nil { return true }
            input.submit()
            return false
        }

        @objc func changed(_ field: GhostCompletionTextField) {
            let hasMarked = field.markedTextRange != nil
            if input.composing != hasMarked { input.composing = hasMarked }
            let next = field.text ?? ""
            if input.email != next { input.email = next }
            field.updateCompletion()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> GhostCompletionTextField {
        let field = GhostCompletionTextField()
        field.keyboardType = .emailAddress
        field.textContentType = .emailAddress
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.returnKeyType = .continue
        field.enablesReturnKeyAutomatically = false
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = .label
        field.semanticContentAttribute = .forceLeftToRight
        field.placeholder = placeholder
        field.accessibilityIdentifier = "acct.emailInput"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: GhostCompletionTextField, context: Context) {
        context.coordinator.input = self
        if field.placeholder != placeholder { field.placeholder = placeholder }
        if field.markedTextRange == nil, field.text != email {
            field.text = email
            if field.isFirstResponder {
                let end = field.endOfDocument
                field.selectedTextRange = field.textRange(from: end, to: end)
            }
        }
        field.completionText = completion
        field.updateCompletion()
        guard focused != field.isFirstResponder else { return }
        let target = focused
        Task { @MainActor [weak field] in
            guard let field,
                  field.window != nil,
                  context.coordinator.input.focused == target,
                  target != field.isFirstResponder else { return }
            if target { _ = field.becomeFirstResponder() } else { _ = field.resignFirstResponder() }
        }
    }
}

private struct EmailAddressField: View {
    @Environment(\.locale) private var locale
    @Binding var email: String
    @Binding var editing: Bool
    @Binding var composing: Bool
    let completion: String
    let failed: Bool
    let submit: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        return HStack(spacing: 0) {
            EmailAddressInput(
                email: $email,
                focused: $editing,
                composing: $composing,
                placeholder: L10n.string("acct.email", locale: locale),
                completion: completion,
                submit: submit
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !email.isEmpty {
                Button {
                    email = ""
                    composing = false
                    editing = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(.secondaryLabel))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("acct.clearEmail")
                .accessibilityIdentifier("acct.clearEmail")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, email.isEmpty ? 16 : 4)
        .frame(height: 56)
        .background(AppTheme.ColorToken.groupedSurface, in: shape)
        .overlay {
            if failed {
                shape.strokeBorder(AppTheme.ColorToken.negative, lineWidth: 1.5)
            } else if editing {
                shape.strokeBorder(Color.primary, lineWidth: 1.5)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct AccountAccess: View {
    @Environment(AppModel.self) private var app
    let route: AccountRoute
    var mandatory = false

    static func cooldownMessage(_ retryAfter: String?, locale: Locale) -> String {
        guard let seconds = retryAfter.flatMap({ Int($0) }), seconds > 0 else {
            return L10n.string("acct.wait", locale: locale)
        }
        if seconds < 60 {
            return L10n.format("acct.waitSeconds %lld", locale: locale, Int64(seconds))
        }
        return L10n.format("acct.waitMinutes %lld", locale: locale, Int64((seconds - 1) / 60 + 1))
    }

    static func sendFailureMessage(for error: Error, locale: Locale) -> String {
        if let serverError = error as? VicuServerError {
            switch serverError {
            case .unauthenticatedSession:
                return L10n.API.sessionExpired(locale: locale)
            case .connectError(_, let code, _, let reason, let metadata):
                if reason == "VERIFICATION_COOLDOWN" || reason == "VERIFICATION_LOCKED" {
                    return cooldownMessage(metadata["retry_after"], locale: locale)
                }
                if serverError.isRateLimited {
                    return L10n.API.rateLimited(locale: locale)
                }
                if code == "invalid_argument" {
                    return L10n.string("acct.invalidEmail", locale: locale)
                }
                return L10n.string("acct.sendFailed", locale: locale)
            }
        }
        if let apiError = error as? APIClientError {
            switch apiError {
            case .transport(let urlError):
                return APIErrorDisplayMessage.message(for: urlError, locale: locale)
            case .requestFailed(let statusCode, _):
                switch statusCode {
                case 401: return L10n.API.sessionExpired(locale: locale)
                case 408: return L10n.API.timeout(locale: locale)
                case 429: return L10n.API.rateLimited(locale: locale)
                default: return L10n.string("acct.sendFailed", locale: locale)
                }
            default:
                return L10n.string("acct.sendFailed", locale: locale)
            }
        }
        if let urlError = error as? URLError {
            return APIErrorDisplayMessage.message(for: urlError, locale: locale)
        }
        return L10n.string("acct.sendFailed", locale: locale)
    }

    var body: some View {
        AccountAccessFlow(route: route, mandatory: mandatory, app: app)
    }
}

private struct AccountAccessFlow: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var step: AccountRoute
    @State private var history: [AccountRoute] = []
    @State private var email = ""
    @State private var code = ""
    @State private var lastChallenge: EmailChallenge?
    @State private var sendFailure: String?
    @State private var emailSubmitTrigger = 0
    @State private var suggestionPicks = 0
    @State private var entryHeight: CGFloat = 208
    @State private var entryTopInset: CGFloat
    @State private var editingEmail = false
    @State private var composingEmail = false
    @State private var editingCode = false
    @State private var lastSignInEmail: String
    private let mandatory: Bool

    init(route: AccountRoute, mandatory: Bool, app: AppModel) {
        self.app = app
        self.mandatory = mandatory
        _step = State(initialValue: route)
        _entryTopInset = State(initialValue: Self.isEmailEntry(route) ? 102 : 60)
        _lastSignInEmail = State(initialValue: app.services.configurationStore.value(for: AppConfigurationKeys.Auth.lastSignInEmail))
        if let pending = app.currentEmailChallenge {
            _email = State(initialValue: pending.address)
            _lastChallenge = State(initialValue: pending)
            if route == .signIn {
                if app.pendingEmailLink != nil { _history = State(initialValue: [.email, .verify]) }
            } else if route != .conflict {
                _history = State(initialValue: [.verify])
            }
        }
    }

    private var activeRoute: AccountRoute {
        history.last ?? step
    }

    private var detents: Set<PresentationDetent> {
        if step == .conflict { return [.height(344), .large] }
        if Self.isEmailEntry(activeRoute) { return [.height((entryHeight + entryTopInset).rounded(.up))] }
        return [.fraction(0.9)]
    }

    private static func isEmailEntry(_ route: AccountRoute) -> Bool {
        switch route {
        case .email, .linkEmail, .activation: true
        case .signIn, .verify, .conflict: false
        }
    }

    private var prefersChineseProviders: Bool {
        locale.language.languageCode?.identifier == "zh" || app.appLanguage.locale.language.languageCode?.identifier == "zh"
    }

    private var language: String { prefersChineseProviders ? "zh-CN" : "en" }
    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validEmail: Bool { EmailSuggestions.isValidAddress(email) }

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
        .onChange(of: app.emailChallenge?.id) { _, _ in
            if let pending = app.emailChallenge { lastChallenge = pending }
        }
        .onChange(of: app.vicuSession?.userID) { _, userID in
            if let lastChallenge, lastChallenge.owner != userID {
                self.lastChallenge = nil
                sendFailure = nil
                if history.last == .verify { history.removeLast() }
            }
        }
        .onChange(of: activeRoute) { old, new in
            if old == .verify { editingCode = false }
            if Self.isEmailEntry(old) {
                editingEmail = false
                composingEmail = false
                sendFailure = nil
            }
            if Self.isEmailEntry(new) {
                editingEmail = true
            } else if new == .verify, app.pendingEmailLink == nil {
                editingCode = true
            }
        }
        .onChange(of: history.count) { old, new in
            if new < old {
                code = ""
                app.pendingEmailLink = nil
            }
        }
        .onChange(of: app.pendingEmailLinkNonce) { _, _ in
            guard app.pendingEmailLink != nil else { return }
            routeToPendingVerificationIfNeeded()
        }
        .onDisappear {
            editingEmail = false
            editingCode = false
            app.pendingEmailLink = nil
        }
    }

    private func routeToPendingVerificationIfNeeded() {
        guard let pending = app.emailChallenge, activeRoute != .verify else { return }
        email = pending.address
        history = step == .signIn ? [.email, .verify] : [.verify]
    }

    private func page(_ route: AccountRoute) -> some View {
        let isEntry = Self.isEmailEntry(route)
        return VStack(spacing: isEntry ? 0 : 12) {
            if app.isCredentialBootstrapComplete {
                content(route)
            } else {
                VicuLoadingView()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: 460)
        .padding(.horizontal, isEntry ? AppTheme.Spacing.pageHorizontal : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isEntry ? .top : .center)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { inset in
            guard isEntry, activeRoute == route, inset > 0 else { return }
            let clamped = min(inset, 120)
            if abs(clamped - entryTopInset) > 0.5 { entryTopInset = clamped }
        }
        .background(AppTheme.ColorToken.pageBackground)
        .navigationTitle(title(for: route))
        .navigationBarBackButtonHidden(app.isOAuthAuthorizing)
        .toolbarTitleDisplayMode(isEntry && step == route ? .inlineLarge : .inline)
        .toolbar {
            if mandatory {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.VicuOAuth.logoutAction) { app.isConfirmingSignOut = true }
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
        case .email: "acct.emailEntry"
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
        case .email, .linkEmail, .activation:
            emailEntry(route)
        case .verify:
            if let pending = app.emailChallenge ?? lastChallenge { verification(pending) }
        case .conflict:
            Text("acct.conflict").multilineTextAlignment(.center)
            Button("acct.done") {
                if mandatory { self.step = .activation } else { dismiss() }
            }.frame(minHeight: 44)
        }
    }

    private var choices: some View {
        ViewThatFits(in: .vertical) {
            choicesLayout(markSize: 104, markBottom: 36, providersTop: 32, footerSpacer: 18, footerBottom: 12)
            choicesLayout(markSize: 44, markBottom: 12, providersTop: 14, footerSpacer: 8, footerBottom: 8)
            choicesLayout(markSize: 0, markBottom: 0, providersTop: 12, footerSpacer: 6, footerBottom: 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choicesLayout(
        markSize: CGFloat,
        markBottom: CGFloat,
        providersTop: CGFloat,
        footerSpacer: CGFloat,
        footerBottom: CGFloat
    ) -> some View {
        let hasEmail = app.authProviders.emailEnabled
        let hasProviders = !SignInProvider.available(for: app.authProviders).isEmpty
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if markSize > 0 {
                LoginBrandMark()
                    .frame(width: markSize, height: markSize)
                    .accessibilityHidden(true)
                    .padding(.bottom, markBottom)
            }
            if hasEmail {
                EmailLoginButton {
                    if app.currentEmailChallenge != nil {
                        routeToPendingVerificationIfNeeded()
                    } else {
                        move(to: .email)
                    }
                }
            }
            if hasProviders {
                ThirdPartyLoginRow(conflict: { move(to: .conflict) })
                    .padding(.top, hasEmail ? providersTop : 0)
            }
            Spacer(minLength: footerSpacer)
            Text("acct.noMerge")
                .font(AppTypography.caption)
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, footerBottom)
        }
    }

    private func emailEntry(_ route: AccountRoute) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                EmailAddressField(
                    email: $email,
                    editing: $editingEmail,
                    composing: $composingEmail,
                    completion: suggestions.completion,
                    failed: sendFailure != nil,
                    submit: submitEmail
                )
                ZStack(alignment: .leading) { emailAssist(route) }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.top, 8)
                AccountAction(
                    title: "acct.sendCode",
                    primary: true,
                    submitTrigger: emailSubmitTrigger,
                    resetTrigger: address,
                    cancelOnReset: true,
                    cancelsOnDisappear: true,
                    onBegin: { sendFailure = nil },
                    inlineRetryTitle: "acct.resendEmail",
                    inlineErrorMessage: { AccountAccess.sendFailureMessage(for: $0, locale: locale) },
                    onFailure: { _, message in
                        sendFailure = message
                        AccessibilityNotification.Announcement(message).post()
                    }
                ) {
                    let requestedAddress = address
                    if let pending = app.currentEmailChallenge,
                       pending.address.caseInsensitiveCompare(requestedAddress) == .orderedSame,
                       pending.resendSeconds(at: app.services.sessionCoordinator.signer.clock.serverNow()) > 0 {
                        move(to: .verify)
                        return
                    }
                    try await send(to: requestedAddress)
                    guard !Task.isCancelled, address == requestedAddress else { throw CancellationError() }
                    move(to: .verify)
                }
                .disabled(!validEmail)
                .accessibilityIdentifier("acct.emailContinue")
                .padding(.top, 16)
            }
            .padding(.top, 12)
            .padding(.bottom, 20)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                guard activeRoute == route, height > 0 else { return }
                if abs(height - entryHeight) > 0.5 { entryHeight = height }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: address) { _, _ in sendFailure = nil }
        .appFeedback(.selection, trigger: suggestionPicks)
        .task(id: activeRoute == route) {
            if activeRoute == route { editingEmail = true }
        }
    }

    private var suggestions: EmailSuggestions {
        guard !composingEmail else {
            return EmailSuggestions("", prefersChineseProviders: prefersChineseProviders)
        }
        return EmailSuggestions(email, prefersChineseProviders: prefersChineseProviders)
    }

    @ViewBuilder private func emailAssist(_ route: AccountRoute) -> some View {
        let suggestions = suggestions
        if let sendFailure {
            Text(verbatim: sendFailure)
                .font(AppTypography.rowMeta)
                .foregroundStyle(AppTheme.ColorToken.negative)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("acct.emailError")
        } else if email.isEmpty, route == .email, !lastSignInEmail.isEmpty {
            suggestionButton(Text("acct.lastUsed \(lastSignInEmail)"), address: lastSignInEmail)
        } else if let correction = suggestions.correction {
            let corrected = EmailSuggestions.replacingDomain(of: email, with: correction)
            suggestionButton(Text("acct.correctTo \(corrected)"), address: corrected)
        } else if !suggestions.shortcuts.isEmpty {
            HStack(spacing: 8) {
                ForEach(suggestions.shortcuts, id: \.domain) { provider in
                    suggestionButton(Text(verbatim: provider.name),
                                     address: EmailSuggestions.replacingDomain(of: email, with: provider.domain),
                                     fills: true)
                }
            }
        } else if !suggestions.matches.isEmpty {
            ViewThatFits(in: .horizontal) {
                matchRow(Array(suggestions.matches.prefix(3)), truncates: false)
                if suggestions.matches.count > 2 {
                    matchRow(Array(suggestions.matches.prefix(2)), truncates: false)
                }
                if suggestions.matches.count > 1 {
                    matchRow(Array(suggestions.matches.prefix(1)), truncates: true)
                } else {
                    matchRow(suggestions.matches, truncates: true)
                }
            }
        }
    }

    private func matchRow(_ domains: [String], truncates: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(domains, id: \.self) { domain in
                suggestionButton(
                    Text(verbatim: "@" + domain),
                    address: EmailSuggestions.replacingDomain(of: email, with: domain),
                    truncates: truncates
                )
            }
        }
    }

    private func suggestionButton(_ title: Text, address: String, fills: Bool = false, truncates: Bool = true) -> some View {
        Button {
            email = address
            composingEmail = false
            editingEmail = true
            suggestionPicks += 1
        } label: {
            title
                .font(AppTypography.rowMeta)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(fills ? 0.72 : (truncates ? 0.8 : 1))
                .fixedSize(horizontal: !fills && !truncates, vertical: false)
                .padding(.horizontal, fills ? 4 : 10)
                .frame(maxWidth: fills ? .infinity : nil)
                .frame(height: 36)
                .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .accessibilityLabel(fills ? Text(verbatim: address) : title)
    }

    private func submitEmail() {
        guard !composingEmail else { return }
        let completion = suggestions.completion
        if !completion.isEmpty {
            email += completion
        } else if validEmail, !app.isOAuthAuthorizing {
            emailSubmitTrigger += 1
        }
    }

    private func verification(_ pending: EmailChallenge) -> some View {
        let linking = app.vicuSession?.accountType == .registered
        let link = app.pendingEmailLink
        return VStack(spacing: 12) {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 8) {
                    Image(systemName: "envelope.open")
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                    Text("acct.sent").font(AppTypography.rowMeta).foregroundStyle(Color(.secondaryLabel))
                    Text(verbatim: pending.address).font(AppTypography.rowValue).lineLimit(1).truncationMode(.middle)
                    Text(linking ? "acct.linkInstructions" : "acct.signInInstructions")
                        .font(AppTypography.rowMeta).multilineTextAlignment(.center).foregroundStyle(Color(.secondaryLabel))
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
                Text(verbatim: pending.address).font(AppTypography.rowMeta).lineLimit(1).truncationMode(.middle)
                Color.clear.frame(height: 0)
            }
            EmailCodeField(code: $code, isLocked: app.isOAuthAuthorizing, focused: $editingCode)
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
                resetTrigger: pending.id + code,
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
                if !linking {
                    lastSignInEmail = pending.address
                    app.services.configurationStore.setValue(pending.address, for: AppConfigurationKeys.Auth.lastSignInEmail)
                }
                if previous?.ready == true {
                    await app.applyRefreshedSession(result, loginReplaced: true)
                    dismiss()
                } else {
                    await app.applyAuthenticatedSession(result, environment: app.environment, previousSession: previous)
                    if result.ready, app.vicuSession?.userID == result.userID { AppFeedback.play(.authenticated) }
                }
            }
            .disabled(link == nil && code.count != 6)
            .layoutPriority(1)
            .accessibilityIdentifier("acct.verifyCode")
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let seconds = pending.resendSeconds(at: app.services.sessionCoordinator.signer.clock.serverNow())
                if seconds > 0 {
                    Text("acct.resendIn \(seconds)").monospacedDigit().foregroundStyle(Color(.secondaryLabel)).frame(height: 52)
                } else {
                    AccountAction(title: "acct.resend") { try await send(to: pending.address) }
                }
            }
            .font(AppTypography.rowMeta)
        }
        .geometryGroup()
        .task(id: pending.id) {
            if app.pendingEmailLink == nil {
                editingCode = true
            }
        }
    }

    private func send(to address: String) async throws {
        let owner = app.vicuSession?.userID
        let response = try await app.services.account.requestEmailCode(address: address, language: language, continuing: owner)
        guard !Task.isCancelled, app.vicuSession?.userID == owner else { throw CancellationError() }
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
