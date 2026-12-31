import Foundation

extension BrokerCatalog {
    static let app = BrokerCatalog(
        modules: [AlpacaModule(), LongbridgeModule(), WebullModule()],
        flags: LocalFeatureFlags.allOn
    )
}
