import XCTest
@testable import vicu

@MainActor
final class WatchlistsStoreTests: XCTestCase {
    private func makeAsset(_ symbol: String, name: String? = nil) -> AlpacaAsset {
        AlpacaAsset(
            id: "id-\(symbol)",
            assetClass: "us_equity",
            exchange: "NASDAQ",
            symbol: symbol,
            name: name,
            status: "active",
            tradable: true,
            marginable: true,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: true,
            easyToBorrow: true,
            borrowStatus: nil,
            fractionable: true,
            attributes: nil
        )
    }

    private func makeWatchlist(id: String = "wl-1", name: String = "Tech", symbols: [String]) -> AlpacaWatchlist {
        AlpacaWatchlist(
            id: id,
            accountID: "acct-1",
            name: name,
            assets: symbols.map { makeAsset($0) },
            createdAt: "2026-12-01T00:00:00Z",
            updatedAt: "2026-12-01T00:00:00Z"
        )
    }

    private func makeQuote(_ symbol: String, percent: Double?, price: Double? = 100) -> MarketActiveSymbol {
        MarketActiveSymbol(
            symbol: symbol,
            price: price,
            change: percent.flatMap { pct in price.map { $0 * pct } },
            percentChange: percent,
            volume: nil,
            tradeCount: nil
        )
    }

    private func makeStore() -> (WatchlistsStore, [AlpacaAsset]) {
        let store = WatchlistsStore()
        store.quotes = [
            "MU": makeQuote("MU", percent: 0.023),
            "INTC": makeQuote("INTC", percent: -0.041),
            "CAT": makeQuote("CAT", percent: 0.004)
        ]
        let assets = ["MU", "ANET", "INTC", "CAT"].map { makeAsset($0) }
        return (store, assets)
    }

    func testCustomOrderKeepsWatchlistOrder() {
        let (store, assets) = makeStore()
        XCTAssertEqual(store.sortedAssets(assets, by: .custom).map(\.symbol), ["MU", "ANET", "INTC", "CAT"])
    }

    func testGainersSortByPercentChangeDescendingWithUnquotedLast() {
        let (store, assets) = makeStore()
        XCTAssertEqual(store.sortedAssets(assets, by: .gainers).map(\.symbol), ["MU", "CAT", "INTC", "ANET"])
    }

    func testLosersSortByPercentChangeAscendingWithUnquotedLast() {
        let (store, assets) = makeStore()
        XCTAssertEqual(store.sortedAssets(assets, by: .losers).map(\.symbol), ["INTC", "CAT", "MU", "ANET"])
    }

    func testSymbolSortIsAlphabetical() {
        let (store, assets) = makeStore()
        XCTAssertEqual(store.sortedAssets(assets, by: .symbol).map(\.symbol), ["ANET", "CAT", "INTC", "MU"])
    }

    func testQuoteLookupIgnoresCaseWhitespaceAndDashDotNormalization() {
        let (store, _) = makeStore()
        store.quotes["BRK.B"] = makeQuote("BRK.B", percent: 0.012, price: 460)
        XCTAssertEqual(store.quote(for: " mu ")?.symbol, "MU")
        XCTAssertEqual(store.quote(for: "brk-b")?.price, 460)
    }

    func testQuotableEquitySymbolsFiltersCryptoOptionsAndNormalizesDash() {
        let raw = [
            " aapl ",
            "BTC/USD",
            "eth/usd",
            "BRK-B",
            "brk.b",
            "AAPL260618C00200000",
            "../bad",
            "NVDA"
        ]
        XCTAssertEqual(WatchlistSymbolParser.quotableEquitySymbols(from: raw), ["AAPL", "BRK.B", "NVDA"])
    }

    func testFetchWatchlistQuotesSkipsCryptoAndBatchesEquitiesBy100() async throws {
        let marketsStub = RecordingMarketsService()
        let app = makeManagedApp(markets: marketsStub)

        let cryptoOnly = try await app.fetchWatchlistQuotes(symbols: ["BTC/USD", "ETH/USD"])
        XCTAssertTrue(cryptoOnly.isEmpty)
        let zeroBatches = await marketsStub.recordedBatches
        XCTAssertTrue(zeroBatches.isEmpty)

        let equities = (1...105).map { "SYM\($0)" }
        let mixed = equities + ["BTC/USD", "AAPL260618C00200000", "BRK-B"]
        let result = try await app.fetchWatchlistQuotes(symbols: mixed)
        let batches = await marketsStub.recordedBatches
        XCTAssertEqual(batches.count, 2)
        XCTAssertEqual(batches[0].count, 100)
        XCTAssertEqual(batches[1].count, 6)
        XCTAssertTrue(batches[1].contains("BRK.B"))
        XCTAssertEqual(result["BRK.B"]?.price, 100)
    }

