import Foundation

struct VicuMarketOverviewData: Sendable {
    let indexQuotes: [MarketIndexQuote]
    let mostActive: [MarketActiveSymbol]
}

struct VicuAssetMarketData: Sendable {
    let stockSnapshot: AlpacaStockSnapshot?
    let bars: [AlpacaMarketBar]
    let chartBaseline: Double?
    let latestBar: AlpacaMarketBar?
}

protocol VicuMarketServicing: Sendable {
    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote]
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset]
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot?
    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar?
    func fetchDailyBars(symbol: String, from startDate: Date, to endDate: Date) async throws -> [AlpacaMarketBar]
    func fetchOptionChain(
        symbol: String,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?
    ) async throws -> AlpacaOptionChainPage
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade]
    func fetchOptionExpirations(symbol: String) async throws -> [String]
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol]
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol]
}

extension VicuMarketServicing {
    func fetchAssets() async throws -> [AlpacaAsset] {
        try await fetchAssets(assetClass: nil)
    }

    func fetchOptionSnapshots(symbols: [String]) async throws -> AlpacaOptionSnapshotsPage {
        try await fetchOptionSnapshots(symbols: symbols, limit: 100)
    }
}

struct VicuMarketClient: VicuMarketServicing {
    private static let indexProxies: [(title: String, symbol: String)] = [
        ("S&P 500", "SPY"),
        ("Nasdaq 100", "QQQ"),
        ("Dow", "DIA")
    ]

    private static let curatedCatalog: [(symbol: String, companyName: String, exchange: String)] = [
        ("NVDA", "NVIDIA Corporation", "NASDAQ"),
        ("AAPL", "Apple Inc.", "NASDAQ"),
        ("MSFT", "Microsoft Corporation", "NASDAQ"),
        ("GOOG", "Alphabet Inc.", "NASDAQ"),
        ("GOOGL", "Alphabet Inc. Class A", "NASDAQ"),
        ("AMZN", "Amazon.com, Inc.", "NASDAQ"),
        ("META", "Meta Platforms, Inc.", "NASDAQ"),
        ("AVGO", "Broadcom Inc.", "NASDAQ"),
        ("TSLA", "Tesla, Inc.", "NASDAQ"),
        ("TSM", "Taiwan Semiconductor Manufacturing", "NYSE"),
        ("BRK.B", "Berkshire Hathaway Inc.", "NYSE"),
        ("AMD", "Advanced Micro Devices, Inc.", "NASDAQ"),
        ("NFLX", "Netflix, Inc.", "NASDAQ"),
        ("LLY", "Eli Lilly and Company", "NYSE"),
        ("JPM", "JPMorgan Chase & Co.", "NYSE"),
        ("V", "Visa Inc.", "NYSE"),
        ("COST", "Costco Wholesale Corporation", "NASDAQ"),
        ("PLTR", "Palantir Technologies Inc.", "NASDAQ"),
        ("COIN", "Coinbase Global, Inc.", "NASDAQ"),
        ("SPY", "SPDR S&P 500 ETF Trust", "ARCA"),
        ("QQQ", "Invesco QQQ Trust", "NASDAQ"),
        ("DIA", "SPDR Dow Jones Industrial Average ETF", "ARCA"),
        ("IWM", "iShares Russell 2000 ETF", "ARCA"),
        ("VOO", "Vanguard S&P 500 ETF", "ARCA"),
        ("VTI", "Vanguard Total Stock Market ETF", "ARCA"),
        ("SOXX", "iShares Semiconductor ETF", "NASDAQ"),
        ("SMH", "VanEck Semiconductor ETF", "NASDAQ"),
        ("TLT", "iShares 20+ Year Treasury Bond ETF", "NASDAQ"),
        ("GLD", "SPDR Gold Shares", "ARCA")
    ]

    let connect: VicuConnectTransport

