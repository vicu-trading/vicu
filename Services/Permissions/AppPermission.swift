import ActivityKit
import Photos
import SwiftUI
import UIKit
import UserNotifications

enum AppPermissionStatus: Equatable, Sendable {
    case notDetermined
    case granted
    case denied
    case restricted
}

@MainActor
struct AppPermission: Identifiable {
    enum SettingsPage {
        case app
        case notifications

        var urlString: String {
            switch self {
            case .app: UIApplication.openSettingsURLString
            case .notifications: UIApplication.openNotificationSettingsURLString
            }
        }
    }

    struct SettingsRow {
        enum Control {
            case toggle
            case value(LocalizedStringKey)
        }

        let title: LocalizedStringKey
        let systemImage: String
        let color: Color
        let control: Control
    }

    nonisolated let id: String
    let offTitle: LocalizedStringKey
    let offSystemImage: String
    let settingsPage: SettingsPage
    let settingsRow: SettingsRow
    let syncStatus: (@MainActor () -> AppPermissionStatus)?
    let status: @MainActor (AppServices) async -> AppPermissionStatus
    let request: (@MainActor (AppServices) async -> Void)?

    init(
        id: String,
        offTitle: LocalizedStringKey,
        offSystemImage: String,
        settingsPage: SettingsPage,
        settingsRow: SettingsRow,
        syncStatus: (@MainActor () -> AppPermissionStatus)? = nil,
        status: @escaping @MainActor (AppServices) async -> AppPermissionStatus,
        request: (@MainActor (AppServices) async -> Void)?
    ) {
        self.id = id
        self.offTitle = offTitle
        self.offSystemImage = offSystemImage
        self.settingsPage = settingsPage
        self.settingsRow = settingsRow
        self.syncStatus = syncStatus
        self.status = status
        self.request = request
    }
}

extension AppPermission {
    static var notifications: AppPermission {
        AppPermission(
            id: "notifications",
            offTitle: L10n.Permissions.notificationsOff,
            offSystemImage: "bell.slash",
            settingsPage: .notifications,
            settingsRow: SettingsRow(
                title: L10n.NotificationSettings.allowNotifications,
                systemImage: AppIcon.Settings.notifications,
                color: .red,
                control: .toggle
            ),
            status: { AppPermissionStatus(await $0.appNotifier.authorizationStatus()) },
            request: { _ = await $0.appNotifier.requestAuthorization() }
        )
    }

    static var photos: AppPermission {
        let current: @MainActor () -> AppPermissionStatus = {
            AppPermissionStatus(PHPhotoLibrary.authorizationStatus(for: .addOnly))
        }
        return AppPermission(
            id: "photos",
            offTitle: L10n.Permissions.photosOff,
            offSystemImage: "photo.badge.exclamationmark",
            settingsPage: .app,
            settingsRow: SettingsRow(
                title: L10n.Permissions.photosSetting,
                systemImage: "photo.fill",
                color: .blue,
                control: .value(L10n.Permissions.photosAddOnly)
            ),
            syncStatus: current,
            status: { _ in current() },
            request: { _ in _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
        )
    }

    static var liveActivities: AppPermission {
        let current: @MainActor () -> AppPermissionStatus = {
            ActivityAuthorizationInfo().areActivitiesEnabled ? .granted : .denied
        }
        return AppPermission(
            id: "liveActivities",
            offTitle: L10n.Permissions.liveActivitiesOff,
            offSystemImage: "lock.slash",
            settingsPage: .app,
            settingsRow: SettingsRow(
                title: L10n.Permissions.liveActivitiesSetting,
                systemImage: "clock.badge.fill",
                color: .blue,
                control: .toggle
            ),
            syncStatus: current,
            status: { _ in current() },
            request: nil
        )
    }
}

private extension AppPermissionStatus {
    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional, .ephemeral: self = .granted
        case .notDetermined: self = .notDetermined
        default: self = .denied
        }
    }

    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized, .limited: self = .granted
        case .notDetermined: self = .notDetermined
        case .restricted: self = .restricted
        default: self = .denied
        }
    }
}
