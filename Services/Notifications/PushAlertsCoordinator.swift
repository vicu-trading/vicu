import Foundation
import Observation

enum PushAlert: Sendable {
    case signals
    case orderUpdates
}

struct PushAlertUpdate: Equatable, Sendable {
    var signals: Bool?
    var shortSignals: Bool?
    var orderUpdates: Bool?

    static func setting(_ alert: PushAlert, to isEnabled: Bool) -> PushAlertUpdate {
        switch alert {
        case .signals: PushAlertUpdate(signals: isEnabled)
        case .orderUpdates: PushAlertUpdate(orderUpdates: isEnabled)
        }
    }
}

struct PushAlertPreferences: Codable, Equatable, Sendable {
    var signals: Bool
    var shortSignals: Bool
    var orderUpdates: Bool

    init(signals: Bool = true, shortSignals: Bool = true, orderUpdates: Bool = true) {
        self.signals = signals
        self.shortSignals = shortSignals
        self.orderUpdates = orderUpdates
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        signals = try container.decodeIfPresent(Bool.self, forKey: .signals) ?? false
        shortSignals = try container.decodeIfPresent(Bool.self, forKey: .shortSignals) ?? false
        orderUpdates = try container.decodeIfPresent(Bool.self, forKey: .orderUpdates) ?? false
    }

    var isAnyEnabled: Bool {
        signals || orderUpdates
    }

    func isEnabled(_ alert: PushAlert) -> Bool {
        switch alert {
        case .signals: signals
        case .orderUpdates: orderUpdates
        }
    }

    func applying(_ update: PushAlertUpdate) -> PushAlertPreferences {
        PushAlertPreferences(
            signals: update.signals ?? signals,
            shortSignals: update.shortSignals ?? shortSignals,
            orderUpdates: update.orderUpdates ?? orderUpdates
        )
    }

    private enum CodingKeys: String, CodingKey {
        case signals = "isEnabled"
        case shortSignals = "includesShortSignals"
        case orderUpdates
    }
}

enum PushAlertChange: Equatable, Sendable {
    case applied
    case unavailable
    case declined
    case needsSystemSettings
}

@MainActor
@Observable
final class PushAlertsCoordinator {
    private(set) var preferences = PushAlertPreferences()
    private(set) var isUpdating = false
    private var pendingChange: PushAlertUpdate?
    private var isSignalsOffReminderDismissed = false
    var reviewingOrderID: UUID?
    private(set) var sessionGeneration = 0

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let permissions: AppPermissionCenter
    @ObservationIgnored private let signOutPatience: Duration
    @ObservationIgnored private var wantedDevice: PushDevice?
    @ObservationIgnored private var registeredDevice: PushDevice?
    @ObservationIgnored private var deviceTask: Task<Void, Never>?
    @ObservationIgnored private var updateTask: Task<PushAlertPreferences, Error>?
    @ObservationIgnored private var loadGeneration = 0

    init(app: AppModel, signOutPatience: Duration = .seconds(3)) {
        self.app = app
        self.signOutPatience = signOutPatience
        self.services = app.services
        self.permissions = app.permissions
        preferences = storedPreferences
        isSignalsOffReminderDismissed = storedSignalsOffReminderDismissed
        services.pushRegistrar.tokenHandler = { [weak self] token in
            self?.register(token: token)
        }
    }

    var isAuthorized: Bool {
        permissions.isGranted(.notifications) || permissions.isMuted(.notifications)
    }

    var displayedPreferences: PushAlertPreferences {
        pendingChange.map(preferences.applying) ?? preferences
    }

    func isActive(_ alert: PushAlert) -> Bool {
        displayedPreferences.isEnabled(alert) && isAuthorized
    }

    var wantsSignals: Bool {
        userID != nil && preferences.signals && app?.notificationPreferences.isEnabled == true
    }

    var showsSignalsOffReminder: Bool {
        userID != nil && !wantsSignals && !isSignalsOffReminderDismissed
    }

    func dismissSignalsOffReminder() {
        guard showsSignalsOffReminder else { return }
        setSignalsOffReminderDismissed(true)
    }