    func testLoadQuotesPreservesExistingQuotesOnFailureAndIgnoresStaleResponses() async {
        let gate = AsyncGate()
        let marketsStub = RecordingMarketsService()
        await marketsStub.setGate(gate, forBatchContaining: "OLD")
        let app = makeManagedApp(markets: marketsStub)
        let store = WatchlistsStore()
        store.quotes = ["AAPL": makeQuote("AAPL", percent: 0.01, price: 210)]

        let slowTask = Task {
            await store.loadQuotes(for: ["OLD"], app: app)
        }
        await gate.waitUntilEntered()
        await store.loadQuotes(for: ["NEW"], app: app)
        await gate.release()
        await slowTask.value

        XCTAssertEqual(store.quotes["NEW"]?.price, 100)
        XCTAssertNil(store.quotes["OLD"], "Stale quote response must not overwrite newer request")

        await marketsStub.setFailure(APIClientError.underlying("Network down"))
        await store.loadQuotes(for: ["AAPL"], app: app)
        XCTAssertTrue(store.quotesFailed)
        XCTAssertEqual(store.quotes["AAPL"]?.price, 210)

        store.resetQuotes()
        XCTAssertTrue(store.quotes.isEmpty)
        XCTAssertFalse(store.quotesFailed)
    }

    func testLoadDiscardsStaleResultAfterReset() async {
        let gate = AsyncGate()
        let watchlistsStub = StubWatchlistsService(initial: [makeWatchlist(id: "wl-old", name: "Old", symbols: ["AAPL"])])
        await watchlistsStub.setFetchGate(gate)
        let app = makeManagedApp(watchlists: watchlistsStub)
        let store = WatchlistsStore()

        let loadTask = Task {
            await store.load(app: app, forceReload: true)
        }
        await gate.waitUntilEntered()
        store.reset()
        await gate.release()
        await loadTask.value

        XCTAssertTrue(store.watchlists.isEmpty)
        XCTAssertFalse(store.hasLoadedOnce)
    }

    func testAddSymbolsRoutesSingleAdditionAtomicallyAndSkipsDuplicates() async throws {
        let initial = makeWatchlist(id: "wl-1", name: "Core", symbols: ["AAPL"])
        let watchlistsStub = StubWatchlistsService(initial: [initial])
        let app = makeManagedApp(watchlists: watchlistsStub)
        let store = WatchlistsStore()
        store.watchlists = [initial]

        let didAddDup = try await store.addSymbols(["aapl"], to: initial, app: app)
        XCTAssertFalse(didAddDup)
        let counts0 = await watchlistsStub.callCounts
        XCTAssertEqual(counts0.addSymbol, 0)
        XCTAssertEqual(counts0.update, 0)

        let didAddSingle = try await store.addSymbols(["NVDA"], to: initial, app: app)
        XCTAssertTrue(didAddSingle)
        let counts1 = await watchlistsStub.callCounts
        XCTAssertEqual(counts1.addSymbol, 1)
        XCTAssertEqual(counts1.update, 0)

        let didAddMulti = try await store.addSymbols(["MSFT", "GOOGL"], to: initial, app: app)
        XCTAssertTrue(didAddMulti)
        let counts2 = await watchlistsStub.callCounts
        XCTAssertEqual(counts2.update, 1)
    }

    func testReorderRollsBackOnFailure() async {
        let initial = makeWatchlist(id: "wl-1", name: "Core", symbols: ["AAPL", "MSFT", "NVDA"])
        let watchlistsStub = StubWatchlistsService(initial: [initial])
        await watchlistsStub.setNextUpdateError(APIClientError.underlying("Save failed"))
        let app = makeManagedApp(watchlists: watchlistsStub)
        let store = WatchlistsStore()
        store.watchlists = [initial]

        let reorder = store.reorderAssetsLocally(in: initial, from: IndexSet(integer: 2), to: 0)
        XCTAssertNotNil(reorder)
        XCTAssertEqual(store.selectedWatchlist?.symbols, ["NVDA", "AAPL", "MSFT"])
        XCTAssertTrue(store.isMutating(initial))

        do {
            _ = try await store.persistReorderedAssets(try XCTUnwrap(reorder), app: app)
            XCTFail("Expected persistReorderedAssets to throw")
        } catch {
        }

        XCTAssertEqual(store.selectedWatchlist?.symbols, ["AAPL", "MSFT", "NVDA"])
        XCTAssertFalse(store.isMutating(initial))
    }

