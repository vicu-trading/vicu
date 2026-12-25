import XCTest
@testable import vicu

@MainActor
final class UserPreferencesTests: XCTestCase {
    private let displayKey = AppConfigurationKeys.Watchlists.changeDisplay
    private let rangeKey = AppConfigurationKeys.Chart.assetDetailRange

    func testUnknownMarketModeFallsBackWithoutAffectingAppearance() {
        let storage = MemoryAppConfigurationStore()
        let key = AppConfigurationKeys.App.marketColors
        storage.setValue("unknown", for: AppConfigurationKey<String>(namespace: key.namespace, name: key.name, defaultValue: ""))
        let preferences = UserPreferences(storage: storage)
        preferences[AppConfigurationKeys.App.appearanceMode] = .dark
        XCTAssertEqual(preferences[key], .greenUp)
        preferences[key] = .redUp
        XCTAssertEqual(preferences[AppConfigurationKeys.App.appearanceMode], .dark)
    }

    func testChoicesSurviveReopeningTheDatabase() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("preferences.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let first = UserPreferences(storage: try SQLiteAppConfigurationStore(database: SQLiteDatabase(fileURL: url)))
        XCTAssertEqual(first[displayKey], .percent)
        XCTAssertEqual(first[rangeKey], .oneDay)
        XCTAssertEqual(first[AppConfigurationKeys.App.marketColors], .greenUp)
        first[AppConfigurationKeys.App.marketColors] = .redUp
        first[displayKey] = .amount
        first[rangeKey] = .threeMonths

        let second = UserPreferences(storage: try SQLiteAppConfigurationStore(database: SQLiteDatabase(fileURL: url)))
        XCTAssertEqual(second[AppConfigurationKeys.App.marketColors], .redUp)
        XCTAssertEqual(second[displayKey], .amount)
        XCTAssertEqual(second[rangeKey], .threeMonths)
    }

    func testUnreadableValueFallsBackToDefaultAndCanBeReplaced() {
        let storage = MemoryAppConfigurationStore()
        storage.setValue(
            "retired_option",
            for: AppConfigurationKey<String>(namespace: rangeKey.namespace, name: rangeKey.name, defaultValue: "")
        )

        let preferences = UserPreferences(storage: storage)
        XCTAssertEqual(preferences[rangeKey], .oneDay)

        preferences[rangeKey] = .oneWeek
        XCTAssertEqual(UserPreferences(storage: storage)[rangeKey], .oneWeek)
    }

    func testLegacyImportKeepsExistingChoicesAndNeverOverwritesNewerOnes() throws {
        let suiteName = "UserPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("amount", forKey: "watchlists.changeDisplay")
        defaults.set("gainers", forKey: "watchlists.sortOrder")
        defaults.set(true, forKey: "assetDetail.tradingSupportExpanded")

        let storage = MemoryAppConfigurationStore()
        storage.setValue(.symbol, for: AppConfigurationKeys.Watchlists.sortOrder)
        LegacyPreferenceImporter(defaults: defaults, storage: storage).run()

        let preferences = UserPreferences(storage: storage)
        XCTAssertEqual(preferences[displayKey], .amount)
        XCTAssertEqual(preferences[AppConfigurationKeys.Watchlists.sortOrder], .symbol)
        XCTAssertTrue(preferences[AppConfigurationKeys.AssetDetail.isTradingSupportExpanded])
        XCTAssertNil(defaults.object(forKey: "watchlists.changeDisplay"))
    }

    func testSQLiteReadsExistingLocalScopeAndHandlesCorruptedBytes() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("legacy.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let database = try SQLiteDatabase(fileURL: url)
        _ = try SQLiteAppConfigurationStore(database: database)
        let encoded = try JSONEncoder().encode(WatchlistChangeDisplay.amount)
        try database.execute(
            """
            INSERT INTO configuration_values (scope, namespace, key, encoded_value, updated_at)
            VALUES (?, ?, ?, ?, ?)
            """,
            bindings: [
                .text("local"),
                .text(displayKey.namespace),
                .text(displayKey.name),
                .blob(encoded),
                .real(1)
            ]
        )
        try database.execute(
            """
            INSERT INTO configuration_values (scope, namespace, key, encoded_value, updated_at)
            VALUES (?, ?, ?, ?, ?)
            """,
            bindings: [
                .text("local"),
                .text(rangeKey.namespace),
                .text(rangeKey.name),
                .blob(Data([0xFF, 0x00, 0xFE])),
                .real(1)
            ]
        )

        let preferences = UserPreferences(storage: try SQLiteAppConfigurationStore(database: database))
        XCTAssertEqual(preferences[displayKey], .amount)
        XCTAssertEqual(preferences[rangeKey], .oneDay)
    }

    func testLegacyImportRetainsUserDefaultsWhenStorageWriteFails() throws {
        let suiteName = "UserPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("amount", forKey: "watchlists.changeDisplay")

        let storage = FailingConfigurationStore()
        LegacyPreferenceImporter(defaults: defaults, storage: storage).run()

        XCTAssertEqual(defaults.string(forKey: "watchlists.changeDisplay"), "amount")
    }
}

private final class FailingConfigurationStore: AppConfigurationStoring {
    func value<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value {
        key.defaultValue
    }

    func optionalValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) -> Value? {
        nil
    }

    func setValue<Value: Codable & Sendable>(_ value: Value, for key: AppConfigurationKey<Value>) {}

    func removeValue<Value: Codable & Sendable>(for key: AppConfigurationKey<Value>) {}
}
