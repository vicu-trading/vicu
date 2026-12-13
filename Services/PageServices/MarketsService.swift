import Foundation

protocol MarketsServicing: Sendable {
    func fetchMarketOverview(context: MarketContext) async throws -> MarketOverview
    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> [MarketIndexQuote]
    func fetchAssets(assetClass: String?, context: MarketContext) async throws -> [AlpacaAsset]
    func fetchAsset(symbolOrAssetID: String, context: MarketContext) async throws -> AlpacaAsset
    func fetchInstrument(symbol: String, context: MarketContext) async throws -> AlpacaAsset
    func fetchAssetDetail(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AssetDetailSnapshot
    func fetchStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AlpacaStockSnapshot?
    func fetchCurrentStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AlpacaResolvedStockSnapshot
    func fetchLatestStockBar(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AlpacaMarketBar?
    func fetchOptionChain(
        symbol: String,
        feed: AlpacaOptionFeed,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaOptionChainPage
    func fetchOptionSnapshots(
        symbols: [String],
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaOptionSnapshotsPage
    func fetchOptionBars(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: MarketContext
    ) async throws -> AlpacaOptionBarsPage
    func fetchOptionTrades(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: MarketContext
    ) async throws -> AlpacaOptionTradesPage
    func fetchLatestOptionTrades(
        symbols: [String],
        feed: AlpacaOptionFeed,
        context: MarketContext
    ) async throws -> [String: AlpacaOptionTrade]
    func fetchOptionContracts(
        symbol: String,
        expirationDateGTE: String?,
        expirationDateLTE: String?,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaOptionContractsPage
    func fetchNews(
        symbols: [String],
        start: Date?,
        end: Date?,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaNewsPage
    func fetchMarketSymbols(symbols: [String], context: MarketContext) async throws -> [MarketActiveSymbol]
    func fetchMostActiveMarketSymbols(
        top: Int,
        sort: MarketMostActiveSort,
        context: MarketContext
    ) async throws -> [MarketActiveSymbol]
}

extension MarketsServicing {
    func fetchMarketAssets(context: MarketContext) async throws -> [AlpacaAsset] {
        try await fetchAssets(assetClass: "us_equity", context: context)
    }

    func fetchInstrument(symbol: String, context: MarketContext) async throws -> AlpacaAsset {
        try await fetchAsset(symbolOrAssetID: symbol, context: context)
    }
}

struct MarketsService: MarketsServicing {
    private let vicuMarket: any VicuMarketServicing
    private let broker: any BrokerGateway

    init(
        vicuMarket: any VicuMarketServicing,
        broker: any BrokerGateway
    ) {
        self.vicuMarket = vicuMarket
        self.broker = broker
    }

    func fetchMarketOverview(context: MarketContext) async throws -> MarketOverview {
        async let dataTask = vicuMarket.fetchMarketOverviewData()
        async let scheduleTask = marketSchedule(startDate: nil, endDate: nil, context: context)
        let (data, schedule) = try await (dataTask, scheduleTask)
        return MarketOverview(
            clock: schedule.clock,
            calendar: schedule.calendar,
            overnightCalendar: schedule.overnightCalendar,
            indexQuotes: data.indexQuotes,
            gainers: [],
            losers: [],
            mostActive: data.mostActive
        )
    }

    func fetchMarketIndexQuotes(feed: AlpacaMarketDataFeed, context: MarketContext) async throws -> [MarketIndexQuote] {
        try await vicuMarket.fetchMarketIndexQuotes()
    }

    func fetchAssets(assetClass: String?, context: MarketContext) async throws -> [AlpacaAsset] {
        try await vicuMarket.fetchAssets(assetClass: assetClass)
    }

    func fetchAsset(symbolOrAssetID: String, context: MarketContext) async throws -> AlpacaAsset {
        guard let context = context.trading else {
            return try await broker.fetchInstrument(symbol: symbolOrAssetID)
        }
        return try await broker.fetchAsset(symbolOrAssetID: symbolOrAssetID, context: context)
    }

    func fetchInstrument(symbol: String, context: MarketContext) async throws -> AlpacaAsset {
        try await broker.fetchInstrument(symbol: symbol)
    }

    func fetchAssetDetail(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AssetDetailSnapshot {
        let now = Date()
        let startDate = Self.easternCalendarDateString(daysAfter: -14, from: now)
        let endDate = Self.easternCalendarDateString(daysAfter: 7, from: now)

        async let marketDataTask = vicuMarket.fetchAssetMarketData(symbol: symbol, range: range)
        async let assetTask = fetchAsset(symbolOrAssetID: symbol, context: context)
        async let scheduleTask = marketSchedule(startDate: startDate, endDate: endDate, context: context)

        let marketData = try await marketDataTask
        let asset = try await assetTask
        let schedule = try await scheduleTask

        let referenceDate = AlpacaDateParser.date(schedule.clock.timestamp) ?? now
        let activeInterval = MarketSessionSchedule.activeInterval(
            at: referenceDate,
            in: schedule.calendar,
            overnightDays: schedule.overnightCalendar
        )
        let sessionProgress = activeInterval.map { interval in
            MarketSessionSchedule.progress(
                for: interval,
                in: schedule.calendar,
                overnightDays: schedule.overnightCalendar,
                at: referenceDate
            )
        }

        return AssetDetailSnapshot(
            asset: asset,
            stockSnapshot: marketData.stockSnapshot,
            bars: marketData.bars,
            chartBaseline: marketData.chartBaseline,
            range: range,
            feed: .vicuServer,
            sessionProgress: sessionProgress,
            latestBar: marketData.latestBar
        )
    }

    func fetchStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AlpacaStockSnapshot? {
        try await vicuMarket.fetchStockSnapshot(symbol: symbol)
    }

    func fetchCurrentStockSnapshot(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AlpacaResolvedStockSnapshot {
        async let snapshotTask: AlpacaStockSnapshot? = try? await vicuMarket.fetchStockSnapshot(symbol: symbol)
        async let scheduleTask = firstResult(within: .seconds(1)) {
            try? await marketSchedule(startDate: nil, endDate: nil, context: context)
        }

        let snapshot = await snapshotTask
        let schedule = await scheduleTask
        return AlpacaResolvedStockSnapshot(
            snapshot: snapshot,
            feed: .vicuServer,
            activeSession: schedule?.clock.activeSession,
            latestBar: snapshot?.minuteBar ?? snapshot?.dailyBar
        )
    }

    func fetchLatestStockBar(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        context: MarketContext
    ) async throws -> AlpacaMarketBar? {
        try await vicuMarket.fetchLatestStockBar(symbol: symbol)
    }

    func fetchOptionChain(
        symbol: String,
        feed: AlpacaOptionFeed,
        type: AlpacaOptionContractType?,
        expirationDate: String?,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaOptionChainPage {
        try await vicuMarket.fetchOptionChain(
            symbol: symbol,
            type: type,
            expirationDate: expirationDate,
            limit: limit,
            pageToken: pageToken
        )
    }

    func fetchOptionSnapshots(
        symbols: [String],
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaOptionSnapshotsPage {
        try await vicuMarket.fetchOptionSnapshots(symbols: symbols)
    }

    func fetchOptionBars(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: MarketContext
    ) async throws -> AlpacaOptionBarsPage {
        throw BrokerError.unsupportedCapability(
            L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
        )
    }

    func fetchOptionTrades(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaOptionFeed,
        limit: Int,
        pageToken: String?,
        sort: AlpacaSortDirection,
        context: MarketContext
    ) async throws -> AlpacaOptionTradesPage {
        throw BrokerError.unsupportedCapability(
            L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
        )
    }

    func fetchLatestOptionTrades(
        symbols: [String],
        feed: AlpacaOptionFeed,
        context: MarketContext
    ) async throws -> [String: AlpacaOptionTrade] {
        try await vicuMarket.fetchLatestOptionTrades(symbols: symbols)
    }

    func fetchOptionContracts(
        symbol: String,
        expirationDateGTE: String?,
        expirationDateLTE: String?,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaOptionContractsPage {
        let expiries = try await vicuMarket.fetchOptionExpirations(symbol: symbol)
        let filtered = expiries.filter { date in
            if let gte = expirationDateGTE, !gte.isEmpty, date < gte { return false }
            if let lte = expirationDateLTE, !lte.isEmpty, date > lte { return false }
            return true
        }
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let contracts = filtered.map { expiry in
            AlpacaOptionContract(
                contractID: "\(normalized)-\(expiry)",
                symbol: "\(normalized)-\(expiry)",
                name: nil,
                status: "active",
                expirationDate: expiry,
                rootSymbol: normalized,
                underlyingSymbol: normalized,
                type: nil,
                strikePrice: nil
            )
        }
        return AlpacaOptionContractsPage(contracts: contracts, nextPageToken: nil)
    }

    func fetchNews(
        symbols: [String],
        start: Date?,
        end: Date?,
        limit: Int,
        pageToken: String?,
        context: MarketContext
    ) async throws -> AlpacaNewsPage {
        AlpacaNewsPage(articles: [], nextPageToken: nil)
    }

    func fetchMarketSymbols(symbols: [String], context: MarketContext) async throws -> [MarketActiveSymbol] {
        try await vicuMarket.fetchMarketSymbols(symbols: symbols)
    }

    func fetchMostActiveMarketSymbols(
        top: Int,
        sort: MarketMostActiveSort,
        context: MarketContext
    ) async throws -> [MarketActiveSymbol] {
        try await vicuMarket.fetchMostActiveMarketSymbols(top: top, sort: sort)
    }

    private func marketSchedule(
        startDate: String?,
        endDate: String?,
        context: MarketContext
    ) async throws -> BrokerMarketSchedule {
        guard let context = context.trading else {
            return try await broker.fetchTradingCalendar(startDate: startDate, endDate: endDate)
        }
        return try await broker.fetchMarketSchedule(startDate: startDate, endDate: endDate, context: context)
    }

    private static func easternCalendarDateString(daysAfter offset: Int, from date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let shifted = calendar.date(byAdding: .day, value: offset, to: date) ?? date
        let comps = calendar.dateComponents([.year, .month, .day], from: shifted)
        guard let year = comps.year, let month = comps.month, let day = comps.day else {
            return ""
        }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
