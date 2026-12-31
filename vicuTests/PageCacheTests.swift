import XCTest
@testable import vicu

final class PageCacheTests: XCTestCase {
    private struct Payload: Codable, Equatable, Sendable {
        let value: String
    }

    func testMemoryPageCacheRejectsSchemaMismatch() {
        let store = MemoryPageCacheStore()
        let key = PageCacheKey(scope: "test", namespace: .watchlists, key: "payload")
        let mismatchedPolicy = PageCachePolicy(
            freshTimeToLive: 60,
            maximumAge: 60,
            schemaVersion: PageCachePolicy.expectedSchemaVersion(for: .watchlists) + 1
        )

        store.setValue(Payload(value: "old"), for: key, policy: mismatchedPolicy)

        XCTAssertNil(store.value(Payload.self, for: key, allowStale: true))
        XCTAssertEqual(store.statistics(scope: nil).totalEntryCount, 0)
    }

    func testMemoryPageCacheTrimsLeastRecentlyUsedEntries() {
        let store = MemoryPageCacheStore()

        for index in 0..<600 {
            let key = PageCacheKey(scope: "test", namespace: .watchlists, key: "item-\(index)")
            store.setValue(Payload(value: "\(index)"), for: key, policy: .watchlists)
        }

        let recentlyUsedOldKey = PageCacheKey(scope: "test", namespace: .watchlists, key: "item-0")
        XCTAssertEqual(
            store.value(Payload.self, for: recentlyUsedOldKey, allowStale: true)?.value,
            Payload(value: "0")
        )

        Thread.sleep(forTimeInterval: 0.01)

        for index in 600..<610 {
            let key = PageCacheKey(scope: "test", namespace: .watchlists, key: "item-\(index)")
            store.setValue(Payload(value: "\(index)"), for: key, policy: .watchlists)
        }

        let oldestKey = PageCacheKey(scope: "test", namespace: .watchlists, key: "item-0")
        let leastRecentlyUsedKey = PageCacheKey(scope: "test", namespace: .watchlists, key: "item-1")
        let newestKey = PageCacheKey(scope: "test", namespace: .watchlists, key: "item-609")

        XCTAssertLessThanOrEqual(store.statistics(scope: nil).totalEntryCount, 600)
        XCTAssertEqual(store.value(Payload.self, for: oldestKey, allowStale: true)?.value, Payload(value: "0"))
        XCTAssertNil(store.value(Payload.self, for: leastRecentlyUsedKey, allowStale: true))
        XCTAssertEqual(store.value(Payload.self, for: newestKey, allowStale: true)?.value, Payload(value: "609"))
    }
}

extension PageCacheTests {
    @MainActor
    private func marketApp(
        api: MarketCacheFixture, cache: MemoryPageCacheStore, options: OptionPages? = nil
    ) -> AppModel {
        let services = AppServices.testing(
            vicuTrading: api,
            vicuMarket: MarketCacheFixtureMarket(options: options),
            pageCache: cache
        )
        let app = AppModel(services: services)
        app.activateTestAccount(environment: .paper)
        return app
    }

    @MainActor
    func testRefreshSupersedesPaginationAndAllowsRetry() throws {
        var state = PageLoadState()
        let page = try XCTUnwrap(state.begin(reset: false))
        XCTAssertNil(state.begin(reset: false))
        let refresh = try XCTUnwrap(state.begin(reset: true))
        XCTAssertFalse(state.isCurrent(page))
        state.finish(page, failed: true)
        XCTAssertTrue(state.isLoading)
        XCTAssertFalse(state.hasLoadMoreError)
        state.finish(refresh)
        let next = try XCTUnwrap(state.begin(reset: false))
        state.finish(next, failed: true)
        XCTAssertTrue(state.hasLoadMoreError)
        let retry = try XCTUnwrap(state.begin(reset: false))
        XCTAssertFalse(state.hasLoadMoreError)
        state.finish(retry)
        XCTAssertFalse(state.isLoadingMore)
    }