    init(connect: VicuConnectTransport) {
        self.connect = connect
    }

    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData {
        let leaderEntries = Array(Self.curatedCatalog.prefix(10))
        let symbols = Array(Set(Self.indexProxies.map(\.symbol) + leaderEntries.map(\.symbol)))

        let quotesBySymbol = try await getQuotesBySymbol(symbols)
        let indexQuotes = Self.indexProxies.map { proxy in
            Self.toIndexQuote(title: proxy.title, symbol: proxy.symbol, quote: quotesBySymbol[proxy.symbol])
        }
        let leaders = leaderEntries.map { entry in
            Self.toMarketActiveSymbol(
                symbol: entry.symbol,
                companyName: entry.companyName,
                quote: quotesBySymbol[entry.symbol]
            )
        }

        return VicuMarketOverviewData(
            indexQuotes: indexQuotes,
            mostActive: leaders
        )
    }

    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] {
        let symbols = Self.indexProxies.map(\.symbol)
        let quotesBySymbol = try await getQuotesBySymbol(symbols)
        return Self.indexProxies.map { proxy in
            Self.toIndexQuote(title: proxy.title, symbol: proxy.symbol, quote: quotesBySymbol[proxy.symbol])
        }
    }

    func fetchAssets(assetClass: String? = nil) async throws -> [AlpacaAsset] {
        if let assetClass, !assetClass.isEmpty, assetClass.lowercased() != "us_equity" {
            return []
        }
        return Self.curatedCatalog.map { item in
            AlpacaAsset(
                id: item.symbol,
                assetClass: "us_equity",
                exchange: item.exchange,
                symbol: item.symbol,
                name: item.companyName,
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

    func fetchAssetMarketData(
        symbol: String,
        range: AssetChartRange
    ) async throws -> VicuAssetMarketData {
        let normalized = Self.normalizedSymbol(symbol)
        let now = connect.signer.clock.serverNow()

        async let quoteResultTask: Result<[String: VicuStockQuoteDTO], Error> = {
            do {
                return .success(try await getQuotesBySymbol([normalized]))
            } catch {
                return .failure(error)
            }
        }()
        async let barsResultTask: Result<[AlpacaMarketBar], Error> = {
            do {
                return .success(try await fetchCandlesticks(symbol: normalized, range: range, now: now))
            } catch {
                return .failure(error)
            }
        }()
        async let depthQuoteTask: AlpacaStockQuote? = firstResult(within: .seconds(1)) {
            try? await fetchLatestDepthQuote(symbol: normalized)
        }

        let quoteResult = await quoteResultTask
        let barsResult = await barsResultTask
        let depthQuote = await depthQuoteTask

        let quote: VicuStockQuoteDTO?
        switch quoteResult {
        case .success(let bySymbol):
            quote = bySymbol[normalized]
        case .failure:
            quote = nil
        }

        let bars: [AlpacaMarketBar]
        let barsError: Error?
        switch barsResult {
        case .success(let loadedBars):
            bars = loadedBars
            barsError = nil
        case .failure(let error):
            bars = []
            barsError = error
        }

        if quote == nil, let barsError {
            throw barsError
        }

        let stockSnapshot: AlpacaStockSnapshot? = if let quote {
            quote.toAlpacaStockSnapshot(latestQuote: depthQuote)
        } else if let depthQuote {
            AlpacaStockSnapshot.empty.withLatestQuote(depthQuote)
        } else {
            nil
        }

        let baseline: Double? = if range == .oneDay {
            quote?.prevClose ?? bars.first?.open
        } else {
            bars.first?.close ?? quote?.prevClose
        }

        return VicuAssetMarketData(
            stockSnapshot: stockSnapshot,
            bars: bars,
            chartBaseline: baseline,
            latestBar: bars.last
        )
    }

    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else { return nil }
        async let quotesTask = getQuotesBySymbol([normalized])
        async let depthQuoteTask: AlpacaStockQuote? = try? await fetchLatestDepthQuote(symbol: normalized)
        let quotes = try await quotesTask
        let depthQuote = await depthQuoteTask
        if let quote = quotes[normalized] {
            return quote.toAlpacaStockSnapshot(latestQuote: depthQuote)
        }
        return depthQuote.map { AlpacaStockSnapshot.empty.withLatestQuote($0) }
    }

    func fetchLatestStockBar(symbol: String) async throws -> AlpacaMarketBar? {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else { return nil }
        let quotes = try await getQuotesBySymbol([normalized])
        return quotes[normalized]?.toAlpacaStockSnapshot().dailyBar
    }

    private func fetchLatestDepthQuote(symbol: String) async throws -> AlpacaStockQuote? {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else {
            return nil
        }
        let response: VicuDepthResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getDepth,
            body: VicuSingleSymbolRequestDTO(symbol: normalized),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        let timestamp = VicuProtoJSON.formatTimestamp(connect.signer.clock.serverNow())
        return response.toBestStockQuote(symbol: normalized, timestamp: timestamp)
    }

    func fetchOptionChain(
        symbol: String,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?
    ) async throws -> AlpacaOptionChainPage {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else {
            return AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
        }

        let resolvedExpiry: String?
        if let expirationDate, !expirationDate.isEmpty {
            resolvedExpiry = expirationDate
        } else {
            let expiries: GetOptionChainExpiriesResponseDTO = try await connect.post(
                path: APIPaths.VicuServer.Market.getOptionChainExpiries,
                body: VicuSingleSymbolRequestDTO(symbol: normalized),
                auth: .requiredAppSession,
                retryPolicy: .onStaleConnection
            )
            resolvedExpiry = expiries.expiryDates.first
        }

        guard let expiry = resolvedExpiry, !expiry.isEmpty else {
            return AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
        }

        let offset = pageToken.flatMap(Int.init) ?? 0
        let chainResponse: GetOptionChainResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getOptionChain,
            body: GetOptionChainRequestDTO(
                symbol: normalized,
                expiryDate: expiry,
                standardOnly: false,
                offset: max(0, offset),
                limit: min(max(limit, 1), 250)
            ),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )

        let filteredContracts = chainResponse.contracts.filter { contract in
            guard let type else { return true }
            return switch type {
            case .call: contract.direction == "OPTION_DIRECTION_CALL"
            case .put: contract.direction == "OPTION_DIRECTION_PUT"
            }
        }

        let quoteSymbols = Array(filteredContracts.prefix(100)).map(\.symbol).filter { !$0.isEmpty }
        var quotesByOcc: [String: VicuOptionQuoteDTO] = [:]
        if !quoteSymbols.isEmpty,
           let quotesResponse: GetOptionQuotesResponseDTO = try? await connect.post(
               path: APIPaths.VicuServer.Market.getOptionQuotes,
               body: SymbolsRequestDTO(symbols: quoteSymbols),
               auth: .requiredAppSession,
               retryPolicy: .onStaleConnection
           ) {
            for q in quotesResponse.quotes {
                let key = VicuProtoJSON.nonEmptyString(q.occSymbol) ?? q.symbol
                quotesByOcc[key] = q
            }
        }

        let snapshots = filteredContracts.compactMap { contract -> AlpacaOptionSnapshot? in
            let occ = VicuProtoJSON.nonEmptyString(contract.occSymbol) ?? contract.symbol
            guard !occ.isEmpty else { return nil }
            let quote = quotesByOcc[occ] ?? quotesByOcc[contract.symbol]
            return Self.makeOptionSnapshot(contractSymbol: occ, quote: quote)
        }

        let nextToken = chainResponse.nextOffset > 0 ? String(chainResponse.nextOffset) : nil
        return AlpacaOptionChainPage(snapshots: snapshots, nextPageToken: nextToken)
    }

    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        let normalized = symbols
            .map(Self.normalizedSymbol)
            .filter { !$0.isEmpty }
        guard !normalized.isEmpty else {
            return AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
        }

        let response: GetOptionQuotesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getOptionQuotes,
            body: SymbolsRequestDTO(symbols: Array(normalized.prefix(min(max(limit, 1), 100)))),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        let snapshots = response.quotes.map { quote in
            let occ = VicuProtoJSON.nonEmptyString(quote.occSymbol) ?? quote.symbol
            return Self.makeOptionSnapshot(contractSymbol: occ, quote: quote)
        }
        return AlpacaOptionSnapshotsPage(snapshots: snapshots, nextPageToken: nil)
    }

    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] {
        let page = try await fetchOptionSnapshots(symbols: symbols, limit: 100)
        var result: [String: AlpacaOptionTrade] = [:]
        for snapshot in page.snapshots {
            if let trade = snapshot.latestTrade {
                result[snapshot.contractSymbol] = trade
            }
        }
        return result
    }

    func fetchOptionExpirations(symbol: String) async throws -> [String] {
        let normalized = Self.normalizedSymbol(symbol)
        guard !normalized.isEmpty else { return [] }
        let response: GetOptionChainExpiriesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getOptionChainExpiries,
            body: VicuSingleSymbolRequestDTO(symbol: normalized),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.expiryDates.sorted()
    }

    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] {
        let normalized = Array(Set(symbols.map(Self.normalizedSymbol).filter { !$0.isEmpty }))
        guard !normalized.isEmpty else { return [] }
        let quotesBySymbol = try await getQuotesBySymbol(Array(normalized.prefix(100)))
        return normalized.compactMap { symbol in
            guard let quote = quotesBySymbol[symbol] else { return nil }
            let name = Self.curatedCatalog.first(where: { $0.symbol == symbol })?.companyName
            return Self.toMarketActiveSymbol(symbol: symbol, companyName: name, quote: quote)
        }
    }

    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol] {
        let entries = Array(Self.curatedCatalog.prefix(min(max(top, 1), Self.curatedCatalog.count)))
        let quotesBySymbol: [String: VicuStockQuoteDTO]
        do {
            quotesBySymbol = try await getQuotesBySymbol(entries.map(\.symbol))
        } catch where error.isRequestCancellation {
            throw error
        } catch {
            quotesBySymbol = [:]
        }
        let items = entries.map { entry in
            Self.toMarketActiveSymbol(
                symbol: entry.symbol,
                companyName: entry.companyName,
                quote: quotesBySymbol[entry.symbol]
            )
        }
        return items.sorted { lhs, rhs in
            (lhs.volume ?? 0) > (rhs.volume ?? 0)
        }
    }

    private func getQuotesBySymbol(_ symbols: [String]) async throws -> [String: VicuStockQuoteDTO] {
        let normalized = Array(Set(symbols.map(Self.normalizedSymbol).filter { !$0.isEmpty }))
        guard !normalized.isEmpty else { return [:] }
        let response: GetQuotesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getQuotes,
            body: SymbolsRequestDTO(symbols: Array(normalized.prefix(100))),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        var bySymbol: [String: VicuStockQuoteDTO] = [:]
        for quote in response.quotes {
            bySymbol[Self.normalizedSymbol(quote.symbol)] = quote
        }
        return bySymbol
    }

    private func fetchCandlesticks(
        symbol: String,
        range: AssetChartRange,
        now: Date
    ) async throws -> [AlpacaMarketBar] {
        let (period, count, startDate): (String, Int, String?) = switch range {
        case .oneDay:
            ("CANDLESTICK_PERIOD_5M", 240, nil)
        case .oneWeek:
            ("CANDLESTICK_PERIOD_15M", 300, nil)
        case .oneMonth:
            ("CANDLESTICK_PERIOD_DAY", 35, nil)
        case .threeMonths:
            ("CANDLESTICK_PERIOD_DAY", 95, nil)
        case .oneYear:
            ("CANDLESTICK_PERIOD_WEEK", 56, nil)
        case .yearToDate:
            ("CANDLESTICK_PERIOD_DAY", 260, VicuProtoJSON.formatTimestamp(range.startDate(now: now)))
        }

        return try await fetchCandlesticks(GetCandlesticksRequestDTO(
            symbol: symbol,
            period: period,
            adjustType: "ADJUST_TYPE_FORWARD",
            count: startDate == nil ? count : nil,
            startDate: startDate,
            endDate: startDate != nil ? VicuProtoJSON.formatTimestamp(now) : nil,
            tradeSession: range == .oneDay ? "CANDLESTICK_TRADE_SESSION_ALL" : "CANDLESTICK_TRADE_SESSION_REGULAR"
        ))
    }

    func fetchDailyBars(symbol: String, from startDate: Date, to endDate: Date) async throws -> [AlpacaMarketBar] {
        try await fetchCandlesticks(GetCandlesticksRequestDTO(
            symbol: Self.normalizedSymbol(symbol),
            period: "CANDLESTICK_PERIOD_DAY",
            adjustType: "ADJUST_TYPE_FORWARD",
            count: nil,
            startDate: VicuProtoJSON.formatTimestamp(startDate),
            endDate: VicuProtoJSON.formatTimestamp(endDate),
            tradeSession: "CANDLESTICK_TRADE_SESSION_REGULAR"
        ))
    }

    private func fetchCandlesticks(_ request: GetCandlesticksRequestDTO) async throws -> [AlpacaMarketBar] {
        let response: GetCandlesticksResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getCandlesticks,
            body: request,
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )

        return response.candlesticks.map { candle in
            AlpacaMarketBar(
                symbol: request.symbol,
                open: candle.open,
                high: candle.high,
                low: candle.low,
                close: candle.close,
                volume: candle.volume.map(Double.init),
                vwap: nil,
                tradeCount: nil,
                timestamp: candle.timestamp
            )
        }
    }

    private static func normalizedSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func toIndexQuote(
        title: String,
        symbol: String,
        quote: VicuStockQuoteDTO?
    ) -> MarketIndexQuote {
        let price = quote?.resolvedDisplayPrice
        let prev = quote?.resolvedPreviousClose
        let change: Double? = if let price, let prev, prev > 0 {
            price - prev
        } else {
            nil
        }
        let pctFraction: Double? = if let price, let prev, prev > 0 {
            (price - prev) / prev
        } else if let pct = quote?.changePercent {
            pct / 100.0
        } else {
            nil
        }
        return MarketIndexQuote(
            id: symbol,
            title: title,
            symbol: symbol,
            price: price,
            change: change,
            percentChange: pctFraction
        )
    }

    private static func toMarketActiveSymbol(
        symbol: String,
        companyName: String?,
        quote: VicuStockQuoteDTO?
    ) -> MarketActiveSymbol {
        let price = quote?.resolvedDisplayPrice
        let prev = quote?.resolvedPreviousClose
        let change: Double? = if let price, let prev, prev > 0 {
            price - prev
        } else {
            nil
        }
        let pctFraction: Double? = if let price, let prev, prev > 0 {
            (price - prev) / prev
        } else if let pct = quote?.changePercent {
            pct / 100.0
        } else {
            nil
        }
        return MarketActiveSymbol(
            symbol: symbol,
            companyName: companyName,
            price: price,
            change: change,
            percentChange: pctFraction,
            volume: quote?.volume.map(Double.init),
            tradeCount: nil
        )
    }

    private static func makeOptionSnapshot(
        contractSymbol: String,
        quote: VicuOptionQuoteDTO?
    ) -> AlpacaOptionSnapshot {
        let trade: AlpacaOptionTrade? = if let price = quote?.lastDone, price > 0 {
            AlpacaOptionTrade(
                fromPrice: price,
                timestamp: quote?.timestamp
            )
        } else {
            nil
        }
        let iv = quote?.impliedVolatility.flatMap { Double($0) }
        return AlpacaOptionSnapshot(
            contractSymbol: contractSymbol,
            latestTrade: trade,
            latestQuote: nil,
            greeks: nil,
            impliedVolatility: iv
        )
    }
}

