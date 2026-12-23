import Foundation
import RxSwift

extension AppModel {
    var investmentThemes: [InvestmentTheme] {
        themeCatalog.map { $0.withQuote(themeQuotes[$0.slug].flatMap(\.quote)) }
    }

    var themeDetailsBySlug: [String: InvestmentThemeDetail] {
        themeDetailRecords.mapValues(composedDetail)
    }

    func themeDetail(for slug: String) -> InvestmentThemeDetail? {
        themeDetailRecords[normalizedThemeSlug(slug)].map(composedDetail)
    }

    func resolvedThemeQuote(for slug: String, fallback: ThemeQuoteSummary?) -> ThemeQuoteSummary? {
        let normalized = normalizedThemeSlug(slug)
        if let held = themeQuotes[normalized] {
            return held.quote
        }
        return fallback
    }

    func themeQuote(for slug: String) -> ThemeQuoteSummary? {
        resolvedThemeQuote(for: slug, fallback: nil)
    }

    var isThemeQuotesLive: Bool {
        liveTopics.contains(ThemeQuotesFrame.topicName)
    }

    private func composedDetail(_ record: ThemeDetailRecord) -> InvestmentThemeDetail {
        InvestmentThemeDetail(
            theme: record.theme.withQuote(themeQuotes[record.theme.slug].flatMap(\.quote)),
            members: record.members,
            quotesVersion: record.version
        )
    }

