import Foundation

struct AppConfigurationKey<Value: Codable & Sendable>: Sendable {
    let namespace: String
    let name: String
    let defaultValue: Value
    let allowsCloudOverride: Bool

    init(
        namespace: String,
        name: String,
        defaultValue: Value,
        allowsCloudOverride: Bool = false
    ) {
        self.namespace = namespace
        self.name = name
        self.defaultValue = defaultValue
        self.allowsCloudOverride = allowsCloudOverride
    }
}

protocol AppConfigurationStoring: Sendable {
    func value<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value
    func optionalValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value?
    func setValue<Value: Codable & Sendable>(_ value: Value, for key: AppConfigurationKey<Value>)
    func removeValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>)
}

protocol CloudConfigurationStoring: Sendable {
    func cloudValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value?
    func setCloudValue<Value: Codable & Sendable>(_ value: Value?, for key: AppConfigurationKey<Value>)
    func clearCloudValues()
}

enum AppConfigurationKeys {
    enum App {
        static let tradeEnvironment = AppConfigurationKey<TradeEnvironment>(
            namespace: "app",
            name: TradeEnvironment.storageKey,
            defaultValue: .live
        )

        static let appearanceMode = AppConfigurationKey<AppearanceMode>(
            namespace: "app",
            name: AppearanceMode.storageKey,
            defaultValue: .system
        )

        static let appLanguage = AppConfigurationKey<AppLanguage>(
            namespace: "app",
            name: AppLanguage.storageKey,
            defaultValue: .system
        )
    }

    enum Chart {
        static let showsTradeMarkers = AppConfigurationKey<Bool>(
            namespace: "chart",
            name: "shows_trade_markers",
            defaultValue: true
        )

        static let showsSignalMarkers = AppConfigurationKey<Bool>(
            namespace: "chart",
            name: "shows_signal_markers",
            defaultValue: true
        )
    }

    enum Trading {
        static let allowsFractionalShares = AppConfigurationKey<Bool>(
            namespace: "trading",
            name: "allows_fractional_shares",
            defaultValue: true
        )

        static let brokerPrecisions = AppConfigurationKey<[String: BrokerPrecision]>(
            namespace: "trading",
            name: "broker_precisions",
            defaultValue: [:]
        )
    }

    enum Integrations {
        static let logoDevAPIKey = AppConfigurationKey<String>(
            namespace: "integrations.logo_dev",
            name: "api_key",
            defaultValue: ""
        )

        static let isLogoDevEnabled = AppConfigurationKey<Bool>(
            namespace: "integrations.logo_dev",
            name: "enabled",
            defaultValue: false
        )
    }

    enum Notifications {
        static let preferences = AppConfigurationKey<AppNotificationPreferences>(
            namespace: "notifications",
            name: AppNotificationPreferences.storageKey,
            defaultValue: .default
        )
        static let pushRegisteredUserID = AppConfigurationKey<String>(
            namespace: "notifications",
            name: "pushRegisteredUserID",
            defaultValue: ""
        )

        static func pushAlerts(userID: String) -> AppConfigurationKey<PushAlertPreferences> {
            AppConfigurationKey(
                namespace: "notifications",
                name: "signalAlerts.\(userID)",
                defaultValue: PushAlertPreferences()
            )
        }
    }

    enum Permissions {
        static let dismissedReminders = AppConfigurationKey<[String]>(
            namespace: "permissions",
            name: "dismissedReminders",
            defaultValue: []
        )
    }

    enum LiveActivities {
        static let settings = AppConfigurationKey<LiveActivitySettings>(
            namespace: "live_activities",
            name: LiveActivitySettings.storageKey,
            defaultValue: .default
        )
    }

    enum Search {

        static func recentSymbols(context: MarketContext) -> AppConfigurationKey<[String]> {
            AppConfigurationKey(
                namespace: "search",
                name: "recent_symbols.\(context.userID)",
                defaultValue: []
            )
        }
    }

    enum Auth {
        static let emailChallenge = AppConfigurationKey<EmailChallenge?>(
            namespace: "auth", name: APIPaths.VicuServer.endpointScoped("email_challenge"), defaultValue: nil
        )

        static let lastSignInEmail = AppConfigurationKey<String>(
            namespace: "auth", name: APIPaths.VicuServer.endpointScoped("last_sign_in_email"), defaultValue: ""
        )

