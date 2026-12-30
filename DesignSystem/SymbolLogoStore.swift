import Foundation
import Observation

@MainActor
final class SymbolLogoStore {
    @MainActor
    @Observable
    fileprivate final class Entry {
        var logo: AssetLogo?

        init(_ logo: AssetLogo?) {
            self.logo = logo
        }
    }

    private static let batchDelay: Duration = .milliseconds(40)
    private static let persistDelay: Duration = .milliseconds(500)
    private static let foundLifetime: TimeInterval = 6 * 60 * 60
    private static let missingLifetime: TimeInterval = 10 * 60
    private static let retryInterval: TimeInterval = 30
    private static let maxPersistedLogos = 400

    private let service: any VicuCompanyServicing
    private let configurationStore: any AppConfigurationStoring
    private let onLogoRemoved: (@MainActor (String) -> Void)?
    private var persisted: [AssetLogo]
    private var entries: [String: Entry] = [:]
    private var nextCheckAt: [String: Date] = [:]
    private var appliedRevision: [String: UInt64] = [:]
    private var nextRevision: UInt64 = 0
    private var pending: Set<String> = []
    private var inFlight: Set<String> = []
    private var batchTask: Task<Void, Never>?
    private var persistTask: Task<Void, Never>?

    init(
        service: any VicuCompanyServicing,
        configurationStore: any AppConfigurationStoring,
        onLogoRemoved: (@MainActor (String) -> Void)? = nil
    ) {
        self.service = service
        self.configurationStore = configurationStore
        self.onLogoRemoved = onLogoRemoved
        persisted = configurationStore.value(for: AppConfigurationKeys.Logos.published)
        for logo in persisted {
            entries[logo.symbol] = Entry(logo)
        }
    }

    deinit {
        batchTask?.cancel()
        persistTask?.cancel()
    }

    nonisolated static func logoSymbol(
        for symbol: String,
        assetClass: String? = nil,
        assetCategory: PositionAssetCategory? = nil
    ) -> String? {
        let category = assetCategory ?? PositionAssetCategory(symbol: symbol, assetClass: assetClass)
        guard category == .stock || category == .etf else { return nil }

        let normalizedClass = assetClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard normalizedClass.isEmpty
            || ["equity", "stock", "etf"].contains(where: normalizedClass.contains) else {
            return nil
        }
        return WatchlistSymbolParser.canonicalEquitySymbol(from: symbol)
    }

    func logo(for symbol: String) -> AssetLogo? {
        entry(for: symbol).logo
    }

    func load(_ symbol: String) {
        guard !inFlight.contains(symbol), isDue(symbol) else { return }
        pending.insert(symbol)
        guard batchTask == nil else { return }
        batchTask = Task { [weak self] in
            try? await Task.sleep(for: Self.batchDelay)
            await self?.loadPending()
        }
    }

    func loadDetail(_ symbol: String) async {
        guard !symbol.isEmpty else { return }
        let startedRevision = bumpRevision()
        do {
            if let logo = try await service.getAssetLogo(symbol: symbol) {
                apply([logo], requested: [symbol], revision: bumpRevision())
            } else if (appliedRevision[symbol] ?? 0) <= startedRevision {
                nextCheckAt[symbol] = Date().addingTimeInterval(Self.retryInterval)
            }
        } catch {
        }
    }

    private func loadPending() async {
        let symbols = Array(pending)
        pending.removeAll()
        batchTask = nil
        guard !symbols.isEmpty else { return }
        inFlight.formUnion(symbols)

        for start in stride(from: 0, to: symbols.count, by: VicuCompanyClient.maxBatchSymbols) {
            let batch = Array(symbols[start..<min(start + VicuCompanyClient.maxBatchSymbols, symbols.count)])
            let requestRevision = bumpRevision()
            do {
                let logos = try await service.batchGetAssetLogos(symbols: batch)
                apply(logos, requested: batch, revision: requestRevision)
            } catch {
                if Self.shouldBackoff(after: error) {
                    let retryAt = Date().addingTimeInterval(Self.retryInterval)
                    for symbol in batch where (appliedRevision[symbol] ?? 0) <= requestRevision {
                        nextCheckAt[symbol] = retryAt
                    }
                }
            }
            inFlight.subtract(batch)
        }
    }

    private static func shouldBackoff(after error: Error) -> Bool {
        if error is CancellationError { return false }
        if case APIClientError.cancelled = error { return false }
        if case VicuServerError.unauthenticatedSession = error { return false }
        return true
    }

    private func bumpRevision() -> UInt64 {
        nextRevision &+= 1
        return nextRevision
    }

    private func apply(
        _ logos: [AssetLogo],
        requested: [String],
        revision: UInt64
    ) {
        let found = Dictionary(logos.map { ($0.symbol, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Date()
        var changed: Set<String> = []
        var removed: [String] = []

        for symbol in requested {
            guard revision >= (appliedRevision[symbol] ?? 0) else { continue }
            appliedRevision[symbol] = revision
            let logo = found[symbol]
            nextCheckAt[symbol] = now.addingTimeInterval(logo == nil ? Self.missingLifetime : Self.foundLifetime)
            let entry = entry(for: symbol)
            guard entry.logo != logo else { continue }
            let hadLogo = entry.logo != nil
            entry.logo = logo
            changed.insert(symbol)
            if hadLogo, logo == nil {
                removed.append(symbol)
            }
        }

        guard !changed.isEmpty else { return }
        for symbol in removed {
            onLogoRemoved?(symbol)
        }
        let updated = changed.compactMap { found[$0] }
        persisted = Array((updated + persisted.filter { !changed.contains($0.symbol) }).prefix(Self.maxPersistedLogos))
        schedulePersist()
    }

    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.persistDelay)
            guard !Task.isCancelled, let self else { return }
            self.persistTask = nil
            self.configurationStore.setValue(self.persisted, for: AppConfigurationKeys.Logos.published)
        }
    }

    private func entry(for symbol: String) -> Entry {
        if let entry = entries[symbol] { return entry }
        let entry = Entry(nil)
        entries[symbol] = entry
        return entry
    }

    private func isDue(_ symbol: String) -> Bool {
        guard let nextCheck = nextCheckAt[symbol] else { return true }
        return nextCheck <= Date()
    }
}