    private func normalizedThemeSlug(_ slug: String) -> String {
        slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func storeThemeQuotes(_ quotes: [(slug: String, quote: ThemeQuoteSummary?)], version: Int64) {
        var next = themeQuotes
        for entry in quotes {
            if let held = next[entry.slug], held.version > version { continue }
            next[entry.slug] = VersionedThemeQuote(version: version, quote: entry.quote)
        }
        if next != themeQuotes {
            themeQuotes = next
        }
    }

    static let liveThemeCatalogRefreshInterval: TimeInterval = 15 * 60

    func shouldRefreshLiveThemeCatalog(now: Date = Date()) -> Bool {
        guard let updatedAt = investmentThemesUpdatedAt else { return true }
        return now.timeIntervalSince(updatedAt) >= Self.liveThemeCatalogRefreshInterval
    }

    private func storeThemeCatalog(_ themes: [InvestmentTheme], fromDiskCache: Bool = false) {
        let catalog = themes.map { $0.withQuote(nil) }
        if catalog != themeCatalog {
            themeCatalog = catalog
        }
        guard !fromDiskCache else { return }
        for entry in catalog {
            if var record = themeDetailRecords[entry.slug], record.theme != entry {
                record.theme = entry
                themeDetailRecords[entry.slug] = record
            }
        }
    }

    private func storeThemeDetail(_ detail: InvestmentThemeDetail, fromDiskCache: Bool = false) {
        let slug = detail.theme.slug
        let incomingTheme = detail.theme.withQuote(nil)

        if fromDiskCache {
            storeThemeQuotes([(slug, detail.theme.quote)], version: 0)
            guard themeDetailRecords[slug] == nil else { return }
            let resolvedTheme = themeCatalog.first(where: { $0.slug == slug }) ?? incomingTheme
            themeDetailRecords[slug] = ThemeDetailRecord(theme: resolvedTheme, members: detail.members, version: 0)
            return
        }

        let version = detail.quotesVersion ?? 0
        storeThemeQuotes([(slug, detail.theme.quote)], version: version)
        if let index = themeCatalog.firstIndex(where: { $0.slug == slug }), themeCatalog[index] != incomingTheme {
            themeCatalog[index] = incomingTheme
        }
        var members = detail.members
        var recordVersion = version
        if let held = themeDetailRecords[slug], held.version > version {
            members = Self.members(members, keepingNewerQuotesFrom: held.members)
            recordVersion = held.version
        }
        let record = ThemeDetailRecord(theme: incomingTheme, members: members, version: recordVersion)
        if themeDetailRecords[slug] != record {
            themeDetailRecords[slug] = record
        }
    }

    static func members(_ fetched: [ThemeMember], keepingNewerQuotesFrom held: [ThemeMember]) -> [ThemeMember] {
        let heldQuotes = Dictionary(held.map { ($0.symbol, $0.quote) }, uniquingKeysWith: { first, _ in first })
        return fetched.map { member in
            guard let quote = heldQuotes[member.symbol] else { return member }
            return member.withQuote(quote)
        }
    }

    func hydrateCachedThemesFromDisk() async {
        guard let activeContext = marketContext else {
            return
        }

        let themesKey = AppPageCacheKeys.marketThemes(context: activeContext)
        let pageCache = services.pageCache

        let cachedThemes: PageCacheLookup<[InvestmentTheme]>? = await withCheckedContinuation { continuation in
            marketCacheQueue.async {
                let value = pageCache.value([InvestmentTheme].self, for: themesKey, allowStale: true)
                continuation.resume(returning: value)
            }
        }

        guard isCurrentMarketContext(activeContext) else {
            return
        }

        if themeCatalog.isEmpty, let cachedThemes, !cachedThemes.value.isEmpty {
            storeThemeCatalog(cachedThemes.value, fromDiskCache: true)
            storeThemeQuotes(cachedThemes.value.map { ($0.slug, $0.quote) }, version: 0)
            investmentThemesUpdatedAt = cachedThemes.cachedAt
            hasLoadedInvestmentThemes = true
        }
    }

    @discardableResult
    func fetchInvestmentThemes(forceRefresh: Bool = false) async throws -> [InvestmentTheme] {
        guard let activeContext = marketContext else {
            return []
        }

        if !forceRefresh,
           !themeCatalog.isEmpty,
           let updatedAt = investmentThemesUpdatedAt,
           Date().timeIntervalSince(updatedAt) < PageCachePolicy.marketThemes.freshTimeToLive {
            return investmentThemes
        }

        if let inFlight = inFlightThemesTask {
            _ = try await inFlight.value
            return investmentThemes
        }

        if themeCatalog.isEmpty {
            isLoadingInvestmentThemes = true
        }
        investmentThemesError = nil

        let generation = marketIntelGeneration
        let themeService = services.vicuTheme
        let task = Task<InvestmentThemeList, Error> {
            try await themeService.fetchThemes()
        }
        inFlightThemesTask = task

        defer {
            if marketIntelGeneration == generation {
                inFlightThemesTask = nil
                isLoadingInvestmentThemes = false
            }
        }

        do {
            let fetched = try await task.value
            guard isCurrentMarketContext(activeContext), marketIntelGeneration == generation else {
                return fetched.themes
            }

            storeThemeCatalog(fetched.themes)
            storeThemeQuotes(fetched.themes.map { ($0.slug, $0.quote) }, version: fetched.quotesVersion)
            investmentThemesUpdatedAt = Date()
            hasLoadedInvestmentThemes = true
            investmentThemesError = nil

            let themes = investmentThemes
            let cacheKey = AppPageCacheKeys.marketThemes(context: activeContext)
            let pageCache = services.pageCache
            marketCacheQueue.async {
                pageCache.setValue(themes, for: cacheKey, policy: .marketThemes)
            }
            return themes
        } catch where error.isRequestCancellation {
            throw error
        } catch {
            if isCurrentMarketContext(activeContext), themeCatalog.isEmpty {
                investmentThemesError = error.localizedDescription
            }
            throw error
        }
    }

    func hydrateCachedThemeDetailFromDisk(slug: String) async -> InvestmentThemeDetail? {
        guard let activeContext = marketContext else {
            return nil
        }

        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else { return nil }

        if let existing = themeDetail(for: normalized) {
            return existing
        }

        let cacheKey = AppPageCacheKeys.marketThemeDetail(slug: normalized, context: activeContext)
        let pageCache = services.pageCache

        let lookup: PageCacheLookup<InvestmentThemeDetail>? = await withCheckedContinuation { continuation in
            marketCacheQueue.async {
                let value = pageCache.value(InvestmentThemeDetail.self, for: cacheKey, allowStale: true)
                continuation.resume(returning: value)
            }
        }

        guard isCurrentMarketContext(activeContext), let lookup else {
            return nil
        }

        storeThemeDetail(lookup.value, fromDiskCache: true)
        return themeDetail(for: normalized)
    }

    @discardableResult
    func fetchInvestmentThemeDetail(slug: String, forceRefresh: Bool = false) async throws -> InvestmentThemeDetail {
        let normalized = normalizedThemeSlug(slug)
        guard let activeContext = marketContext, !normalized.isEmpty else {
            throw VicuServerError.unauthenticatedSession
        }

        if !forceRefresh,
           let cached = themeDetail(for: normalized),
           let fetchedAt = themeDetailFetchedAtBySlug[normalized],
           Date().timeIntervalSince(fetchedAt) < PageCachePolicy.marketThemeDetail.freshTimeToLive {
            return cached
        }

        if let existingTask = inFlightThemeDetailTasks[normalized] {
            let fetched = try await existingTask.value
            return themeDetail(for: normalized) ?? fetched
        }

        let themeService = services.vicuTheme
        let task = Task<InvestmentThemeDetail, Error> {
            try await themeService.fetchThemeDetail(slug: normalized)
        }
        inFlightThemeDetailTasks[normalized] = task

        defer {
            inFlightThemeDetailTasks.removeValue(forKey: normalized)
        }

        let fetched = try await task.value
        guard isCurrentMarketContext(activeContext) else {
            return fetched
        }

        storeThemeDetail(fetched)
        themeDetailFetchedAtBySlug[normalized] = Date()
        let detail = themeDetail(for: normalized) ?? fetched

        let cacheKey = AppPageCacheKeys.marketThemeDetail(slug: normalized, context: activeContext)
        let pageCache = services.pageCache
        marketCacheQueue.async {
            pageCache.setValue(detail, for: cacheKey, policy: .marketThemeDetail)
        }

        return detail
    }

    func dropThemeDetail(slug: String) {
        let normalized = normalizedThemeSlug(slug)
        themeDetailRecords[normalized] = nil
        themeDetailFetchedAtBySlug[normalized] = nil
        themeDetailRefreshRequestedFor[normalized] = nil
    }

    static let followedThemeSlugsKey = "themes.followed_slugs"
    static let themeHistoryFreshTTL: TimeInterval = 5 * 60

    static func loadFollowedThemeSlugs(defaults: UserDefaults = .standard) -> Set<String> {
        let stored = defaults.stringArray(forKey: followedThemeSlugsKey) ?? []
        return Set(stored.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
    }

    func isFollowingTheme(_ slug: String) -> Bool {
        followedThemeSlugs.contains(normalizedThemeSlug(slug))
    }

    func toggleFollowTheme(_ slug: String, defaults: UserDefaults = .standard) {
        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else { return }
        if followedThemeSlugs.contains(normalized) {
            followedThemeSlugs.remove(normalized)
        } else {
            followedThemeSlugs.insert(normalized)
        }
        defaults.set(Array(followedThemeSlugs).sorted(), forKey: Self.followedThemeSlugsKey)
    }

    func themes(containingSymbol symbol: String) -> [InvestmentTheme] {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return [] }
        let details = themeDetailsBySlug
        return investmentThemes.filter { theme in
            if theme.previewSymbols.contains(normalized) {
                return true
            }
            if let members = details[theme.slug]?.members,
               members.contains(where: { $0.symbol.uppercased() == normalized }) {
                return true
            }
            return false
        }
    }

    func themeNetInflow(for slug: String) -> Double? {
        cloudMarketPulse?.netInflow(forSlug: slug)
    }

    @discardableResult
    func fetchThemeHistory(slug: String, days: Int = 60, forceRefresh: Bool = false) async -> ThemeHistory? {
        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else { return nil }
        if !forceRefresh,
           let cached = themeHistoryBySlug[normalized],
           let fetchedAt = themeHistoryFetchedAtBySlug[normalized],
           Date().timeIntervalSince(fetchedAt) < Self.themeHistoryFreshTTL {
            return cached
        }
        let generation = marketIntelGeneration
        do {
            let fetched = try await services.vicuTheme.fetchThemeHistory(slug: normalized, days: days)
            guard marketIntelGeneration == generation else { return fetched }
            themeHistoryBySlug[normalized] = fetched
            themeHistoryFetchedAtBySlug[normalized] = Date()
            return fetched
        } catch where error.isRequestCancellation {
            return nil
        } catch {
            return themeHistoryBySlug[normalized]
        }
    }

    func applyThemeQuotesFrame(_ frame: ThemeQuotesFrame) {
        storeThemeQuotes(frame.themes.map { ($0.slug, $0.quote) }, version: frame.version)

        if frame.full, hasLoadedInvestmentThemes {
            let framed = frame.themes.map(\.slug)
            if framed == themeCatalog.map(\.slug) {
                themeCatalogRefreshRequestedFor = nil
            } else if framed != themeCatalogRefreshRequestedFor {
                themeCatalogRefreshRequestedFor = framed
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        _ = try await self.fetchInvestmentThemes(forceRefresh: true)
                    } catch {
                        if self.themeCatalogRefreshRequestedFor == framed {
                            self.themeCatalogRefreshRequestedFor = nil
                        }
                    }
                }
            }
        }
    }

    func applyThemeDetailFrame(_ frame: ThemeDetailFrame) {
        let slug = frame.slug
        guard !frame.removed else {
            storeThemeQuotes([(slug, nil)], version: frame.version)
            dropThemeDetail(slug: slug)
            return
        }
        storeThemeQuotes([(slug, frame.quote)], version: frame.version)

        guard var record = themeDetailRecords[slug], frame.version >= record.version else { return }
        var quotes: [String: ThemeMemberQuote?] = [:]
        for member in frame.members {
            quotes[member.symbol] = .some(member.quote)
        }
        record.members = record.members.map { member in
            guard let quote = quotes[member.symbol] else { return member }
            return member.withQuote(quote)
        }
        record.version = frame.version
        if themeDetailRecords[slug] != record {
            themeDetailRecords[slug] = record
        }

        if frame.full {
            let framed = frame.members.map(\.symbol)
            if framed == record.members.map(\.symbol) {
                themeDetailRefreshRequestedFor[slug] = nil
            } else if framed != themeDetailRefreshRequestedFor[slug] {
                themeDetailRefreshRequestedFor[slug] = framed
                Task { [weak self] in
                    await self?.refreshThemeDetailMembers(slug: slug, expected: framed)
                }
            }
        }
    }

    static let themeMemberRefreshAttempts = 3
    static let themeMemberRefreshBackoff: Duration = .milliseconds(500)

    private func refreshThemeDetailMembers(slug: String, expected: [String]) async {
        defer {
            if themeDetailRefreshRequestedFor[slug] == expected {
                themeDetailRefreshRequestedFor[slug] = nil
            }
        }
        for attempt in 0..<Self.themeMemberRefreshAttempts {
            if attempt > 0 {
                try? await Task.sleep(for: Self.themeMemberRefreshBackoff * attempt)
            }
            guard themeDetailRefreshRequestedFor[slug] == expected else { return }
            _ = try? await fetchInvestmentThemeDetail(slug: slug, forceRefresh: true)
            if themeDetailRecords[slug]?.members.map(\.symbol) == expected { return }
        }
    }

    static let themePollInterval: Duration = .seconds(20)

    func followThemeQuotes() async {
        await followTopic(.themeList)
    }

    func followThemeDetail(slug: String) async {
        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else { return }
        let topic = MarketTopic.themeDetail(slug: normalized)
        async let follow: Void = followTopic(topic)
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: Self.themePollInterval)
            } catch {
                break
            }
            if !liveTopics.contains(topic.name) {
                _ = try? await fetchInvestmentThemeDetail(slug: normalized, forceRefresh: true)
            }
        }
        await follow
    }

    private func followTopic(_ topic: MarketTopic) async {
        guard !Task.isCancelled else { return }
        let name = topic.name
        let follow: TopicFollow
        if let existing = topicFollows[name] {
            follow = existing
        } else {
            follow = TopicFollow(topic: topic)
            topicFollows[name] = follow
        }
        follow.count += 1
        if follow.subscription == nil, marketContext != nil {
            startTopicSubscription(follow)
        }
        defer {
            follow.count -= 1
            if follow.count == 0 {
                follow.subscription?.dispose()
                follow.subscription = nil
                if topicFollows[name] === follow {
                    topicFollows[name] = nil
                }
                liveTopics.remove(name)
            }
        }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(3_600))
            } catch {
                break
            }
        }
    }

    private func startTopicSubscription(_ follow: TopicFollow) {
        let topic = follow.topic
        follow.subscription?.dispose()
        follow.subscription = services.vicuMarketStream.topic(topic.name)
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleTopicEvent(event, topic: topic)
                }
            })
    }

    func stopAllTopicSubscriptions() {
        for follow in topicFollows.values {
            follow.subscription?.dispose()
            follow.subscription = nil
        }
        liveTopics.removeAll()
    }

    func restartActiveTopicSubscriptionsIfNeeded() {
        guard !topicFollows.isEmpty else { return }
        stopAllTopicSubscriptions()
        guard marketContext != nil else { return }
        for follow in topicFollows.values where follow.count > 0 {
            startTopicSubscription(follow)
        }
    }

    private func handleTopicEvent(_ event: VicuMarketTopicEvent, topic: MarketTopic) {
        switch event {
        case .subscribed:
            break
        case .frame(let data):
            switch topic {
            case .themeList:
                guard let frame = try? ThemeQuotesFrameDTO.decode(data) else { return }
                applyThemeQuotesFrame(frame)
            case .themeDetail:
                guard let frame = try? ThemeDetailFrameDTO.decode(data) else { return }
                applyThemeDetailFrame(frame)
            }
            if !liveTopics.contains(topic.name) {
                liveTopics.insert(topic.name)
            }
        case .connection(let status):
            if status != .live, liveTopics.contains(topic.name) {
                liveTopics.remove(topic.name)
            }
        }
    }

    func resetInvestmentThemesState() {
        marketIntelGeneration += 1
        stopAllTopicSubscriptions()
        inFlightThemesTask?.cancel()
        inFlightThemesTask = nil
        inFlightMarketPulseTask?.cancel()
        inFlightMarketPulseTask = nil
        inFlightMarketTemperatureTask?.cancel()
        inFlightMarketTemperatureTask = nil
        for task in inFlightThemeDetailTasks.values {
            task.cancel()
        }
        inFlightThemeDetailTasks.removeAll()
        for task in inFlightStockInsightTasks.values {
            task.cancel()
        }
        inFlightStockInsightTasks.removeAll()
        themeCatalog = []
        themeQuotes = [:]
        investmentThemesUpdatedAt = nil
        isLoadingInvestmentThemes = false
        hasLoadedInvestmentThemes = false
        investmentThemesError = nil
        themeDetailRecords = [:]
        themeDetailFetchedAtBySlug = [:]
        themeHistoryBySlug = [:]
        themeHistoryFetchedAtBySlug = [:]
        themeCatalogRefreshRequestedFor = nil
        themeDetailRefreshRequestedFor = [:]
        cloudMarketPulse = nil
        cloudMarketPulseUpdatedAt = nil
        cloudMarketTemperature = nil
        cloudMarketTemperatureUpdatedAt = nil
        cloudThemeBriefsBySlug = [:]
        stockInsightsBySymbol = [:]
        stockInsightOrder = []
        stockInsightFetchedAtBySymbol = [:]
        stockInsightRefreshingSymbols = []
    }

    static let marketPulseReuseInterval: TimeInterval = 120

    static func nextMarketIntelPollDelay(since updatedAt: Date?, now: Date = Date()) -> TimeInterval {
        guard let updatedAt else { return marketPulseReuseInterval }
        let elapsed = max(0, now.timeIntervalSince(updatedAt))
        return max(1, marketPulseReuseInterval - elapsed)
    }

    func fetchCloudMarketPulse(forceRefresh: Bool = false) async {
        await fetchCoalescedMarketIntel(
            forceRefresh: forceRefresh,
            valueKeyPath: \.cloudMarketPulse,
            updatedAtKeyPath: \.cloudMarketPulseUpdatedAt,
            inFlightKeyPath: \.inFlightMarketPulseTask
        ) { service in
            try await service.fetchMarketPulse()
        }
    }

    func fetchCloudMarketTemperature(forceRefresh: Bool = false) async {
        await fetchCoalescedMarketIntel(
            forceRefresh: forceRefresh,
            valueKeyPath: \.cloudMarketTemperature,
            updatedAtKeyPath: \.cloudMarketTemperatureUpdatedAt,
            inFlightKeyPath: \.inFlightMarketTemperatureTask
        ) { service in
            try await service.fetchMarketTemperature()
        }
    }

    private func fetchCoalescedMarketIntel<Value: Sendable>(
        forceRefresh: Bool,
        valueKeyPath: ReferenceWritableKeyPath<AppModel, Value?>,
        updatedAtKeyPath: ReferenceWritableKeyPath<AppModel, Date?>,
        inFlightKeyPath: ReferenceWritableKeyPath<AppModel, Task<Value?, Error>?>,
        fetch: @escaping @Sendable (VicuMarketIntelligenceServicing) async throws -> Value?
    ) async {
        if !forceRefresh,
           let updatedAt = self[keyPath: updatedAtKeyPath],
           Date().timeIntervalSince(updatedAt) < Self.marketPulseReuseInterval {
            return
        }
        if let inFlight = self[keyPath: inFlightKeyPath] {
            _ = try? await inFlight.value
            return
        }

        let generation = marketIntelGeneration
        let marketIntel = services.vicuMarketIntelligence
        let task = Task<Value?, Error> {
            try await fetch(marketIntel)
        }
        self[keyPath: inFlightKeyPath] = task
        defer {
            if marketIntelGeneration == generation {
                self[keyPath: inFlightKeyPath] = nil
            }
        }

        do {
            let fetched = try await task.value
            guard marketIntelGeneration == generation else { return }
            if let fetched {
                self[keyPath: valueKeyPath] = fetched
            }
            self[keyPath: updatedAtKeyPath] = Date()
        } catch where error.isRequestCancellation {
            return
        } catch {
            if marketIntelGeneration == generation {
                self[keyPath: updatedAtKeyPath] = Date()
            }
        }
    }

    @discardableResult
    func fetchCloudThemeBrief(slug: String, forceRefresh: Bool = false) async -> CloudThemeBrief? {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if !forceRefresh, let cached = cloudThemeBriefsBySlug[normalized] {
            return cached
        }
        do {
            if let fetched = try await services.vicuMarketIntelligence.fetchThemeBrief(slug: normalized),
               !fetched.driverZh.isEmpty || !fetched.driverEn.isEmpty {
                if cloudThemeBriefsBySlug[normalized] != fetched {
                    cloudThemeBriefsBySlug[normalized] = fetched
                }
            }
        } catch {
        }
        return cloudThemeBriefsBySlug[normalized]
    }

    private static let stockInsightFreshTTL: TimeInterval = 30
    private static let stockInsightCacheLimit = 50

    func normalizedStockInsightSymbol(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    func stockInsight(for symbol: String) -> CloudStockInsight? {
        let normalized = normalizedStockInsightSymbol(symbol)
        guard !normalized.isEmpty else { return nil }
        return stockInsightsBySymbol[normalized]
    }

    func isStockInsightRefreshing(for symbol: String) -> Bool {
        let normalized = normalizedStockInsightSymbol(symbol)
        guard !normalized.isEmpty else { return false }
        return stockInsightRefreshingSymbols.contains(normalized)
    }

    @discardableResult
    func fetchStockInsight(symbol: String, forceRefresh: Bool = false) async -> StockInsightFetch {
        let normalized = normalizedStockInsightSymbol(symbol)
        do {
            return try await fetchStockInsightThrowing(symbol: normalized, forceRefresh: forceRefresh)
        } catch {
            return .unavailable
        }
    }

    func pollStockInsight(
        symbol: String,
        forceRefresh: Bool = false,
        onPendingChange: ((Bool) -> Void)? = nil
    ) async {
        let normalized = normalizedStockInsightSymbol(symbol)
        guard !normalized.isEmpty else {
            onPendingChange?(false)
            return
        }
        defer { onPendingChange?(false) }

        var attempts = 0
        var consecutiveErrors = 0
        var hasActiveGeneration = false
        var signal: TopicSignal?
        defer { signal?.stop() }

        while !Task.isCancelled {
            let seen = signal?.count ?? 0
            do {
                let fetch = try await fetchStockInsightThrowing(
                    symbol: normalized,
                    forceRefresh: forceRefresh || attempts > 0
                )
                consecutiveErrors = 0
                switch fetch {
                case .pending:
                    hasActiveGeneration = true
                case .ready(_, refreshing: true):
                    hasActiveGeneration = true
                case .ready(_, refreshing: false), .unavailable:
                    break
                }
                onPendingChange?(fetch == .pending && stockInsightsBySymbol[normalized] == nil)
                guard StockInsightRefreshPolicy.shouldPoll(after: fetch, attempts: attempts) else {
                    break
                }
                attempts += 1
                let updates = signal ?? TopicSignal(
                    stream: services.vicuMarketStream,
                    topic: StockInsightRefreshPolicy.topicName(symbol: normalized)
                )
                signal = updates
                await updates.wait(
                    after: seen,
                    live: .seconds(StockInsightRefreshPolicy.livePollInterval),
                    polling: .seconds(StockInsightRefreshPolicy.pollInterval)
                )
            } catch where error.isRequestCancellation || Task.isCancelled {
                break
            } catch {
                if hasActiveGeneration,
                   consecutiveErrors < 2,
                   attempts < StockInsightRefreshPolicy.pollLimit {
                    consecutiveErrors += 1
                    attempts += 1
                    try? await Task.sleep(for: .seconds(StockInsightRefreshPolicy.pollInterval))
                } else {
                    break
                }
            }
        }
    }

    private func fetchStockInsightThrowing(
        symbol normalized: String,
        forceRefresh: Bool
    ) async throws -> StockInsightFetch {
        guard !normalized.isEmpty else { return .unavailable }

        if !forceRefresh,
           let cached = stockInsightsBySymbol[normalized],
           !stockInsightRefreshingSymbols.contains(normalized),
           let fetchedAt = stockInsightFetchedAtBySymbol[normalized],
           Date().timeIntervalSince(fetchedAt) < Self.stockInsightFreshTTL {
            return .ready(cached, refreshing: false)
        }

        if let existingTask = inFlightStockInsightTasks[normalized] {
            return try await existingTask.value
        }

        let marketIntel = services.vicuMarketIntelligence
        let task = Task<StockInsightFetch, Error> {
            try await marketIntel.fetchStockInsight(symbol: normalized)
        }
        inFlightStockInsightTasks[normalized] = task
        defer {
            inFlightStockInsightTasks.removeValue(forKey: normalized)
        }

        let fetch = try await task.value

        switch fetch {
        case let .ready(insight, refreshing):
            storeStockInsight(insight, for: normalized)
            stockInsightFetchedAtBySymbol[normalized] = Date()
            if refreshing {
                stockInsightRefreshingSymbols.insert(normalized)
            } else {
                stockInsightRefreshingSymbols.remove(normalized)
            }
        case .pending:
            stockInsightFetchedAtBySymbol.removeValue(forKey: normalized)
        case .unavailable:
            stockInsightRefreshingSymbols.remove(normalized)
        }
        return fetch
    }

    private func storeStockInsight(_ insight: CloudStockInsight, for normalizedSymbol: String) {
        if stockInsightsBySymbol[normalizedSymbol] != insight {
            stockInsightsBySymbol[normalizedSymbol] = insight
        }
        stockInsightOrder.removeAll { $0 == normalizedSymbol }
        stockInsightOrder.append(normalizedSymbol)
        while stockInsightOrder.count > Self.stockInsightCacheLimit {
            let evicted = stockInsightOrder.removeFirst()
            stockInsightsBySymbol.removeValue(forKey: evicted)
            stockInsightFetchedAtBySymbol.removeValue(forKey: evicted)
            stockInsightRefreshingSymbols.remove(evicted)
        }
    }
}

enum MarketTopic: Hashable, Sendable {
    case themeList
    case themeDetail(slug: String)

    var name: String {
        switch self {
        case .themeList: ThemeQuotesFrame.topicName
        case .themeDetail(let slug): ThemeDetailFrame.topicName(slug: slug)
        }
    }
}

@MainActor
final class TopicFollow {
    let topic: MarketTopic
    var count = 0
    var subscription: Disposable?

    init(topic: MarketTopic) {
        self.topic = topic
    }
}