        static let lastSessionHadPasskey = AppConfigurationKey<Bool>(
            namespace: "auth", name: "last_session_had_passkey.\(APIPaths.VicuServer.resolvedEndpointDisplay)", defaultValue: false
        )

        static let authProviders = AppConfigurationKey<VicuAuthProvidersConfig>(
            namespace: "auth", name: "auth_providers.\(APIPaths.VicuServer.resolvedEndpointDisplay)", defaultValue: .unavailable
        )

        static let didCleanupRetiredAPIKeys = AppConfigurationKey<Bool>(
            namespace: "auth",
            name: "did_cleanup_retired_api_keys",
            defaultValue: false
        )
    }

    enum Signals {
        static let dismissedHintIDs = AppConfigurationKey<[String]>(
            namespace: "signals",
            name: "dismissedHintIDs",
            defaultValue: []
        )
    }

    enum Watchlists {
        static func localWatchlists(scope: String) -> AppConfigurationKey<[AlpacaWatchlist]> {
            AppConfigurationKey(
                namespace: "watchlists",
                name: "local.\(scope)",
                defaultValue: []
            )
        }

        static func pendingLegacyWatchlists(userID: String) -> AppConfigurationKey<[AlpacaWatchlist]> {
            AppConfigurationKey(
                namespace: "watchlists",
                name: "pending_legacy.\(userID)",
                defaultValue: []
            )
        }
    }
}

final class CloudControlledConfigurationStore: AppConfigurationStoring {
    private let localStore: any AppConfigurationStoring
    private let cloudStore: any CloudConfigurationStoring

    init(
        localStore: any AppConfigurationStoring,
        cloudStore: any CloudConfigurationStoring
    ) {
        self.localStore = localStore
        self.cloudStore = cloudStore
    }

    func value<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value {
        if key.allowsCloudOverride, let cloudValue = cloudStore.cloudValue(for: key) {
            return cloudValue
        }

        return localStore.value(for: key)
    }

    func optionalValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value? {
        if key.allowsCloudOverride, let cloudValue = cloudStore.cloudValue(for: key) {
            return cloudValue
        }

        return localStore.optionalValue(for: key)
    }

    func setValue<Value: Codable & Sendable>(_ value: Value, for key: AppConfigurationKey<Value>) {
        localStore.setValue(value, for: key)
    }

    func removeValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) {
        localStore.removeValue(for: key)
    }

    func setCloudOverride<Value: Codable & Sendable>(_ value: Value?, for key: AppConfigurationKey<Value>) {
        cloudStore.setCloudValue(value, for: key)
    }

    func clearCloudOverrides() {
        cloudStore.clearCloudValues()
    }
}

final class SQLiteAppConfigurationStore: AppConfigurationStoring {
    private let database: SQLiteDatabase
    private let scope: AppConfigurationScope
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(database: SQLiteDatabase, scope: AppConfigurationScope = .local) throws {
        self.database = database
        self.scope = scope
        try Self.prepareSchema(in: database)
    }

    func value<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value {
        optionalValue(for: key) ?? key.defaultValue
    }

    func optionalValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value? {
        do {
            guard let data = try data(for: key) else {
                return nil
            }

            return try decoder.decode(Value.self, from: data)
        } catch {
            reportFailure(error)
            return nil
        }
    }

    func setValue<Value: Codable & Sendable>(_ value: Value, for key: AppConfigurationKey<Value>) {
        do {
            let data = try encoder.encode(value)
            try database.execute(
                """
                INSERT INTO configuration_values (scope, namespace, key, encoded_value, updated_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(scope, namespace, key) DO UPDATE SET
                    encoded_value = excluded.encoded_value,
                    updated_at = excluded.updated_at
                """,
                bindings: [
                    .text(scope.rawValue),
                    .text(key.namespace),
                    .text(key.name),
                    .blob(data),
                    .real(Date().timeIntervalSince1970)
                ]
            )
        } catch {
            reportFailure(error)
        }
    }