    func testMutationsFinishedAfterAccountSwitchDoNotTouchNewAccountLists() async throws {
        let initial = makeWatchlist(id: "wl-old", name: "Old", symbols: ["AAPL", "MSFT"])
        let current = makeWatchlist(id: "wl-new", name: "New", symbols: ["NVDA"])
        let mutations: [(WatchlistsStore, AppModel) async throws -> Void] = [
            { store, app in _ = try await store.create(name: "Late", symbols: [], app: app) },
            { store, app in _ = try await store.update(id: "wl-old", name: "Renamed", symbols: ["AAPL"], app: app) },
            { store, app in _ = try await store.addSymbol("TSLA", to: initial, app: app) },
            { store, app in _ = try await store.removeSymbol("AAPL", from: initial, app: app) },
            { store, app in try await store.delete(initial, app: app) }
        ]

        for mutate in mutations {
            let gate = AsyncGate()
            let service = StubWatchlistsService(initial: [initial])
            await service.setMutationGate(gate)
            let app = makeManagedApp(watchlists: service)
            let store = WatchlistsStore()
            store.watchlists = [initial]

            let pending = Task { try await mutate(store, app) }
            await gate.waitUntilEntered()
            store.reset()
            store.watchlists = [current]
            store.selectedWatchlistID = current.id
            await gate.release()
            try await pending.value

            XCTAssertEqual(store.watchlists.map(\.id), ["wl-new"])
            XCTAssertEqual(store.selectedWatchlistID, "wl-new")
        }
    }

    func testReorderFailureAfterAccountSwitchDoesNotRestoreOldList() async throws {
        let initial = makeWatchlist(id: "wl-old", name: "Old", symbols: ["AAPL", "MSFT"])
        let gate = AsyncGate()
        let service = StubWatchlistsService(initial: [initial])
        await service.setMutationGate(gate)
        await service.setNextUpdateError(APIClientError.underlying("Save failed"))
        let app = makeManagedApp(watchlists: service)
        let store = WatchlistsStore()
        store.watchlists = [initial]
        let reorder = try XCTUnwrap(store.reorderAssetsLocally(in: initial, from: IndexSet(integer: 1), to: 0))

        let pending = Task { try await store.persistReorderedAssets(reorder, app: app) }
        await gate.waitUntilEntered()
        store.reset()
        await gate.release()
        _ = await pending.result

        XCTAssertTrue(store.watchlists.isEmpty)
    }

    func testVicuStockQuoteDTOResolvesEffectivePrevCloseAndFallback() throws {
        let withServerField = """
        {
          "symbol": "AAPL",
          "lastDone": 210.0,
          "prevClose": 200.0,
          "effectivePrice": 214.0,
          "effectivePrevClose": 210.0,
          "timestamp": "2026-12-07T16:00:00Z",
          "effectiveTimestamp": "2026-12-08T09:00:00Z"
        }
        """
        let dto1 = try JSONDecoder().decode(VicuStockQuoteDTO.self, from: Data(withServerField.utf8))
        XCTAssertEqual(dto1.resolvedDisplayPrice, 214.0)
        XCTAssertEqual(dto1.resolvedPreviousClose, 210.0)

        let preMarketFallback = """
        {
          "symbol": "NVDA",
          "lastDone": 140.0,
          "prevClose": 132.0,
          "effectivePrice": 143.5,
          "timestamp": "2026-12-07T21:00:00Z",
          "preMarket": {
            "lastDone": 143.5,
            "prevClose": 140.0,
            "timestamp": "2026-12-08T10:30:00Z"
          }
        }
        """
        let dto2 = try JSONDecoder().decode(VicuStockQuoteDTO.self, from: Data(preMarketFallback.utf8))
        XCTAssertEqual(dto2.resolvedDisplayPrice, 143.5)
        XCTAssertEqual(dto2.resolvedPreviousClose, 140.0)
    }

