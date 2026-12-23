import ActivityKit
import SwiftUI
import UIKit
import UserNotifications

struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.scenePhase) private var scenePhase
    @State private var notificationAuthStatus: UNAuthorizationStatus = .authorized
    @State private var showsPermissionAlert = false
    @State private var liveActivitiesAvailable = true

    var body: some View {
        @Bindable var app = app

        BasicLayout(L10n.NotificationSettings.title, titleDisplayMode: .inline, style: .form) {
            Section {
                Toggle(isOn: $app.notificationPreferences.isEnabled) {
                    AppSettingsRow(
                        title: L10n.NotificationSettings.allowNotifications,
                        systemImage: AppIcon.Settings.notifications,
                        badgeColor: .red
                    )
                }

                Toggle(isOn: $app.notificationPreferences.tradeOrderSubmittedNotificationsEnabled) {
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
                NavigationLink {
                    NotificationPreviewView()
                } label: {
                    Text(L10n.NotificationSettings.preview)
                }
                #endif
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.NotificationSettings.footer)

                    if notificationAuthStatus == .denied {
                        VStack(alignment: .leading, spacing: 6) {
                            Label {
                                Text(L10n.NotificationSettings.permissionDenied)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill")
                            }
                            .foregroundStyle(AppTheme.ColorToken.warning)

                            Button(
                                L10n.AssetPositionShare.openSettings(locale: app.appLanguage.locale),
                                action: openSystemSettings
                            )
                            .frame(minHeight: 44)
                            .font(.footnote.weight(.semibold))
                            .tint(AppTheme.ColorToken.brandText)
                        }
                    }
                }
            }

            Section {
                Toggle(isOn: $app.liveActivitySettings.isEnabled) {
                    AppSettingsRow(
                        title: L10n.LiveActivity.settingsEnabled,
                        systemImage: "lock.rectangle.stack.fill",
                        badgeColor: .indigo
                    )
                }

                Toggle(isOn: $app.liveActivitySettings.orderCardEnabled) {
                    AppSettingsRow(
                        title: L10n.LiveActivity.settingsOrderCard,
                        systemImage: "list.bullet.rectangle",
                        badgeColor: .blue
                    )
                }
                .disabled(!app.liveActivitySettings.isEnabled)
                .opacity(app.liveActivitySettings.isEnabled ? 1 : 0.55)

                Toggle(isOn: $app.liveActivitySettings.sessionCardEnabled) {
                    AppSettingsRow(
                        title: L10n.LiveActivity.settingsSessionCard,
                        systemImage: "clock.badge.checkmark",
                        badgeColor: .teal
                    )
                }
                .disabled(!app.liveActivitySettings.isEnabled)
                .opacity(app.liveActivitySettings.isEnabled ? 1 : 0.55)

                #if DEBUG
                NavigationLink {
                    LiveActivityPreviewView()
                } label: {
                    Text(L10n.LiveActivity.settingsPreview)
                }
                #endif
            } header: {
                Text(L10n.LiveActivity.settingsTitle)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.LiveActivity.settingsFooter)

                    if !liveActivitiesAvailable {
                        Label {
                            Text(L10n.LiveActivity.settingsSystemDisabled)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .foregroundStyle(AppTheme.ColorToken.warning)
                    }
                }
            }
        }
        .tint(.green)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await refreshPermissions()
        }
        .task {
            await app.pushAlerts.load()
        }
        .onDisappear {
            app.pushAlerts.abandonEnabling()
        }
        .sensoryFeedback(.selection, trigger: app.pushAlerts.preferences)
        .alert(L10n.NotificationSettings.signalAlertsPermissionTitle, isPresented: $showsPermissionAlert) {
            Button(L10n.AssetPositionShare.openSettings(locale: app.appLanguage.locale), action: openSystemSettings)
            Button("acct.cancel", role: .cancel) {
                app.pushAlerts.abandonEnabling()
            }
        }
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
                badgeColor: .green
            )
        }
        .disabled(!isAllowed || alerts.isUpdating)
        .opacity(isAllowed ? 1 : 0.55)
        .accessibilityIdentifier("notifications.signalAlerts")

        if alerts.isActive(.signals) {
            Toggle(isOn: Binding(get: { alerts.preferences.shortSignals }, set: setShortSignals)) {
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
        Task {
            do {
                let change = try await app.pushAlerts.setEnabled(isEnabled, for: alert)
                showsPermissionAlert = change == .needsSystemSettings
            } catch {
                toastCenter.showError(error, locale: app.appLanguage.locale)
            }
            await refreshPermissions()
        }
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

    private func refreshPermissions() async {
        notificationAuthStatus = await app.services.appNotifier.authorizationStatus()
        liveActivitiesAvailable = ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private func openSystemSettings() {
        if let settingsURL = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(settingsURL)
        }
    }
}

#Preview {
    NavigationStack {
        NotificationSettingsView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
