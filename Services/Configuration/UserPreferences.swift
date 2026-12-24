import Foundation
import Observation
import SwiftUI

@MainActor
final class UserPreferences {
    private let storage: any AppConfigurationStoring
    private var entries: [AppConfigurationStorageID: AnyObject] = [:]

    init(storage: any AppConfigurationStoring) {
        self.storage = storage
    }

    subscript<Value: Codable & Sendable & Equatable>(key: AppConfigurationKey<Value>) -> Value {
        get { entry(for: key).value }
        set {
            let entry = entry(for: key)
            guard entry.value != newValue else {
                return
            }
            entry.value = newValue
            storage.setValue(newValue, for: key)
        }
    }

    private func entry<Value: Codable & Sendable & Equatable>(
        for key: AppConfigurationKey<Value>
    ) -> UserPreferenceEntry<Value> {
        let id = AppConfigurationStorageID(key)
        if let entry = entries[id] as? UserPreferenceEntry<Value> {
            return entry
        }
        let entry = UserPreferenceEntry(value: storage.value(for: key))
        entries[id] = entry
        return entry
    }
}

@MainActor
@Observable
private final class UserPreferenceEntry<Value> {
    var value: Value

    init(value: Value) {
        self.value = value
    }
}

@MainActor
@propertyWrapper
struct UserPreference<Value: Codable & Sendable & Equatable>: DynamicProperty {
    @Environment(AppModel.self) private var app
    private let key: AppConfigurationKey<Value>

    init(_ key: AppConfigurationKey<Value>) {
        self.key = key
    }

    var wrappedValue: Value {
        get { app.preferences[key] }
        nonmutating set { app.preferences[key] = newValue }
    }

    var projectedValue: Binding<Value> {
        let preferences = app.preferences
        let key = key
        return Binding(
            get: { preferences[key] },
            set: { preferences[key] = $0 }
        )
    }
}

struct LegacyPreferenceImporter {
    let defaults: UserDefaults
    let storage: any AppConfigurationStoring

    func run() {
        importValue("watchlists.changeDisplay", as: AppConfigurationKeys.Watchlists.changeDisplay)
        importValue("watchlists.sortOrder", as: AppConfigurationKeys.Watchlists.sortOrder)
        importValue("markets.segment", as: AppConfigurationKeys.Markets.segment)
        importValue("signals.selected_horizon", as: AppConfigurationKeys.Signals.selectedHorizon)
        importValue("assetDetail.tradingSupportExpanded", as: AppConfigurationKeys.AssetDetail.isTradingSupportExpanded)
    }

    private func importValue<Value: RawRepresentable & Codable & Sendable>(
        _ legacyName: String,
        as key: AppConfigurationKey<Value>
    ) where Value.RawValue == String {
        store(defaults.string(forKey: legacyName).flatMap(Value.init(rawValue:)), from: legacyName, as: key)
    }

    private func importValue(_ legacyName: String, as key: AppConfigurationKey<Bool>) {
        store(defaults.object(forKey: legacyName) as? Bool, from: legacyName, as: key)
    }

    private func store<Value: Codable & Sendable>(
        _ legacyValue: Value?,
        from legacyName: String,
        as key: AppConfigurationKey<Value>
    ) {
        guard let legacyValue else {
            return
        }
        if storage.optionalValue(for: key) == nil {
            storage.setValue(legacyValue, for: key)
        }
        if storage.optionalValue(for: key) != nil {
            defaults.removeObject(forKey: legacyName)
        }
    }
}
