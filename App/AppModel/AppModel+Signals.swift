import Foundation

extension AppModel {
    func fetchSymbolSignals(symbol: String) async throws -> SymbolSignals {
        try await services.vicuSignals.fetchSymbolSignals(symbol: symbol)
    }
}