    func orderUpdatesPromptStatus() async -> AppPermissionStatus? {
        guard let app, let userID, !hasShownPrompt(userID), !permissions.isRequesting(.notifications) else { return nil }
        let session = sessionGeneration
        let status = await permissions.refresh(.notifications)
        guard session == sessionGeneration, self.userID == userID, !hasShownPrompt(userID),
              !permissions.isRequesting(.notifications), !isUpdating else { return nil }
        if app.notificationPreferences.isEnabled {
            if status == .granted && preferences.orderUpdates { return nil }
            if status == .notDetermined && app.notificationPreferences.allows(.tradeOrderSubmitted) { return nil }
        }
        return status
    }

    private func hasShownPrompt(_ userID: String) -> Bool {
        services.configurationStore.value(for: AppConfigurationKeys.Notifications.orderUpdatesPromptShown(userID: userID))
    }

    func markOrderUpdatesPromptShown(session: Int) {
        guard session == sessionGeneration, let userID else { return }
        services.configurationStore.setValue(
            true, for: AppConfigurationKeys.Notifications.orderUpdatesPromptShown(userID: userID)
        )
    }

    func turnOn(_ alert: PushAlert) async throws -> PushAlertChange {
        try await update(.setting(alert, to: true), requiresPermission: true, enableNotifications: true)
    }

    func setEnabled(_ isEnabled: Bool, for alert: PushAlert) async throws -> PushAlertChange {
        try await update(.setting(alert, to: isEnabled), requiresPermission: isEnabled)
    }

    func setIncludesShortSignals(_ includesShortSignals: Bool) async throws {
        _ = try await update(PushAlertUpdate(shortSignals: includesShortSignals))
    }

    func requestPermission() async {
        let session = sessionGeneration
        await permissions.request(.notifications)
        if session == sessionGeneration { syncDevice() }
    }

    func load() async {
        loadGeneration += 1
        let requested = loadGeneration
        await permissions.refresh(.notifications)
        guard requested == loadGeneration, let userID else { return }
        let fetched = try? await services.vicuNotifications.fetchPreferences()
        guard requested == loadGeneration, userID == self.userID else { return }
        if let fetched { store(fetched) }
        syncDevice()
    }

    func sceneDidBecomeActive() async {
        let session = sessionGeneration
        await permissions.refresh(.notifications)
        if session == sessionGeneration { syncDevice() }
    }

    private func invalidateSession() {
        loadGeneration += 1
        sessionGeneration += 1
        updateTask?.cancel()
        updateTask = nil
        isUpdating = false
        pendingChange = nil
        reviewingOrderID = nil
        deviceTask?.cancel()
        wantedDevice = nil
        registeredDevice = nil
    }

    func sessionDidChange() {
        invalidateSession()
        deviceTask = nil
        if registeredUserID != userID { stopReceiving() }
        preferences = storedPreferences
        isSignalsOffReminderDismissed = storedSignalsOffReminderDismissed
        guard userID != nil else { return }
        Task { await load() }
    }

    func prepareForSignOut() async {
        invalidateSession()
        guard registeredUserID != nil else { return }
        stopReceiving()
        let unregistering = unregisterDevice()
        await Self.wait(for: unregistering, atMost: signOutPatience)
        unregistering.cancel()
    }

    func syncDevice() {
        guard let userID, let app else { return }
        if wantsSignals {
            setSignalsOffReminderDismissed(false)
        }
        if app.notificationPreferences.isEnabled && preferences.isAnyEnabled {
            guard permissions.status(of: .notifications) != nil else { return }
            if isAuthorized {
                services.pushRegistrar.register()
                return
            }
        }
        if registeredUserID == userID {
            stopReceiving()
            unregisterDevice()
        }
    }

    private var userID: String? {
        guard let app, !app.isSigningOut, let session = app.vicuSession, session.ready else { return nil }
        return session.userID
    }

    private var storedPreferences: PushAlertPreferences {
        guard let userID else { return PushAlertPreferences() }
        return services.configurationStore.value(for: AppConfigurationKeys.Notifications.pushAlerts(userID: userID))
    }

    private var storedSignalsOffReminderDismissed: Bool {
        guard let userID else { return false }
        return services.configurationStore.value(
            for: AppConfigurationKeys.Notifications.signalsOffReminderDismissed(userID: userID)
        )
    }