private extension AlpacaOptionTrade {
    init(fromPrice price: Double, timestamp: String?) {
        var json: [String: Any] = ["p": price]
        if let timestamp, !timestamp.isEmpty {
            json["t"] = timestamp
        }
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        self = (try? JSONDecoder().decode(AlpacaOptionTrade.self, from: data)) ?? {
            try! JSONDecoder().decode(AlpacaOptionTrade.self, from: Data("{}".utf8))
        }()
    }
}

private struct SymbolsRequestDTO: Encodable, Sendable {
    let symbols: [String]
}

struct VicuSingleSymbolRequestDTO: Encodable, Sendable {
    let symbol: String
}

private struct GetCandlesticksRequestDTO: Encodable, Sendable {
    let symbol: String
    let period: String
    let adjustType: String
    let count: Int?
    let startDate: String?
    let endDate: String?
    let tradeSession: String
}

private struct GetOptionChainRequestDTO: Encodable, Sendable {
    let symbol: String
    let expiryDate: String
    let standardOnly: Bool
    let offset: Int
    let limit: Int
}

private struct GetQuotesResponseDTO: Decodable, Sendable {
    let quotes: [VicuStockQuoteDTO]

    enum CodingKeys: String, CodingKey { case quotes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quotes = try c.decodeIfPresent([VicuStockQuoteDTO].self, forKey: .quotes) ?? []
    }
}