    func testWatchlistsServiceRoutesManagedToTradingRPCAndFallsBackOnUnimplemented() async throws {
        let config = MemoryAppConfigurationStore()
        let tradingStub = StubWatchlistTradingService(
            remoteLists: [makeWatchlist(id: "remote-1", name: "Cloud", symbols: ["NVDA"])]
        )
        let markets = MarketsService(
            vicuMarket: StubVicuMarket(),
            broker: VicuTradingBrokerAdapter(trading: tradingStub, brokerage: FixedBrokerageService())
        )
        let service = WatchlistsService(
            markets: markets,
            vicuTrading: tradingStub,
            configurationStore: config
        )
        let context = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-1",
            brokerAccountID: "acct-1",
            displayLabel: "••1234"
        )

        let remote = try await service.fetchWatchlists(context: context)
        XCTAssertEqual(remote.map(\.name), ["Cloud"])

        await tradingStub.setUnimplemented(true)
        let createdLocal = try await service.createWatchlist(name: "LocalFallback", symbols: ["AAPL"], context: context)
        let localLists = try await service.fetchWatchlists(context: context)
        XCTAssertEqual(localLists.map(\.id), [createdLocal.id])
        XCTAssertEqual(localLists.first?.symbols, ["AAPL"])
    }

    func testSearchWatchlistAssetsUsesCompanyServiceForSignedInUsers() async throws {
        let companyStub = StubCompanyService(
            hits: [
                CompanySearchHit(
                    symbol: "MU",
                    nameEn: "Micron Technology, Inc.",
                    nameZh: "美光科技",
                    nameHk: "美光科技",
                    exchange: "NASDAQ",
                    isETF: false,
                    isFractionable: true,
                    marketCap: 100_000_000_000
                )
            ],
            briefs: [
                CompanyBrief(
                    symbol: "MU",
                    nameEn: "Micron Technology, Inc.",
                    nameZh: "美光科技",
                    sector: "Technology",
                    tagline: nil,
                    marketCap: nil
                )
            ]
        )
        let app = makeManagedApp(company: companyStub)
        app.appLanguage = .simplifiedChinese
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: Date().addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: Date().addingTimeInterval(3600),
            userID: "u-1",
            displayName: "User",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )

        let results = try await app.searchWatchlistAssets(query: "美光")
        XCTAssertEqual(results.map(\.symbol), ["MU"])
        XCTAssertEqual(results.first?.name, "美光科技")

        let names = await app.fetchWatchlistCompanyNames(symbols: ["MU", "BTC/USD"])
        XCTAssertEqual(names["MU"], "美光科技")
        XCTAssertNil(names["BTC/USD"])
    }

    func testLoadFailureOnlySurfacesNoticeForManualRefreshWhenCachedWatchlistsExist() async {
        let initial = makeWatchlist(id: "wl-1", name: "Core", symbols: ["AAPL"])
        let watchlistsStub = StubWatchlistsService(initial: [initial])
        let app = makeManagedApp(watchlists: watchlistsStub)
        let store = WatchlistsStore()

        await store.load(app: app, forceReload: true)
        XCTAssertEqual(store.watchlists.map(\.id), ["wl-1"])
        XCTAssertNil(store.loadError)
        XCTAssertEqual(store.loadErrorNoticeID, 0)

        await watchlistsStub.setFetchError(APIClientError.transport(URLError(.networkConnectionLost)))
        await store.load(app: app, forceReload: true, isUserInitiated: false)
        XCTAssertEqual(store.watchlists.map(\.id), ["wl-1"])
        XCTAssertNil(store.loadError)
        XCTAssertEqual(store.loadErrorNoticeID, 0)

        await store.load(app: app, forceReload: true, isUserInitiated: true)
        XCTAssertEqual(store.watchlists.map(\.id), ["wl-1"])
        XCTAssertNotNil(store.loadError)
        XCTAssertEqual(store.loadErrorNoticeID, 1)

        await store.load(app: app, forceReload: true, isUserInitiated: true)
        XCTAssertEqual(store.loadErrorNoticeID, 2)

        let emptyStore = WatchlistsStore()
        await emptyStore.load(app: app, forceReload: true, isUserInitiated: false)
        XCTAssertTrue(emptyStore.watchlists.isEmpty)
        XCTAssertNotNil(emptyStore.loadError)
        XCTAssertEqual(emptyStore.loadErrorNoticeID, 0)
    }

    func testFavoriteSymbolsBackgroundFailureIsSilentOnlyAfterSuccessfulLoad() async {
        let watchlistsStub = StubWatchlistsService(initial: [])
        let app = makeManagedApp(watchlists: watchlistsStub)

        await app.refreshFavoriteMarketSymbols(forceReload: true, isUserInitiated: false)
        XCTAssertTrue(app.hasLoadedFavoriteMarketSymbols)
        XCTAssertNil(app.favoriteMarketSymbolsError)

        await watchlistsStub.setFetchError(APIClientError.transport(URLError(.networkConnectionLost)))
        await app.refreshFavoriteMarketSymbols(forceReload: true, isUserInitiated: false)
        XCTAssertNil(app.favoriteMarketSymbolsError)

        await app.refreshFavoriteMarketSymbols(forceReload: true, isUserInitiated: true)
        XCTAssertNotNil(app.favoriteMarketSymbolsError)
    }

    func testFavoriteSymbolsFailureBeforeFirstLoadSetsError() async {
        let watchlistsStub = StubWatchlistsService(initial: [])
        await watchlistsStub.setFetchError(APIClientError.transport(URLError(.networkConnectionLost)))
        let app = makeManagedApp(watchlists: watchlistsStub)

        await app.refreshFavoriteMarketSymbols(forceReload: true, isUserInitiated: false)
        XCTAssertFalse(app.hasLoadedFavoriteMarketSymbols)
        XCTAssertNotNil(app.favoriteMarketSymbolsError)
    }

    private func makeManagedApp(
        markets: (any MarketsServicing)? = nil,
        watchlists: (any WatchlistsServicing)? = nil,
        company: (any VicuCompanyServicing)? = nil
    ) -> AppModel {
        let services = AppServices.testing(
            vicuCompany: company,
            markets: markets,
            watchlists: watchlists
        )
        let app = AppModel(services: services)
        app.activeAccountContext = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-1",
            brokerAccountID: "acct-1",
            displayLabel: "••1234"
        )
        app.pageCacheScopeID = app.activeAccountContext?.cacheScopeID
        app.hasCredentials = true
        return app
    }
}