    private func setSignalsOffReminderDismissed(_ isDismissed: Bool) {
        guard isSignalsOffReminderDismissed != isDismissed, let userID else { return }
        isSignalsOffReminderDismissed = isDismissed
        services.configurationStore.setValue(
            isDismissed, for: AppConfigurationKeys.Notifications.signalsOffReminderDismissed(userID: userID)
        )
    }

    private var registeredUserID: String? {
        let value = services.configurationStore.value(for: AppConfigurationKeys.Notifications.pushRegisteredUserID)
        return value.isEmpty ? nil : value
    }

    private func update(
        _ change: PushAlertUpdate,
        requiresPermission: Bool = false,
        enableNotifications: Bool = false
    ) async throws -> PushAlertChange {
        guard !isUpdating, let userID else { return .unavailable }
        if requiresPermission && permissions.isRequesting(.notifications) { return .unavailable }
        isUpdating = true
        pendingChange = change
        let session = sessionGeneration
        defer {
            if session == sessionGeneration {
                updateTask = nil
                isUpdating = false
                pendingChange = nil
            }
        }
        if requiresPermission {
            let outcome = await permissions.request(.notifications)
            guard session == sessionGeneration, userID == self.userID else { return .unavailable }
            switch outcome {
            case .granted: break
            case .declined: return .declined
            case .blocked, .restricted: return .needsSystemSettings
            }
        }
        do {
            let task = Task { [services] in
                try Task.checkCancellation()
                return try await services.vicuNotifications.updatePreferences(change)
            }
            updateTask = task
            let updated = try await task.value
            guard session == sessionGeneration, userID == self.userID else { return .unavailable }
            guard updated.applying(change) == updated else { throw APIClientError.invalidResponse }
            loadGeneration += 1
            store(updated)
            if enableNotifications, app?.notificationPreferences.isEnabled == false {
                app?.notificationPreferences.isEnabled = true
            } else {
                syncDevice()
            }
            return .applied
        } catch {
            guard session == sessionGeneration, userID == self.userID else { return .unavailable }
            throw error
        }
    }

    private func store(_ updated: PushAlertPreferences) {
        preferences = updated
        guard let userID else { return }
        services.configurationStore.setValue(updated, for: AppConfigurationKeys.Notifications.pushAlerts(userID: userID))
    }

    private func stopReceiving() {
        wantedDevice = nil
        guard registeredUserID != nil else { return }
        services.configurationStore.removeValue(for: AppConfigurationKeys.Notifications.pushRegisteredUserID)
        services.pushRegistrar.unregister()
    }

    private func register(token: String) {
        guard let app, let userID, preferences.isAnyEnabled, isAuthorized, app.notificationPreferences.isEnabled else { return }
        let device = PushDevice(
            token: token,
            environment: .current,
            locale: AppLocale.resolvedIdentifier(for: app.appLanguage.locale),
            timeZone: TimeZone.autoupdatingCurrent.identifier,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        )
        wantedDevice = device
        services.configurationStore.setValue(userID, for: AppConfigurationKeys.Notifications.pushRegisteredUserID)
        guard device != registeredDevice else { return }
        let session = sessionGeneration
        enqueueDeviceRequest { [self] in
            guard session == sessionGeneration, device == wantedDevice, device != registeredDevice,
                  (try? await services.vicuNotifications.registerDevice(device)) != nil,
                  session == sessionGeneration else { return }
            registeredDevice = device
        }
    }

    @discardableResult
    private func unregisterDevice() -> Task<Void, Never> {
        let session = sessionGeneration
        return enqueueDeviceRequest { [self] in
            guard session == sessionGeneration, wantedDevice == nil else { return }
            registeredDevice = nil
            do {
                try await services.vicuNotifications.unregisterDevice()
            } catch {
                guard session == sessionGeneration, wantedDevice == nil, let userID else { return }
                services.configurationStore.setValue(userID, for: AppConfigurationKeys.Notifications.pushRegisteredUserID)
            }
        }
    }

    @discardableResult
    private func enqueueDeviceRequest(_ request: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = deviceTask
        let task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await request()
        }
        deviceTask = task
        return task
    }

    private static func wait(for task: Task<Void, Never>, atMost limit: Duration) async {
        let (finished, signal) = AsyncStream.makeStream(of: Void.self)
        Task {
            await task.value
            signal.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            signal.finish()
        }
        for await _ in finished {}
        timer.cancel()
    }
}