struct VicuExtendedHoursQuoteDTO: Decodable, Sendable {
    let lastDone: Double?
    let prevClose: Double?
    let timestamp: String?

    enum CodingKeys: String, CodingKey {
        case lastDone
        case prevClose
        case timestamp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastDone = c.decodeProtoDoubleIfPresent(forKey: .lastDone)
        prevClose = c.decodeProtoDoubleIfPresent(forKey: .prevClose)
        timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
    }
}

struct VicuStockQuoteDTO: Decodable, Sendable {
    let symbol: String
    let lastDone: Double?
    let prevClose: Double?
    let open: Double?
    let high: Double?
    let low: Double?
    let volume: Int64?
    let timestamp: String?
    let changePercent: Double?
    let effectivePrice: Double?
    let effectivePrevClose: Double?
    let effectiveTimestamp: String?
    let preMarket: VicuExtendedHoursQuoteDTO?
    let postMarket: VicuExtendedHoursQuoteDTO?
    let overnight: VicuExtendedHoursQuoteDTO?

    enum CodingKeys: String, CodingKey {
        case symbol
        case lastDone
        case prevClose
        case open
        case high
        case low
        case volume
        case timestamp
        case changePercent
        case effectivePrice
        case effectivePrevClose
        case effectiveTimestamp
        case preMarket
        case postMarket
        case overnight
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        lastDone = c.decodeProtoDoubleIfPresent(forKey: .lastDone)
        prevClose = c.decodeProtoDoubleIfPresent(forKey: .prevClose)
        open = c.decodeProtoDoubleIfPresent(forKey: .open)
        high = c.decodeProtoDoubleIfPresent(forKey: .high)
        low = c.decodeProtoDoubleIfPresent(forKey: .low)
        volume = c.decodeProtoInt64IfPresent(forKey: .volume)
        timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
        changePercent = c.decodeProtoDoubleIfPresent(forKey: .changePercent)
        effectivePrice = c.decodeProtoDoubleIfPresent(forKey: .effectivePrice)
        effectivePrevClose = c.decodeProtoDoubleIfPresent(forKey: .effectivePrevClose)
        effectiveTimestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .effectiveTimestamp))
        preMarket = try c.decodeIfPresent(VicuExtendedHoursQuoteDTO.self, forKey: .preMarket)
        postMarket = try c.decodeIfPresent(VicuExtendedHoursQuoteDTO.self, forKey: .postMarket)
        overnight = try c.decodeIfPresent(VicuExtendedHoursQuoteDTO.self, forKey: .overnight)
    }

    var resolvedDisplayPrice: Double? {
        if let effectivePrice, effectivePrice > 0 {
            return effectivePrice
        }
        if let lastDone, lastDone > 0 {
            return lastDone
        }
        return prevClose
    }

    var resolvedPreviousClose: Double? {
        if let effectivePrevClose, effectivePrevClose > 0 {
            return effectivePrevClose
        }

        var reference = prevClose
        var latestDate = AlpacaDateParser.date(timestamp) ?? .distantPast

        if let preMarket, let price = preMarket.lastDone, price > 0,
           let extDate = AlpacaDateParser.date(preMarket.timestamp), extDate > latestDate {
            latestDate = extDate
            if let extPrev = preMarket.prevClose, extPrev > 0 {
                reference = extPrev
            } else if let lastDone, lastDone > 0 {
                reference = lastDone
            }
        }

        if let postMarket, let price = postMarket.lastDone, price > 0,
           let extDate = AlpacaDateParser.date(postMarket.timestamp), extDate > latestDate {
            latestDate = extDate
            if (reference ?? 0) <= 0, let extPrev = postMarket.prevClose, extPrev > 0 {
                reference = extPrev
            }
        }

        if let overnight, let price = overnight.lastDone, price > 0,
           let extDate = AlpacaDateParser.date(overnight.timestamp), extDate > latestDate {
            if let extPrev = overnight.prevClose, extPrev > 0 {
                reference = extPrev
            } else if let lastDone, lastDone > 0 {
                reference = lastDone
            }
        }

        return reference
    }

    func toAlpacaStockSnapshot(latestQuote: AlpacaStockQuote? = nil) -> AlpacaStockSnapshot {
        let price = resolvedDisplayPrice
        let trade = price.map { value in
            AlpacaStockTrade(
                symbol: symbol,
                exchange: nil,
                price: value,
                size: nil,
                timestamp: effectiveTimestamp ?? timestamp,
                conditions: nil,
                tape: nil
            )
        }
        let dailyBar = AlpacaMarketBar(
            symbol: symbol,
            open: open,
            high: high,
            low: low,
            close: lastDone ?? price,
            volume: volume.map(Double.init),
            vwap: nil,
            tradeCount: nil,
            timestamp: timestamp
        )
        let previousBar = prevClose.map { close in
            AlpacaMarketBar(
                symbol: symbol,
                open: close,
                high: close,
                low: close,
                close: close,
                volume: nil,
                vwap: nil,
                tradeCount: nil,
                timestamp: nil
            )
        }
        return AlpacaStockSnapshot(
            latestTrade: trade,
            latestQuote: latestQuote,
            minuteBar: dailyBar,
            dailyBar: dailyBar,
            previousDailyBar: previousBar
        )
    }
}

