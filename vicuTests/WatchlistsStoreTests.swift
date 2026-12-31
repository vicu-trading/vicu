import RxSwift
import XCTest
@testable import vicu

@MainActor
final class WatchlistsStoreTests: XCTestCase {
    private func makeQuote(_ symbol: String, percent: Double?, price: Double? = 100) -> MarketActiveSymbol {
        MarketActiveSymbol(
            symbol: symbol,
            price: price,
            change: percent.flatMap { pct in price.map { $0 * pct } },
            percentChange: percent,
            volume: nil
        )
    }

    private func makeStore() -> (WatchlistsStore, [String]) {
        let store = WatchlistsStore()
        store.quotes = [
            "MU": makeQuote("MU", percent: 0.023),
            "INTC": makeQuote("INTC", percent: -0.041),
            "CAT": makeQuote("CAT", percent: 0.004)
        ]
        return (store, ["MU", "ANET", "INTC", "CAT"])
    }

    func testCustomOrderKeepsWatchlistOrder() {
        let (store, symbols) = makeStore()
        XCTAssertEqual(store.sortedSymbols(symbols, by: .custom), ["MU", "ANET", "INTC", "CAT"])
    }

    func testGainersSortByPercentChangeDescendingWithUnquotedLast() {
        let (store, symbols) = makeStore()
        XCTAssertEqual(store.sortedSymbols(symbols, by: .gainers), ["MU", "CAT", "INTC", "ANET"])
    }

    func testLosersSortByPercentChangeAscendingWithUnquotedLast() {
        let (store, symbols) = makeStore()
        XCTAssertEqual(store.sortedSymbols(symbols, by: .losers), ["INTC", "CAT", "MU", "ANET"])
    }

    func testSymbolSortIsAlphabetical() {
        let (store, symbols) = makeStore()
        XCTAssertEqual(store.sortedSymbols(symbols, by: .symbol), ["ANET", "CAT", "INTC", "MU"])
    }

    func testQuoteLookupIgnoresCaseWhitespaceAndDashDotNormalization() {
        let (store, _) = makeStore()
        store.quotes["BRK.B"] = makeQuote("BRK.B", percent: 0.012, price: 460)
        XCTAssertEqual(store.quote(for: " mu ")?.symbol, "MU")
        XCTAssertEqual(store.quote(for: "brk-b")?.price, 460)
    }

    func testTradeBurstFromBackgroundThreadIsBatchedPerSymbol() {
        let source = Observable<AssetRealtimeEvent>.create { observer in
            for index in 0..<256 {
                observer.onNext(.trade(AlpacaRealtimeTrade(
                    symbol: index.isMultiple(of: 2) ? "AAPL" : "brk-b",
                    price: Double(index + 1),
                    size: nil,
                    exchange: nil,
                    timestamp: nil,
                    conditions: nil,
                    tape: nil,
                    previousClose: index == 0 ? 120 : nil
                )))
            }
            observer.onCompleted()
            return Disposables.create()
        }
        .subscribe(on: ConcurrentDispatchQueueScheduler(qos: .userInitiated))
        let received = expectation(description: "batch")
        var batches: [RealtimeTradeBatch] = []
        let subscription = realtimeTradeBatches(from: source, every: .seconds(60), limit: 256)
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { batch in
                batches.append(batch)
                received.fulfill()
            })
        defer { subscription.dispose() }

        wait(for: [received], timeout: 5)

