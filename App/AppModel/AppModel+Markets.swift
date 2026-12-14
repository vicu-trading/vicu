import Foundation

extension AppModel {
    func hydrateCachedMarketsFromDisk() async {
        guard let activeContext = marketContext else {
            return
        }

        let overviewKey = AppPageCacheKeys.marketOverview(context: activeContext)

        let pageCache = services.pageCache
        let cachedOverview = await withCheckedContinuation { continuation in
            marketCacheQueue.async {
                continuation.resume(returning: pageCache.value(MarketOverview.self, for: overviewKey, allowStale: true))
            }
        }
        guard isCurrentMarketContext(activeContext) else {
            return
        }

        if cachedMarketOverview == nil, let cachedOverview {
            cachedMarketOverview = cachedOverview.value
            cachedMarketOverviewAt = cachedOverview.cachedAt
            isMarketOverviewFromStaleCache = !cachedOverview.isFresh
        }
    }

    func prewarmMarketsIfNeeded() {
        guard let activeContext = marketContext else {
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.hydrateCachedMarketsFromDisk()
            await self.hydrateCachedThemesFromDisk()
            guard self.isCurrentMarketContext(activeContext) else {
                return
            }

            async let overviewWarmup: Void = {
                _ = try? await self.fetchMarketOverview(forceRefresh: false)
            }()
            async let themesWarmup: Void = {
                _ = try? await self.fetchInvestmentThemes(forceRefresh: false)
            }()
            async let watchlistsWarmup: Void = self.watchlistsStore.load(app: self)
            async let searchIndexWarmup: Void = self.prewarmSearchIndexIfNeeded()
            _ = await (overviewWarmup, themesWarmup, watchlistsWarmup, searchIndexWarmup)
        }
    }

    func prewarmSearchIndexIfNeeded() async {
        guard let activeContext = marketContext else {
            return
        }

        if assetCache.searchIndex == nil {
            await hydrateSearchIndexFromDisk(context: activeContext)
        }

        guard isCurrentMarketContext(activeContext) else {
            return
        }

        let needsNetworkRefresh = assetCache.searchIndex == nil
            || assetCache.isSearchIndexStale
            || assetCache.searchIndexDate.map { Date().timeIntervalSince($0) >= assetCache.marketAssetsTTL } ?? true

        if needsNetworkRefresh {
            _ = try? await ensureSearchIndex(context: activeContext, allowStaleReturn: false)
        }
    }

    func hydrateSearchIndexFromDisk(context: MarketContext? = nil) async {
        guard let activeContext = context ?? marketContext else {
            return
        }

        if assetCache.searchIndex != nil {
            return
        }

        let cacheKey = AppPageCacheKeys.marketAssets(context: activeContext)
        let pageCache = services.pageCache
        let lookup: PageCacheLookup<[SearchableAssetRecord]>? = await withCheckedContinuation { continuation in
            marketCacheQueue.async {
                let value = pageCache.value([SearchableAssetRecord].self, for: cacheKey, allowStale: true)
                continuation.resume(returning: value)
            }
        }
        guard isCurrentMarketContext(activeContext), let lookup, !lookup.value.isEmpty else {
            return
        }

        let index = await Task.detached(priority: .userInitiated) {
            MarketSearchIndex(records: lookup.value)
        }.value
        guard isCurrentMarketContext(activeContext), assetCache.searchIndex == nil else {
            return
        }

        assetCache.searchIndex = index
        assetCache.searchIndexDate = lookup.cachedAt
        assetCache.isSearchIndexStale = !lookup.isFresh
    }

    func searchIndexSnapshot() -> MarketSearchIndex? {
        assetCache.searchIndex
    }

    func searchIndexTimestamp() -> Date? {
        assetCache.searchIndexDate
    }

    func lookupSearchAsset(symbol: String) -> SearchableAssetRecord? {
        let normalized = normalizedMarketSymbol(symbol)
        guard !normalized.isEmpty else { return nil }

        if let record = assetCache.searchIndex?.record(forSymbol: normalized) {
            return record
        }
        return nil
    }

    func cachedCompanyName(for symbol: String) -> String? {
        let normalized = normalizedMarketSymbol(symbol)
        guard !normalized.isEmpty else { return nil }

        func clean(_ candidate: String?) -> String? {
            guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty,
                  trimmed != AppFormatter.placeholder else {
                return nil
            }
            return trimmed
        }

        if let cached = clean(resolvedCompanyNameCache[normalized]) {
            return cached
        }
        if let searchName = clean(lookupSearchAsset(symbol: normalized)?.displayName) {
            return searchName
        }
        if let activeName = clean(cachedMarketOverview?.mostActive.first(where: {
            normalizedMarketSymbol($0.symbol) == normalized
        })?.companyName) {
            return activeName
        }
        for list in searchCache.popularSymbolsCache.values {
            if let popularName = clean(list.first(where: {
                normalizedMarketSymbol($0.symbol) == normalized
            })?.companyName) {
                return popularName
            }
        }
        return nil
    }