    func removeValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) {
        do {
            try database.execute(
                """
                DELETE FROM configuration_values
                WHERE scope = ? AND namespace = ? AND key = ?
                """,
                bindings: [.text(scope.rawValue), .text(key.namespace), .text(key.name)]
            )
        } catch {
            reportFailure(error)
        }
    }

    func clearValues() {
        do {
            try database.execute(
                "DELETE FROM configuration_values WHERE scope = ?",
                bindings: [.text(scope.rawValue)]
            )
        } catch {
            reportFailure(error)
        }
    }

    private func data<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) throws -> Data? {
        try database.query(
            """
            SELECT encoded_value
            FROM configuration_values
            WHERE scope = ? AND namespace = ? AND key = ?
            LIMIT 1
            """,
            bindings: [.text(scope.rawValue), .text(key.namespace), .text(key.name)]
        ).first?.data("encoded_value")
    }

    private static func prepareSchema(in database: SQLiteDatabase) throws {
        try database.executeRaw(
            """
            CREATE TABLE IF NOT EXISTS configuration_values (
                scope TEXT NOT NULL,
                namespace TEXT NOT NULL,
                key TEXT NOT NULL,
                encoded_value BLOB NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY(scope, namespace, key)
            );
            CREATE INDEX IF NOT EXISTS configuration_values_namespace_idx
                ON configuration_values(scope, namespace);
            """
        )
    }

    private func reportFailure(_ error: Error) {
        #if DEBUG
        print("Configuration store error: \(error.localizedDescription)")
        #endif
    }
}

final class SQLiteCloudConfigurationStore: CloudConfigurationStoring {
    private let store: SQLiteAppConfigurationStore

    init(database: SQLiteDatabase) throws {
        self.store = try SQLiteAppConfigurationStore(database: database, scope: .cloud)
    }

    func cloudValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value? {
        guard key.allowsCloudOverride else {
            return nil
        }

        return store.optionalValue(for: key)
    }

    func setCloudValue<Value: Codable & Sendable>(_ value: Value?, for key: AppConfigurationKey<Value>) {
        guard key.allowsCloudOverride else {
            return
        }

        if let value {
            store.setValue(value, for: key)
        } else {
            store.removeValue(for: key)
        }
    }

    func clearCloudValues() {
        store.clearValues()
    }
}

final class MemoryAppConfigurationStore: AppConfigurationStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [AppConfigurationStorageID: Data] = [:]
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func value<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value {
        optionalValue(for: key) ?? key.defaultValue
    }

    func optionalValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value? {
        let storageID = AppConfigurationStorageID(key)
        lock.lock()
        let data = values[storageID]
        lock.unlock()

        guard let data else {
            return nil
        }

        return try? decoder.decode(Value.self, from: data)
    }

    func setValue<Value: Codable & Sendable>(_ value: Value, for key: AppConfigurationKey<Value>) {
        guard let data = try? encoder.encode(value) else {
            return
        }

        let storageID = AppConfigurationStorageID(key)
        lock.lock()
        values[storageID] = data
        lock.unlock()
    }

    func removeValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) {
        let storageID = AppConfigurationStorageID(key)
        lock.lock()
        values.removeValue(forKey: storageID)
        lock.unlock()
    }

    func clearValues() {
        lock.lock()
        values.removeAll()
        lock.unlock()
    }
}

final class MemoryCloudConfigurationStore: CloudConfigurationStoring {
    private let store = MemoryAppConfigurationStore()

    func cloudValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value? {
        guard key.allowsCloudOverride else {
            return nil
        }

        return store.optionalValue(for: key)
    }

    func setCloudValue<Value: Codable & Sendable>(_ value: Value?, for key: AppConfigurationKey<Value>) {
        guard key.allowsCloudOverride else {
            return
        }

        if let value {
            store.setValue(value, for: key)
        } else {
            store.removeValue(for: key)
        }
    }

    func clearCloudValues() {
        store.clearValues()
    }
}

enum AppConfigurationStoreFactory {
    static func live() -> any AppConfigurationStoring {
        let store: any AppConfigurationStoring

        do {
            let database = try SQLiteDatabase()
            let localStore = try SQLiteAppConfigurationStore(database: database)
            let cloudStore = try SQLiteCloudConfigurationStore(database: database)
            store = CloudControlledConfigurationStore(localStore: localStore, cloudStore: cloudStore)
        } catch {
            #if DEBUG
            print("Falling back to in-memory configuration store: \(error.localizedDescription)")
            #endif
            store = CloudControlledConfigurationStore(
                localStore: MemoryAppConfigurationStore(),
                cloudStore: MemoryCloudConfigurationStore()
            )
        }

        return store
    }
}

enum AppConfigurationScope: String, Sendable {
    case local
    case cloud
}

private struct AppConfigurationStorageID: Hashable {
    let namespace: String
    let name: String

    init<Value>(_ key: AppConfigurationKey<Value>) {
        self.namespace = key.namespace
        self.name = key.name
    }
}