        XCTAssertEqual(batches.count, 1)
        XCTAssertEqual(batches.first?.trades["AAPL"]?.price, 255)
        XCTAssertEqual(batches.first?.trades["BRK.B"]?.price, 256)
        XCTAssertEqual(batches.first?.trades["AAPL"]?.previousClose, 120)
        XCTAssertNil(batches.first?.trades["BRK.B"]?.previousClose)
    }

    func testInterruptionIsConsumedOnceAndIsLocalToEachSubscription() {
        let source = PublishSubject<AssetRealtimeEvent>()
        let batches = realtimeTradeBatches(from: source, every: .seconds(60), limit: 1)
            .observe(on: MainScheduler.instance)
        let finished = expectation(description: "both subscriptions completed")
        finished.expectedFulfillmentCount = 2
        var resumed = [Int]()
        let first = batches.subscribe(onNext: { _ in resumed.append(1) }, onCompleted: { finished.fulfill() })
        defer { first.dispose() }
        source.onNext(.connection(.disconnected))
        let second = batches.subscribe(onNext: { _ in resumed.append(2) }, onCompleted: { finished.fulfill() })
        defer { second.dispose() }
        source.onNext(.connection(.connecting))
        source.onNext(.connection(.live))
        source.onNext(.connection(.live))
        source.onCompleted()
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(resumed, [1])
    }

    func testStreamedPriceUsesTheSnapshotCloseWhenTheTradeHasNone() {
        let current = MarketActiveSymbol(symbol: "AAPL", companyName: nil, price: 101, change: 6, percentChange: 6.0 / 95, volume: nil)
        let snapshot = MarketActiveSymbol(symbol: "AAPL", companyName: "Apple", price: 100.5, change: 0.5, percentChange: 0.005, volume: 10)

        let inferred = WatchlistsStore.keepingStreamedPrice(of: current, previousClose: nil, over: snapshot)
        XCTAssertEqual(inferred.price, 101)
        XCTAssertEqual(inferred.change, 1)
        XCTAssertEqual(inferred.percentChange, 0.01)
        XCTAssertEqual(inferred.companyName, "Apple")
        XCTAssertEqual(inferred.volume, 10)

        let explicit = WatchlistsStore.keepingStreamedPrice(of: current, previousClose: 101, over: snapshot)
        XCTAssertEqual(explicit.change, 0)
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
        let gate = WatchlistsTestGate()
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

    func testCompanyNamesReloadAfterLanguageChangeDespiteCachedNames() async {
        let brief = CompanyBrief(
            symbol: "MU",
            nameEn: "Micron Technology, Inc.",
            nameZh: "美光科技",
            sector: "Technology",
            tagline: nil,
            marketCap: nil
        )
        let app = makeManagedApp(company: StubCompanyService(hits: [], briefs: [brief]))
        app.vicuSession = makeSession()
        let store = WatchlistsStore()

        app.appLanguage = .english
        await store.loadCompanyNames(for: ["MU"], app: app)
        let english = store.companyName(for: "MU", app: app)
        app.appLanguage = .simplifiedChinese
        await store.loadCompanyNames(for: ["MU"], app: app)

        XCTAssertNotEqual(english, "美光科技")
        XCTAssertEqual(store.companyName(for: "MU", app: app), "美光科技")
    }

    func testGuestEditsStayLocalAndNeverReachTheServer() async throws {
        let service = StubWatchlistsService()
        let app = makeManagedApp(watchlists: service)
        let guest = makeSession(accountType: .guest)
        app.vicuSession = guest
        let store = WatchlistsStore()

        await store.load(app: app)
        try await store.toggleFavorite("brk-b", app: app)
        try await store.toggleFavorite("AAPL", app: app)
        try await store.toggleFavorite("AAPL", app: app)

        XCTAssertEqual(store.defaultWatchlist?.symbols, ["BRK.B"])
        XCTAssertTrue(store.isFavorite("BRK-B"))
        XCTAssertEqual(app.services.configurationStore.value(for: guest.personalSymbolsKey), ["BRK.B"])
        let calls = await service.calls
        XCTAssertEqual(calls, [])
    }

    func testFirstLoadUploadsLocalWatchlistsOnceAndClearsThem() async throws {
        let service = StubWatchlistsService()
        let app = makeManagedApp(watchlists: service)
        let session = makeSession(identities: [alpacaIdentity])
        app.vicuSession = session
        let configuration = app.services.configurationStore
        let context = try XCTUnwrap(alpacaIdentity.accountContexts(ownerID: session.userID).last)
        let legacyKey = AppConfigurationKeys.Watchlists.localWatchlists(scope: context.cacheScopeID)
        configuration.setValue(["AAPL"], for: session.personalSymbolsKey)
        configuration.setValue([try legacyWatchlist(name: "Tech", symbols: ["NVDA", "BTC/USD"])], for: legacyKey)
        let store = WatchlistsStore()

        await store.load(app: app)
        await store.load(app: app, forceReload: true)

        let groups = await service.mergedGroups
        XCTAssertEqual(groups, [
            WatchlistGroup(name: "", symbols: ["AAPL"]),
            WatchlistGroup(name: "Tech", symbols: ["NVDA"])
        ])
        XCTAssertTrue(configuration.value(for: session.personalSymbolsKey).isEmpty)
        XCTAssertTrue(configuration.value(for: legacyKey).isEmpty)
        XCTAssertTrue(store.isStoredOnServer)
        XCTAssertEqual(store.watchlists.map(\.symbols), [["AAPL"], ["NVDA"]])
    }

    func testFailedUploadKeepsLocalSymbols() async {
        for error in [
            APIClientError.transport(URLError(.networkConnectionLost)) as Error,
            VicuServerError.connectError(statusCode: 404, code: "unimplemented", message: "", reason: nil, metadata: [:])
        ] {
            let service = StubWatchlistsService()
            await service.setFailure(error)
            let app = makeManagedApp(watchlists: service)
            let session = makeSession()
            app.vicuSession = session
            app.services.configurationStore.setValue(["AAPL"], for: session.personalSymbolsKey)
            let store = WatchlistsStore()

            await store.load(app: app)

            XCTAssertFalse(store.isStoredOnServer)
            XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL"])
            XCTAssertEqual(app.services.configurationStore.value(for: session.personalSymbolsKey), ["AAPL"])
        }
    }

    func testEditsShowImmediatelyAndRollBackOnFailure() async throws {
        let service = StubWatchlistsService(initial: [makeWatchlist(symbols: ["AAPL", "MSFT", "NVDA"])])
        let app = makeManagedApp(watchlists: service)
        app.vicuSession = makeSession()
        let store = WatchlistsStore()
        await store.load(app: app)

        let gate = WatchlistsTestGate()
        await service.setMutationGate(gate)
        await service.setFailure(APIClientError.underlying("Save failed"))
        let pending = Task { try await store.moveSymbolToTop("NVDA", in: "wl-1", app: app) }
        await gate.waitUntilEntered()
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["NVDA", "AAPL", "MSFT"])
        await gate.release()

        do {
            try await pending.value
            XCTFail("Expected the reorder to fail")
        } catch {}
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL", "MSFT", "NVDA"])
    }

    func testEditFinishedAfterSessionChangeDoesNotTouchTheNewOwner() async {
        let service = StubWatchlistsService(initial: [makeWatchlist(symbols: ["AAPL"])])
        let app = makeManagedApp(watchlists: service)
        app.vicuSession = makeSession()
        let store = WatchlistsStore()
        await store.load(app: app)

        let gate = WatchlistsTestGate()
        await service.setMutationGate(gate)
        let pending = Task { try await store.toggleFavorite("TSLA", app: app) }
        await gate.waitUntilEntered()
        store.activate(session: makeSession(userID: "u-2"), services: app.services)
        await gate.release()
        _ = await pending.result

        XCTAssertEqual(store.watchlists.map(\.symbols), [[]])
        XCTAssertFalse(store.isStoredOnServer)
    }

    func testPendingBrokerImportRunsOncePerActivation() async {
        let service = StubWatchlistsService(
            initial: [makeWatchlist(symbols: ["AAPL"])],
            pendingImports: [alpacaIdentity.id]
        )
        let app = makeManagedApp(watchlists: service)
        app.vicuSession = makeSession(identities: [alpacaIdentity])
        let store = WatchlistsStore()

        await store.load(app: app)
        await store.load(app: app, forceReload: true)

        let calls = await service.calls
        XCTAssertEqual(calls.filter { $0 == "import" }.count, 1)
        XCTAssertEqual(store.allSymbols, ["AAPL", "TSLA"])
        let notice = store.consumeImportNotice()
        XCTAssertEqual(notice?.provider, .alpaca)
        XCTAssertEqual(notice?.hasChanges, true)
        XCTAssertNil(store.importNotice)
    }

    func testLoadFailureOnlySurfacesNoticeForManualRefreshWhenWatchlistsAreShown() async {
        let service = StubWatchlistsService(initial: [makeWatchlist(symbols: ["AAPL"])])
        let app = makeManagedApp(watchlists: service)
        app.vicuSession = makeSession()
        let store = WatchlistsStore()
        await store.load(app: app)

        await service.setFailure(APIClientError.transport(URLError(.networkConnectionLost)))
        await store.load(app: app, forceReload: true)
        XCTAssertNil(store.loadError)
        XCTAssertEqual(store.loadErrorNoticeID, 0)

        await store.load(app: app, forceReload: true, isUserInitiated: true)
        XCTAssertNotNil(store.loadError)
        XCTAssertEqual(store.loadErrorNoticeID, 1)
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL"])
    }

    func testCanonicalEquitySymbolAlignsWithServerAndRejectsNonUSAndCryptoPairs() {
        XCTAssertEqual(WatchlistSymbolParser.canonicalEquitySymbol(from: " nvda.us "), "NVDA")
        XCTAssertEqual(WatchlistSymbolParser.canonicalEquitySymbol(from: "brk-b"), "BRK.B")
        XCTAssertEqual(WatchlistSymbolParser.canonicalEquitySymbol(from: "BAC.PRK"), "BAC.PRK")
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "0700"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "700.HK"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "700-HK"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "D05.SG"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "600519.SH"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "BTC-USD"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "BTC.USD"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "eth-usdt"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "SOL-USDC"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "ABCDEFGHIJKLMNOPQ"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "F270115C12000"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "F270115C12000.US"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "SPY1261218C500000"))
        XCTAssertNil(WatchlistSymbolParser.canonicalEquitySymbol(from: "BRK.B260618P400000"))
    }

    func testNormalizedNameTruncatesByUnicodeScalarsAndCollapsesWhitespace() {
        let flags = String(repeating: "🇺🇸", count: 35)
        let normalized = WatchlistSymbolParser.normalizedName("  Tech   \(flags)  ")
        XCTAssertLessThanOrEqual(normalized.unicodeScalars.count, UserWatchlist.maximumNameLength)
        XCTAssertTrue(normalized.hasPrefix("Tech "))

        let legacy = try? legacyWatchlist(name: "  Growth  \(flags)", symbols: ["AAPL"])
        let groups = WatchlistGroup.uploadGroups(favorites: [], legacy: legacy.map { [$0] } ?? [])
        XCTAssertEqual(groups.count, 1)
        XCTAssertLessThanOrEqual(groups[0].name.unicodeScalars.count, UserWatchlist.maximumNameLength)
    }

    func testUploadPreservesNewEditsWhenFollowUpAddFailsAndUploadsOnNextLoad() async {
        let service = StubWatchlistsService()
        let mergeGate = WatchlistsTestGate()
        await service.setMergeGate(mergeGate)
        let app = makeManagedApp(watchlists: service)
        let session = makeSession()
        app.vicuSession = session
        let configuration = app.services.configurationStore
        configuration.setValue(["AAPL"], for: session.personalSymbolsKey)
        let store = WatchlistsStore()
        store.activate(session: session, services: app.services)

        let loadTask = Task { await store.load(app: app) }
        await mergeGate.waitUntilEntered()
        try? await store.toggleFavorite("MSFT", app: app)
        await service.setFailure(APIClientError.transport(URLError(.networkConnectionLost)), forCall: "add")
        await mergeGate.release()
        await loadTask.value

        XCTAssertEqual(configuration.value(for: session.personalSymbolsKey), ["MSFT"])
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL"])

        await service.setMergeGate(nil)
        await service.setFailure(nil, forCall: "add")
        await store.load(app: app, forceReload: true)

        XCTAssertTrue(configuration.value(for: session.personalSymbolsKey).isEmpty)
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL", "MSFT"])
    }

    func testFavoriteAddedWhileInitialListIsInFlightIsUploadedBeforeFinishingLoad() async {
        let service = StubWatchlistsService(initial: [makeWatchlist(symbols: ["AAPL"])])
        let listGate = WatchlistsTestGate()
        await service.setListGate(listGate)
        let app = makeManagedApp(watchlists: service)
        let session = makeSession()
        app.vicuSession = session
        let store = WatchlistsStore()
        store.activate(session: session, services: app.services)

        let loadTask = Task { await store.load(app: app) }
        await listGate.waitUntilEntered()
        try? await store.toggleFavorite("NVDA", app: app)
        await listGate.release()
        await loadTask.value

        XCTAssertTrue(app.services.configurationStore.value(for: session.personalSymbolsKey).isEmpty)
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL", "NVDA"])
    }

    func testFavoriteFeedbackFollowsTheTapAndIsNotReplayedBySync() async {
        let sink = FeedbackRecorder()
        let previous = AppFeedback.shared
        let feedback = AppFeedback(output: sink)
        feedback.configure(UserPreferences(storage: MemoryAppConfigurationStore()), active: true) { "id-1" }
        AppFeedback.shared = feedback
        defer { AppFeedback.shared = previous }

        let service = StubWatchlistsService()
        let mergeGate = WatchlistsTestGate()
        await service.setMergeGate(mergeGate)
        let app = makeManagedApp(watchlists: service)
        let session = makeSession()
        app.vicuSession = session
        app.services.configurationStore.setValue(["AAPL"], for: session.personalSymbolsKey)
        let store = WatchlistsStore()
        store.activate(session: session, services: app.services)

        let loadTask = Task { await store.load(app: app) }
        await mergeGate.waitUntilEntered()
        try? await store.toggleFavorite("MSFT", app: app)
        XCTAssertEqual(sink.patterns, [FeedbackCatalog.pattern(for: .favoriteAdded)])
        await mergeGate.release()
        await loadTask.value
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL", "MSFT"])
        XCTAssertEqual(sink.patterns.count, 1)

        await service.setFailure(APIClientError.transport(URLError(.networkConnectionLost)), forCall: "add")
        try? await Task.sleep(for: .milliseconds(150))
        try? await store.toggleFavorite("NVDA", app: app)
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL", "MSFT"])
        XCTAssertEqual(sink.patterns.map(\.haptic), [.light, .light, .error])
    }

    func testPreservedLegacyWatchlistsUploadOnNextLoad() async throws {
        let service = StubWatchlistsService()
        let app = makeManagedApp(watchlists: service)
        let session = makeSession(identities: [alpacaIdentity])
        app.vicuSession = session
        let context = try XCTUnwrap(alpacaIdentity.accountContexts(ownerID: session.userID).last)
        let legacyKey = AppConfigurationKeys.Watchlists.localWatchlists(scope: context.cacheScopeID)
        app.services.configurationStore.setValue([try legacyWatchlist(name: "Semis", symbols: ["NVDA", "AMD"])], for: legacyKey)

        WatchlistsStore.preserveUnsyncedBrokerWatchlists(identity: alpacaIdentity, ownerID: session.userID, services: app.services)
        app.purgeBrokerConnectionCaches(ownerID: session.userID, identity: alpacaIdentity, removeLocalWatchlists: true)

        let pendingKey = AppConfigurationKeys.Watchlists.pendingLegacyWatchlists(userID: session.userID)
        XCTAssertEqual(app.services.configurationStore.value(for: pendingKey).map(\.name), ["Semis"])

        let store = WatchlistsStore()
        await store.load(app: app)

        XCTAssertTrue(app.services.configurationStore.value(for: pendingKey).isEmpty)
        XCTAssertEqual(store.watchlists.map(\.symbols), [[], ["NVDA", "AMD"]])
    }

    func testRapidConsecutiveFavoriteTogglesKeepOptimisticAndConfirmedStateConsistent() async throws {
        let service = StubWatchlistsService(initial: [makeWatchlist(symbols: ["AAPL"])])
        let app = makeManagedApp(watchlists: service)
        app.vicuSession = makeSession()
        let store = WatchlistsStore()
        await store.load(app: app)

        let gate = WatchlistsTestGate()
        await service.setMutationGate(gate)
        let firstTap = Task { try await store.toggleFavorite("NVDA", app: app) }
        await gate.waitUntilEntered()
        XCTAssertTrue(store.isFavorite("NVDA"))

        await service.setMutationGate(nil)
        let secondTap = Task { try await store.toggleFavorite("NVDA", app: app) }
        await Task.yield()
        XCTAssertFalse(store.isFavorite("NVDA"))

        await gate.release()
        try await firstTap.value
        try await secondTap.value

        XCTAssertFalse(store.isFavorite("NVDA"))
        XCTAssertEqual(store.defaultWatchlist?.symbols, ["AAPL"])
    }

    func testWatchlistServiceErrorUsesRequestedLocale() {
        let enLocale = Locale(identifier: "en")
        let zhLocale = Locale(identifier: "zh-Hans")

        XCTAssertEqual(
            APIErrorDisplayMessage.message(for: WatchlistServiceError.nameTaken, locale: enLocale),
            L10n.Watchlists.nameTaken(locale: enLocale)
        )
        XCTAssertEqual(
            APIErrorDisplayMessage.message(for: WatchlistServiceError.nameTaken, locale: zhLocale),
            L10n.Watchlists.nameTaken(locale: zhLocale)
        )
        XCTAssertEqual(
            APIErrorDisplayMessage.message(for: WatchlistServiceError.limitReached, locale: enLocale),
            L10n.Watchlists.limitReached(locale: enLocale)
        )
        XCTAssertEqual(
            APIErrorDisplayMessage.message(for: WatchlistServiceError.limitReached, locale: zhLocale),
            L10n.Watchlists.limitReached(locale: zhLocale)
        )
    }

    func testGuestUpgradePreservesFavoritesForBothSameAndDifferentUserIDs() async throws {
        let service = StubWatchlistsService()
        let app = makeManagedApp(watchlists: service)
        let guest = makeSession(userID: "u-guest", accountType: .guest)
        app.vicuSession = guest
        app.recomputeActiveAccountContext()
        try await app.toggleFavoriteMarketSymbol("AAPL")
        XCTAssertEqual(app.services.configurationStore.value(for: guest.personalSymbolsKey), ["AAPL"])

        let inPlaceRegistered = makeSession(userID: "u-guest", accountType: .registered)
        await app.applyAuthenticatedSession(inPlaceRegistered, environment: .paper, previousSession: guest)
        await app.watchlistsStore.load(app: app)
        XCTAssertEqual(app.watchlistsStore.defaultWatchlist?.symbols, ["AAPL"])
        XCTAssertTrue(app.services.configurationStore.value(for: inPlaceRegistered.personalSymbolsKey).isEmpty)

        let secondService = StubWatchlistsService()
        let secondApp = makeManagedApp(watchlists: secondService)
        let secondGuest = makeSession(userID: "u-guest-2", accountType: .guest)
        secondApp.vicuSession = secondGuest
        secondApp.recomputeActiveAccountContext()
        try await secondApp.toggleFavoriteMarketSymbol("MSFT")
        let migratedRegistered = makeSession(userID: "u-registered-2", accountType: .registered)
        await secondApp.applyAuthenticatedSession(migratedRegistered, environment: .paper, previousSession: secondGuest)
        XCTAssertTrue(secondApp.services.configurationStore.value(for: secondGuest.personalSymbolsKey).isEmpty)
        await secondApp.watchlistsStore.load(app: secondApp)
        XCTAssertEqual(secondApp.watchlistsStore.defaultWatchlist?.symbols, ["MSFT"])
        XCTAssertTrue(secondApp.services.configurationStore.value(for: migratedRegistered.personalSymbolsKey).isEmpty)
    }

    func testUploadPreservesSkippedLocalSymbolsAndLegacyLists() async throws {
        let service = StubWatchlistsService()
        await service.setMergeOverride(
            watchlists: [
                UserWatchlist(id: "wl-1", name: "", isDefault: true, symbols: ["AAPL"]),
                UserWatchlist(id: "wl-2", name: "Tech", isDefault: false, symbols: ["NVDA"])
            ],
            skippedSymbols: 2
        )
        let app = makeManagedApp(watchlists: service)
        let session = makeSession(identities: [alpacaIdentity])
        app.vicuSession = session
        let configuration = app.services.configurationStore
        let context = try XCTUnwrap(alpacaIdentity.accountContexts(ownerID: session.userID).last)
        let legacyKey = AppConfigurationKeys.Watchlists.localWatchlists(scope: context.cacheScopeID)
        configuration.setValue(["AAPL", "TSLA"], for: session.personalSymbolsKey)
        configuration.setValue([try legacyWatchlist(name: "Tech", symbols: ["NVDA", "AMD"])], for: legacyKey)

        let store = WatchlistsStore()
        await store.load(app: app)

        XCTAssertEqual(configuration.value(for: session.personalSymbolsKey), ["TSLA"])
        XCTAssertEqual(configuration.value(for: legacyKey).map(\.symbols), [["AMD"]])
        XCTAssertEqual(store.consumeImportNotice()?.localSkippedSymbols, 2)

        await store.load(app: app)
        let mergeCalls = await service.calls.filter { $0 == "merge" }.count
        XCTAssertEqual(mergeCalls, 1)
    }

    func testSlowBrokerImportDoesNotBlockUserEdits() async throws {
        let service = StubWatchlistsService(
            initial: [makeWatchlist(symbols: ["AAPL"])],
            pendingImports: [alpacaIdentity.id]
        )
        let importGate = WatchlistsTestGate()
        await service.setImportGate(importGate)
        let app = makeManagedApp(watchlists: service)
        app.vicuSession = makeSession(identities: [alpacaIdentity])
        let store = WatchlistsStore()

        let loadTask = Task { await store.load(app: app) }
        await importGate.waitUntilEntered()

        try await store.toggleFavorite("MSFT", app: app)
        XCTAssertTrue(store.isFavorite("MSFT"))

        await importGate.release()
        await loadTask.value

        XCTAssertTrue(store.isFavorite("MSFT"))
        XCTAssertTrue(store.isFavorite("TSLA"))
    }

    func testDisabledWatchlistImportFeatureSkipsAutomaticImport() async {
        let catalog = BrokerCatalog(
            modules: [AlpacaModule(), LongbridgeModule()],
            flags: LocalFeatureFlags(off: [.watchlistImport])
        )
        let service = StubWatchlistsService(
            initial: [makeWatchlist(symbols: ["AAPL"])],
            pendingImports: ["id-lb"]
        )
        let services = AppServices.testing(
            brokers: catalog,
            watchlists: service
        )
        let app = AppModel(services: services)
        let lbIdentity = VicuLinkedIdentity(
            id: "id-lb",
            provider: "longbridge",
            subject: "LB1234",
            env: "live",
            label: "Longbridge",
            createdAt: .distantPast,
            lastLoginAt: .distantPast,
            oauthConnected: true
        )
        app.vicuSession = makeSession(identities: [lbIdentity])
        let store = WatchlistsStore()

        await store.load(app: app)

        let calls = await service.calls
        XCTAssertFalse(calls.contains("import"))
    }

    func testPermissionRequiredPromptsReauthAndClearsAttemptedImportOnReauth() async {
        let service = StubWatchlistsService(initial: [makeWatchlist(symbols: ["AAPL"])])
        await service.setFailure(WatchlistServiceError.permissionRequired(provider: "longbridge"), forCall: "import")
        let app = makeManagedApp(watchlists: service)
        let lbIdentity = VicuLinkedIdentity(
            id: "id-lb",
            provider: "longbridge",
            subject: "LB1234",
            env: "live",
            label: "Longbridge",
            createdAt: .distantPast,
            lastLoginAt: .distantPast,
            oauthConnected: true
        )
        app.vicuSession = makeSession(identities: [lbIdentity])
        let store = WatchlistsStore()
        await store.load(app: app)

        do {
            _ = try await store.importFromBroker(lbIdentity, app: app)
            XCTFail("Expected permissionRequired error")
        } catch let error as WatchlistServiceError {
            XCTAssertEqual(store.reconnectPromptConnection?.id, lbIdentity.id)
            if case .permissionRequired = error {} else {
                XCTFail("Unexpected WatchlistServiceError: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        await service.setFailure(nil, forCall: "import")
        await service.setPendingImports([lbIdentity.id])
        store.noteBrokerReauthorized(identityID: lbIdentity.id)
        await store.load(app: app, forceReload: true)

        XCTAssertTrue(store.isFavorite("TSLA"))
    }

    func testRenameKeepsSymbols() async throws {
        let service = StubWatchlistsService(initial: [
            UserWatchlist(id: "wl-1", name: "", isDefault: true, symbols: ["AAPL"]),
            UserWatchlist(id: "wl-2", name: "Tech", isDefault: false, symbols: ["MSFT", "NVDA"])
        ])
        let app = makeManagedApp(watchlists: service)
        app.vicuSession = makeSession()
        let store = WatchlistsStore()
        await store.load(app: app)
        await service.resetCalls()

        try await store.rename(XCTUnwrap(store.watchlist(id: "wl-2")), to: " Tech ", app: app)
        let unchangedCalls = await service.calls
        XCTAssertEqual(unchangedCalls, [])

        try await store.rename(XCTUnwrap(store.watchlist(id: "wl-2")), to: "Semis", app: app)
        let calls = await service.calls
        XCTAssertEqual(calls, ["rename"])
        let renamed = try XCTUnwrap(store.watchlist(id: "wl-2"))
        XCTAssertEqual(renamed.name, "Semis")
        XCTAssertEqual(renamed.symbols, ["MSFT", "NVDA"])
    }

    private let alpacaIdentity = VicuLinkedIdentity(
        id: "id-1",
        provider: "alpaca",
        subject: "PA1234",
        env: "paper",
        label: "Alpaca",
        createdAt: .distantPast,
        lastLoginAt: .distantPast,
        oauthConnected: true
    )

    private func makeSession(
        userID: String = "u-1",
        accountType: VicuAccountType = .registered,
        identities: [VicuLinkedIdentity] = []
    ) -> VicuSession {
        VicuSession(
            accessToken: "at",
            accessExpiresAt: Date().addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: Date().addingTimeInterval(3600),
            userID: userID,
            displayName: "User",
            accountType: accountType,
            hasPasskey: true,
            identities: identities
        )
    }

    private func makeWatchlist(symbols: [String]) -> UserWatchlist {
        UserWatchlist(id: "wl-1", name: "", isDefault: true, symbols: symbols)
    }

    private func legacyWatchlist(name: String, symbols: [String]) throws -> AlpacaWatchlist {
        let assets = symbols.map { #"{"id":"\#($0)","symbol":"\#($0)"}"# }.joined(separator: ",")
        return try JSONDecoder().decode(
            AlpacaWatchlist.self,
            from: Data(#"{"id":"legacy","name":"\#(name)","assets":[\#(assets)]}"#.utf8)
        )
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

actor WatchlistsTestGate {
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
    private var gate: WatchlistsTestGate?

    func setFailure(_ error: Error?) {
        failure = error
    }

    func setGate(_ gate: WatchlistsTestGate, forBatchContaining symbol: String) {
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
            MarketActiveSymbol(symbol: sym, price: 100, change: 1, percentChange: 0.01, volume: nil)
        }
    }

    func fetchMarketOverview(context: MarketContext) async throws -> MarketOverview { throw APIClientError.emptyResponse }
    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?, context: MarketContext) async throws -> [AlpacaAsset] { [] }
    func fetchAsset(symbolOrAssetID: String, context: MarketContext) async throws -> AlpacaAsset { throw APIClientError.emptyResponse }
    func fetchAssetDetail(symbol: String, range: AssetChartRange, feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> AssetDetailSnapshot { throw APIClientError.emptyResponse }
    func fetchStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> AlpacaStockSnapshot? { nil }
    func fetchCurrentStockSnapshot(symbol: String, feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> AlpacaResolvedStockSnapshot { throw APIClientError.emptyResponse }
    func fetchOptionChain(symbol: String, feed: AlpacaOptionFeed, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaOptionChainPage { AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionSnapshots(symbols: [String], feed: AlpacaOptionFeed, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaOptionSnapshotsPage { AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionBars(symbol: String, range: AssetChartRange, feed: AlpacaOptionFeed, limit: Int, pageToken: String?, sort: AlpacaSortDirection, context: MarketContext) async throws -> AlpacaOptionBarsPage { AlpacaOptionBarsPage(bars: [], nextPageToken: nil) }
    func fetchLatestOptionTrades(symbols: [String], feed: AlpacaOptionFeed, context: MarketContext) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionContracts(symbol: String, expirationDateGTE: String?, expirationDateLTE: String?, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaOptionContractsPage { AlpacaOptionContractsPage(contracts: [], nextPageToken: nil) }
    func fetchNews(symbols: [String], start: Date?, end: Date?, limit: Int, pageToken: String?, context: MarketContext) async throws -> AlpacaNewsPage { AlpacaNewsPage(articles: [], nextPageToken: nil) }
    func fetchMostActiveMarketSymbols(top: Int, context: MarketContext) async throws -> [MarketActiveSymbol] { [] }
}

actor StubWatchlistsService: WatchlistsServicing {
    private var lists: [UserWatchlist]
    private var pendingImports: [String]
    private var mutationGate: WatchlistsTestGate?
    private var listGate: WatchlistsTestGate?
    private var mergeGate: WatchlistsTestGate?
    private var importGate: WatchlistsTestGate?
    private var failure: Error?
    private var callFailures: [String: Error] = [:]
    private var mergeOverride: (watchlists: [UserWatchlist], skipped: Int)?
    private(set) var calls: [String] = []
    private(set) var mergedGroups: [WatchlistGroup] = []

    init(
        initial: [UserWatchlist] = [UserWatchlist(id: "wl-1", name: "", isDefault: true, symbols: [])],
        pendingImports: [String] = [],
        failure: Error? = nil
    ) {
        lists = initial
        self.failure = failure
        self.pendingImports = pendingImports
    }

    func setMutationGate(_ gate: WatchlistsTestGate?) {
        mutationGate = gate
    }

    func setListGate(_ gate: WatchlistsTestGate?) {
        listGate = gate
    }

    func setMergeGate(_ gate: WatchlistsTestGate?) {
        mergeGate = gate
    }

    func setImportGate(_ gate: WatchlistsTestGate?) {
        importGate = gate
    }

    func setPendingImports(_ ids: [String]) {
        pendingImports = ids
    }

    func setMergeOverride(watchlists: [UserWatchlist], skippedSymbols: Int) {
        mergeOverride = (watchlists, skippedSymbols)
    }

    func setFailure(_ error: Error?) {
        failure = error
    }

    func setFailure(_ error: Error?, forCall call: String) {
        callFailures[call] = error
    }

    func listWatchlists() async throws -> WatchlistsSnapshot {
        await listGate?.enterAndWait()
        try record("list")
        return WatchlistsSnapshot(watchlists: lists, pendingImportIdentityIDs: pendingImports)
    }

    func createWatchlist(name: String, symbols: [String]) async throws -> UserWatchlist {
        try record("create")
        let created = UserWatchlist(id: "wl-\(lists.count + 1)", name: name, isDefault: false, symbols: symbols)
        lists.append(created)
        return created
    }

    func renameWatchlist(id: String, name: String) async throws -> UserWatchlist {
        try await edit("rename", id) { $0.name = name }
    }

    func resetCalls() {
        calls = []
    }

    func deleteWatchlist(id: String) async throws {
        try record("delete")
        lists.removeAll { $0.id == id }
    }

    func addSymbols(_ symbols: [String], toWatchlist id: String) async throws -> UserWatchlist {
        try await edit("add", id) { list in
            for symbol in symbols where !list.symbols.contains(symbol) {
                list.symbols.append(symbol)
            }
        }
    }

    func removeSymbols(_ symbols: [String], fromWatchlist id: String) async throws -> UserWatchlist {
        try await edit("remove", id) { $0.symbols.removeAll(where: symbols.contains) }
    }

    func reorderSymbols(_ symbols: [String], inWatchlist id: String) async throws -> UserWatchlist {
        try await edit("reorder", id) { $0.symbols = symbols }
    }

    func mergeWatchlists(_ groups: [WatchlistGroup]) async throws -> WatchlistsMergeResult {
        await mergeGate?.enterAndWait()
        try record("merge")
        mergedGroups += groups
        if let mergeOverride {
            lists = mergeOverride.watchlists
            return WatchlistsMergeResult(
                watchlists: lists,
                createdWatchlists: 0,
                addedSymbols: 0,
                skippedSymbols: mergeOverride.skipped
            )
        }
        for group in groups {
            if group.name.isEmpty {
                for symbol in group.symbols where !lists[0].symbols.contains(symbol) {
                    lists[0].symbols.append(symbol)
                }
            } else if let existingIndex = lists.firstIndex(where: { $0.name.caseInsensitiveCompare(group.name) == .orderedSame }) {
                for symbol in group.symbols where !lists[existingIndex].symbols.contains(symbol) {
                    lists[existingIndex].symbols.append(symbol)
                }
            } else {
                lists.append(
                    UserWatchlist(id: "wl-\(lists.count + 1)", name: group.name, isDefault: false, symbols: group.symbols)
                )
            }
        }
        return WatchlistsMergeResult(watchlists: lists, createdWatchlists: 0, addedSymbols: 0, skippedSymbols: 0)
    }

    func importBrokerWatchlists(identityID: String, automatic: Bool) async throws -> WatchlistsMergeResult {
        await importGate?.enterAndWait()
        try record("import")
        if !lists[0].symbols.contains("TSLA") {
            lists[0].symbols.append("TSLA")
        }
        return WatchlistsMergeResult(watchlists: lists, createdWatchlists: 0, addedSymbols: 1, skippedSymbols: 0)
    }

    private func record(_ call: String) throws {
        calls.append(call)
        if let callFailure = callFailures[call] {
            throw callFailure
        }
        if let failure {
            throw failure
        }
    }

    private func edit(_ call: String, _ id: String, _ change: (inout UserWatchlist) -> Void) async throws -> UserWatchlist {
        await mutationGate?.enterAndWait()
        try record(call)
        guard let index = lists.firstIndex(where: { $0.id == id }) else { throw APIClientError.emptyResponse }
        change(&lists[index])
        return lists[index]
    }
}

actor StubWatchlistTradingService: VicuTradingServicing {
    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount { throw APIClientError.emptyResponse }
    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] { [] }
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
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
    func fetchDailyBars(symbol: String, from startDate: Date, to endDate: Date) async throws -> [AlpacaMarketBar] { [] }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage { AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage { AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil) }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int) async throws -> [MarketActiveSymbol] { [] }
}