    func localFallbackSearchRecords() -> [SearchableAssetRecord] {
        var seen = Set<String>()
        var records: [SearchableAssetRecord] = []

        func appendRecord(_ record: SearchableAssetRecord) {
            let key = normalizedMarketSymbol(record.symbol)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            records.append(record)
        }

        for position in portfolio.positions where position.assetCategory != .option {
            let symbol = normalizedMarketSymbol(position.symbol)
            let name = resolvedCompanyNameCache[symbol]
                ?? cachedMarketOverview?.mostActive.first(where: { normalizedMarketSymbol($0.symbol) == symbol })?.companyName
            appendRecord(
                SearchableAssetRecord(
                    id: position.assetID ?? symbol,
                    symbol: symbol,
                    name: name,
                    exchange: position.exchange,
                    assetClass: position.assetClass,
                    tradable: true
                )
            )
        }

        for symbol in watchlistsStore.watchlists.flatMap(\.symbols) {
            appendRecord(SearchableAssetRecord(id: symbol, symbol: symbol, name: resolvedCompanyNameCache[symbol]))
        }

        for leader in cachedMarketOverview?.mostActive ?? [] {
            appendRecord(
                SearchableAssetRecord(
                    id: leader.symbol,
                    symbol: normalizedMarketSymbol(leader.symbol),
                    name: leader.companyName
                )
            )
        }

        for cachedPopular in searchCache.popularSymbolsCache.values {
            for item in cachedPopular {
                appendRecord(
                    SearchableAssetRecord(
                        id: item.symbol,
                        symbol: normalizedMarketSymbol(item.symbol),
                        name: item.companyName
                    )
                )
            }
        }

        return records
    }

    func cachedSearchQuotesSnapshot() -> [String: MarketActiveSymbol] {
        var quotes: [String: MarketActiveSymbol] = [:]
        let now = Date()

        for list in searchCache.popularSymbolsCache.values {
            for item in list where item.price != nil {
                quotes[normalizedMarketSymbol(item.symbol)] = item
            }
        }

        if let overview = cachedMarketOverview {
            for indexQuote in overview.indexQuotes where indexQuote.price != nil {
                let key = normalizedMarketSymbol(indexQuote.symbol)
                quotes[key] = MarketActiveSymbol(
                    symbol: key,
                    companyName: lookupSearchAsset(symbol: key)?.displayName ?? indexQuote.title,
                    price: indexQuote.price,
                    change: indexQuote.change,
                    percentChange: indexQuote.percentChange,
                    volume: nil,
                    tradeCount: nil
                )
            }

            for active in overview.mostActive where active.price != nil {
                quotes[normalizedMarketSymbol(active.symbol)] = active
            }
        }

        for position in portfolio.positions {
            guard let price = NumberParser.double(from: position.currentPrice), price > 0 else { continue }
            let key = normalizedMarketSymbol(position.symbol)
            let pct = NumberParser.double(from: position.changeToday)
            let lastday = NumberParser.double(from: position.lastDayPrice)
            quotes[key] = MarketActiveSymbol(
                symbol: key,
                companyName: lookupSearchAsset(symbol: key)?.displayName,
                price: price,
                change: lastday.map { price - $0 },
                percentChange: pct,
                volume: nil,
                tradeCount: nil
            )
        }

        for (key, quote) in watchlistsStore.quotes where quote.price != nil {
            quotes[key] = quote
        }

        for (key, entry) in searchCache.quoteCache where now.timeIntervalSince(entry.cachedAt) < searchCache.quoteCacheTTL {
            quotes[key] = entry.value
        }

        return quotes
    }

