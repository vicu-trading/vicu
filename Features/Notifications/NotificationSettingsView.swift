import SwiftUI

struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @State private var blockedPermission: AppPermissionGate?

    var body: some View {
        @Bindable var app = app

        BasicLayout(L10n.NotificationSettings.title, titleDisplayMode: .inline, style: .form) {
            AppPermissionReminder(.notifications)

            Section {
                Toggle(isOn: notificationToggle($app.notificationPreferences.isEnabled)) {
                    AppSettingsRow(
                        title: L10n.NotificationSettings.allowNotifications,
                        systemImage: AppIcon.Settings.notifications,
                        badgeColor: .red
                    )
                }
                .disabled(app.pushAlerts.isUpdating)

                Toggle(isOn: notificationToggle($app.notificationPreferences.tradeOrderSubmittedNotificationsEnabled)) {
                    AppSettingsRow(
                        title: L10n.NotificationSettings.tradeOrderSubmitted,
                        systemImage: AppIcon.Settings.tradeNotifications,
                        badgeColor: .blue
                    )
                }
                .disabled(!app.notificationPreferences.isEnabled)
                .opacity(app.notificationPreferences.isEnabled ? 1 : 0.55)

                if app.vicuSession?.ready == true {
                    orderUpdatesRow
                    signalAlertRows
                }

                #if DEBUG
                NavigationLink(value: MoreRoute.notificationPreview) {
                    Text(L10n.NotificationSettings.preview)
                }
                #endif
            }

            Section {
                Toggle(isOn: liveActivityToggle($app.liveActivitySettings.isEnabled)) {
                    AppSettingsRow(
                        title: L10n.LiveActivity.settingsEnabled,
                        systemImage: "lock.rectangle.stack.fill",
                        badgeColor: .indigo
                    )
                }

                Toggle(isOn: liveActivityToggle($app.liveActivitySettings.orderCardEnabled)) {
                    AppSettingsRow(
                        title: L10n.LiveActivity.settingsOrderCard,
                        systemImage: "list.bullet.rectangle",
                        badgeColor: .blue
                    )
                }
                .disabled(!app.liveActivitySettings.isEnabled)
                .opacity(app.liveActivitySettings.isEnabled ? 1 : 0.55)

                Toggle(isOn: liveActivityToggle($app.liveActivitySettings.sessionCardEnabled)) {
                    AppSettingsRow(
                        title: L10n.LiveActivity.settingsSessionCard,
                        systemImage: "clock.badge.checkmark",
                        badgeColor: .teal
                    )
                }
                .disabled(!app.liveActivitySettings.isEnabled)
                .opacity(app.liveActivitySettings.isEnabled ? 1 : 0.55)

                #if DEBUG
                NavigationLink(value: MoreRoute.liveActivityPreview) {
                    Text(L10n.LiveActivity.settingsPreview)
                }
                #endif
            } header: {
                Text(L10n.LiveActivity.settingsTitle)
            }
        }
        .tint(.green)
        .task {
            await app.permissions.refresh(.liveActivities)
            await app.pushAlerts.load()
        }
        .onChange(of: app.pushAlerts.sessionGeneration) { blockedPermission = nil }
        .onChange(of: app.pushAlerts.isAuthorized) { app.pushAlerts.syncDevice() }
        .permissionSheet($blockedPermission)
    }

    private func notificationToggle(_ isOn: Binding<Bool>) -> Binding<Bool> {
        isOn.requiring(
            .notifications,
            in: app.permissions,
            blocked: $blockedPermission
        )
    }

    private func liveActivityToggle(_ isOn: Binding<Bool>) -> Binding<Bool> {
        isOn.requiring(.liveActivities, in: app.permissions, blocked: $blockedPermission)
    }

    private var orderUpdatesRow: some View {
        let alerts = app.pushAlerts
        let isAllowed = app.notificationPreferences.isEnabled

        return Toggle(isOn: Binding(get: { alerts.isActive(.orderUpdates) }, set: { setAlert(.orderUpdates, isEnabled: $0) })) {
            AppSettingsRow(
                title: L10n.NotificationSettings.tradeOrderStatus,
                systemImage: "checkmark.circle.fill",
                badgeColor: .indigo
            )
        }
        .disabled(!isAllowed || alerts.isUpdating)
        .opacity(isAllowed ? 1 : 0.55)
        .accessibilityIdentifier("notifications.orderUpdates")
    }

    @ViewBuilder
    private var signalAlertRows: some View {
        let alerts = app.pushAlerts
        let isAllowed = app.notificationPreferences.isEnabled

        Toggle(isOn: Binding(get: { alerts.isActive(.signals) }, set: { setAlert(.signals, isEnabled: $0) })) {
            AppSettingsRow(
                title: L10n.NotificationSettings.signalAlerts,
                systemImage: AppIcon.Settings.signalMarkers,
                badgeColor: .teal
            )
        }
        .disabled(!isAllowed || alerts.isUpdating)
        .opacity(isAllowed ? 1 : 0.55)
        .accessibilityIdentifier("notifications.signalAlerts")

        if alerts.isActive(.signals) {
            Toggle(isOn: Binding(get: { alerts.displayedPreferences.shortSignals }, set: setShortSignals)) {
                AppSettingsRow(
                    title: L10n.NotificationSettings.signalAlertsShort,
                    systemImage: "bolt.fill",
                    badgeColor: .orange
                )
            }
            .disabled(!isAllowed || alerts.isUpdating)
            .opacity(isAllowed ? 1 : 0.55)
        }
    }

    private func setAlert(_ alert: PushAlert, isEnabled: Bool) {
        app.changePushAlert(alert, isEnabled: isEnabled, blocked: $blockedPermission, toastCenter: toastCenter)
    }

    private func setShortSignals(_ includesShortSignals: Bool) {
        Task {
            do {
                try await app.pushAlerts.setIncludesShortSignals(includesShortSignals)
            } catch {
                toastCenter.showError(error, locale: app.appLanguage.locale)
            }
        }
    }
}

extension AppModel {
    func changePushAlert(
        _ alert: PushAlert,
        isEnabled: Bool,
        blocked: Binding<AppPermissionGate?>,
        toastCenter: AppToastCenter
    ) {
        let session = pushAlerts.sessionGeneration
        Task {
            guard session == pushAlerts.sessionGeneration else { return }
            do {
                let change = isEnabled
                    ? try await pushAlerts.turnOn(alert)
                    : try await pushAlerts.setEnabled(false, for: alert)
                guard change == .needsSystemSettings, session == pushAlerts.sessionGeneration else { return }
                blocked.wrappedValue = AppPermissionGate(.notifications) {
                    guard session == self.pushAlerts.sessionGeneration else { return }
                    self.changePushAlert(alert, isEnabled: true, blocked: blocked, toastCenter: toastCenter)
                }
            } catch {
                toastCenter.showError(error, locale: appLanguage.locale)
            }
        }
    }
}

#if DEBUG
#Preview {
    let app = AppModel()
    NavigationStack {
        NotificationSettingsView()
            .navigationDestination(for: MoreRoute.self) { route in
                switch route {
                case .notificationPreview: NotificationPreviewView()
                case .liveActivityPreview: LiveActivityPreviewView()
                default: EmptyView()
                }
            }
    }
    .environment(app)
    .environment(app.permissions)
    .environment(AppToastCenter())
}
#endif
