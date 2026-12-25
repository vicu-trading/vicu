import SwiftUI

struct TradeConfirmation<Snapshot: Identifiable, Review: View>: ViewModifier where Snapshot.ID == UUID {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @Binding var confirmation: Snapshot?
    let submit: @MainActor (Snapshot) async -> TradeSubmitResult
    let onSubmitted: (AlpacaOrder) -> Void
    let review: (Snapshot, Bool, @escaping () async -> Void) -> Review

    @State private var tradeID = UUID()
    @State private var result: TradeSubmitResult?
    @State private var submitting = false
    @State private var promptStatus: AppPermissionStatus?
    @State private var scope: String?
    @State private var session = 0

    func body(content: Content) -> some View {
        content
            .disabled(result != nil)
            .onAppear { app.pushAlerts.reviewingOrderID = tradeID }
            .onDisappear {
                if app.pushAlerts.reviewingOrderID == tradeID { app.pushAlerts.reviewingOrderID = nil }
            }
            .onChange(of: confirmation?.id) {
                guard confirmation != nil else { return }
                session = app.pushAlerts.sessionGeneration
                scope = app.activeAccountContext?.cacheScopeID
            }
            .onChange(of: app.pushAlerts.sessionGeneration) { confirmation = nil }
            .sheet(item: $confirmation, onDismiss: finish) { snapshot in
                if let promptStatus {
                    OrderUpdatesPrompt(status: promptStatus, session: session)
                        .overlay { AppToastOverlay() }
                } else {
                    review(snapshot, submitting) { await placeOrder(snapshot) }
                }
            }
    }

    private var isCurrent: Bool {
        session == app.pushAlerts.sessionGeneration && !app.isSigningOut
            && scope != nil && scope == app.activeAccountContext?.cacheScopeID
    }

    private func placeOrder(_ snapshot: Snapshot) async {
        guard !submitting, confirmation?.id == snapshot.id, isCurrent else { return }
        AppFeedback.play(.confirm)
        submitting = true
        let response = await submit(snapshot)
        guard confirmation?.id == snapshot.id, isCurrent else { return }
        result = response
        if case .success = response, UIApplication.shared.applicationState == .active,
           let status = await app.pushAlerts.orderUpdatesPromptStatus() {
            guard confirmation?.id == snapshot.id, isCurrent else { return }
            if UIApplication.shared.applicationState == .active {
                promptStatus = status
                toastCenter.show(L10n.Trade.orderSubmitted(locale: locale))
                return
            }
        }
        confirmation = nil
    }

    private func finish() {
        defer {
            result = nil
            submitting = false
            promptStatus = nil
        }
        guard isCurrent, let result else { return }
        switch result {
        case .success(let order):
            if promptStatus == nil { toastCenter.show(L10n.Trade.orderSubmitted(locale: locale)) }
            onSubmitted(order)
        case .failure(let message):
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
