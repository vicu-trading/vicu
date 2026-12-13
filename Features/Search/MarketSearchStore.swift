import Foundation
import Observation

struct MarketSearchRowModel: Identifiable, Equatable, Sendable {
    let symbol: String
    let assetClass: String?
    let companyName: String?
    let nameZh: String?
    let nameHk: String?
    let exchange: String?
    let isETF: Bool
    let isFractionable: Bool
    let isHeld: Bool
    let isExactMatch: Bool
    let price: Double?
    let percentChange: Double?
    let priceText: String?
    let percentChangeText: String?
    let isPositive: Bool

    var id: String { symbol }

    var hasQuote: Bool {
        price != nil
    }

    nonisolated static func make(
        from record: SearchableAssetRecord,
        queryUpper: String,
        owned: Set<String>,
        quote: MarketActiveSymbol?
    ) -> MarketSearchRowModel {
        let price = quote?.price
        let percentChange = quote?.percentChange
        return MarketSearchRowModel(
            symbol: record.symbol,
            assetClass: record.assetClass,
            companyName: record.displayName,
            nameZh: nil,
            nameHk: nil,
            exchange: record.exchange,
            isETF: record.isETF,
            isFractionable: record.fractionable,
            isHeld: owned.contains(record.symbol),
            isExactMatch: record.symbol == queryUpper,
            price: price,
            percentChange: percentChange,
            priceText: price.map { AppFormatter.price($0, category: .stock) },
            percentChangeText: percentChange.map { AppFormatter.signedPercent($0) },
            isPositive: quote?.isPositive ?? true
        )
    }

    nonisolated static func make(
        from hit: CompanySearchHit,
        queryUpper: String,
        owned: Set<String>,
        quote: MarketActiveSymbol?
    ) -> MarketSearchRowModel {
        let price = quote?.price
        let percentChange = quote?.percentChange
        return MarketSearchRowModel(
            symbol: hit.symbol,
            assetClass: "us_equity",
            companyName: hit.nameEn,
            nameZh: hit.nameZh,
            nameHk: hit.nameHk,
            exchange: hit.exchange,
            isETF: hit.isETF,
            isFractionable: hit.isFractionable,
            isHeld: owned.contains(hit.symbol),
            isExactMatch: hit.symbol == queryUpper,
            price: price,
            percentChange: percentChange,
            priceText: price.map { AppFormatter.price($0, category: .stock) },
            percentChangeText: percentChange.map { AppFormatter.signedPercent($0) },
            isPositive: quote?.isPositive ?? true
        )
    }

    nonisolated func displayName(locale: Locale) -> String? {
        guard locale.language.languageCode?.identifier == "zh" else {
            return companyName
        }
        let prefersTraditional = locale.language.script?.identifier == "Hant"
        let chinese = prefersTraditional ? (nameHk ?? nameZh) : (nameZh ?? nameHk)
        return chinese ?? companyName
    }

    nonisolated func updatingQuote(_ quote: MarketActiveSymbol) -> MarketSearchRowModel {
        MarketSearchRowModel(
            symbol: symbol,
            assetClass: assetClass,
            companyName: companyName,
            nameZh: nameZh,
            nameHk: nameHk,
            exchange: exchange,
            isETF: isETF,
            isFractionable: isFractionable,
            isHeld: isHeld,
            isExactMatch: isExactMatch,
            price: quote.price,
            percentChange: quote.percentChange,
            priceText: quote.price.map { AppFormatter.price($0, category: .stock) },
            percentChangeText: quote.percentChange.map { AppFormatter.signedPercent($0) },
            isPositive: quote.isPositive
        )
    }
}

@MainActor
@Observable
final class MarketSearchStore {
    var scope: MarketSearchScope = .all
    var popularSort: MarketMostActiveSort = .trades
    var showsAllPopular = false

    var recentSymbols: [String] = []
    var popularSymbols: [MarketActiveSymbol] = []
    var results: [MarketSearchRowModel] = []
    var activeQuery: String = ""

    var isLoadingPopular = false
    var hasLoadedPopularOnce = false
    var isCatalogSyncing = false
    var isSearching = false
    var isAwaitingServerResults = false
    var didServerSearchFail = false
    var lastCatalogErrorMessage: String?

