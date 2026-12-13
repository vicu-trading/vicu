import Foundation

protocol WatchlistsServicing: Sendable {
    func fetchWatchlists(context: ActiveAccountContext) async throws -> [AlpacaWatchlist]
    func fetchWatchlist(id: String, context: ActiveAccountContext) async throws -> AlpacaWatchlist
    func createWatchlist(name: String, symbols: [String], context: ActiveAccountContext) async throws -> AlpacaWatchlist
    func updateWatchlist(
        id: String,
        name: String,
        symbols: [String],
        context: ActiveAccountContext
    ) async throws -> AlpacaWatchlist
    func deleteWatchlist(id: String, context: ActiveAccountContext) async throws
    func addSymbol(_ symbol: String, toWatchlist id: String, context: ActiveAccountContext) async throws -> AlpacaWatchlist
    func removeSymbol(_ symbol: String, fromWatchlist id: String, context: ActiveAccountContext) async throws -> AlpacaWatchlist
}

struct WatchlistsService: WatchlistsServicing {
    private static let localMutationLock = NSLock()

    private let markets: any MarketsServicing
    private let vicuTrading: (any VicuTradingServicing)?
    private let configurationStore: any AppConfigurationStoring
    private let brokers: BrokerCatalog

    init(
        markets: any MarketsServicing,
        vicuTrading: (any VicuTradingServicing)? = nil,
        configurationStore: any AppConfigurationStoring,
        brokers: BrokerCatalog = .app
    ) {
        self.markets = markets
        self.vicuTrading = vicuTrading
        self.configurationStore = configurationStore
        self.brokers = brokers
    }

    func fetchWatchlists(context: ActiveAccountContext) async throws -> [AlpacaWatchlist] {
        try await withManagedRemoteFallback(
            context: context,
            remote: { trading, target in
                try await trading.listWatchlists(target: target, includeAssets: true)
            },
            localFallback: {
                loadLocalWatchlists(context: context)
            }
        )
    }

    func fetchWatchlist(id: String, context: ActiveAccountContext) async throws -> AlpacaWatchlist {
        try await withManagedRemoteFallback(
            context: context,
            remote: { trading, target in
                try await trading.getWatchlist(target: target, watchlistID: id)
            },
            localFallback: {
                let existing = loadLocalWatchlists(context: context)
                guard let found = existing.first(where: { $0.id == id }) else {
                    throw APIClientError.requestFailed(statusCode: 404, message: "Watchlist not found.")
                }
                return found
            }
        )
    }

    func createWatchlist(
        name: String,
        symbols: [String],
        context: ActiveAccountContext
    ) async throws -> AlpacaWatchlist {
        let accountID = context.brokerAccountID
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = Self.normalizedSymbols(symbols)
        return try await withManagedRemoteFallback(
            context: context,
            remote: { trading, target in
                try await trading.createWatchlist(target: target, name: trimmedName, symbols: normalized)
            },
            localFallback: {
                let nowText = VicuProtoJSON.formatTimestamp(Date())
                let created = AlpacaWatchlist(
                    id: UUID().uuidString.lowercased(),
                    accountID: accountID,
                    name: trimmedName,
                    assets: normalized.map(Self.placeholderAsset(for:)),
                    createdAt: nowText,
                    updatedAt: nowText
                )
                mutateLocalWatchlists(context: context) { list in
                    list.append(created)
                }
                return created
            }
        )
    }

    func updateWatchlist(
        id: String,
        name: String,
        symbols: [String],
        context: ActiveAccountContext
    ) async throws -> AlpacaWatchlist {
        let accountID = context.brokerAccountID
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = Self.normalizedSymbols(symbols)
        return try await withManagedRemoteFallback(
            context: context,
            remote: { trading, target in
                try await trading.updateWatchlist(
                    target: target,
                    watchlistID: id,
                    name: trimmedName,
                    symbols: normalized
                )
            },
            localFallback: {
                let nowText = VicuProtoJSON.formatTimestamp(Date())
                var updatedItem: AlpacaWatchlist?
                mutateLocalWatchlists(context: context) { list in
                    guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
                    let existingAssetsBySymbol = Dictionary(
                        (list[idx].assets ?? []).map { ($0.symbol.uppercased(), $0) },
                        uniquingKeysWith: { first, _ in first }
                    )
                    let resolvedAssets = normalized.map { symbol in
                        existingAssetsBySymbol[symbol] ?? Self.placeholderAsset(for: symbol)
                    }
                    let next = AlpacaWatchlist(
                        id: id,
                        accountID: list[idx].accountID ?? accountID,
                        name: trimmedName,
                        assets: resolvedAssets,
                        createdAt: list[idx].createdAt ?? nowText,
                        updatedAt: nowText
                    )
                    list[idx] = next
                    updatedItem = next
                }
                guard let updatedItem else {
                    throw APIClientError.requestFailed(statusCode: 404, message: "Watchlist not found.")
                }
                return updatedItem
            }
        )
    }

