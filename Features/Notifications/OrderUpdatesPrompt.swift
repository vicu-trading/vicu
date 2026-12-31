import SwiftUI

@MainActor
@Observable
final class TradeReviewState<Snapshot: Identifiable> {
    var snapshot: Snapshot?
    let tradeID = UUID()
    var result: TradeSubmitResult?
    private(set) var unconfirmed: [UnconfirmedSubmission<Snapshot>] = []
    var submitting = false
    var promptStatus: AppPermissionStatus?
    var scope: String?
    var session = 0

    func present(
        _ candidate: @autoclosure () -> Snapshot,
        scope: String?,
        session: Int,
        matches: (Snapshot) -> Bool
    ) {
        if self.scope != scope || self.session != session {
            unconfirmed = []
        }
        self.scope = scope
        self.session = session
        if let previous = unconfirmed.last(where: { matches($0.snapshot) }) {
            snapshot = previous.snapshot
        } else {
            snapshot = candidate()
        }
    }

    func record(_ response: TradeSubmitResult, for snapshot: Snapshot, startedAt: ContinuousClock.Instant) {
        switch response {
        case .success, .rejected:
            unconfirmed.removeAll { $0.snapshot.id == snapshot.id }
        case .uncertain:
            unconfirmed.removeAll { $0.snapshot.id == snapshot.id }
            unconfirmed.append(UnconfirmedSubmission(snapshot: snapshot, startedAt: startedAt))
        case .failure:
            break
        }
    }

    func unconfirmed(for snapshot: Snapshot) -> UnconfirmedSubmission<Snapshot>? {
        unconfirmed.first { $0.snapshot.id == snapshot.id }
    }
}

struct TradeConfirmation<Snapshot: Identifiable, Review: View>: ViewModifier where Snapshot.ID == UUID {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @Bindable var state: TradeReviewState<Snapshot>
    let submit: @MainActor (Snapshot) async -> TradeSubmitResult
    let onSubmitted: (AlpacaOrder) -> Void
    let review: (Snapshot, Bool, @escaping () async -> Void) -> Review

    func body(content: Content) -> some View {
        VerticalBarReader { edge in
            content
                .disabled(state.result != nil)
                .onAppear { app.pushAlerts.reviewingOrderID = state.tradeID }
                .onDisappear {
                    if app.pushAlerts.reviewingOrderID == state.tradeID { app.pushAlerts.reviewingOrderID = nil }
                }
                .onChange(of: app.activeAccountContext?.cacheScopeID) { state.snapshot = nil }
                .onChange(of: app.pushAlerts.sessionGeneration) { state.snapshot = nil }
                .sheet(item: $state.snapshot, onDismiss: finish) { snapshot in
                    if let status = state.promptStatus {
                        OrderUpdatesPrompt(status: status, session: state.session)
                            .overlay { AppToastOverlay() }
                    } else {
                        review(snapshot, state.submitting) { await placeOrder(snapshot) }
                            .environment(\.presentingToolbarEdge, edge)
                            .overlay { AppToastOverlay() }
                    }
                }
        }
    }

    private var isCurrent: Bool {
        state.session == app.pushAlerts.sessionGeneration && !app.isSigningOut
            && state.scope != nil && state.scope == app.activeAccountContext?.cacheScopeID
    }

    private func placeOrder(_ snapshot: Snapshot) async {
        guard !state.submitting, state.snapshot?.id == snapshot.id, isCurrent else { return }
        let retry = state.unconfirmed(for: snapshot)
        guard retry?.mayRetry() != false else {
            AppFeedback.play(.warning)
            toastCenter.showErrorMessage(L10n.string("trade.confirm.retry_unavailable", locale: locale))
            return
        }
        AppFeedback.play(.confirm)
        state.submitting = true
        let startedAt = retry?.startedAt ?? .now
        let response = await submit(snapshot)
        guard state.snapshot?.id == snapshot.id, isCurrent else { return }
        state.record(response, for: snapshot, startedAt: startedAt)
        if case .uncertain(let message) = response {
            state.submitting = false
            toastCenter.showErrorMessage(message)
            return
        }
        state.result = response
        if case .success = response, UIApplication.shared.applicationState == .active,
           let status = await app.pushAlerts.orderUpdatesPromptStatus() {
            guard state.snapshot?.id == snapshot.id, isCurrent else { return }
            if UIApplication.shared.applicationState == .active {
                state.promptStatus = status
                toastCenter.show(L10n.Trade.orderSubmitted(locale: locale))
                return
            }
        }
        state.snapshot = nil
    }

    private func finish() {
        guard state.snapshot == nil else { return }
        defer {
            state.result = nil
            state.submitting = false
            state.promptStatus = nil
        }
        guard isCurrent, let outcome = state.result else { return }
        switch outcome {
        case .success(let order):
            if state.promptStatus == nil { toastCenter.show(L10n.Trade.orderSubmitted(locale: locale)) }
            onSubmitted(order)
        case .failure(let message), .rejected(let message), .uncertain(let message):
            toastCenter.showErrorMessage(message)
        }
    }
}

private struct OrderUpdatesPrompt: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var usesSettingsGuide: Bool
    @State private var openedSettings = false
    @State private var isTurningOn = false
    let session: Int

    init(status: AppPermissionStatus, session: Int) {
        self.session = session
        _usesSettingsGuide = State(initialValue: status == .denied || status == .muted)
    }

    var body: some View {
        Group {
            if usesSettingsGuide {
                AppPermissionSheet(
                    permission: .notifications,
                    title: L10n.Permissions.orderUpdatesOff,
                    dismissOnGrant: false,
                    onOpenSettings: { openedSettings = true }
                ) {
                    usesSettingsGuide = false
                    if openedSettings { Task { await turnOn() } }
                }
            } else {
                turnOnSheet
            }
        }
        .onAppear { app.pushAlerts.markOrderUpdatesPromptShown(session: session) }
        .onChange(of: app.permissions.isDenied(.notifications)) { _, denied in
            if denied && !isTurningOn { usesSettingsGuide = true }
        }
    }

    private var turnOnSheet: some View {
        AppActionSheetContainer(
            title: L10n.Permissions.orderUpdatesOff,
            isSubmitting: isTurningOn,
            minHeight: 200,
            fallbackHeight: 260,
            allowsLargeDetent: dynamicTypeSize.isAccessibilitySize
        ) {
            VStack(spacing: 20) {
                SampleNotification(title: L10n.NotificationSettings.tradeOrderStatus, detailWidth: 148, delay: .milliseconds(250))
                    .accessibilityHidden(true)
                AppSheetActionButton(
                    title: L10n.Permissions.turnOn,
                    isEnabled: !app.pushAlerts.isUpdating || isTurningOn,
                    isSubmitting: isTurningOn,
                    wrapsTitle: dynamicTypeSize.isAccessibilitySize,
                    action: turnOn
                )
                .accessibilityIdentifier("notifications.orderUpdatesPrompt.turnOn")
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }

    private func turnOn() async {
        guard !isTurningOn, session == app.pushAlerts.sessionGeneration else { return }
        isTurningOn = true
        defer { isTurningOn = false }
        do {
            switch try await app.pushAlerts.turnOn(.orderUpdates) {
            case .applied, .declined: dismiss()
            case .needsSystemSettings: usesSettingsGuide = true
            case .unavailable: break
            }
        } catch {
            toastCenter.showError(error, locale: app.appLanguage.locale)
        }
    }
}
