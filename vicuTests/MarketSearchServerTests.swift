import XCTest
@testable import vicu

final class MarketSearchServerTests: XCTestCase {
    private actor CallLog {
        private(set) var queries: [String] = []
        private(set) var scopes: [CompanySearchScope] = []
        private(set) var symbols: [[String]] = []

        func record(query: String, scope: CompanySearchScope, symbols: [String]) {
            queries.append(query)
            scopes.append(scope)
            self.symbols.append(symbols)
        }
    }

    private struct StubCompanyService: VicuCompanyServicing {
        let result: Result<[CompanySearchHit], Error>
        let log = CallLog()

        func searchCompanies(
            query: String,
            scope: CompanySearchScope,
            symbols: [String],
            limit: Int,
            localeIdentifier: String
        ) async throws -> [CompanySearchHit] {
            await log.record(query: query, scope: scope, symbols: symbols)
            return try result.get()
        }
    }

    private actor RecordingTransport: APITransport {
        private(set) var requests: [URLRequest] = []

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            requests.append(request)
            let url = request.url ?? URL(string: "https://api.vicu.trading")!
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data(#"{"hits":[]}"#.utf8), response)
        }
    }

    @MainActor
    private func makeApp(company: any VicuCompanyServicing) -> AppModel {
        let services = AppServices.testing(
            vicuTrading: StubWatchlistTradingService(remoteLists: []),
            vicuMarket: StubVicuMarket(),
            vicuCompany: company
        )
        let app = AppModel(services: services)
        app.activateTestAccount(environment: .paper)
        return app
    }