    func deleteWatchlist(id: String, context: ActiveAccountContext) async throws {
        try await withManagedRemoteFallback(
            context: context,
            remote: { trading, target in
                try await trading.deleteWatchlist(target: target, watchlistID: id)
            },
            localFallback: {
                mutateLocalWatchlists(context: context) { list in
                    list.removeAll { $0.id == id }
                }
            }
        )
    }

    func addSymbol(
        _ symbol: String,
        toWatchlist id: String,
        context: ActiveAccountContext
    ) async throws -> AlpacaWatchlist {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return try await withManagedRemoteFallback(
            context: context,
            remote: { trading, target in
                try await trading.addWatchlistSymbol(target: target, watchlistID: id, symbol: normalizedSymbol)
            },
            localFallback: {
                let fetchedAsset = try? await markets.fetchInstrument(symbol: normalizedSymbol, context: context.market)
                let nowText = VicuProtoJSON.formatTimestamp(Date())
                var updatedItem: AlpacaWatchlist?
                mutateLocalWatchlists(context: context) { list in
                    guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
                    var assets = list[idx].assets ?? []
                    if !assets.contains(where: { $0.symbol.caseInsensitiveCompare(normalizedSymbol) == .orderedSame }) {
                        assets.append(fetchedAsset ?? Self.placeholderAsset(for: normalizedSymbol))
                    }
                    let next = AlpacaWatchlist(
                        id: list[idx].id,
                        accountID: list[idx].accountID,
                        name: list[idx].name,
                        assets: assets,
                        createdAt: list[idx].createdAt ?? nowText,
                        updatedAt: nowText
                    )
                    list[idx] = next
                    updatedItem = next
                }
                guard let updatedItem else {
                    throw APIClientError.requestFailed(statusCode: 404, message: "Watchlist not found.")
                }
                return updatedItem
            }
        )
    }

    func removeSymbol(
        _ symbol: String,
        fromWatchlist id: String,
        context: ActiveAccountContext
    ) async throws -> AlpacaWatchlist {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return try await withManagedRemoteFallback(
            context: context,
            remote: { trading, target in
                try await trading.removeWatchlistSymbol(target: target, watchlistID: id, symbol: normalizedSymbol)
            },
            localFallback: {
                let nowText = VicuProtoJSON.formatTimestamp(Date())
                var updatedItem: AlpacaWatchlist?
                mutateLocalWatchlists(context: context) { list in
                    guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
                    let assets = (list[idx].assets ?? []).filter {
                        $0.symbol.caseInsensitiveCompare(normalizedSymbol) != .orderedSame
                    }
                    let next = AlpacaWatchlist(
                        id: list[idx].id,
                        accountID: list[idx].accountID,
                        name: list[idx].name,
                        assets: assets,
                        createdAt: list[idx].createdAt ?? nowText,
                        updatedAt: nowText
                    )
                    list[idx] = next
                    updatedItem = next
                }
                guard let updatedItem else {
                    throw APIClientError.requestFailed(statusCode: 404, message: "Watchlist not found.")
                }
                return updatedItem
            }
        )
    }

    private func withManagedRemoteFallback<Result>(
        context: ActiveAccountContext,
        remote: (any VicuTradingServicing, VicuAccountTargetDTO) async throws -> Result,
        localFallback: () async throws -> Result
    ) async throws -> Result {
        guard brokers.isEnabled(.remoteWatchlists, for: context.brokerProvider), let vicuTrading else {
            return try await localFallback()
        }

        let target = VicuAccountTargetDTO(
            provider: context.brokerProvider,
            environment: context.environment,
            identityID: context.identityID
        )
        do {
            return try await remote(vicuTrading, target)
        } catch let serverError as VicuServerError where serverError.isUnimplemented {
            return try await localFallback()
        }
    }

    private func loadLocalWatchlists(context: ActiveAccountContext) -> [AlpacaWatchlist] {
        let key = AppConfigurationKeys.Watchlists.localWatchlists(scope: context.cacheScopeID)
        return Self.localMutationLock.withLock {
            configurationStore.value(for: key)
        }
    }

    private func mutateLocalWatchlists(
        context: ActiveAccountContext,
        _ mutation: (inout [AlpacaWatchlist]) -> Void
    ) {
        let key = AppConfigurationKeys.Watchlists.localWatchlists(scope: context.cacheScopeID)
        Self.localMutationLock.withLock {
            var current = configurationStore.value(for: key)
            mutation(&current)
            configurationStore.setValue(current, for: key)
        }
    }

    private static func normalizedSymbols(_ symbols: [String]) -> [String] {
        var seen = Set<String>()
        return symbols.compactMap { raw in
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { return nil }
            return cleaned
        }
    }

    private static func placeholderAsset(for symbol: String) -> AlpacaAsset {
        AlpacaAsset(
            id: symbol,
            assetClass: "us_equity",
            exchange: nil,
            symbol: symbol,
            name: nil,
            status: "active",
            tradable: nil,
            marginable: nil,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: nil,
            easyToBorrow: nil,
            borrowStatus: nil,
            fractionable: nil,
            attributes: nil
        )
    }
}