    func cachedSearchQuote(forSymbol symbol: String) -> MarketActiveSymbol? {
        let key = normalizedMarketSymbol(symbol)
        guard !key.isEmpty else { return nil }

        if let entry = searchCache.quoteCache[key],
           Date().timeIntervalSince(entry.cachedAt) < searchCache.quoteCacheTTL {
            return entry.value
        }

        if let watchedQuote = watchlistsStore.quote(for: symbol), watchedQuote.price != nil {
            return watchedQuote
        }

        if let position = portfolio.positions.first(where: { normalizedMarketSymbol($0.symbol) == key }),
           let price = NumberParser.double(from: position.currentPrice), price > 0 {
            let pct = NumberParser.double(from: position.changeToday)
            let lastday = NumberParser.double(from: position.lastDayPrice)
            let change = lastday.map { price - $0 }
            return MarketActiveSymbol(
                symbol: key,
                companyName: lookupSearchAsset(symbol: key)?.displayName,
                price: price,
                change: change,
                percentChange: pct,
                volume: nil,
                tradeCount: nil
            )
        }

        if let active = cachedMarketOverview?.mostActive.first(where: { normalizedMarketSymbol($0.symbol) == key }),
           active.price != nil {
            return active
        }

        if let indexQuote = cachedMarketOverview?.indexQuotes.first(where: { normalizedMarketSymbol($0.symbol) == key }),
           indexQuote.price != nil {
            return MarketActiveSymbol(
                symbol: key,
                companyName: lookupSearchAsset(symbol: key)?.displayName ?? indexQuote.title,
                price: indexQuote.price,
                change: indexQuote.change,
                percentChange: indexQuote.percentChange,
                volume: nil,
                tradeCount: nil
            )
        }

        for list in searchCache.popularSymbolsCache.values {
            if let popular = list.first(where: { normalizedMarketSymbol($0.symbol) == key }),
               popular.price != nil {
                return popular
            }
        }

        return nil
    }

    func fetchSearchQuotes(forSymbols symbols: [String]) async -> [String: MarketActiveSymbol] {
        guard let activeContext = marketContext else {
            return [:]
        }

        let normalized = Self.normalizedMarketSymbols(symbols)
        guard !normalized.isEmpty else {
            return [:]
        }

        let now = Date()
        var resolved: [String: MarketActiveSymbol] = [:]
        var missing: [String] = []

        for symbol in normalized {
            if let entry = searchCache.quoteCache[symbol],
               now.timeIntervalSince(entry.cachedAt) < searchCache.quoteCacheTTL {
                resolved[symbol] = entry.value
            } else {
                missing.append(symbol)
            }
        }

        guard !missing.isEmpty else {
            return resolved
        }

        let fetched = (try? await services.markets.fetchMarketSymbols(symbols: missing, context: activeContext)) ?? []
        guard isCurrentMarketContext(activeContext) else {
            return resolved
        }

        let fetchedAt = Date()
        for quote in fetched {
            let key = normalizedMarketSymbol(quote.symbol)
            guard !key.isEmpty else { continue }
            if quote.price != nil {
                searchCache.quoteCache[key] = TimedCacheEntry(value: quote, cachedAt: fetchedAt)
                resolved[key] = quote
            }
        }
        return resolved
    }

    func fetchDirectSearchAsset(symbol: String) async -> SearchableAssetRecord? {
        guard let activeContext = marketContext else {
            return nil
        }

        let normalized = normalizedMarketSymbol(symbol)
        guard MarketSearchIndex.looksLikeTicker(normalized) else {
            return nil
        }

        if let existing = lookupSearchAsset(symbol: normalized) {
            return existing
        }

        guard let asset = try? await services.markets.fetchAsset(
            symbolOrAssetID: normalized,
            context: activeContext
        ) else {
            return nil
        }

        guard asset.status?.lowercased() == "active" else {
            return nil
        }
        return SearchableAssetRecord(asset: asset)
    }

    func ensureSearchIndex(
        context: MarketContext? = nil,
        allowStaleReturn: Bool = true
    ) async throws -> MarketSearchIndex {
        guard let activeContext = context ?? marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        if assetCache.searchIndex == nil {
            await hydrateSearchIndexFromDisk(context: activeContext)
        }

        if let existing = assetCache.searchIndex, !existing.isEmpty {
            let isFresh = !assetCache.isSearchIndexStale
                && (assetCache.searchIndexDate.map { Date().timeIntervalSince($0) < assetCache.marketAssetsTTL } ?? false)
            if isFresh {
                return existing
            }
            if allowStaleReturn {
                if assetCache.inFlightSearchIndexTask == nil {
                    Task { @MainActor [weak self] in
                        _ = try? await self?.refreshSearchIndexFromNetwork(context: activeContext)
                    }
                }
                return existing
            }
        }

        return try await refreshSearchIndexFromNetwork(context: activeContext)
    }