    var shouldShowPopularSkeleton: Bool {
        popularSymbols.isEmpty && (isLoadingPopular || !hasLoadedPopularOnce)
    }

    var shouldShowResultsSkeleton: Bool {
        results.isEmpty && (isSearching || isAwaitingServerResults)
    }

    var shouldShowTrendingSection: Bool {
        !popularSymbols.isEmpty || shouldShowPopularSkeleton
    }

    @ObservationIgnored private var indexWarmupTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var quoteEnrichmentTask: Task<Void, Never>?
    @ObservationIgnored private var directLookupTask: Task<Void, Never>?
    @ObservationIgnored private var serverSearchTask: Task<Void, Never>?
    @ObservationIgnored private var serverAppliedGeneration: Int?
    @ObservationIgnored private var serverSearchUnavailableUntil: Date?
    @ObservationIgnored private var popularTask: Task<Void, Never>?
    @ObservationIgnored private var activeSearchGeneration = 0
    @ObservationIgnored private var lastContextID: String?
    @ObservationIgnored private var lastAppliedIndexTimestamp: Date?

    func handleContextAppearance(contextID: String, app: AppModel) async {
        if let previousContext = lastContextID, previousContext != contextID {
            resetForContextChange()
        }
        lastContextID = contextID
        await onAppear(app: app)
    }

    func onAppear(app: AppModel) async {
        syncRecentSymbols(app: app)
        if let cachedPopular = app.cachedPopularMarketSymbols(sort: popularSort), !cachedPopular.isEmpty {
            popularSymbols = app.enrichPopularSymbolsWithCompanyNames(cachedPopular)
            hasLoadedPopularOnce = true
        }

        startCatalogWarmupIfNeeded(app: app)
        loadPopularSymbols(app: app, force: false)
        await app.refreshFavoriteMarketSymbols()
    }

    func onDisappear() {
        searchTask?.cancel()
        searchTask = nil
        quoteEnrichmentTask?.cancel()
        quoteEnrichmentTask = nil
        directLookupTask?.cancel()
        directLookupTask = nil
        serverSearchTask?.cancel()
        serverSearchTask = nil
        popularTask?.cancel()
        popularTask = nil
        isLoadingPopular = false
        isSearching = false
        isAwaitingServerResults = false
    }

    func resetForContextChange() {
        indexWarmupTask?.cancel()
        indexWarmupTask = nil
        searchTask?.cancel()
        searchTask = nil
        quoteEnrichmentTask?.cancel()
        quoteEnrichmentTask = nil
        directLookupTask?.cancel()
        directLookupTask = nil
        serverSearchTask?.cancel()
        serverSearchTask = nil
        popularTask?.cancel()
        popularTask = nil

        activeSearchGeneration += 1
        serverAppliedGeneration = nil
        serverSearchUnavailableUntil = nil
        activeQuery = ""
        isAwaitingServerResults = false
        lastAppliedIndexTimestamp = nil
        scope = .all
        showsAllPopular = false
        recentSymbols = []
        popularSymbols = []
        results = []
        isLoadingPopular = false
        hasLoadedPopularOnce = false
        isCatalogSyncing = false
        isSearching = false
        lastCatalogErrorMessage = nil
    }

    func clearActiveSearch() {
        searchTask?.cancel()
        searchTask = nil
        quoteEnrichmentTask?.cancel()
        quoteEnrichmentTask = nil
        directLookupTask?.cancel()
        directLookupTask = nil
        serverSearchTask?.cancel()
        serverSearchTask = nil

        activeSearchGeneration += 1
        serverAppliedGeneration = nil
        activeQuery = ""
        results = []
        scope = .all
        isSearching = false
        isAwaitingServerResults = false
        didServerSearchFail = false
    }

    func resumePendingEnrichmentIfNeeded(query rawQuery: String, app: AppModel) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, app.canBrowseMarkets else { return }

        if activeQuery != query || results.isEmpty {
            updateQuery(query, app: app, immediate: true)
            return
        }

        let generation = activeSearchGeneration
        if serverAppliedGeneration != generation, serverSearchTask == nil {
            scheduleServerSearch(query: query, app: app, generation: generation, immediate: true)
        }

