import Foundation
import Observation
import UserNotifications

struct SignalAlertPreferences: Codable, Equatable, Sendable {
    var isEnabled = false
    var includesShortSignals = false
}

enum SignalAlertChange: Equatable, Sendable {
    case applied
    case declined
    case needsSystemSettings
}

@MainActor
@Observable
final class SignalAlertsCoordinator {
    private(set) var preferences = SignalAlertPreferences()
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var isUpdating = false

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let signOutPatience: Duration
    @ObservationIgnored private var resumesEnabling = false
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

    var isActive: Bool {
        preferences.isEnabled && isAuthorized
    }

    func setEnabled(_ isEnabled: Bool) async throws -> SignalAlertChange {
        resumesEnabling = false
        guard isEnabled else {
            try await update(isEnabled: false)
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
            resumesEnabling = true
            return .needsSystemSettings
        }
        try await update(isEnabled: true)
        return .applied
    }

    func setIncludesShortSignals(_ includesShortSignals: Bool) async throws {
        try await update(includesShortSignals: includesShortSignals)
    }

    func abandonEnabling() {
        resumesEnabling = false
    }

    func load() async {
        await refreshAuthorization()
        guard let userID else { return }
        let requested = generation
        if let fetched = try? await services.vicuNotifications.fetchSignalAlertPreferences(),
           requested == generation, !isUpdating, userID == self.userID {
            store(fetched)
        }
        syncDevice()
    }

    func sceneDidBecomeActive() async throws {
        await refreshAuthorization()
        if resumesEnabling, isAuthorized, userID != nil {
            resumesEnabling = false
            try await update(isEnabled: true)
        } else {
            syncDevice()
        }
    }

    func sessionDidChange() {
        generation += 1
        sessionGeneration += 1
        resumesEnabling = false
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
        resumesEnabling = false
        guard registeredUserID != nil else { return }
        deviceTask?.cancel()
        stopReceiving()
        let unregistering = unregisterDevice()
        await Self.wait(for: unregistering, atMost: signOutPatience)
        unregistering.cancel()
    }

    func syncDevice() {
        guard let userID else { return }
        if isActive, app?.notificationPreferences.isEnabled == true {
            services.pushRegistrar.register()
        } else if registeredUserID == userID {
            stopReceiving()
            unregisterDevice()
        }
    }

    private var userID: String? {
        guard let session = app?.vicuSession, session.ready else { return nil }
        return session.userID
    }

    private var storedPreferences: SignalAlertPreferences {
        guard let userID else { return SignalAlertPreferences() }
        return services.configurationStore.value(for: AppConfigurationKeys.Notifications.signalAlerts(userID: userID))
    }

    private var registeredUserID: String? {
        let value = services.configurationStore.value(for: AppConfigurationKeys.Notifications.pushRegisteredUserID)
        return value.isEmpty ? nil : value
    }

    private func refreshAuthorization() async {
        authorization = await services.appNotifier.authorizationStatus()
    }

    private func update(isEnabled: Bool? = nil, includesShortSignals: Bool? = nil) async throws {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        generation += 1
        let requested = generation
        let previous = preferences
        preferences.isEnabled = isEnabled ?? previous.isEnabled
        preferences.includesShortSignals = includesShortSignals ?? previous.includesShortSignals
        do {
            let updated = try await services.vicuNotifications.updateSignalAlertPreferences(
                isEnabled: isEnabled,
                includesShortSignals: includesShortSignals
            )
            guard requested == generation else { return }
            store(updated)
            syncDevice()
        } catch {
            if requested == generation { preferences = previous }
            throw error
        }
    }

    private func store(_ updated: SignalAlertPreferences) {
        preferences = updated
        guard let userID else { return }
        services.configurationStore.setValue(updated, for: AppConfigurationKeys.Notifications.signalAlerts(userID: userID))
    }

    private func stopReceiving() {
        wantedDevice = nil
        guard registeredUserID != nil else { return }
        services.configurationStore.removeValue(for: AppConfigurationKeys.Notifications.pushRegisteredUserID)
        services.pushRegistrar.unregister()
    }

    private func register(token: String) {
        guard let app, let userID, isActive, app.notificationPreferences.isEnabled else { return }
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
