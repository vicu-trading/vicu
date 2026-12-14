import Foundation

extension AppModel {
    func isFavoriteMarketSymbol(_ symbol: String) -> Bool {
        watchlistsStore.isFavorite(symbol)
    }

    func toggleFavoriteMarketSymbol(_ symbol: String) async throws {
        try await watchlistsStore.toggleFavorite(symbol, app: self)
    }

    var watchlistImportConnections: [VicuLinkedIdentity] {
        (vicuSession?.connections ?? []).filter { identity in
            identity.oauthConnected
                && identity.brokerProvider.map { services.brokers.isEnabled(.watchlistImport, for: $0) } == true
        }
    }

    func searchWatchlistAssets(query: String, limit: Int = 16) async throws -> [AlpacaAsset] {
        guard let activeContext = marketContext else {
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

        if let index = try? await ensureSearchIndex(context: activeContext, allowStaleReturn: true),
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
                let normalized = WatchlistSymbolParser.listSymbol(from: brief.symbol)
                result[normalized] = name
                resolvedCompanyNameCache[normalized] = name
            }
            return result
        } catch {
            return [:]
        }
    }

    func fetchWatchlistQuotes(symbols: [String]) async throws -> [String: MarketActiveSymbol] {
        guard let activeContext = marketContext else {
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
            let fetched = try await services.markets.fetchMarketSymbols(symbols: batch, context: activeContext)
            for quote in fetched where quote.price != nil {
                quotes[WatchlistSymbolParser.listSymbol(from: quote.symbol)] = quote
            }
        }

        guard isCurrentMarketContext(activeContext) else {
            throw CancellationError()
        }

        return quotes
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
}
