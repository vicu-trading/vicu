import Foundation

protocol VicuNotificationsServicing: Sendable {
    func registerDevice(_ device: PushDevice) async throws
    func unregisterDevice() async throws
    func fetchPreferences() async throws -> PushAlertPreferences
    func updatePreferences(_ update: PushAlertUpdate) async throws -> PushAlertPreferences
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

    func fetchPreferences() async throws -> PushAlertPreferences {
        let response: NotificationPreferencesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Notifications.getPreferences,
            body: EmptyNotificationRequestDTO(),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.toDomain()
    }

    func updatePreferences(_ update: PushAlertUpdate) async throws -> PushAlertPreferences {
        let response: NotificationPreferencesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Notifications.updatePreferences,
            body: UpdateNotificationPreferencesRequestDTO(
                signalAlerts: update.signals,
                shortSignals: update.shortSignals,
                orderUpdates: update.orderUpdates
            ),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.toDomain()
    }
}

struct NoopVicuNotificationsClient: VicuNotificationsServicing {
    func registerDevice(_ device: PushDevice) async throws {}
    func unregisterDevice() async throws {}
    func fetchPreferences() async throws -> PushAlertPreferences { PushAlertPreferences() }
    func updatePreferences(_ update: PushAlertUpdate) async throws -> PushAlertPreferences {
        PushAlertPreferences().applying(update)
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
    let orderUpdates: Bool?
}

private struct NotificationPreferencesResponseDTO: Decodable, Sendable {
    struct Preferences: Decodable, Sendable {
        let signalAlerts: Bool?
        let shortSignals: Bool?
        let orderUpdates: Bool?
    }

    let preferences: Preferences?

    func toDomain() -> PushAlertPreferences {
        PushAlertPreferences(
            signals: preferences?.signalAlerts ?? false,
            shortSignals: preferences?.shortSignals ?? false,
            orderUpdates: preferences?.orderUpdates ?? false
        )
    }
}