private actor AsyncGate {
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enteredContinuation?.resume()
        enteredContinuation = nil
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
        }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { continuation in
            enteredContinuation = continuation
        }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private actor RecordingMarketsService: MarketsServicing {
    private(set) var recordedBatches: [[String]] = []
    private var failure: Error?
    private var gatedSymbol: String?
    private var gate: AsyncGate?

    func setFailure(_ error: Error?) {
        failure = error
    }

    func setGate(_ gate: AsyncGate, forBatchContaining symbol: String) {
        self.gate = gate
        self.gatedSymbol = symbol
    }

    func fetchMarketSymbols(symbols: [String], context: MarketContext) async throws -> [MarketActiveSymbol] {
        recordedBatches.append(symbols)
        if let gatedSymbol, symbols.contains(gatedSymbol), let gate {
            await gate.enterAndWait()
        }
        if let failure {
            throw failure
        }
        return symbols.map { sym in
            MarketActiveSymbol(symbol: sym, price: 100, change: 1, percentChange: 0.01, volume: nil, tradeCount: nil)
        }
    }

    func fetchMarketOverview(context: MarketContext) async throws -> MarketOverview { throw APIClientError.emptyResponse }
    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?, context: MarketContext) async throws -> [AlpacaAsset] { [] }
    func fetchAsset(symbolOrAssetID: String, context: MarketContext) async throws -> AlpacaAsset { throw APIClientError.emptyResponse }
    func fetchAssetDetail(symbol: String, range: AssetChartRange, feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> AssetDetailSnapshot { throw APIClientError.emptyResponse }
    func fetchStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> AlpacaStockSnapshot? { nil }
    func fetchCurrentStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> AlpacaResolvedStockSnapshot { throw APIClientError.emptyResponse }
    func fetchLatestStockBar(symbol: String, feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> AlpacaMarketBar? { nil }
    func fetchOptionChain(symbol: String, feed: AlpacaOptionFeed, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaOptionChainPage { AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionSnapshots(symbols: [String], feed: AlpacaOptionFeed, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaOptionSnapshotsPage { AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionBars(symbol: String, range: AssetChartRange, feed: AlpacaOptionFeed, limit: Int, pageToken: String?, sort: AlpacaSortDirection, context: MarketContext) async throws -> AlpacaOptionBarsPage { AlpacaOptionBarsPage(bars: [], nextPageToken: nil) }
    func fetchOptionTrades(symbol: String, range: AssetChartRange, feed: AlpacaOptionFeed, limit: Int, pageToken: String?, sort: AlpacaSortDirection, context: MarketContext) async throws -> AlpacaOptionTradesPage { AlpacaOptionTradesPage(trades: [], nextPageToken: nil) }
    func fetchLatestOptionTrades(symbols: [String], feed: AlpacaOptionFeed, context: MarketContext) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionContracts(symbol: String, expirationDateGTE: String?, expirationDateLTE: String?, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaOptionContractsPage { AlpacaOptionContractsPage(contracts: [], nextPageToken: nil) }
    func fetchNews(symbols: [String], start: Date?, end: Date?, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaNewsPage { AlpacaNewsPage(articles: [], nextPageToken: nil) }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort, context: MarketContext) async throws -> [MarketActiveSymbol] { [] }
}

private actor StubWatchlistsService: WatchlistsServicing {
    private var lists: [AlpacaWatchlist]
    private var fetchGate: AsyncGate?
    private var mutationGate: AsyncGate?
    private var fetchError: Error?
    private var nextUpdateError: Error?
    private(set) var callCounts = (addSymbol: 0, update: 0)

    init(initial: [AlpacaWatchlist]) {
        self.lists = initial
    }

    func setFetchGate(_ gate: AsyncGate) {
        fetchGate = gate
    }

    func setMutationGate(_ gate: AsyncGate) {
        mutationGate = gate
    }

    func setFetchError(_ error: Error?) {
        fetchError = error
    }

    func setNextUpdateError(_ error: Error?) {
        nextUpdateError = error
    }

    func fetchWatchlists(context: ActiveAccountContext) async throws -> [AlpacaWatchlist] {
        if let fetchGate {
            await fetchGate.enterAndWait()
        }
        if let fetchError {
            throw fetchError
        }
        return lists
    }

    func fetchWatchlist(id: String, context: ActiveAccountContext) async throws -> AlpacaWatchlist {
        guard let found = lists.first(where: { $0.id == id }) else { throw APIClientError.emptyResponse }
        return found
    }

    func createWatchlist(name: String, symbols: [String], context: ActiveAccountContext) async throws -> AlpacaWatchlist {
        await mutationGate?.enterAndWait()
        let created = AlpacaWatchlist(id: UUID().uuidString, accountID: "acct-1", name: name, assets: symbols.map(Self.asset), createdAt: nil, updatedAt: nil)
        lists.append(created)
        return created
    }

    func updateWatchlist(id: String, name: String, symbols: [String], context: ActiveAccountContext) async throws -> AlpacaWatchlist {
        await mutationGate?.enterAndWait()
        callCounts.update += 1
        if let err = nextUpdateError {
            nextUpdateError = nil
            throw err
        }
        let updated = AlpacaWatchlist(id: id, accountID: "acct-1", name: name, assets: symbols.map(Self.asset), createdAt: nil, updatedAt: nil)
        if let idx = lists.firstIndex(where: { $0.id == id }) {
            lists[idx] = updated
        }
        return updated
    }

    func deleteWatchlist(id: String, context: ActiveAccountContext) async throws {
        await mutationGate?.enterAndWait()
        lists.removeAll { $0.id == id }
    }

    func addSymbol(_ symbol: String, toWatchlist id: String, context: ActiveAccountContext) async throws -> AlpacaWatchlist {
        await mutationGate?.enterAndWait()
        callCounts.addSymbol += 1
        guard let idx = lists.firstIndex(where: { $0.id == id }) else { throw APIClientError.emptyResponse }
        var assets = lists[idx].assets ?? []
        assets.append(Self.asset(symbol))
        let updated = AlpacaWatchlist(id: id, accountID: "acct-1", name: lists[idx].name, assets: assets, createdAt: nil, updatedAt: nil)
        lists[idx] = updated
        return updated
    }

    func removeSymbol(_ symbol: String, fromWatchlist id: String, context: ActiveAccountContext) async throws -> AlpacaWatchlist {
        await mutationGate?.enterAndWait()
        guard let idx = lists.firstIndex(where: { $0.id == id }) else { throw APIClientError.emptyResponse }
        let assets = (lists[idx].assets ?? []).filter { $0.symbol != symbol }
        let updated = AlpacaWatchlist(id: id, accountID: "acct-1", name: lists[idx].name, assets: assets, createdAt: nil, updatedAt: nil)
        lists[idx] = updated
        return updated
    }

    private static func asset(_ symbol: String) -> AlpacaAsset {
        AlpacaAsset(id: symbol, assetClass: "us_equity", exchange: "NASDAQ", symbol: symbol, name: nil, status: "active", tradable: true, marginable: nil, maintenanceMarginRequirement: nil, marginRequirementLong: nil, marginRequirementShort: nil, shortable: nil, easyToBorrow: nil, borrowStatus: nil, fractionable: nil, attributes: nil)
    }
}

actor StubWatchlistTradingService: VicuTradingServicing {
    private var remoteLists: [AlpacaWatchlist]
    private var isUnimplemented = false

    init(remoteLists: [AlpacaWatchlist]) {
        self.remoteLists = remoteLists
    }

    func setUnimplemented(_ value: Bool) {
        isUnimplemented = value
    }

    private func checkUnimplemented() throws {
        if isUnimplemented {
            throw VicuServerError.connectError(statusCode: 404, code: "unimplemented", message: "unimplemented", reason: nil, metadata: [:])
        }
    }

    func listWatchlists(target: VicuAccountTargetDTO, includeAssets: Bool) async throws -> [AlpacaWatchlist] {
        try checkUnimplemented()
        return remoteLists
    }

    func getWatchlist(target: VicuAccountTargetDTO, watchlistID: String) async throws -> AlpacaWatchlist {
        try checkUnimplemented()
        guard let found = remoteLists.first(where: { $0.id == watchlistID }) else { throw APIClientError.emptyResponse }
        return found
    }

    func createWatchlist(target: VicuAccountTargetDTO, name: String, symbols: [String]) async throws -> AlpacaWatchlist {
        try checkUnimplemented()
        let created = AlpacaWatchlist(id: UUID().uuidString, accountID: "acct-1", name: name, assets: [], createdAt: nil, updatedAt: nil)
        remoteLists.append(created)
        return created
    }

    func updateWatchlist(target: VicuAccountTargetDTO, watchlistID: String, name: String, symbols: [String]) async throws -> AlpacaWatchlist {
        try checkUnimplemented()
        throw APIClientError.emptyResponse
    }

    func deleteWatchlist(target: VicuAccountTargetDTO, watchlistID: String) async throws {
        try checkUnimplemented()
        remoteLists.removeAll { $0.id == watchlistID }
    }

    func addWatchlistSymbol(target: VicuAccountTargetDTO, watchlistID: String, symbol: String) async throws -> AlpacaWatchlist {
        try checkUnimplemented()
        throw APIClientError.emptyResponse
    }

    func removeWatchlistSymbol(target: VicuAccountTargetDTO, watchlistID: String, symbol: String) async throws -> AlpacaWatchlist {
        try checkUnimplemented()
        throw APIClientError.emptyResponse
    }

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount { throw APIClientError.emptyResponse }
    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] { [] }
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func listOrders(target: VicuAccountTargetDTO, status: String, limit: Int, symbols: [String]?, after: Date?, nested: Bool) async throws -> [AlpacaOrder] { [] }
    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func replaceOrder(target: VicuAccountTargetDTO, orderID: String, request: AlpacaReplaceOrderRequest) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws {}
    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset { throw APIClientError.emptyResponse }
    func getMarketSchedule(target: VicuAccountTargetDTO, startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule { throw APIClientError.emptyResponse }
}

private struct StubCompanyService: VicuCompanyServicing {
    let hits: [CompanySearchHit]
    let briefs: [CompanyBrief]

    func searchCompanies(query: String, scope: CompanySearchScope, symbols: [String], limit: Int, localeIdentifier: String) async throws -> [CompanySearchHit] {
        hits
    }

    func batchGetCompanyBriefs(symbols: [String], localeIdentifier: String) async throws -> [CompanyBrief] {
        briefs
    }
}

struct StubVicuMarket: VicuMarketServicing {
    var assetsError: (any Error)?

    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData { VicuMarketOverviewData(indexQuotes: [], mostActive: []) }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] {
        if let assetsError { throw assetsError }
        return []
    }
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData { throw APIClientError.emptyResponse }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { nil }
    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar? { nil }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage { AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage { AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil) }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol] { [] }
}