    @MainActor
    private func waitForServer(_ store: MarketSearchStore) async {
        for _ in 0..<80 where store.isAwaitingServerResults || store.isCatalogSyncing {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    private let apple = CompanySearchHit(
        symbol: "AAPL",
        nameEn: "Apple Inc.",
        nameZh: "苹果",
        nameHk: "蘋果",
        exchange: "NASDAQ",
        isETF: false,
        isFractionable: true,
        marketCap: 3.6e12
    )

    func testResponseDecodingToleratesOmittedProtoDefaults() throws {
        let json = Data("""
        {"hits":[
          {"symbol":"aapl","nameEn":"Apple Inc.","nameZh":"苹果","exchange":"nasdaq","fractionable":true,"marketCap":3600000000000,"match":"COMPANY_SEARCH_MATCH_NAME_PREFIX"},
          {"symbol":"SPY","nameEn":"SPDR S&P 500 ETF Trust","isEtf":true},
          {"nameEn":"No symbol"}
        ]}
        """.utf8)
        let hits = try JSONDecoder().decode(SearchCompaniesResponseDTO.self, from: json).hits.compactMap { $0.toDomain() }

        XCTAssertEqual(hits.map(\.symbol), ["AAPL", "SPY"])
        XCTAssertEqual(hits[0].nameZh, "苹果")
        XCTAssertNil(hits[0].nameHk)
        XCTAssertEqual(hits[0].exchange, "NASDAQ")
        XCTAssertTrue(hits[0].isFractionable)
        XCTAssertFalse(hits[0].isETF)
        XCTAssertTrue(hits[1].isETF)
        XCTAssertNil(hits[1].marketCap)

        let empty = try JSONDecoder().decode(SearchCompaniesResponseDTO.self, from: Data("{}".utf8))
        XCTAssertTrue(empty.hits.isEmpty)
    }

    func testResponseDecodingHandlesNonFiniteAndStringMarketCap() throws {
        let json = Data("""
        {"hits":[
          {"symbol":"AAPL","marketCap":"3600000000000"},
          {"symbol":"NANCO","marketCap":"NaN"},
          {"symbol":"INFCO","marketCap":"Infinity"}
        ]}
        """.utf8)
        let hits = try JSONDecoder().decode(SearchCompaniesResponseDTO.self, from: json).hits.compactMap { $0.toDomain() }

        XCTAssertEqual(hits.map(\.symbol), ["AAPL", "NANCO", "INFCO"])
        XCTAssertEqual(hits[0].marketCap, 3.6e12)
        XCTAssertNil(hits[1].marketCap)
        XCTAssertNil(hits[2].marketCap)
    }

    func testClientClampsQueryAndShortCircuitsInvalidOnlySymbols() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now }))
        let sessionStore = InMemoryVicuSessionStore(
            initialSession: VicuSession(
                accessToken: "valid-token",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "valid-refresh",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "User",
                accountType: .registered,
                hasPasskey: true,
                identities: []
            )
        )
        let transport = RecordingTransport()
        let coordinator = VicuSessionCoordinator(sessionStore: sessionStore, signer: signer, transport: transport)
        let connect = VicuConnectTransport(transport: transport, signer: signer, sessionCoordinator: coordinator)
        let client = VicuCompanyClient(connect: connect)

        let skipped = try await client.searchCompanies(
            query: "AAPL",
            scope: .all,
            symbols: ["AAPL260116C00200000", "..."],
            limit: 20,
            localeIdentifier: "en"
        )
        XCTAssertTrue(skipped.isEmpty)
        let countAfterSkip = await transport.requests.count
        XCTAssertEqual(countAfterSkip, 0)

        let longQuery = String(repeating: "A", count: 90)
        _ = try await client.searchCompanies(
            query: longQuery,
            scope: .all,
            symbols: ["brk-b", "AAPL260116C00200000"],
            limit: 20,
            localeIdentifier: "en"
        )
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        let body = try XCTUnwrap(requests[0].httpBody)
        let jsonObject = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((jsonObject["query"] as? String)?.count, VicuCompanyClient.maxQueryLength)
        XCTAssertEqual(jsonObject["symbols"] as? [String], ["BRK.B"])
    }

    func testRowShowsChineseNameOnlyForChineseLocales() {
        let row = MarketSearchRowModel.make(from: apple, queryUpper: "苹果", owned: ["AAPL"], quote: nil)

        XCTAssertEqual(row.displayName(locale: Locale(identifier: "zh-Hans")), "苹果")
        XCTAssertEqual(row.displayName(locale: Locale(identifier: "zh-Hant")), "蘋果")
        XCTAssertEqual(row.displayName(locale: Locale(identifier: "en")), "Apple Inc.")
        XCTAssertTrue(row.isHeld)
        XCTAssertFalse(row.isExactMatch)

        let noChinese = CompanySearchHit(
            symbol: "ZZZ", nameEn: "Zed Corp", nameZh: nil, nameHk: nil,
            exchange: nil, isETF: false, isFractionable: false, marketCap: nil
        )
        let fallback = MarketSearchRowModel.make(from: noChinese, queryUpper: "ZZZ", owned: [], quote: nil)
        XCTAssertEqual(fallback.displayName(locale: Locale(identifier: "zh-Hans")), "Zed Corp")
        XCTAssertTrue(fallback.isExactMatch)
    }

    @MainActor
    func testChineseQueryIsAnsweredByTheServer() async {
        let service = StubCompanyService(result: .success([apple]))
        let app = makeApp(company: service)
        let store = MarketSearchStore()

        store.updateQuery("苹果", app: app, immediate: true)
        XCTAssertTrue(store.shouldShowResultsSkeleton)
        await waitForServer(store)

        XCTAssertEqual(store.results.map(\.symbol), ["AAPL"])
        XCTAssertEqual(store.results.first?.nameZh, "苹果")
        XCTAssertFalse(store.shouldShowResultsSkeleton)
        XCTAssertFalse(store.didServerSearchFail)
        let queries = await service.log.queries
        XCTAssertEqual(queries, ["苹果"])
    }

    @MainActor
    func testScopeIsForwardedAndSavedScopeWithNothingSavedSkipsTheServer() async {
        let service = StubCompanyService(result: .success([apple]))
        let app = makeApp(company: service)
        let store = MarketSearchStore()

        store.updateQuery("apple", app: app, immediate: true)
        await waitForServer(store)
        store.updateScope(.etf, app: app)
        await waitForServer(store)
        store.updateScope(.saved, app: app)
        await waitForServer(store)

        let scopes = await service.log.scopes
        XCTAssertEqual(scopes, [.all, .etf])
        XCTAssertFalse(store.isAwaitingServerResults)
    }

    @MainActor
    func testMissingSessionFallsBackQuietlyAndStopsAsking() async {
        let service = StubCompanyService(result: .failure(VicuServerError.unauthenticatedSession))
        let app = makeApp(company: service)
        let store = MarketSearchStore()

        store.updateQuery("苹果", app: app, immediate: true)
        await waitForServer(store)
        store.updateQuery("苹果公司", app: app, immediate: true)
        await waitForServer(store)

        XCTAssertFalse(store.didServerSearchFail)
        XCTAssertTrue(store.results.isEmpty)
        let queries = await service.log.queries
        XCTAssertEqual(queries, ["苹果"], "the server is not asked again while it is unavailable")
    }

    @MainActor
    func testServerFailureIsReportedSoTheScreenCanOfferRetry() async {
        let service = StubCompanyService(result: .failure(URLError(.notConnectedToInternet)))
        let app = makeApp(company: service)
        let store = MarketSearchStore()

        store.updateQuery("苹果", app: app, immediate: true)
        await waitForServer(store)
        XCTAssertTrue(store.didServerSearchFail)

        store.updateQuery("", app: app)
        XCTAssertFalse(store.didServerSearchFail)
        XCTAssertFalse(store.isAwaitingServerResults)
    }

    @MainActor
    func testSavedScopeExcludesOptionPositionsFromServerSymbols() async throws {
        let service = StubCompanyService(result: .success([apple]))
        let app = makeApp(company: service)
        app.portfolio.positions = [
            try JSONDecoder().decode(Holding.self, from: Data(#"{"symbol":"AAPL","asset_class":"us_equity"}"#.utf8)),
            try JSONDecoder().decode(Holding.self, from: Data(#"{"symbol":"AAPL260116C00200000","asset_class":"us_option"}"#.utf8))
        ]
        let store = MarketSearchStore()
        store.updateScope(.saved, app: app)
        store.updateQuery("aapl", app: app, immediate: true)
        await waitForServer(store)

        let symbols = await service.log.symbols
        XCTAssertEqual(symbols, [["AAPL"]])
    }

    @MainActor
    func testEmptyServerResultKeepsLocalMatchesAndEndsCJKColdStartSkeleton() async {
        let emptyService = StubCompanyService(result: .success([]))
        let app = makeApp(company: emptyService)
        let store = MarketSearchStore()

        store.updateQuery("不存在的股票", app: app, immediate: true)
        await waitForServer(store)
        XCTAssertFalse(store.isSearching)
        XCTAssertFalse(store.shouldShowResultsSkeleton)

        let index = MarketSearchIndex(records: [
            SearchableAssetRecord(id: "1", symbol: "NEWCO", name: "New Listing Corp", exchange: "NASDAQ")
        ])
        app.assetCache.searchIndex = index
        store.updateQuery("NEWCO", app: app, immediate: true)
        for _ in 0..<40 where store.results.isEmpty || store.isAwaitingServerResults {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(store.results.map(\.symbol), ["NEWCO"])
    }

    @MainActor
    func testClearActiveSearchAndRetryRecovery() async {
        final class SequenceCompanyService: VicuCompanyServicing, @unchecked Sendable {
            private let lock = NSLock()
            private var callCount = 0
            private let hit: CompanySearchHit

            init(hit: CompanySearchHit) {
                self.hit = hit
            }

            func searchCompanies(
                query: String,
                scope: CompanySearchScope,
                symbols: [String],
                limit: Int,
                localeIdentifier: String
            ) async throws -> [CompanySearchHit] {
                let current: Int = lock.withLock {
                    callCount += 1
                    return callCount
                }
                if current == 1 {
                    throw VicuServerError.unauthenticatedSession
                }
                return [hit]
            }
        }

        let service = SequenceCompanyService(hit: apple)
        let app = makeApp(company: service)
        let store = MarketSearchStore()

        store.updateQuery("苹果", app: app, immediate: true)
        await waitForServer(store)
        XCTAssertTrue(store.results.isEmpty)

        store.updateQuery("苹果", app: app, immediate: true, retry: true)
        await waitForServer(store)
        XCTAssertEqual(store.results.map(\.symbol), ["AAPL"])

        store.updateScope(.etf, app: app)
        store.clearActiveSearch()
        XCTAssertEqual(store.activeQuery, "")
        XCTAssertTrue(store.results.isEmpty)
        XCTAssertEqual(store.scope, .all)
        XCTAssertFalse(store.didServerSearchFail)
        XCTAssertFalse(store.isSearching)
        XCTAssertFalse(store.isAwaitingServerResults)
    }

    func testServerUnavailableClassification() {
        XCTAssertTrue(MarketSearchStore.isServerSearchUnavailable(VicuServerError.unauthenticatedSession))
        XCTAssertTrue(MarketSearchStore.isServerSearchUnavailable(
            VicuServerError.connectError(statusCode: 404, code: nil, message: "", reason: nil, metadata: [:])
        ))
        XCTAssertTrue(MarketSearchStore.isServerSearchUnavailable(
            VicuServerError.connectError(statusCode: 200, code: "unimplemented", message: "", reason: nil, metadata: [:])
        ))
        XCTAssertFalse(MarketSearchStore.isServerSearchUnavailable(
            VicuServerError.connectError(statusCode: 503, code: "unavailable", message: "", reason: nil, metadata: [:])
        ))
        XCTAssertFalse(MarketSearchStore.isServerSearchUnavailable(URLError(.timedOut)))
    }

    func testShortQueriesDoNotMatchInsideWords() {
        let index = MarketSearchIndex(records: [
            SearchableAssetRecord(id: "1", symbol: "ANT", name: "Anterix Corp", exchange: "NASDAQ"),
            SearchableAssetRecord(id: "2", symbol: "PLTR", name: "Palantir Technologies Inc.", exchange: "NASDAQ"),
            SearchableAssetRecord(id: "3", symbol: "XANT", name: "Xant Holdings", exchange: "NASDAQ")
        ])

        XCTAssertEqual(index.search(query: "nt").map(\.symbol), ["ANT", "XANT"], "symbol infix only, never a name infix")
        XCTAssertEqual(index.search(query: "ant").map(\.symbol), ["ANT", "XANT", "PLTR"])
        XCTAssertEqual(index.search(query: "tech").map(\.symbol), ["PLTR"], "word prefix inside the name")
        XCTAssertTrue(index.search(query: "n").allSatisfy { $0.symbol.hasPrefix("N") })
    }

    func testShareClassNormalizationAndLooksLikeTickerValidation() {
        let index = MarketSearchIndex(records: [
            SearchableAssetRecord(id: "1", symbol: "BRK.B", name: "Berkshire Hathaway Inc. Class B", exchange: "NYSE")
        ])

        XCTAssertEqual(index.search(query: "brk-b").map(\.symbol), ["BRK.B"])
        XCTAssertEqual(index.search(query: "BRK/B").map(\.symbol), ["BRK.B"])
        XCTAssertEqual(MarketSearchIndex.normalizedTickerQuery(" brk-b "), "BRK.B")

        XCTAssertTrue(MarketSearchIndex.looksLikeTicker("BRK-B"))
        XCTAssertTrue(MarketSearchIndex.looksLikeTicker("BRK/B"))
        XCTAssertTrue(MarketSearchIndex.looksLikeTicker("ABCDEFGHIJKL"))
        XCTAssertFalse(MarketSearchIndex.looksLikeTicker("..."))
        XCTAssertFalse(MarketSearchIndex.looksLikeTicker("---"))
        XCTAssertFalse(MarketSearchIndex.looksLikeTicker(".AAPL"))
        XCTAssertFalse(MarketSearchIndex.looksLikeTicker("ABCDEFGHIJKLM"))
    }

    func testThemesMatchByNameAndMemberSymbolNotDescription() {
        let quantum = InvestmentTheme(
            id: "1", slug: "quantum-computing", name: "Quantum Computing", nameZh: "量子计算",
            description: "Companies building quantum computers.", descriptionZh: "研发量子计算机的公司。"
        )
        let ai = InvestmentTheme(
            id: "2", slug: "ai", name: "Artificial Intelligence", nameZh: "人工智能",
            description: "Chips, models and important infrastructure.", descriptionZh: "芯片与模型。"
        )
        let themes = [quantum, ai]

        func match(_ query: String) -> [String] {
            MarketSearchThemeMatcher.themes(matching: query, in: themes, detailsBySlug: [:]).map(\.slug)
        }

        XCTAssertEqual(match("ant"), [], "\"quantum\" and \"important\" contain \"ant\" but no word starts with it")
        XCTAssertEqual(match("量子"), ["quantum-computing"])
        XCTAssertEqual(match("intel"), ["ai"], "second word of the English name")
        XCTAssertEqual(match("chips"), [], "descriptions are not searched")
        XCTAssertEqual(match("  "), [])
    }
}