    private func refreshSearchIndexFromNetwork(context activeContext: MarketContext) async throws -> MarketSearchIndex {
        if let existingTask = assetCache.inFlightSearchIndexTask {
            return try await existingTask.value
        }

        let marketsService = services.markets
        let pageCache = services.pageCache
        let cacheKey = AppPageCacheKeys.marketAssets(context: activeContext)
        let cacheQueue = marketCacheQueue

        let task = Task<MarketSearchIndex, Error> { @MainActor [weak self] in
            let fetchedAssets = try await marketsService.fetchMarketAssets(context: activeContext)
            try Task.checkCancellation()

            let (index, records) = await Task.detached(priority: .userInitiated) {
                let built = MarketSearchIndex(assets: fetchedAssets)
                return (built, built.records)
            }.value
            try Task.checkCancellation()

            guard let self, self.isCurrentMarketContext(activeContext) else {
                throw CancellationError()
            }

            self.assetCache.searchIndex = index
            self.assetCache.searchIndexDate = Date()
            self.assetCache.isSearchIndexStale = false

            cacheQueue.async {
                pageCache.setValue(records, for: cacheKey, policy: .marketAssets)
            }

            return index
        }

        assetCache.inFlightSearchIndexTask = task
        defer {
            if assetCache.inFlightSearchIndexTask == task {
                assetCache.inFlightSearchIndexTask = nil
            }
        }
        return try await task.value
    }

    func recentSearchSymbols() -> [String] {
        guard let activeContext = marketContext else { return [] }
        return Self.normalizedMarketSymbols(
            services.configurationStore.value(for: AppConfigurationKeys.Search.recentSymbols(context: activeContext))
        )
    }

    func recordRecentSearchSymbol(_ symbol: String) {
        guard let activeContext = marketContext else { return }
        let normalized = normalizedMarketSymbol(symbol)
        guard !normalized.isEmpty else { return }

        var symbols = recentSearchSymbols().filter { $0 != normalized }
        symbols.insert(normalized, at: 0)
        if symbols.count > 10 {
            symbols = Array(symbols.prefix(10))
        }
        services.configurationStore.setValue(
            symbols,
            for: AppConfigurationKeys.Search.recentSymbols(context: activeContext)
        )
    }

    func removeRecentSearchSymbol(_ symbol: String) {
        guard let activeContext = marketContext else { return }
        let normalized = normalizedMarketSymbol(symbol)
        let updated = recentSearchSymbols().filter { $0 != normalized }
        services.configurationStore.setValue(
            updated,
            for: AppConfigurationKeys.Search.recentSymbols(context: activeContext)
        )
    }

    func clearRecentSearchSymbols() {
        guard let activeContext = marketContext else { return }
        services.configurationStore.removeValue(
            for: AppConfigurationKeys.Search.recentSymbols(context: activeContext)
        )
    }

    func cachedPopularMarketSymbols(sort: MarketMostActiveSort, limit: Int = 12) -> [MarketActiveSymbol]? {
        if let cached = searchCache.popularSymbolsCache[sort], !cached.isEmpty {
            return Array(cached.prefix(limit))
        }
        return nil
    }