    @MainActor
    func testLateOptionSnapshotCannotOverwriteRefreshOrCache() async throws {
        let options = OptionPages()
        options.suspendNext = true
        options.results = [
            .success(.init(snapshots: [], nextPageToken: "old")),
            .success(.init(snapshots: [], nextPageToken: "current"))
        ]
        let app = marketApp(api: MarketCacheFixture(), cache: MemoryPageCacheStore(), options: options)
        let store = AssetOptionsStore(symbol: "AAPL", displayName: "Apple")
        store.start(app: app)
        defer { store.stop() }
        for _ in 0..<400 where options.pending == nil { try await Task.sleep(for: .milliseconds(5)) }
        let pending = try XCTUnwrap(options.pending)
        store.reloadOptions(forceReload: true)
        for _ in 0..<400 where store.isLoading { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(store.nextPageToken, "current")
        pending.resume()
        for _ in 0..<400 where options.pending != nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNil(options.pending)
        XCTAssertEqual(store.nextPageToken, "current")
        let cached = try await app.fetchAssetOptionChain(symbol: "AAPL")
        XCTAssertEqual(cached.nextPageToken, "current")
    }

    @MainActor
    func testOptionPaginationFailureCanRetrySameToken() async throws {
        let options = OptionPages()
        options.results = [.success(.init(snapshots: [], nextPageToken: "next")), .failure(.emptyResponse)]
        let app = marketApp(api: MarketCacheFixture(), cache: MemoryPageCacheStore(), options: options)
        let store = AssetOptionsStore(symbol: "AAPL", displayName: "Apple")
        store.start(app: app)
        defer { store.stop() }
        for _ in 0..<400 where store.isLoading { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(store.canLoadMore)
        store.loadMoreIfNeeded()
        for _ in 0..<400 where store.isLoadingMore { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(store.loadMoreErrorMessage)
        XCTAssertFalse(store.canLoadMore)
        XCTAssertEqual(store.nextPageToken, "next")
        store.loadMoreIfNeeded(force: true)
        for _ in 0..<400 where store.isLoadingMore { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNil(store.loadMoreErrorMessage)
        XCTAssertNil(store.nextPageToken)
    }

    @MainActor
    func testOptionsSeparateLoadingFailureAndEmpty() async {
        func settle(_ condition: () -> Bool) async {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        }
        let options = OptionPages()
        options.results = [.failure(.emptyResponse)]
        let app = marketApp(api: MarketCacheFixture(), cache: MemoryPageCacheStore(), options: options)
        let store = AssetOptionsStore(symbol: "AAPL", displayName: "Apple")
        XCTAssertTrue(store.awaitsFirstPage)
        store.start(app: app)
        defer { store.stop() }
        await settle { store.firstPageError != nil }
        XCTAssertNotNil(store.firstPageError)
        XCTAssertFalse(store.awaitsFirstPage)

        store.refreshAll()
        await settle { store.firstPageError == nil && !store.awaitsFirstPage && !store.isLoading }
        XCTAssertNil(store.firstPageError)
        XCTAssertFalse(store.awaitsFirstPage)
        XCTAssertTrue(store.rows.isEmpty)

        store.reloadOptions(forceReload: true)
        await settle { store.isLoading }
        XCTAssertTrue(store.isLoading)
        XCTAssertFalse(store.awaitsFirstPage)
    }

    @MainActor
    func testRefreshingOptionsKeepsRowsUntilResultsArrive() async throws {
        func page(_ symbol: String) -> AlpacaOptionChainPage {
            AlpacaOptionChainPage(snapshots: [AlpacaOptionSnapshot(
                contractSymbol: symbol, latestTrade: nil, latestQuote: nil, greeks: nil, impliedVolatility: nil
            )], nextPageToken: nil)
        }
        func settle(_ condition: () -> Bool) async {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        }
        let first = "AAPL270115C00200000", second = "AAPL270115C00210000"
        let options = OptionPages()
        options.results = [.success(page(first)), .success(page(second)), .failure(.emptyResponse)]
        let app = marketApp(api: MarketCacheFixture(), cache: MemoryPageCacheStore(), options: options)
        let store = AssetOptionsStore(symbol: "AAPL", displayName: "Apple")
        store.start(app: app)
        defer { store.stop() }
        await settle { !store.rows.isEmpty && !store.isLoading }
        XCTAssertEqual(store.rows.map(\.id), [first])

        store.reloadOptions(forceReload: true)
        await settle { store.isLoading }
        XCTAssertTrue(store.isLoading)
        XCTAssertEqual(store.rows.map(\.id), [first])
        await settle { !store.isLoading }
        XCTAssertEqual(store.rows.map(\.id), [second])

        store.reloadOptions(forceReload: true)
        await settle { store.errorMessage != nil }
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(store.rows.map(\.id), [second])

        store.selectFilter(.puts)
        await settle { store.rows.isEmpty }
        XCTAssertTrue(store.rows.isEmpty)
    }

    @MainActor
    func testSubmitRequiresConfirmationForCurrentEnvironment() async {
        let app = marketApp(api: MarketCacheFixture(), cache: MemoryPageCacheStore())
        let result = await app.submit(OrderDraft(), clientOrderID: nil, confirmedEnvironment: .live)
        guard case .failure(let message) = result else { return XCTFail("Wrong environment accepted") }
        XCTAssertEqual(message, L10n.string("trade.confirm.environment_changed", locale: app.appLanguage.locale))
        XCTAssertTrue(app.portfolio.orders.isEmpty)
    }

    @MainActor
    func testForceRefreshKeepsNewestOverviewInMemoryAndDisk() async throws {
        let firstClockStarted = expectation(description: "First overview clock is suspended")
        let api = MarketCacheFixture(firstClockStarted: firstClockStarted)
        let cache = MemoryPageCacheStore()
        let app = marketApp(api: api, cache: cache)
        let first = Task { try await app.fetchMarketOverview(forceRefresh: true) }
        await fulfillment(of: [firstClockStarted], timeout: 3)

        let latest = try await app.fetchMarketOverview(forceRefresh: true)
        await api.releaseFirstClock()
        do {
            _ = try await first.value
            XCTFail("Superseded overview returned a result")
        } catch is CancellationError {}
        XCTAssertEqual(latest.clock.timestamp, "2026-11-25T15:00:00Z")
        XCTAssertEqual(app.cachedMarketOverview?.clock.timestamp, latest.clock.timestamp)
        app.resetMarketOverviewCache()
        await app.hydrateCachedMarketsFromDisk()
        XCTAssertEqual(app.cachedMarketOverview?.clock.timestamp, latest.clock.timestamp)
        XCTAssertNil(app.cachedPopularMarketSymbols())
        XCTAssertFalse(latest.mostActive.isEmpty)
    }

    func testSessionUsesCurrentCalendarTimeEvenWithOldOpenClock() throws {
        let clock = AlpacaMarketClock(timestamp: "2026-11-24T15:00:00Z", isMarketDay: true, isOpen: true,
                                      nextOpen: nil, nextClose: "2026-11-24T21:00:00Z", phase: "open", phaseUntil: nil)
        let day = AlpacaCalendarDay(date: "2026-11-25", coreStart: "2026-11-25T14:30:00Z", coreEnd: "2026-11-25T21:00:00Z",
                                    preStart: nil, preEnd: nil, postStart: nil, postEnd: nil, settlementDate: nil)
        let overview = MarketOverview(clock: clock, calendar: [day], overnightCalendar: [], indexQuotes: [], gainers: [], losers: [], mostActive: [])
        let beforeOpen = try XCTUnwrap(AlpacaDateParser.date("2026-11-25T13:00:00Z"))
        let open = try XCTUnwrap(AlpacaDateParser.date(day.coreStart))
        let closed = MarketSessionSnapshot.current(for: overview, now: beforeOpen)
        XCTAssertEqual(closed.session, .closed)
        XCTAssertEqual(closed.nextBoundary, open)
        XCTAssertEqual(MarketSessionSnapshot.current(for: overview, now: open).session, .regular)
        let expired = MarketSessionSnapshot.current(for: overview, now: open.addingTimeInterval(86400))
        XCTAssertEqual(expired.session, .unknown)
        XCTAssertNil(expired.nextBoundary)
    }
}

private actor MarketCacheFixture: VicuTradingServicing {
    private var firstClockStarted: XCTestExpectation?
    private var firstClock: CheckedContinuation<Void, Never>?

    init(firstClockStarted: XCTestExpectation? = nil) {
        self.firstClockStarted = firstClockStarted
    }

    func releaseFirstClock() {
        firstClock?.resume()
        firstClock = nil
    }

    func getMarketSchedule(target: VicuAccountTargetDTO, startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule {
        let time: String
        if let expectation = firstClockStarted {
            firstClockStarted = nil
            await withCheckedContinuation { continuation in
                firstClock = continuation
                expectation.fulfill()
            }
            time = "2026-11-24T15:00:00Z"
        } else {
            time = "2026-11-25T15:00:00Z"
        }
        let clock = AlpacaMarketClock(timestamp: time, isMarketDay: true, isOpen: true,
                                      nextOpen: nil, nextClose: nil, phase: "open", phaseUntil: nil)
        return BrokerMarketSchedule(clock: clock, calendar: [], overnightCalendar: [])
    }

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount { throw APIClientError.emptyResponse }
    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] { [] }
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func listOrders(target: VicuAccountTargetDTO, status: String, limit: Int, symbols: [String]?, after: Date?, nested: Bool) async throws -> [AlpacaOrder] { [] }
    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func replaceOrder(target: VicuAccountTargetDTO, orderID: String, request: AlpacaReplaceOrderRequest) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws {}
    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset { throw APIClientError.emptyResponse }
}

@MainActor
private final class OptionPages {
    var results: [Result<AlpacaOptionChainPage, APIClientError>] = []

    var suspendNext = false
    var pending: CheckedContinuation<Void, Never>?

    func next() async throws -> AlpacaOptionChainPage {
        guard !results.isEmpty else { return AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
        let result = results.removeFirst()
        if suspendNext {
            suspendNext = false
            await withCheckedContinuation { pending = $0 }
            pending = nil
        }
        return try result.get()
    }
}

private struct MarketCacheFixtureMarket: VicuMarketServicing {
    var options: OptionPages?

    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData {
        VicuMarketOverviewData(
            indexQuotes: [],
            mostActive: [
                MarketActiveSymbol(symbol: "AAA", companyName: "Fixture", price: 10, change: 1, percentChange: 0.1, volume: 100)
            ]
        )
    }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] { [] }
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData { throw APIClientError.emptyResponse }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { nil }
    func fetchDailyBars(symbol: String, from startDate: Date, to endDate: Date) async throws -> [AlpacaMarketBar] { [] }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage {
        guard let options else { return AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
        return try await options.next()
    }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
    }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int) async throws -> [MarketActiveSymbol] { [] }
}