private struct GetCandlesticksResponseDTO: Decodable, Sendable {
    struct CandleDTO: Decodable, Sendable {
        let open: Double?
        let high: Double?
        let low: Double?
        let close: Double?
        let volume: Int64?
        let timestamp: String?

        enum CodingKeys: String, CodingKey {
            case open, high, low, close, volume, timestamp
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            open = c.decodeProtoDoubleIfPresent(forKey: .open)
            high = c.decodeProtoDoubleIfPresent(forKey: .high)
            low = c.decodeProtoDoubleIfPresent(forKey: .low)
            close = c.decodeProtoDoubleIfPresent(forKey: .close)
            volume = c.decodeProtoInt64IfPresent(forKey: .volume)
            timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
        }
    }

    let candlesticks: [CandleDTO]

    enum CodingKeys: String, CodingKey { case candlesticks }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        candlesticks = try c.decodeIfPresent([CandleDTO].self, forKey: .candlesticks) ?? []
    }
}

struct VicuDepthResponseDTO: Decodable, Sendable {
    struct LevelDTO: Decodable, Sendable {
        let position: Int32?
        let price: Double?
        let volume: Int64?

        enum CodingKeys: String, CodingKey { case position, price, volume }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            position = c.decodeProtoInt64IfPresent(forKey: .position).flatMap { Int32(exactly: $0) }
            price = c.decodeProtoDoubleIfPresent(forKey: .price)
            volume = c.decodeProtoInt64IfPresent(forKey: .volume)
        }
    }

    let asks: [LevelDTO]
    let bids: [LevelDTO]

    enum CodingKeys: String, CodingKey { case asks, bids }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asks = try c.decodeIfPresent([LevelDTO].self, forKey: .asks) ?? []
        bids = try c.decodeIfPresent([LevelDTO].self, forKey: .bids) ?? []
    }

    func toBestStockQuote(symbol: String, timestamp: String) -> AlpacaStockQuote? {
        let bestAsk = asks
            .compactMap { level -> (price: Double, position: Int32, volume: Int64?)? in
                guard let price = level.price, price.isFinite, price > 0 else { return nil }
                return (price, level.position ?? .max, level.volume)
            }
            .min { lhs, rhs in
                if lhs.price != rhs.price {
                    return lhs.price < rhs.price
                }
                return lhs.position < rhs.position
            }

        let bestBid = bids
            .compactMap { level -> (price: Double, position: Int32, volume: Int64?)? in
                guard let price = level.price, price.isFinite, price > 0 else { return nil }
                return (price, level.position ?? .max, level.volume)
            }
            .max { lhs, rhs in
                if lhs.price != rhs.price {
                    return lhs.price < rhs.price
                }
                return lhs.position > rhs.position
            }

        guard bestAsk != nil || bestBid != nil else {
            return nil
        }

        return AlpacaStockQuote(
            symbol: symbol,
            askExchange: nil,
            askPrice: bestAsk?.price,
            askSize: bestAsk?.volume.flatMap { $0 > 0 ? Double($0) : nil },
            bidExchange: nil,
            bidPrice: bestBid?.price,
            bidSize: bestBid?.volume.flatMap { $0 > 0 ? Double($0) : nil },
            conditions: nil,
            timestamp: timestamp,
            tape: nil
        )
    }
}

