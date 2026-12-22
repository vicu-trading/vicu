import Foundation

protocol VicuNotificationsServicing: Sendable {
    func registerDevice(_ device: PushDevice) async throws
    func unregisterDevice() async throws
    func fetchSignalAlertPreferences() async throws -> SignalAlertPreferences
    func updateSignalAlertPreferences(isEnabled: Bool?, includesShortSignals: Bool?) async throws -> SignalAlertPreferences
}

struct VicuNotificationsClient: VicuNotificationsServicing {
    let connect: VicuConnectTransport

    func registerDevice(_ device: PushDevice) async throws {
        let _: EmptyAPIResponse = try await connect.post(
            path: APIPaths.VicuServer.Notifications.registerPushDevice,
            body: RegisterPushDeviceRequestDTO(
                token: device.token,
                environment: device.environment == .production ? "PUSH_ENVIRONMENT_PRODUCTION" : "PUSH_ENVIRONMENT_SANDBOX",
                locale: device.locale,
                timeZone: device.timeZone,
                appVersion: device.appVersion
            ),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
    }

    func unregisterDevice() async throws {
        let _: EmptyAPIResponse = try await connect.post(
            path: APIPaths.VicuServer.Notifications.unregisterPushDevice,
            body: EmptyNotificationRequestDTO(),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
    }

    func fetchSignalAlertPreferences() async throws -> SignalAlertPreferences {
        let response: NotificationPreferencesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Notifications.getPreferences,
            body: EmptyNotificationRequestDTO(),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.toDomain()
    }

    func updateSignalAlertPreferences(isEnabled: Bool?, includesShortSignals: Bool?) async throws -> SignalAlertPreferences {
        let response: NotificationPreferencesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Notifications.updatePreferences,
            body: UpdateNotificationPreferencesRequestDTO(signalAlerts: isEnabled, shortSignals: includesShortSignals),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.toDomain()
    }
}

struct NoopVicuNotificationsClient: VicuNotificationsServicing {
    func registerDevice(_ device: PushDevice) async throws {}
    func unregisterDevice() async throws {}
    func fetchSignalAlertPreferences() async throws -> SignalAlertPreferences { SignalAlertPreferences() }
    func updateSignalAlertPreferences(isEnabled: Bool?, includesShortSignals: Bool?) async throws -> SignalAlertPreferences {
        SignalAlertPreferences(isEnabled: isEnabled ?? false, includesShortSignals: includesShortSignals ?? false)
    }
}

private struct EmptyNotificationRequestDTO: Encodable, Sendable {}

private struct RegisterPushDeviceRequestDTO: Encodable, Sendable {
    let token: String
    let environment: String
    let locale: String
    let timeZone: String
    let appVersion: String
}

private struct UpdateNotificationPreferencesRequestDTO: Encodable, Sendable {
    let signalAlerts: Bool?
    let shortSignals: Bool?
}

private struct NotificationPreferencesResponseDTO: Decodable, Sendable {
    struct Preferences: Decodable, Sendable {
        let signalAlerts: Bool?
        let shortSignals: Bool?
    }

    let preferences: Preferences?

    func toDomain() -> SignalAlertPreferences {
        SignalAlertPreferences(
            isEnabled: preferences?.signalAlerts ?? false,
            includesShortSignals: preferences?.shortSignals ?? false
        )
    }
}
