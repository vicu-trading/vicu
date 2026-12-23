import Foundation
import Observation
import UserNotifications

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
    var signals = false
    var shortSignals = false
    var orderUpdates = false

    init(signals: Bool = false, shortSignals: Bool = false, orderUpdates: Bool = false) {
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
    case declined
    case needsSystemSettings
}

@MainActor
@Observable
final class PushAlertsCoordinator {
    private(set) var preferences = PushAlertPreferences()
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var isUpdating = false

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let signOutPatience: Duration
    @ObservationIgnored private var alertAwaitingPermission: PushAlert?
    @ObservationIgnored private var wantedDevice: PushDevice?
    @ObservationIgnored private var registeredDevice: PushDevice?
    @ObservationIgnored private var deviceTask: Task<Void, Never>?
    @ObservationIgnored private var sessionGeneration = 0
    @ObservationIgnored private var generation = 0

    init(app: AppModel, signOutPatience: Duration = .seconds(3)) {
        self.app = app
        self.signOutPatience = signOutPatience
        self.services = app.services
        preferences = storedPreferences
        services.pushRegistrar.tokenHandler = { [weak self] token in
            self?.register(token: token)
        }
    }

    var isAuthorized: Bool {
        switch authorization {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    func isActive(_ alert: PushAlert) -> Bool {
        preferences.isEnabled(alert) && isAuthorized
    }

    func setEnabled(_ isEnabled: Bool, for alert: PushAlert) async throws -> PushAlertChange {
        alertAwaitingPermission = nil
        guard isEnabled else {
            try await update(.setting(alert, to: false))
            return .applied
        }
        await refreshAuthorization()
        if authorization == .notDetermined {
            _ = await services.appNotifier.requestAuthorization()
            await refreshAuthorization()
            guard isAuthorized else {
                return .declined
            }
        }
        guard isAuthorized else {
            alertAwaitingPermission = alert
            return .needsSystemSettings
        }
        try await update(.setting(alert, to: true))
        return .applied
    }

    func setIncludesShortSignals(_ includesShortSignals: Bool) async throws {
        try await update(PushAlertUpdate(shortSignals: includesShortSignals))
    }

    func abandonEnabling() {
        alertAwaitingPermission = nil
    }

    func load() async {
        await refreshAuthorization()
        guard let userID else { return }
        let requested = generation
        if let fetched = try? await services.vicuNotifications.fetchPreferences(),
           requested == generation, !isUpdating, userID == self.userID {
            store(fetched)
        }
        syncDevice()
    }

    func sceneDidBecomeActive() async throws {
        await refreshAuthorization()
        if let alert = alertAwaitingPermission, isAuthorized, userID != nil {
            alertAwaitingPermission = nil
            try await update(.setting(alert, to: true))
        } else {
            syncDevice()
        }
    }

    func sessionDidChange() {
        generation += 1
        sessionGeneration += 1
        alertAwaitingPermission = nil
        deviceTask?.cancel()
        wantedDevice = nil
        registeredDevice = nil
        preferences = storedPreferences
        guard userID != nil else {
            stopReceiving()
            return
        }
        Task { await load() }
    }

    func prepareForSignOut() async {
        generation += 1
        alertAwaitingPermission = nil
        guard registeredUserID != nil else { return }
        deviceTask?.cancel()
        stopReceiving()
        let unregistering = unregisterDevice()
        await Self.wait(for: unregistering, atMost: signOutPatience)
        unregistering.cancel()
    }

    func syncDevice() {
        guard let userID else { return }
        if receivesAlerts, app?.notificationPreferences.isEnabled == true {
            services.pushRegistrar.register()
        } else if registeredUserID == userID {
            stopReceiving()
            unregisterDevice()
        }
    }

    private var receivesAlerts: Bool {
        preferences.isAnyEnabled && isAuthorized
    }

    private var userID: String? {
        guard let session = app?.vicuSession, session.ready else { return nil }
        return session.userID
    }

    private var storedPreferences: PushAlertPreferences {
        guard let userID else { return PushAlertPreferences() }
        return services.configurationStore.value(for: AppConfigurationKeys.Notifications.pushAlerts(userID: userID))
    }

    private var registeredUserID: String? {
        let value = services.configurationStore.value(for: AppConfigurationKeys.Notifications.pushRegisteredUserID)
        return value.isEmpty ? nil : value
    }

    private func refreshAuthorization() async {
        authorization = await services.appNotifier.authorizationStatus()
    }

    private func update(_ change: PushAlertUpdate) async throws {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        generation += 1
        let requested = generation
        let previous = preferences
        preferences = previous.applying(change)
        do {
            let updated = try await services.vicuNotifications.updatePreferences(change)
            guard requested == generation else { return }
            store(updated)
            syncDevice()
        } catch {
            if requested == generation { preferences = previous }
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
        guard let app, let userID, receivesAlerts, app.notificationPreferences.isEnabled else { return }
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
            try? await services.vicuNotifications.unregisterDevice()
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