private struct GetOptionChainExpiriesResponseDTO: Decodable, Sendable {
    let expiryDates: [String]
    enum CodingKeys: String, CodingKey { case expiryDates }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        expiryDates = try c.decodeIfPresent([String].self, forKey: .expiryDates) ?? []
    }
}

private struct GetOptionChainResponseDTO: Decodable, Sendable {
    struct ContractDTO: Decodable, Sendable {
        let symbol: String
        let occSymbol: String?
        let direction: String?
        let strikePrice: Double?

        enum CodingKeys: String, CodingKey {
            case symbol, occSymbol, direction, strikePrice
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
            occSymbol = try c.decodeIfPresent(String.self, forKey: .occSymbol)
            direction = try c.decodeIfPresent(String.self, forKey: .direction)
            strikePrice = c.decodeProtoDoubleIfPresent(forKey: .strikePrice)
        }
    }

    let contracts: [ContractDTO]
    let nextOffset: Int

    enum CodingKeys: String, CodingKey { case contracts, nextOffset }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        contracts = try c.decodeIfPresent([ContractDTO].self, forKey: .contracts) ?? []
        nextOffset = try c.decodeIfPresent(Int.self, forKey: .nextOffset) ?? 0
    }
}

private struct GetOptionQuotesResponseDTO: Decodable, Sendable {
    let quotes: [VicuOptionQuoteDTO]
    enum CodingKeys: String, CodingKey { case quotes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quotes = try c.decodeIfPresent([VicuOptionQuoteDTO].self, forKey: .quotes) ?? []
    }
}

private struct VicuOptionQuoteDTO: Decodable, Sendable {
    let symbol: String
    let occSymbol: String?
    let lastDone: Double?
    let impliedVolatility: String?
    let timestamp: String?

    enum CodingKeys: String, CodingKey {
        case symbol, occSymbol, lastDone, impliedVolatility, timestamp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        occSymbol = try c.decodeIfPresent(String.self, forKey: .occSymbol)
        lastDone = c.decodeProtoDoubleIfPresent(forKey: .lastDone)
        impliedVolatility = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .impliedVolatility))
        timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
    }
}

func firstResult<T: Sendable>(
    within limit: Duration,
    _ operation: @escaping @Sendable () async -> T?
) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await operation() }
        group.addTask {
            try? await Task.sleep(for: limit)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}
