import Foundation

extension AppModel {
    func fetchWatchlists() async throws -> [AlpacaWatchlist] {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let summaries = try await services.watchlists.fetchWatchlists(context: activeContext)
        guard !summaries.isEmpty else {
            return []
        }

        return summaries
    }

    func createWatchlist(name: String, symbols: [String]) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedName.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.nameRequired(locale: appLanguage.locale))
        }

        let watchlist = try await services.watchlists.createWatchlist(
            name: resolvedName,
            symbols: symbols,
            context: activeContext
        )
        synchronizeFavoritesWatchlistAfterUpsert(watchlist, context: activeContext)
        return watchlist
    }

    func updateWatchlist(id: String, name: String, symbols: [String], previousName: String? = nil) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedName.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.nameRequired(locale: appLanguage.locale))
        }

        let watchlist = try await services.watchlists.updateWatchlist(
            id: id,
            name: resolvedName,
            symbols: symbols,
            context: activeContext
        )
        if previousName?.caseInsensitiveCompare(Self.favoritesWatchlistName) == .orderedSame,
           watchlist.name.caseInsensitiveCompare(Self.favoritesWatchlistName) != .orderedSame {
            invalidateFavoritesWatchlist(context: activeContext)
        } else {
            synchronizeFavoritesWatchlistAfterUpsert(watchlist, context: activeContext)
        }
        return watchlist
    }

    func deleteWatchlist(_ watchlist: AlpacaWatchlist) async throws {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        try await services.watchlists.deleteWatchlist(id: watchlist.id, context: activeContext)
        if isFavoritesWatchlist(watchlist) {
            invalidateFavoritesWatchlist(context: activeContext)
        }
    }

    func addSymbol(_ symbol: String, to watchlist: AlpacaWatchlist) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = Self.normalizedWatchlistSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.invalidSymbol(locale: appLanguage.locale))
        }

        let updatedWatchlist = try await services.watchlists.addSymbol(
            normalizedSymbol,
            toWatchlist: watchlist.id,
            context: activeContext
        )
        synchronizeFavoritesWatchlistAfterUpsert(updatedWatchlist, context: activeContext)
        return updatedWatchlist
    }

    func removeSymbol(_ symbol: String, from watchlist: AlpacaWatchlist) async throws -> AlpacaWatchlist {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = Self.normalizedWatchlistSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.invalidSymbol(locale: appLanguage.locale))
        }

        let updatedWatchlist = try await services.watchlists.removeSymbol(
            normalizedSymbol,
            fromWatchlist: watchlist.id,
            context: activeContext
        )
        synchronizeFavoritesWatchlistAfterUpsert(updatedWatchlist, context: activeContext)
        return updatedWatchlist
    }

    func searchWatchlistAssets(query: String, limit: Int = 16) async throws -> [AlpacaAsset] {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else {
            return []
        }

        if vicuSession != nil {
            do {
                let hits = try await services.vicuCompany.searchCompanies(
                    query: normalizedQuery,
                    scope: .all,
                    symbols: [],
                    limit: limit,
                    localeIdentifier: appLanguage.locale.identifier
                )
                return hits.map { hit in
                    let localizedName = Self.localizedCompanyName(
                        nameEn: hit.nameEn,
                        nameZh: hit.nameZh,
                        nameHk: hit.nameHk,
                        locale: appLanguage.locale
                    )
                    if let localizedName {
                        resolvedCompanyNameCache[hit.symbol] = localizedName
                    }
                    return AlpacaAsset(
                        id: hit.symbol,
                        assetClass: "us_equity",
                        exchange: hit.exchange,
                        symbol: hit.symbol,
                        name: localizedName ?? hit.nameEn,
                        status: "active",
                        tradable: true,
                        marginable: nil,
                        maintenanceMarginRequirement: nil,
                        marginRequirementLong: nil,
                        marginRequirementShort: nil,
                        shortable: nil,
                        easyToBorrow: nil,
                        borrowStatus: nil,
                        fractionable: hit.isFractionable,
                        attributes: nil
                    )
                }
            } catch where error.isRequestCancellation || error is CancellationError {
                throw error
            } catch {
            }
        }

        if let index = try? await ensureSearchIndex(context: activeContext.market, allowStaleReturn: true),
           !index.isEmpty {
            let records = await Task.detached(priority: .userInitiated) {
                index.search(query: normalizedQuery, scope: .all, limit: limit)
            }.value
            if !records.isEmpty {
                return records.map(\.alpacaAsset)
            }
        }

        if let direct = await fetchDirectSearchAsset(symbol: normalizedQuery) {
            return [direct.alpacaAsset]
        }

        return []
    }

    func fetchWatchlistCompanyNames(symbols: [String]) async -> [String: String] {
        guard vicuSession != nil else {
            return [:]
        }

        let equitySymbols = WatchlistSymbolParser.quotableEquitySymbols(from: symbols)
        guard !equitySymbols.isEmpty else {
            return [:]
        }

        do {
            let briefs = try await services.vicuCompany.batchGetCompanyBriefs(
                symbols: equitySymbols,
                localeIdentifier: appLanguage.locale.identifier
            )
            var result: [String: String] = [:]
            result.reserveCapacity(briefs.count)
            for brief in briefs {
                guard let name = brief.displayName(locale: appLanguage.locale) else {
                    continue
                }
                let normalized = Self.normalizedWatchlistSymbol(brief.symbol)
                result[normalized] = name
                resolvedCompanyNameCache[normalized] = name
            }
            return result
        } catch {
            return [:]
        }
    }

    func fetchWatchlistQuotes(symbols: [String]) async throws -> [String: MarketActiveSymbol] {
        guard let activeContext = activeAccountContext else {
            return [:]
        }

        let equitySymbols = WatchlistSymbolParser.quotableEquitySymbols(from: symbols)
        guard !equitySymbols.isEmpty else {
            return [:]
        }

        var quotes: [String: MarketActiveSymbol] = [:]
        let batchSize = 100
        for start in stride(from: 0, to: equitySymbols.count, by: batchSize) {
            let batch = Array(equitySymbols[start..<min(start + batchSize, equitySymbols.count)])
            let fetched = try await services.markets.fetchMarketSymbols(symbols: batch, context: activeContext.market)
            for quote in fetched where quote.price != nil {
                quotes[Self.normalizedWatchlistSymbol(quote.symbol)] = quote
            }
        }

        guard isCurrentAccountContext(activeContext) else {
            throw CancellationError()
        }

        return quotes
    }

    private func synchronizeFavoritesWatchlistAfterUpsert(_ watchlist: AlpacaWatchlist, context: ActiveAccountContext) {
        guard isCurrentAccountContext(context) else { return }
        let wasFavorites = favoritesWatchlist?.id == watchlist.id
        let isFavoritesName = watchlist.name.caseInsensitiveCompare(Self.favoritesWatchlistName) == .orderedSame
        guard wasFavorites || isFavoritesName else {
            return
        }

        guard isFavoritesName else {
            invalidateFavoritesWatchlist(context: context)
            return
        }

        inFlightFavoriteSymbolsTask?.cancel()
        inFlightFavoriteSymbolsTask = nil
        favoriteCacheRevision += 1
        hasLoadedFavoriteMarketSymbols = true
        favoriteMarketSymbolsUpdatedAt = Date()
        favoritesWatchlist = watchlist
        isLoadingFavoriteMarketSymbols = false
        favoriteMarketSymbolsError = nil
        updateFavoriteMarketSymbols(from: watchlist)
        persistFavoriteMarketSymbolsCache(context: context)
    }

    private func isFavoritesWatchlist(_ watchlist: AlpacaWatchlist) -> Bool {
        favoritesWatchlist?.id == watchlist.id
            || watchlist.name.caseInsensitiveCompare(Self.favoritesWatchlistName) == .orderedSame
    }

    private static func localizedCompanyName(
        nameEn: String?,
        nameZh: String?,
        nameHk: String?,
        locale: Locale
    ) -> String? {
        if locale.language.languageCode?.identifier == "zh" {
            let prefersTraditional = locale.language.script?.identifier == "Hant"
            if let chinese = prefersTraditional ? (nameHk ?? nameZh) : (nameZh ?? nameHk),
               !chinese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return chinese
            }
        }
        if let nameEn, !nameEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nameEn
        }
        return nil
    }

    private static func normalizedWatchlistSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}