    func fetchMarketOverview(forceRefresh: Bool = false) async throws -> MarketOverview {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        if !forceRefresh, cachedMarketOverview == nil {
            await hydrateCachedMarketsFromDisk()
            guard isCurrentMarketContext(activeContext) else {
                throw CancellationError()
            }
        }

        if !forceRefresh,
           !isMarketOverviewFromStaleCache, let cachedMarketOverview,
           let cachedAt = cachedMarketOverviewAt,
           Date().timeIntervalSince(cachedAt) < PageCachePolicy.marketOverview.freshTimeToLive {
            return cachedMarketOverview
        }

        if !forceRefresh, let existingTask = inFlightMarketOverviewTask {
            return try await existingTask.value
        }

        inFlightMarketOverviewTask?.cancel()
        let task = Task<MarketOverview, Error> { @MainActor in
            defer {
                if !Task.isCancelled { inFlightMarketOverviewTask = nil }
            }
            do {
                let overview = try await services.markets.fetchMarketOverview(context: activeContext)
                try Task.checkCancellation()
                guard isCurrentMarketContext(activeContext) else { throw CancellationError() }

                cachedMarketOverview = overview
                cachedMarketOverviewAt = Date()
                isMarketOverviewFromStaleCache = false
                let cacheKey = AppPageCacheKeys.marketOverview(context: activeContext)
                let pageCache = services.pageCache
                marketCacheQueue.async {
                    pageCache.setValue(overview, for: cacheKey, policy: .marketOverview)
                }
                return overview
            } catch {
                try Task.checkCancellation()
                guard isCurrentMarketContext(activeContext) else { throw CancellationError() }
                isMarketOverviewFromStaleCache = cachedMarketOverview != nil
                throw error
            }
        }
        inFlightMarketOverviewTask = task
        return try await task.value
    }

    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed = .iex) async throws -> [MarketIndexQuote] {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return try await services.markets.fetchMarketIndexQuotes(feed: feed, context: activeContext)
    }

    func fetchAsset(symbolOrAssetID: String) async throws -> AlpacaAsset {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let asset = try await services.markets.fetchAsset(
            symbolOrAssetID: symbolOrAssetID,
            context: activeContext
        )
        cacheResolvedCompanyName(for: asset, query: symbolOrAssetID)
        return asset
    }

    func fetchInstrument(symbol: String) async throws -> AlpacaAsset {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let instrument = try await services.markets.fetchInstrument(
            symbol: symbol,
            context: activeContext
        )
        cacheResolvedCompanyName(for: instrument, query: symbol)
        return instrument
    }

    private func cacheResolvedCompanyName(for asset: AlpacaAsset, query: String) {
        if let name = asset.name?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty,
           name != AppFormatter.placeholder {
            let normalizedQuery = normalizedMarketSymbol(query)
            let normalizedAsset = normalizedMarketSymbol(asset.symbol)
            if !normalizedQuery.isEmpty {
                resolvedCompanyNameCache[normalizedQuery] = name
            }
            if !normalizedAsset.isEmpty {
                resolvedCompanyNameCache[normalizedAsset] = name
            }
        }
    }

    func fetchAssetDetailSnapshot(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaMarketDataFeed = .iex
    ) async throws -> AssetDetailSnapshot {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return try await services.markets.fetchAssetDetail(
            symbol: symbol,
            range: range,
            feed: feed,
            context: activeContext
        )
    }

    func fetchAssetSnapshot(symbol: String, feed: AlpacaMarketDataFeed = .iex) async throws -> AlpacaStockSnapshot? {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        if feed == .overnight {
            return try await fetchResolvedAssetSnapshot(symbol: symbol, feed: feed).snapshot
        }

        return try await services.markets.fetchStockSnapshot(symbol: symbol, feed: feed, context: activeContext)
    }

    func fetchResolvedAssetSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed = .iex
    ) async throws -> AlpacaResolvedStockSnapshot {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return try await services.markets.fetchCurrentStockSnapshot(
            symbol: symbol,
            feed: feed,
            context: activeContext
        )
    }

    func fetchLatestStockBar(
        symbol: String,
        feed: AlpacaMarketDataFeed = .iex
    ) async throws -> AlpacaMarketBar? {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return try await services.markets.fetchLatestStockBar(
            symbol: symbol,
            feed: feed,
            context: activeContext
        )
    }

    func fetchAssetOptionChain(
        symbol: String,
        type: AlpacaOptionContractType? = nil,
        expirationDate: String? = nil,
        limit: Int = 250,
        pageToken: String? = nil,
        forceReload: Bool = false
    ) async throws -> AlpacaOptionChainPage {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
        }

        let resolvedLimit = min(max(limit, 1), 1000)
        let cacheKey = OptionChainPageCacheKey(
            symbol: normalizedSymbol,
            type: type,
            expirationDate: expirationDate,
            limit: resolvedLimit,
            pageToken: pageToken
        )

        if !forceReload,
           let cachedEntry = optionCache.chainPageCache[cacheKey],
           Date().timeIntervalSince(cachedEntry.cachedAt) < optionCache.chainPageCacheTTL {
            return cachedEntry.value
        }

        let page = try await services.markets.fetchOptionChain(
            symbol: normalizedSymbol,
            feed: .indicative,
            type: type,
            expirationDate: expirationDate,
            limit: resolvedLimit,
            pageToken: pageToken,
            context: activeContext
        )
        optionCache.chainPageCache[cacheKey] = TimedCacheEntry(value: page, cachedAt: Date())
        return page
    }

    func fetchAssetOptionExpirations(
        symbol: String,
        forceReload: Bool = false
    ) async throws -> [String] {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return []
        }

        let startDate = Self.optionExpirationDateString()
        let endDate = Self.optionExpirationDateString(daysAfter: Self.optionExpirationHorizonDays)
        let cacheKey = OptionExpirationCacheKey(
            symbol: normalizedSymbol,
            startDate: startDate,
            endDate: endDate
        )

        if !forceReload,
           let cachedEntry = optionCache.expirationCache[cacheKey],
           Date().timeIntervalSince(cachedEntry.cachedAt) < optionCache.expirationCacheTTL {
            return cachedEntry.value
        }

        var expirations = Set<String>()
        var pageToken: String?

        repeat {
            let page = try await services.markets.fetchOptionContracts(
                symbol: normalizedSymbol,
                expirationDateGTE: startDate,
                expirationDateLTE: endDate,
                limit: Self.optionExpirationPageSize,
                pageToken: pageToken,
                context: activeContext
            )

            for contract in page.contracts {
                if let expirationDate = contract.expirationDate, !expirationDate.isEmpty {
                    expirations.insert(expirationDate)
                }
            }

            pageToken = page.nextPageToken
        } while pageToken != nil

        let sortedExpirations = expirations.sorted()
        optionCache.expirationCache[cacheKey] = TimedCacheEntry(
            value: sortedExpirations,
            cachedAt: Date()
        )
        return sortedExpirations
    }

    func fetchOptionSnapshot(
        symbol: String,
        forceReload: Bool = false
    ) async throws -> AlpacaOptionSnapshot? {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return nil
        }

        let cacheKey = OptionSnapshotCacheKey(symbol: normalizedSymbol)
        if !forceReload,
           let cachedEntry = optionCache.snapshotCache[cacheKey],
           Date().timeIntervalSince(cachedEntry.cachedAt) < optionCache.snapshotCacheTTL {
            return cachedEntry.value
        }

        let page = try await services.markets.fetchOptionSnapshots(
            symbols: [normalizedSymbol],
            feed: .indicative,
            limit: 1,
            pageToken: nil,
            context: activeContext
        )
        let snapshot = page.snapshots.first { $0.contractSymbol == normalizedSymbol } ?? page.snapshots.first
        optionCache.snapshotCache[cacheKey] = TimedCacheEntry(value: snapshot, cachedAt: Date())
        return snapshot
    }

    func fetchLatestOptionTrade(
        symbol: String,
        forceReload: Bool = false
    ) async throws -> AlpacaOptionTrade? {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return nil
        }

        let cacheKey = OptionLatestTradeCacheKey(symbol: normalizedSymbol)
        if !forceReload,
           let cachedEntry = optionCache.latestTradeCache[cacheKey],
           Date().timeIntervalSince(cachedEntry.cachedAt) < optionCache.latestTradeCacheTTL {
            return cachedEntry.value
        }

        let trades = try await services.markets.fetchLatestOptionTrades(
            symbols: [normalizedSymbol],
            feed: .indicative,
            context: activeContext
        )
        let trade = trades[normalizedSymbol] ?? trades.values.first
        optionCache.latestTradeCache[cacheKey] = TimedCacheEntry(value: trade, cachedAt: Date())
        return trade
    }

    func fetchOptionBars(
        symbol: String,
        range: AssetChartRange,
        limit: Int = 10_000,
        pageToken: String? = nil,
        forceReload: Bool = false
    ) async throws -> AlpacaOptionBarsPage {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return AlpacaOptionBarsPage(bars: [], nextPageToken: nil)
        }

        let resolvedLimit = min(max(limit, 1), 10_000)
        let cacheKey = OptionBarsPageCacheKey(
            symbol: normalizedSymbol,
            range: range,
            limit: resolvedLimit,
            pageToken: pageToken
        )

        if !forceReload,
           let cachedEntry = optionCache.barsPageCache[cacheKey],
           Date().timeIntervalSince(cachedEntry.cachedAt) < optionCache.barsPageCacheTTL {
            return cachedEntry.value
        }

        let page = try await services.markets.fetchOptionBars(
            symbol: normalizedSymbol,
            range: range,
            feed: .indicative,
            limit: resolvedLimit,
            pageToken: pageToken,
            sort: .asc,
            context: activeContext
        )
        optionCache.barsPageCache[cacheKey] = TimedCacheEntry(value: page, cachedAt: Date())
        return page
    }

    func fetchOptionTrades(
        symbol: String,
        range: AssetChartRange,
        limit: Int = 100,
        pageToken: String? = nil,
        forceReload: Bool = false
    ) async throws -> AlpacaOptionTradesPage {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return AlpacaOptionTradesPage(trades: [], nextPageToken: nil)
        }

        let resolvedLimit = min(max(limit, 1), 500)
        let cacheKey = OptionTradesPageCacheKey(
            symbol: normalizedSymbol,
            range: range,
            limit: resolvedLimit,
            pageToken: pageToken
        )

        if !forceReload,
           let cachedEntry = optionCache.tradesPageCache[cacheKey],
           Date().timeIntervalSince(cachedEntry.cachedAt) < optionCache.tradesPageCacheTTL {
            return cachedEntry.value
        }

        let page = try await services.markets.fetchOptionTrades(
            symbol: normalizedSymbol,
            range: range,
            feed: .indicative,
            limit: resolvedLimit,
            pageToken: pageToken,
            sort: .desc,
            context: activeContext
        )
        optionCache.tradesPageCache[cacheKey] = TimedCacheEntry(value: page, cachedAt: Date())
        return page
    }

    func fetchAssetNews(
        symbol: String,
        start: Date,
        limit: Int = 50,
        pageToken: String? = nil,
        forceReload: Bool = false
    ) async throws -> AlpacaNewsPage {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return AlpacaNewsPage(articles: [], nextPageToken: nil)
        }

        let resolvedLimit = min(max(limit, 1), 50)
        let cacheKey = NewsPageCacheKey(
            symbol: normalizedSymbol,
            startDay: Self.newsCacheDayKey(start),
            limit: resolvedLimit,
            pageToken: pageToken
        )

        if !forceReload,
           let cachedEntry = newsCache.pageCache[cacheKey],
           Date().timeIntervalSince(cachedEntry.cachedAt) < newsCache.pageCacheTTL {
            return cachedEntry.value
        }

        let page = try await services.markets.fetchNews(
            symbols: [normalizedSymbol],
            start: start,
            end: nil,
            limit: resolvedLimit,
            pageToken: pageToken,
            context: activeContext
        )
        newsCache.pageCache[cacheKey] = TimedCacheEntry(value: page, cachedAt: Date())
        return page
    }

    func fetchOpenPosition(symbol: String) async throws -> Holding? {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return nil
        }

        return try await services.trade.fetchOpenPosition(
            symbolOrAssetID: normalizedSymbol,
            context: activeContext
        )
    }

    func fetchOpenPositions(symbols: [String]) async throws -> [String: Holding] {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let wanted = Set(symbols.map(normalizedMarketSymbol).filter { !$0.isEmpty })
        guard !wanted.isEmpty else {
            return [:]
        }

        var matches: [String: Holding] = [:]
        for position in try await services.portfolio.fetchPositions(context: activeContext) {
            let symbol = normalizedMarketSymbol(position.symbol)
            if wanted.contains(symbol), matches[symbol] == nil {
                matches[symbol] = position
            }
        }
        return matches
    }

    func fetchTradeCoreContext(symbol: String, feed: AlpacaMarketDataFeed = .iex) async throws -> TradeContext {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            throw APIClientError.underlying(L10n.Order.missingSymbol(locale: appLanguage.locale))
        }

        async let accountRequest = services.trade.fetchAccount(context: activeContext)
        async let positionRequest = services.trade.fetchOpenPosition(
            symbolOrAssetID: normalizedSymbol,
            context: activeContext
        )
        async let assetRequest = services.markets.fetchAsset(symbolOrAssetID: normalizedSymbol, context: activeContext.market)

        let (account, position, asset) = try await (
            accountRequest,
            positionRequest,
            assetRequest
        )

        return TradeContext(
            account: account,
            asset: asset,
            position: position,
            snapshot: nil,
            feed: feed,
            activeSession: nil
        )
    }

    func fetchTradeSnapshot(symbol: String, feed: AlpacaMarketDataFeed = .iex) async throws -> AlpacaResolvedStockSnapshot {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            throw APIClientError.underlying(L10n.Order.missingSymbol(locale: appLanguage.locale))
        }

        return try await services.markets.fetchCurrentStockSnapshot(
            symbol: normalizedSymbol,
            feed: feed,
            context: activeContext.market
        )
    }

    func fetchSearchPopularMarketSymbols(limit: Int = 12, sort: MarketMostActiveSort = .volume) async throws -> [MarketActiveSymbol] {
        guard let activeContext = marketContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        if let searchPopularSymbolsCache = searchCache.popularSymbolsCache[sort],
           let searchPopularSymbolsCacheDate = searchCache.popularSymbolsCacheDate[sort],
           Date().timeIntervalSince(searchPopularSymbolsCacheDate) < searchCache.popularSymbolsCacheTTL {
            let enriched = enrichPopularSymbolsWithCompanyNames(searchPopularSymbolsCache)
            return Array(enriched.prefix(limit))
        }

        let rankedSymbols = try await services.markets.fetchMostActiveMarketSymbols(
            top: limit,
            sort: sort,
            context: activeContext
        )
        try Task.checkCancellation()
        guard isCurrentMarketContext(activeContext) else { throw CancellationError() }
        let symbols = Self.normalizedMarketSymbols(rankedSymbols.map(\.symbol))
        guard !symbols.isEmpty else {
            searchCache.popularSymbolsCache[sort] = []
            searchCache.popularSymbolsCacheDate[sort] = Date()
            return []
        }

        async let quotesRequest = services.markets.fetchMarketSymbols(symbols: symbols, context: activeContext)
        if assetCache.searchIndex == nil {
            await hydrateSearchIndexFromDisk(context: activeContext)
        }

        let quotes = (try? await quotesRequest) ?? []
        let now = Date()
        let quotesBySymbol = quotes.reduce(into: [String: MarketActiveSymbol]()) { result, quote in
            let key = normalizedMarketSymbol(quote.symbol)
            result[key] = quote
            if quote.price != nil {
                searchCache.quoteCache[key] = TimedCacheEntry(value: quote, cachedAt: now)
            }
        }
        let rankedBySymbol = rankedSymbols.reduce(into: [String: MarketActiveSymbol]()) { result, symbol in
            result[normalizedMarketSymbol(symbol.symbol)] = symbol
        }

        let popularSymbols = symbols.map { symbol in
            let rankedSymbol = rankedBySymbol[symbol]
            let quote = quotesBySymbol[symbol]
            let resolvedName = rankedSymbol?.companyName
                ?? assetCache.searchIndex?.companyName(forSymbol: symbol)
                ?? resolvedCompanyNameCache[symbol]
                ?? cachedMarketOverview?.mostActive.first(where: { normalizedMarketSymbol($0.symbol) == symbol })?.companyName
            return MarketActiveSymbol(
                symbol: symbol,
                companyName: resolvedName,
                price: quote?.price ?? rankedSymbol?.price,
                change: quote?.change ?? rankedSymbol?.change,
                percentChange: quote?.percentChange ?? rankedSymbol?.percentChange,
                volume: rankedSymbol?.volume ?? quote?.volume,
                tradeCount: rankedSymbol?.tradeCount ?? quote?.tradeCount
            )
        }

        try Task.checkCancellation()
        guard isCurrentMarketContext(activeContext) else { throw CancellationError() }
        searchCache.popularSymbolsCache[sort] = popularSymbols
        searchCache.popularSymbolsCacheDate[sort] = Date()
        return popularSymbols
    }

    func enrichPopularSymbolsWithCompanyNames(_ symbols: [MarketActiveSymbol]) -> [MarketActiveSymbol] {
        guard !symbols.isEmpty else { return symbols }
        return symbols.map { item in
            let existing = item.companyName?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing, !existing.isEmpty {
                return item
            }
            let key = normalizedMarketSymbol(item.symbol)
            let resolvedName = assetCache.searchIndex?.companyName(forSymbol: key)
                ?? resolvedCompanyNameCache[key]
                ?? cachedMarketOverview?.mostActive.first(where: { normalizedMarketSymbol($0.symbol) == key })?.companyName
            guard let resolvedName else {
                return item
            }
            return MarketActiveSymbol(
                symbol: item.symbol,
                companyName: resolvedName,
                price: item.price,
                change: item.change,
                percentChange: item.percentChange,
                volume: item.volume,
                tradeCount: item.tradeCount
            )
        }
    }

    func resetMarketOverviewCache() {
        inFlightMarketOverviewTask?.cancel()
        inFlightMarketOverviewTask = nil
        cachedMarketOverview = nil
        cachedMarketOverviewAt = nil
        isMarketOverviewFromStaleCache = false
    }

    func resetMarketSearchCaches() {
        assetCache.inFlightSearchIndexTask?.cancel()
        assetCache.inFlightSearchIndexTask = nil
        assetCache.searchIndex = nil
        assetCache.searchIndexDate = nil
        assetCache.isSearchIndexStale = false
        searchCache.popularSymbolsCache = [:]
        searchCache.popularSymbolsCacheDate = [:]
        searchCache.quoteCache = [:]
        newsCache.pageCache = [:]
        optionCache.chainPageCache = [:]
        optionCache.expirationCache = [:]
        optionCache.snapshotCache = [:]
        optionCache.latestTradeCache = [:]
        optionCache.barsPageCache = [:]
        optionCache.tradesPageCache = [:]
        symbolOrdersCache = [:]
        resolvedCompanyNameCache = [:]
    }

    private static let optionExpirationPageSize = 10_000
    private static let optionExpirationHorizonDays = 365 * 3

    private nonisolated static func optionExpirationDateString(daysAfter days: Int = 0, from date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let resolvedDate = calendar.date(byAdding: .day, value: days, to: date) ?? date
        let components = calendar.dateComponents([.year, .month, .day], from: resolvedDate)

        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 1970,
            components.month ?? 1,
            components.day ?? 1
        )
    }

    private nonisolated static func newsCacheDayKey(_ date: Date) -> String {
        let day = Calendar(identifier: .gregorian).startOfDay(for: date)
        return String(Int(day.timeIntervalSince1970))
    }

    nonisolated static func normalizedMarketSymbols(_ symbols: [String]) -> [String] {
        var seenSymbols = Set<String>()
        return symbols.compactMap { symbol in
            let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !normalizedSymbol.isEmpty, !seenSymbols.contains(normalizedSymbol) else {
                return nil
            }

            seenSymbols.insert(normalizedSymbol)
            return normalizedSymbol
        }
    }
}