        let topRows = Array(results.prefix(8))
        if quoteEnrichmentTask == nil, topRows.contains(where: { !$0.hasQuote }) {
            scheduleQuoteEnrichment(
                symbols: topRows.map(\.symbol),
                app: app,
                generation: generation,
                immediate: true
            )
        }
    }

    func syncRecentSymbols(app: AppModel) {
        let latest = app.recentSearchSymbols()
        if recentSymbols != latest {
            recentSymbols = latest
        }
    }

    func refresh(app: AppModel) async {
        guard app.canBrowseMarkets else { return }

        serverSearchUnavailableUntil = nil
        syncRecentSymbols(app: app)
        async let favoritesRefresh: Void = app.refreshFavoriteMarketSymbols(forceReload: true)
        async let popularRefresh: Void = refreshPopularSymbolsNow(app: app)
        async let indexRefresh: Void = refreshSearchIndexNow(app: app)
        _ = await (favoritesRefresh, popularRefresh, indexRefresh)
    }

    private func refreshSearchIndexNow(app: AppModel) async {
        if let refreshed = try? await app.ensureSearchIndex(allowStaleReturn: false), !refreshed.isEmpty {
            applyIndexIfNewer(refreshed, timestamp: app.searchIndexTimestamp(), app: app)
        }
    }

    func updateQuery(_ rawQuery: String, app: AppModel, immediate: Bool = false, retry: Bool = false) {
        let normalized = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        activeQuery = normalized

        searchTask?.cancel()
        searchTask = nil
        quoteEnrichmentTask?.cancel()
        quoteEnrichmentTask = nil
        directLookupTask?.cancel()
        directLookupTask = nil
        serverSearchTask?.cancel()
        serverSearchTask = nil
        didServerSearchFail = false

        if retry {
            serverSearchUnavailableUntil = nil
        }

        guard !normalized.isEmpty, app.canBrowseMarkets else {
            activeSearchGeneration += 1
            results = []
            isSearching = false
            isAwaitingServerResults = false
            return
        }

        activeSearchGeneration += 1
        let generation = activeSearchGeneration

        scheduleServerSearch(query: normalized, app: app, generation: generation, immediate: immediate)

        if let index = app.searchIndexSnapshot(), !index.isEmpty {
            executeIndexedSearch(
                query: normalized,
                scope: scope,
                index: index,
                app: app,
                generation: generation,
                immediate: immediate
            )
            return
        }

        let queryUpper = MarketSearchIndex.normalizedTickerQuery(normalized)
        let fallbackRecords = app.localFallbackSearchRecords()
        if !fallbackRecords.isEmpty {
            let fallbackIndex = MarketSearchIndex(records: fallbackRecords)
            let owned = ownedSymbolSet(app: app)
            let favorites = favoriteSymbolSet(app: app)
            let quotesSnapshot = app.cachedSearchQuotesSnapshot()
            let localMatches = fallbackIndex.search(
                query: normalized,
                scope: scope,
                ownedSymbols: owned,
                favoriteSymbols: favorites,
                limit: 12
            )
            results = localMatches.map { record in
                MarketSearchRowModel.make(
                    from: record,
                    queryUpper: queryUpper,
                    owned: owned,
                    quote: quotesSnapshot[record.symbol]
                )
            }
        } else {
            results = []
        }

        isSearching = true
        startCatalogWarmupIfNeeded(app: app)

        if MarketSearchIndex.looksLikeTicker(normalized),
           !results.contains(where: { $0.symbol == queryUpper }) {
            directLookupTask = Task { @MainActor [weak self] in
                guard let self else { return }
                if !immediate {
                    try? await Task.sleep(for: .milliseconds(160))
                }
                guard !Task.isCancelled, self.activeSearchGeneration == generation else { return }
                if let directRecord = await app.fetchDirectSearchAsset(symbol: queryUpper) {
                    guard !Task.isCancelled, self.activeSearchGeneration == generation else { return }
                    let owned = self.ownedSymbolSet(app: app)
                    let directRow = MarketSearchRowModel.make(
                        from: directRecord,
                        queryUpper: queryUpper,
                        owned: owned,
                        quote: app.cachedSearchQuote(forSymbol: directRecord.symbol)
                    )
                    if self.serverAppliedGeneration != generation,
                       !self.results.contains(where: { $0.symbol == directRow.symbol }) {
                        self.results.insert(directRow, at: 0)
                        self.isSearching = false
                        self.scheduleQuoteEnrichment(
                            symbols: [directRow.symbol],
                            app: app,
                            generation: generation,
                            immediate: true
                        )
                    }
                }
            }
        }
    }

    func updateScope(_ newScope: MarketSearchScope, app: AppModel) {
        guard scope != newScope else { return }
        scope = newScope
        if !activeQuery.isEmpty {
            updateQuery(activeQuery, app: app, immediate: true)
        }
    }

    func updatePopularSort(_ newSort: MarketMostActiveSort, app: AppModel) {
        guard popularSort != newSort else { return }
        popularSort = newSort
        showsAllPopular = false
        loadPopularSymbols(app: app, force: false)
    }

    func loadPopularSymbols(app: AppModel, force: Bool) {
        popularTask?.cancel()
        let sort = popularSort

        guard app.canBrowseMarkets else {
            popularSymbols = []
            isLoadingPopular = false
            hasLoadedPopularOnce = true
            return
        }

        if !force, let cached = app.cachedPopularMarketSymbols(sort: sort), !cached.isEmpty {
            popularSymbols = app.enrichPopularSymbolsWithCompanyNames(cached)
            hasLoadedPopularOnce = true
        }

        isLoadingPopular = popularSymbols.isEmpty
        popularTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.popularSort == sort {
                    self.isLoadingPopular = false
                }
            }
            do {
                let symbols = try await app.fetchSearchPopularMarketSymbols(limit: 12, sort: sort)
                guard !Task.isCancelled, self.popularSort == sort else { return }
                self.popularSymbols = app.enrichPopularSymbolsWithCompanyNames(symbols)
                self.hasLoadedPopularOnce = true
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled, self.popularSort == sort else { return }
                self.hasLoadedPopularOnce = true
            }
        }
    }

    func consumeCatalogErrorMessage() -> String? {
        defer { lastCatalogErrorMessage = nil }
        return lastCatalogErrorMessage
    }

    func recordRecentSelection(_ symbol: String, app: AppModel) {
        app.recordRecentSearchSymbol(symbol)
        recentSymbols = app.recentSearchSymbols()
    }

    func removeRecentSymbol(_ symbol: String, app: AppModel) {
        app.removeRecentSearchSymbol(symbol)
        recentSymbols = app.recentSearchSymbols()
    }

    func clearRecentSymbols(app: AppModel) {
        app.clearRecentSearchSymbols()
        recentSymbols = []
    }

    var displayedPopularSymbols: [MarketActiveSymbol] {
        if showsAllPopular || popularSymbols.count <= 6 {
            return popularSymbols
        }
        return Array(popularSymbols.prefix(6))
    }

    var canExpandPopularSymbols: Bool {
        !showsAllPopular && popularSymbols.count > 6
    }

    private func refreshPopularSymbolsNow(app: AppModel) async {
        let sort = popularSort
        if popularSymbols.isEmpty {
            isLoadingPopular = true
        }
        defer {
            if popularSort == sort {
                isLoadingPopular = false
            }
        }
        do {
            let symbols = try await app.fetchSearchPopularMarketSymbols(limit: 12, sort: sort)
            guard !Task.isCancelled, popularSort == sort else { return }
            popularSymbols = app.enrichPopularSymbolsWithCompanyNames(symbols)
            hasLoadedPopularOnce = true
        } catch where error.isRequestCancellation {
            return
        } catch {
            hasLoadedPopularOnce = true
        }
    }

    private func startCatalogWarmupIfNeeded(app: AppModel) {
        guard app.canBrowseMarkets else { return }
        guard indexWarmupTask == nil else { return }

        if app.searchIndexSnapshot() == nil {
            isCatalogSyncing = true
        }

        indexWarmupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isCatalogSyncing = false
                self.indexWarmupTask = nil
                if app.searchIndexSnapshot() == nil {
                    self.isSearching = false
                }
            }

            if app.searchIndexSnapshot() == nil {
                await app.hydrateSearchIndexFromDisk()
            }

            if let diskIndex = app.searchIndexSnapshot(), !diskIndex.isEmpty {
                self.isCatalogSyncing = false
                self.applyIndexIfNewer(diskIndex, timestamp: app.searchIndexTimestamp(), app: app)
            }

            do {
                let resolved = try await app.ensureSearchIndex(allowStaleReturn: true)
                guard !Task.isCancelled else { return }
                if !resolved.isEmpty {
                    self.applyIndexIfNewer(resolved, timestamp: app.searchIndexTimestamp(), app: app)
                } else {
                    self.isSearching = false
                }
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if app.searchIndexSnapshot() == nil {
                    self.isSearching = false
                    if !self.activeQuery.isEmpty, self.serverAppliedGeneration != self.activeSearchGeneration {
                        self.lastCatalogErrorMessage = APIErrorDisplayMessage.message(
                            for: error,
                            locale: app.appLanguage.locale
                        )
                    }
                }
            }
        }
    }

    private func applyIndexIfNewer(
        _ index: MarketSearchIndex,
        timestamp: Date?,
        app: AppModel
    ) {
        if let timestamp, let lastApplied = lastAppliedIndexTimestamp, timestamp <= lastApplied {
            return
        }
        lastAppliedIndexTimestamp = timestamp ?? Date()

        if !popularSymbols.isEmpty {
            popularSymbols = app.enrichPopularSymbolsWithCompanyNames(popularSymbols)
        }

        if !activeQuery.isEmpty, serverAppliedGeneration != activeSearchGeneration {
            let generation = activeSearchGeneration
            executeIndexedSearch(
                query: activeQuery,
                scope: scope,
                index: index,
                app: app,
                generation: generation,
                immediate: true
            )
        }
    }

    private func executeIndexedSearch(
        query: String,
        scope: MarketSearchScope,
        index: MarketSearchIndex,
        app: AppModel,
        generation: Int,
        immediate: Bool
    ) {
        let owned = ownedSymbolSet(app: app)
        let favorites = favoriteSymbolSet(app: app)
        let quotesSnapshot = app.cachedSearchQuotesSnapshot()
        let queryUpper = MarketSearchIndex.normalizedTickerQuery(query)

        searchTask?.cancel()
        searchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if !immediate {
                try? await Task.sleep(for: .milliseconds(55))
                guard !Task.isCancelled, self.activeSearchGeneration == generation else {
                    return
                }
            }

            let rows = await Task.detached(priority: .userInitiated) {
                let matchedRecords = index.search(
                    query: query,
                    scope: scope,
                    ownedSymbols: owned,
                    favoriteSymbols: favorites,
                    limit: 16
                )
                return matchedRecords.map { record in
                    MarketSearchRowModel.make(
                        from: record,
                        queryUpper: queryUpper,
                        owned: owned,
                        quote: quotesSnapshot[record.symbol]
                    )
                }
            }.value

            guard !Task.isCancelled,
                  self.activeSearchGeneration == generation,
                  self.serverAppliedGeneration != generation
            else {
                return
            }

            if self.results != rows {
                self.results = rows
            }
            self.isSearching = false

            let symbolsToEnrich = Array(rows.prefix(8).map(\.symbol))
            if !symbolsToEnrich.isEmpty {
                self.scheduleQuoteEnrichment(
                    symbols: symbolsToEnrich,
                    app: app,
                    generation: generation,
                    immediate: immediate
                )
            }
        }
    }

    private func scheduleServerSearch(
        query: String,
        app: AppModel,
        generation: Int,
        immediate: Bool
    ) {
        if let unavailableUntil = serverSearchUnavailableUntil, unavailableUntil > Date() {
            isAwaitingServerResults = false
            return
        }

        let owned = ownedSymbolSet(app: app)
        let serverScope: CompanySearchScope
        var restrictedSymbols: [String] = []
        switch scope {
        case .all:
            serverScope = .all
        case .etf:
            serverScope = .etf
        case .fractional:
            serverScope = .fractionable
        case .saved:
            serverScope = .all
            restrictedSymbols = VicuCompanyClient.sanitizeRestrictedSymbols(
                Array(owned.union(favoriteSymbolSet(app: app)))
            ).sorted()
            guard !restrictedSymbols.isEmpty else {
                isAwaitingServerResults = false
                return
            }
        }

        let service = app.services.vicuCompany
        let localeIdentifier = app.appLanguage.locale.identifier
        let queryUpper = MarketSearchIndex.normalizedTickerQuery(query)
        isAwaitingServerResults = true

        serverSearchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeSearchGeneration == generation {
                    self.serverSearchTask = nil
                }
            }
            if !immediate {
                try? await Task.sleep(for: .milliseconds(Self.serverSearchDebounceMilliseconds))
            }
            guard !Task.isCancelled, self.activeSearchGeneration == generation else { return }

            do {
                let hits = try await service.searchCompanies(
                    query: query,
                    scope: serverScope,
                    symbols: restrictedSymbols,
                    limit: Self.serverSearchLimit,
                    localeIdentifier: localeIdentifier
                )
                guard !Task.isCancelled, self.activeSearchGeneration == generation else { return }
                self.isAwaitingServerResults = false

                guard !hits.isEmpty else {
                    if query.unicodeScalars.contains(where: { !$0.isASCII }) {
                        self.isSearching = false
                    }
                    return
                }

                let quotesSnapshot = app.cachedSearchQuotesSnapshot()
                let rows = hits.map { hit in
                    MarketSearchRowModel.make(
                        from: hit,
                        queryUpper: queryUpper,
                        owned: owned,
                        quote: quotesSnapshot[hit.symbol]
                    )
                }
                self.serverAppliedGeneration = generation
                self.searchTask?.cancel()
                self.directLookupTask?.cancel()
                if self.results != rows {
                    self.results = rows
                }
                self.isSearching = false
                self.scheduleQuoteEnrichment(
                    symbols: Array(rows.prefix(8).map(\.symbol)),
                    app: app,
                    generation: generation,
                    immediate: true
                )
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled, self.activeSearchGeneration == generation else { return }
                if Self.isServerSearchUnavailable(error) {
                    self.serverSearchUnavailableUntil = Date().addingTimeInterval(Self.serverSearchRetryInterval)
                } else {
                    self.didServerSearchFail = true
                }
                self.isAwaitingServerResults = false
            }
        }
    }

    private static let serverSearchDebounceMilliseconds = 180
    private static let serverSearchLimit = 20
    private static let serverSearchRetryInterval: TimeInterval = 600

    nonisolated static func isServerSearchUnavailable(_ error: Error) -> Bool {
        guard let serverError = error as? VicuServerError else {
            return false
        }
        switch serverError {
        case .unauthenticatedSession:
            return true
        case .connectError(let statusCode, let code, _, _, _):
            return code == "unimplemented" || code == "unauthenticated" || statusCode == 404 || statusCode == 501
        }
    }

    private func scheduleQuoteEnrichment(
        symbols: [String],
        app: AppModel,
        generation: Int,
        immediate: Bool
    ) {
        quoteEnrichmentTask?.cancel()
        quoteEnrichmentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeSearchGeneration == generation {
                    self.quoteEnrichmentTask = nil
                }
            }
            if !immediate {
                try? await Task.sleep(for: .milliseconds(220))
            }
            guard !Task.isCancelled, self.activeSearchGeneration == generation else {
                return
            }

            let quotes = await app.fetchSearchQuotes(forSymbols: symbols)
            guard !Task.isCancelled, self.activeSearchGeneration == generation, !quotes.isEmpty else {
                return
            }

            var updated = self.results
            var didChange = false
            for idx in updated.indices {
                let row = updated[idx]
                guard let quote = quotes[row.symbol], quote.price != nil else {
                    continue
                }
                if row.price != quote.price || row.percentChange != quote.percentChange {
                    updated[idx] = row.updatingQuote(quote)
                    didChange = true
                }
            }
            if didChange {
                self.results = updated
            }
        }
    }

    private func ownedSymbolSet(app: AppModel) -> Set<String> {
        Set(
            app.portfolio.positions
                .filter { $0.assetCategory != .option }
                .map { $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        )
    }

    private func favoriteSymbolSet(app: AppModel) -> Set<String> {
        Set(app.personalSymbols.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() })
    }
}
