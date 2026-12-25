import Observation
import UIKit

enum AppPermissionOutcome: Equatable, Sendable {
    case granted
    case declined
    case blocked
    case restricted
}

@MainActor
@Observable
final class AppPermissionCenter {
    private var statuses: [AppPermission.ID: AppPermissionStatus] = [:]
    private var activeRequests: Set<AppPermission.ID> = []
    private var dismissedReminders: [String]

    @ObservationIgnored private var refreshID = 0
    @ObservationIgnored private var appliedRefresh: [AppPermission.ID: Int] = [:]
    @ObservationIgnored private var tracked: [AppPermission.ID: AppPermission] = [:]
    @ObservationIgnored private let services: AppServices

    init(services: AppServices) {
        self.services = services
        dismissedReminders = services.configurationStore.value(for: AppConfigurationKeys.Permissions.dismissedReminders)
    }

    func status(of permission: AppPermission) -> AppPermissionStatus? {
        statuses[permission.id] ?? permission.syncStatus?()
    }

    func isRequesting(_ permission: AppPermission) -> Bool {
        activeRequests.contains(permission.id)
    }

    func isGranted(_ permission: AppPermission) -> Bool {
        status(of: permission) == .granted
    }

    func isDenied(_ permission: AppPermission) -> Bool {
        status(of: permission) == .denied || isMuted(permission)
    }

    func isMuted(_ permission: AppPermission) -> Bool {
        status(of: permission) == .muted
    }

    func ensureTracked(_ permission: AppPermission) {
        guard tracked[permission.id] == nil else { return }
        tracked[permission.id] = permission
        if statuses[permission.id] == nil {
            Task { @MainActor [weak self] in
                _ = await self?.refresh(permission)
            }
        }
    }

    @discardableResult
    func refresh(_ permission: AppPermission) async -> AppPermissionStatus {
        tracked[permission.id] = permission
        refreshID += 1
        let requestID = refreshID
        let status = await permission.status(services)
        if let applied = appliedRefresh[permission.id], applied > requestID, let latest = statuses[permission.id] {
            return latest
        }
        appliedRefresh[permission.id] = requestID
        if statuses[permission.id] != status {
            statuses[permission.id] = status
        }
        if status == .granted {
            restoreReminders(for: permission)
        }
        return status
    }

    func refreshTracked(excluding excluded: AppPermission? = nil) async {
        let permissions = Array(tracked.values)
        for permission in permissions where permission.id != excluded?.id {
            await refresh(permission)
        }
    }

    @discardableResult
    func request(_ permission: AppPermission) async -> AppPermissionOutcome {
        switch await refresh(permission) {
        case .granted:
            return .granted
        case .denied, .muted:
            return .blocked
        case .restricted:
            return .restricted
        case .notDetermined:
            guard let request = permission.request else { return .blocked }
            guard activeRequests.insert(permission.id).inserted else { return .declined }
            defer { activeRequests.remove(permission.id) }
            await request(services)
            return await refresh(permission) == .granted ? .granted : .declined
        }
    }

    func openSettings(for permission: AppPermission) {
        guard let url = URL(string: permission.settingsPage.urlString) else { return }
        UIApplication.shared.open(url)
    }

    func showsReminder(for permission: AppPermission, context: String?) -> Bool {
        guard isDenied(permission) else { return false }
        guard let context else { return true }
        return !dismissedReminders.contains(Self.reminderID(permission, context))
    }

    func dismissReminder(for permission: AppPermission, context: String) {
        let id = Self.reminderID(permission, context)
        guard !dismissedReminders.contains(id) else { return }
        dismissedReminders.append(id)
        saveDismissedReminders()
    }

    func restoreReminder(for permission: AppPermission, context: String) {
        let id = Self.reminderID(permission, context)
        guard let index = dismissedReminders.firstIndex(of: id) else { return }
        dismissedReminders.remove(at: index)
        saveDismissedReminders()
    }

    private func restoreReminders(for permission: AppPermission) {
        let prefix = Self.reminderID(permission, "")
        guard dismissedReminders.contains(where: { $0.hasPrefix(prefix) }) else { return }
        dismissedReminders.removeAll { $0.hasPrefix(prefix) }
        saveDismissedReminders()
    }

    private func saveDismissedReminders() {
        services.configurationStore.setValue(dismissedReminders, for: AppConfigurationKeys.Permissions.dismissedReminders)
    }

    private static func reminderID(_ permission: AppPermission, _ context: String) -> String {
        "\(permission.id).\(context)"
    }
}
