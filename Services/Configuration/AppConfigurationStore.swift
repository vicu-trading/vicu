import Foundation

struct AppConfigurationKey<Value: Codable & Sendable>: Sendable {
    let namespace: String
    let name: String
    let defaultValue: Value
}

protocol AppConfigurationStoring: Sendable {
    func value<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value
    func optionalValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value?
    func setValue<Value: Codable & Sendable>(_ value: Value, for key: AppConfigurationKey<Value>)
    func removeValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>)
}

enum AppConfigurationKeys {
    enum App {
        static let tradeEnvironment = AppConfigurationKey<TradeEnvironment>(
            namespace: "app",
            name: TradeEnvironment.storageKey,
            defaultValue: .live
        )

        static let loadingStyle = AppConfigurationKey<VicuLoadingStyle>(
            namespace: "app",
            name: "particle_loading_style",
            defaultValue: .monochrome
        )

        static let refreshStyle = AppConfigurationKey<VicuLoadingStyle>(
            namespace: "app",
            name: "loading_style",
            defaultValue: .color
        )

        static let marketColors = AppConfigurationKey<MarketColorMode>(
            namespace: "app",
            name: MarketColorMode.storageKey,
            defaultValue: .greenUp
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

        static let assetDetailRange = AppConfigurationKey<AssetChartRange>(
            namespace: "chart",
            name: "asset_detail_range",
            defaultValue: .oneDay
        )
    }

    enum AssetDetail {
        static let isTradingSupportExpanded = AppConfigurationKey<Bool>(
            namespace: "asset_detail",
            name: "trading_support_expanded",
            defaultValue: false
        )
    }

    enum Markets {
        static let segment = AppConfigurationKey<MarketsSegment>(
            namespace: "markets",
            name: "segment",
            defaultValue: .discover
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

        static func orderUpdatesPromptShown(userID: String) -> AppConfigurationKey<Bool> {
            AppConfigurationKey(
                namespace: "notifications",
                name: "orderUpdatesPromptShown.\(userID)",
                defaultValue: false
            )
        }

        static func signalsOffReminderDismissed(userID: String) -> AppConfigurationKey<Bool> {
            AppConfigurationKey(
                namespace: "notifications",
                name: "signalsOffReminderDismissed.\(userID)",
                defaultValue: false
            )
        }
    }

    enum Notices {
        static let lastFeed = AppConfigurationKey<CachedNotices?>(
            namespace: "notices",
            name: APIPaths.VicuServer.endpointScoped("scoped_feed"),
            defaultValue: nil
        )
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

        static let selectedHorizon = AppConfigurationKey<SignalHorizon>(
            namespace: "signals",
            name: "selected_horizon",
            defaultValue: .medium
        )
    }

    enum Watchlists {
        static let changeDisplay = AppConfigurationKey<WatchlistChangeDisplay>(
            namespace: "watchlists",
            name: "change_display",
            defaultValue: .percent
        )

        static let sortOrder = AppConfigurationKey<WatchlistSortOrder>(
            namespace: "watchlists",
            name: "sort_order",
            defaultValue: .custom
        )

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

final class SQLiteAppConfigurationStore: AppConfigurationStoring {
    private let database: SQLiteDatabase
    private let scope = "local"
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(database: SQLiteDatabase) throws {
        self.database = database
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
                    .text(scope),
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
                bindings: [.text(scope), .text(key.namespace), .text(key.name)]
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
            bindings: [.text(scope), .text(key.namespace), .text(key.name)]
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
}

enum AppConfigurationStoreFactory {
    static func live() -> any AppConfigurationStoring {
        do {
            let store = try SQLiteAppConfigurationStore(database: SQLiteDatabase())
            LegacyPreferenceImporter(defaults: .standard, storage: store).run()
            return store
        } catch {
            #if DEBUG
            print("Falling back to in-memory configuration store: \(error.localizedDescription)")
            #endif
            return MemoryAppConfigurationStore()
        }
    }
}

struct AppConfigurationStorageID: Hashable {
    let namespace: String
    let name: String

    init<Value>(_ key: AppConfigurationKey<Value>) {
        self.namespace = key.namespace
        self.name = key.name
    }
}
