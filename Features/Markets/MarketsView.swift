import Observation
import SwiftUI

enum MarketsRoute: Hashable {
    case search
    case asset(symbol: String)
    case signals(SignalNavigationRequest)
    case buySignals
    case theme(ThemeNavigationDestination)
}

enum MarketsSegment: String, CaseIterable, Identifiable {
    case discover
    case watchlist

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .discover:
            L10n.Markets.segmentDiscover
        case .watchlist:
            L10n.Markets.segmentWatchlist
        }
    }
}

struct MarketsView: View {
    @Binding var navigationPath: [MarketsRoute]
    @AppStorage("markets.segment") private var segment: MarketsSegment = .discover
    @State private var isEditingWatchlist = false
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.scenePhase) private var scenePhase
    @State private var isLoading = false
    @State private var hasLoadError = false
    @State private var themeShelfSort: ThemeShelfSort = .gainers
    @State private var searchStore = MarketSearchStore()
    @State private var isThemesDirectoryPresented = false
    @State private var assistantLaunch: AssistantLaunch?
    @State private var isDynamicsDetailPresented = false

    private var overview: MarketOverview? {
        app.cachedMarketOverview
    }

    private var marketContextID: String {
        "\(app.pageCacheScopeID ?? "none")-\(app.environment.rawValue)-\(app.canBrowseMarkets)"
    }

    private var portfolioExposures: [PortfolioThemeExposure] {
        app.services.marketIntelligence.computePortfolioExposures(
            positions: app.portfolio.positions,
            themes: app.investmentThemes,
            detailsBySlug: app.themeDetailsBySlug,
            currencyCode: app.portfolio.account?.currency ?? "USD"
        )
    }

    private var heldCountByThemeSlug: [String: Int] {
        Dictionary(
            portfolioExposures.map { ($0.theme.slug, $0.matchedSymbols.count) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var pulseSnapshot: MarketPulseSnapshot {
        let base = app.services.marketIntelligence.buildPulse(
            overview: overview,
            themes: app.investmentThemes,
            exposures: portfolioExposures,
            locale: app.preferredLocale
        )
        guard let cloud = app.cloudMarketPulse else {
            return base
        }
        let localizedSummary = cloud.localizedSummary(locale: app.preferredLocale)
        guard !localizedSummary.isEmpty else {
            return base
        }

        let themesBySlug = Dictionary(app.investmentThemes.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let cloudLeader: MarketPulseMover? = themesBySlug[cloud.leadingSlug].flatMap { theme in
            guard let quote = theme.quote else { return nil }
            return MarketPulseMover(
                slug: theme.slug,
                title: theme.localizedName(locale: app.preferredLocale),
                changeFraction: quote.changeFraction,
                isPositive: quote.isPositive
            )
        } ?? base.leadingTheme
        let cloudLaggard: MarketPulseMover? = themesBySlug[cloud.laggingSlug].flatMap { theme in
            guard let quote = theme.quote else { return nil }
            return MarketPulseMover(
                slug: theme.slug,
                title: theme.localizedName(locale: app.preferredLocale),
                changeFraction: quote.changeFraction,
                isPositive: quote.isPositive
            )
        } ?? base.laggingTheme

        let prompts = cloud.localizedSuggestedPrompts(locale: app.preferredLocale)
        return MarketPulseSnapshot(
            generatedAt: cloud.generatedAt ?? base.generatedAt,
            engineMode: .cloudAI,
            breadthSummary: base.breadthSummary,
            summaryText: localizedSummary,
            leadingTheme: cloudLeader,
            laggingTheme: cloudLaggard,
            suggestedPrompts: prompts.isEmpty ? base.suggestedPrompts : prompts
        )
    }

    private func buySignalsList(horizon: SignalHorizon) -> some View {
        WatchlistBuySignalsView(
            store: app.watchlistsStore,
            initialHorizon: horizon,
            openAsset: { symbol in navigationPath.append(.asset(symbol: symbol)) }
        )
    }

    private var showsWatchlist: Bool {
        segment == .watchlist
    }

    var body: some View {
        Group {
            if showsWatchlist {
                WatchlistsView(
                    store: app.watchlistsStore,
                    isEditingBinding: $isEditingWatchlist,
                    isVisible: navigationPath.isEmpty && app.selectedTab == .markets,
                    openAsset: { symbol in navigationPath.append(.asset(symbol: symbol)) },
                    openSearch: { navigationPath.append(.search) },
                    openBuySignals: { navigationPath.append(.buySignals) }
                )
            } else {
                discoverLayout
            }
        }
        .onChange(of: showsWatchlist) { _, visible in
            if !visible, isEditingWatchlist {
                isEditingWatchlist = false
            }
        }
        .navigationTitle(L10n.Markets.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: MarketsRoute.self) { route in
            switch route {
            case .search:
                MarketSearchView(store: searchStore, navigationPath: $navigationPath)
            case .asset(let symbol):
                AssetDetailView(symbol: symbol)
            case .signals(let request):
                Group {
                    if let symbol = request.symbol {
                        AssetDetailView(symbol: symbol, opensSignals: request.horizon)
                    } else {
                        buySignalsList(horizon: request.horizon)
                    }
                }
                .id(request.id)
            case .buySignals:
                buySignalsList(horizon: .medium)
            case .theme(let destination):
                ThemeDetailView(theme: destination.theme)
            }
        }
        .navigationDestination(isPresented: $isThemesDirectoryPresented) {
            ThemesDirectoryView()
        }
        .navigationDestination(isPresented: $isDynamicsDetailPresented) {
            MarketDynamicsDetailView(
                onAskCopilot: {
                    guard app.requireRegisteredAccount() else { return }
                    assistantLaunch = AssistantLaunch(scope: .market, task: AssistantLaunch.marketRotationTask)
                }
            )
        }
        .sheet(item: $assistantLaunch) { launch in
            VicuAssistantSheet(launch: launch) { destination in
                assistantLaunch = nil
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(220))
                    handleAssistantDestination(destination)
                }
            }
        }
        .toolbar {
            if !(showsWatchlist && isEditingWatchlist) {
                ToolbarItem(placement: .principal) {
                    Picker(selection: $segment) {
                        ForEach(MarketsSegment.allCases) { segment in
                            Text(segment.title).tag(segment)
                        }
                    } label: {
                        Text(L10n.Markets.segmentTitle)
                    }
                    .pickerStyle(.segmented)
                    .frame(minWidth: 144, maxWidth: 220)
                    .sensoryFeedback(.selection, trigger: segment)
                }
            }

            if !showsWatchlist {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        guard app.requireRegisteredAccount() else { return }
                        assistantLaunch = AssistantLaunch(scope: .market)
                    } label: {
                        Image(systemName: AppIcon.Intelligence.copilot)
                    }
                    .accessibilityLabel(L10n.Assistant.title)
                }
            }
        }
        .task(id: marketContextID) {
            searchStore.syncRecentSymbols(app: app)

            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else {
                return
            }

            async let marketsLoad: Void = loadInitialOrRevalidate()
            async let searchLoad: Void = searchStore.handleContextAppearance(contextID: marketContextID, app: app)
            _ = await (marketsLoad, searchLoad)
        }
        .task(id: app.cachedMarketOverviewAt) {
            await refreshMarketDataAtNextBoundary()
        }
        .task(id: themesPollingID) {
            await pollInvestmentThemesWhileVisible()
        }
        .onChange(of: searchStore.lastCatalogErrorMessage) { _, _ in
            if let message = searchStore.consumeCatalogErrorMessage() {
                toastCenter.showErrorMessage(message)
            }
        }
        .onChange(of: navigationPath) { oldPath, newPath in
            if oldPath.contains(.search), !newPath.contains(.search) {
                searchStore.clearActiveSearch()
            }
        }
    }

    private var discoverLayout: some View {
        BasicLayout(L10n.Markets.title, titleDisplayMode: .inline, style: .scroll(spacing: 16)) {
            if !app.canBrowseMarkets {
                AppEmptyStateView(
                    title: "acct.noTrading",
                    message: "acct.connectBrokerDetail",
                    systemImage: "building.columns",
                    style: .page
                )
            } else {
                MarketSearchEntryButton {
                    navigationPath.append(.search)
                }
                marketDiscoveryContent
            }
        }
        .refreshable {
            await refreshAll(forceRefresh: true, isUserInitiated: true)
        }
    }

    @ViewBuilder
    private var marketDiscoveryContent: some View {
        if let overview {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                MarketStatusCard(
                    overview: overview,
                    referenceDate: context.date,
                    cachedAt: app.cachedMarketOverviewAt,
                    cacheIsStale: app.isMarketOverviewFromStaleCache
                )
            }

            MarketDynamicsCard(
                pulse: pulseSnapshot,
                cloud: app.cloudMarketPulse,
                temperature: app.cloudMarketTemperature,
                updatedAt: app.investmentThemesUpdatedAt ?? app.cachedMarketOverviewAt,
                onSelectTheme: { slug in
                    openTheme(slug: slug)
                },
                onAskCopilot: {
                    guard app.requireRegisteredAccount() else { return }
                    assistantLaunch = AssistantLaunch(scope: .market, task: AssistantLaunch.marketRotationTask)
                },
                onOpenDetail: {
                    isDynamicsDetailPresented = true
                }
            )

            InvestmentThemesSection(
                themes: app.investmentThemes,
                heldCountBySlug: heldCountByThemeSlug,
                followedSlugs: app.followedThemeSlugs,
                isLoading: app.isLoadingInvestmentThemes,
                hasLoadedThemes: app.hasLoadedInvestmentThemes,
                errorMessage: app.investmentThemesError,
                sort: $themeShelfSort,
                onSelectTheme: { theme in
                    navigationPath.append(.theme(ThemeNavigationDestination(theme: theme)))
                },
                onOpenDirectory: {
                    isThemesDirectoryPresented = true
                },
                onRetry: {
                    Task {
                        await loadInvestmentThemes(forceRefresh: true)
                    }
                }
            )

            PortfolioThemeLensCard(
                exposures: portfolioExposures,
                onSelectTheme: { theme in
                    navigationPath.append(.theme(ThemeNavigationDestination(theme: theme)))
                }
            )
        } else if isLoading || !hasLoadError {
            MarketOverviewSkeleton()
        } else {
            ContentUnavailableView {
                Label(L10n.Markets.dataUnavailable, systemImage: AppIcon.Market.overviewEmpty)
            } description: {
                Text(L10n.Markets.pullToRefresh)
            } actions: {
                Button(L10n.Markets.retry) {
                    Task { await refreshAll(forceRefresh: true, isUserInitiated: true) }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        }
    }

    private func openTheme(slug: String) {
        if let theme = app.investmentThemes.first(where: { $0.slug == slug }) {
            navigationPath.append(.theme(ThemeNavigationDestination(theme: theme)))
        } else {
            navigationPath.append(.theme(
                ThemeNavigationDestination(theme: InvestmentTheme(id: slug, slug: slug, name: slug))
            ))
        }
    }

    private func handleAssistantDestination(_ destination: AssistantDestination) {
        switch destination {
        case .theme(let slug):
            openTheme(slug: slug)
        case .asset(let symbol):
            let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !normalizedSymbol.isEmpty else { return }
            navigationPath.append(.asset(symbol: normalizedSymbol))
        }
    }

    private func loadInitialOrRevalidate() async {
        guard app.canBrowseMarkets else {
            return
        }

        if app.cachedMarketOverview == nil {
            await app.hydrateCachedMarketsFromDisk()
        }
        if app.investmentThemes.isEmpty {
            await app.hydrateCachedThemesFromDisk()
        }

        await refreshAll(forceRefresh: false)
    }

    private func refreshAll(forceRefresh: Bool, isUserInitiated: Bool = false) async {
        async let overviewTask: Void = loadMarketData(
            forceRefresh: forceRefresh,
            isUserInitiated: isUserInitiated
        )
        async let themesTask: Void = loadInvestmentThemes(forceRefresh: forceRefresh)
        async let pulseTask: Void = app.fetchCloudMarketPulse(forceRefresh: forceRefresh)
        async let temperatureTask: Void = app.fetchCloudMarketTemperature(forceRefresh: forceRefresh)
        async let watchlistsTask: Void = app.watchlistsStore.load(app: app, forceReload: forceRefresh)
        async let searchRefreshTask: Void = refreshSearchIfNeeded(forceRefresh: forceRefresh)
        _ = await (overviewTask, themesTask, pulseTask, temperatureTask, watchlistsTask, searchRefreshTask)
    }

    private func loadInvestmentThemes(forceRefresh: Bool) async {
        do {
            _ = try await app.fetchInvestmentThemes(forceRefresh: forceRefresh)
        } catch where error.isRequestCancellation {
            return
        } catch {
        }
    }

    private func refreshSearchIfNeeded(forceRefresh: Bool) async {
        guard forceRefresh else { return }
        await searchStore.refresh(app: app)
    }

    private func loadMarketData(forceRefresh: Bool, isUserInitiated: Bool = false) async {
        guard app.canBrowseMarkets else {
            return
        }

        if app.cachedMarketOverview == nil {
            isLoading = true
        }
        hasLoadError = false
        defer { isLoading = false }

        do {
            _ = try await app.fetchMarketOverview(forceRefresh: forceRefresh)
        } catch where error.isRequestCancellation {
            return
        } catch {
            if app.cachedMarketOverview == nil {
                hasLoadError = true
            }
            if isUserInitiated {
                toastCenter.showError(error, locale: app.appLanguage.locale)
            }
        }
    }

    private var themesPollingID: String {
        guard app.canBrowseMarkets else {
            return "disabled"
        }
        return marketContextID
    }

    private func pollInvestmentThemesWhileVisible() async {
        guard app.canBrowseMarkets else {
            return
        }
        async let themeQuotes: Void = app.followThemeQuotes()
        await pollMarketIntelWhileVisible()
        await themeQuotes
    }

    private func pollMarketIntelWhileVisible() async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(20))
            } catch {
                return
            }
            guard !Task.isCancelled else {
                return
            }
            let needsThemeRefresh = !app.isThemeQuotesLive || app.shouldRefreshLiveThemeCatalog()
            async let themesTask: Void = needsThemeRefresh
                ? loadInvestmentThemes(forceRefresh: true)
                : ()
            async let pulseTask: Void = app.fetchCloudMarketPulse()
            async let temperatureTask: Void = app.fetchCloudMarketTemperature()
            _ = await (themesTask, pulseTask, temperatureTask)
        }
    }

    private func refreshMarketDataAtNextBoundary() async {
        guard let overview else {
            return
        }

        let snapshot = MarketSessionSnapshot.current(for: overview)
        guard let nextBoundary = snapshot.nextBoundary else {
            return
        }

        let delay = nextBoundary.timeIntervalSinceNow + 2
        guard delay > 0 else {
            await loadMarketData(forceRefresh: true)
            return
        }

        do {
            let cappedDelay = min(delay, 24 * 60 * 60)
            try await Task.sleep(nanoseconds: UInt64(cappedDelay * 1_000_000_000))
        } catch {
            return
        }

        guard !Task.isCancelled else {
            return
        }

        await loadMarketData(forceRefresh: true)
    }
}

private extension MarketsView {
    func showErrorMessage(_ message: String?) {
        guard let message else {
            return
        }

        toastCenter.showErrorMessage(message)
    }
}

struct ThemeNavigationDestination: Identifiable, Hashable {
    let theme: InvestmentTheme
    var id: String { theme.slug }
}

private struct MarketSearchEntryButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.medium))
                    .accessibilityHidden(true)
                Text(L10n.Search.prompt)
                    .font(.body)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.Markets.searchTitle)
        .accessibilityAddTraits(.isSearchField)
    }
}

struct MarketStatusCard: View {
    let overview: MarketOverview
    @Environment(\.locale) private var locale
    var referenceDate = Date()
    var cachedAt: Date?
    var cacheIsStale = false
    var usesSkeletonStyle = false

    var body: some View {
        let intervals = MarketSessionSchedule.intervals(
            from: overview.calendar,
            overnightDays: overview.overnightCalendar
        )
        let snapshot = MarketSessionSnapshot.current(
            for: overview,
            intervals: intervals,
            now: referenceDate
        )
        let session = snapshot.session
        let timeline = Self.makeSessionTimeline(intervals: intervals, referenceDate: referenceDate)
        let nextTimeLabel: LocalizedStringKey = session == .closed ? L10n.Markets.nextOpen : L10n.Markets.nextClose
        let nextTime = MarketDateFormatter.shortDateTime(snapshot.nextBoundary) ?? AppFormatter.placeholder
        let sessionAccent = usesSkeletonStyle ? Color(.tertiarySystemFill) : session.tint

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(sessionAccent)
                    .frame(width: 9, height: 9)

                Text(session.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if session != .unknown {
                    NextMarketBoundaryBadge(label: nextTimeLabel, time: nextTime)
                }
            }

            MarketSessionTimelineView(
                timeline: timeline,
                selectedDate: nil,
                usesSkeletonStyle: usesSkeletonStyle
            )
            .frame(height: 22)

            if let cachedAt, cacheIsStale || referenceDate.timeIntervalSince(cachedAt) >= PageCachePolicy.marketOverview.freshTimeToLive {
                Text(L10n.format("markets.cached_as_of_format", locale: locale,
                                 cachedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            MarketIndexProxyPanel(overview: overview, session: session)
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                .fill(AppTheme.ColorToken.groupedSurface)
        }
    }

    private static func makeSessionTimeline(
        intervals: [MarketSessionInterval],
        referenceDate: Date
    ) -> MarketSessionTimeline? {
        let targetInterval = MarketSessionSchedule.activeInterval(at: referenceDate, in: intervals)
            ?? intervals.first { $0.end > referenceDate }

        guard let targetInterval else {
            return nil
        }

        return MarketSessionTimeline(
            progress: MarketSessionSchedule.progress(for: targetInterval, in: intervals, at: referenceDate)
        )
    }
}

private struct NextMarketBoundaryBadge: View {
    let label: LocalizedStringKey
    let time: String

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(time)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
    }
}

enum MarketSession {
    case regular
    case preMarket
    case afterHours
    case overnight
    case closed
    case unknown

    static func session(forPhase phase: String?) -> MarketSession? {
        switch normalizedPhase(phase) {
        case "open":
            .regular
        case "pre_market", "premarket":
            .preMarket
        case "post_market", "postmarket", "after_hours":
            .afterHours
        case "overnight":
            .overnight
        case "closed", "close":
            .closed
        default:
            nil
        }
    }

    static func session(for kind: MarketSessionKind) -> MarketSession {
        switch kind {
        case .overnight:
            .overnight
        case .preMarket:
            .preMarket
        case .regular:
            .regular
        case .afterHours:
            .afterHours
        }
    }

    private static func normalizedPhase(_ phase: String?) -> String {
        phase?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_") ?? ""
    }

    var title: LocalizedStringKey {
        switch self {
        case .regular:
            L10n.Markets.open
        case .preMarket:
            L10n.Markets.preMarket
        case .afterHours:
            L10n.Markets.afterHours
        case .overnight:
            L10n.Markets.overnight
        case .unknown:
            "markets.session_unavailable"
        case .closed:
            L10n.Markets.closed
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .regular:
            L10n.Markets.regularSession
        case .preMarket, .afterHours, .overnight:
            L10n.Markets.extendedSession
        case .unknown:
            "markets.schedule_unavailable"
        case .closed:
            L10n.Markets.marketClosed
        }
    }

    var icon: String {
        switch self {
        case .regular:
            AppIcon.Market.regular
        case .preMarket:
            AppIcon.Market.preMarket
        case .afterHours:
            AppIcon.Market.afterHours
        case .overnight:
            AppIcon.Market.overnight
        case .closed, .unknown:
            AppIcon.Market.closed
        }
    }

    var tint: Color {
        switch self {
        case .regular:
            AppTheme.ColorToken.brand
        case .preMarket:
            AppTheme.ColorToken.brand
        case .afterHours:
            Color.orange
        case .overnight:
            Color.indigo
        case .closed, .unknown:
            AppTheme.ColorToken.icon
        }
    }
}

struct MarketSessionSnapshot {
    let session: MarketSession
    let nextBoundary: Date?

    static func current(for overview: MarketOverview, now referenceDate: Date = Date()) -> MarketSessionSnapshot {
        let intervals = MarketSessionSchedule.intervals(
            from: overview.calendar,
            overnightDays: overview.overnightCalendar
        )
        return current(for: overview, intervals: intervals, now: referenceDate)
    }

    static func current(
        for overview: MarketOverview,
        intervals: [MarketSessionInterval],
        now referenceDate: Date = Date()
    ) -> MarketSessionSnapshot {
        let nextClockOpen = AlpacaDateParser.date(overview.clock.nextOpen).flatMap { $0 > referenceDate ? $0 : nil }

        if let activeInterval = MarketSessionSchedule.activeInterval(at: referenceDate, in: intervals) {
            return MarketSessionSnapshot(
                session: MarketSession.session(for: activeInterval.session),
                nextBoundary: activeInterval.end
            )
        }

        if intervals.isEmpty {
            let clock = overview.clock
            if let clockDate = AlpacaDateParser.date(clock.timestamp),
               let session = MarketSession.session(forPhase: clock.phase) {
                let age = referenceDate.timeIntervalSince(clockDate)
                let boundary = clockBoundary(for: session, clock: clock)
                if age >= 0, let boundary, boundary > referenceDate {
                    return MarketSessionSnapshot(session: session, nextBoundary: boundary)
                }
                if abs(age) < PageCachePolicy.marketOverview.freshTimeToLive, boundary == nil {
                    return MarketSessionSnapshot(session: session, nextBoundary: nil)
                }
            }
            return MarketSessionSnapshot(session: .unknown, nextBoundary: nextClockOpen)
        }

        let nextOpen = intervals
            .filter { $0.start > referenceDate }
            .min { $0.start < $1.start }?
            .start
            ?? nextClockOpen

        return MarketSessionSnapshot(session: nextOpen == nil ? .unknown : .closed, nextBoundary: nextOpen)
    }

    private static func clockBoundary(for session: MarketSession, clock: AlpacaMarketClock) -> Date? {
        if let phaseEnd = AlpacaDateParser.date(clock.phaseUntil) { return phaseEnd }
        switch session {
        case .regular: return AlpacaDateParser.date(clock.nextClose)
        case .closed: return AlpacaDateParser.date(clock.nextOpen)
        default: return nil
        }
    }
}

struct MarketSymbolRow: View, Equatable {
    let item: MarketSymbolItem

    var body: some View {
        NavigationLink {
            AssetDetailView(symbol: item.symbol)
        } label: {
            HStack(spacing: 14) {
                SymbolLogoView(
                    symbol: item.symbol,
                    size: 38,
                    assetClass: item.assetClass,
                    assetName: item.companyName,
                    usesGlass: false
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: item.symbol)
                        .font(AppTypography.rowTitle.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(item.companyName)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 5) {
                    Text(AppFormatter.price(item.price, category: .stock))
                        .font(AppTypography.rowValue)
                        .lineLimit(1)
                    Text(AppFormatter.signedPercent(item.percentChange))
                        .font(AppTypography.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(percentTint)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 62)
        .padding(.vertical, 12)
    }

    private var percentTint: Color {
        guard item.percentChange != nil else {
            return .secondary
        }

        return item.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }
}

struct MarketSymbolItem: Identifiable, Equatable {
    let symbol: String
    let companyName: String
    let assetClass: String?
    let price: Double?
    let percentChange: Double?
    let isPositive: Bool

    var id: String {
        symbol
    }

    init(symbol: String, companyName: String? = nil, assetClass: String? = nil, price: Double?, percentChange: Double?, isPositive: Bool) {
        self.symbol = symbol
        self.companyName = AppFormatter.displayText(companyName)
        self.assetClass = assetClass
        self.price = price
        self.percentChange = percentChange
        self.isPositive = isPositive
    }

    init(activeSymbol: MarketActiveSymbol, assetClass: String? = nil) {
        self.symbol = activeSymbol.symbol
        self.companyName = AppFormatter.displayText(activeSymbol.companyName)
        self.assetClass = assetClass
        self.price = activeSymbol.price
        self.percentChange = activeSymbol.percentChange
        self.isPositive = activeSymbol.isPositive
    }

    init(activeSymbol: MarketActiveSymbol, companyName fallbackCompanyName: String?, assetClass: String? = nil) {
        self.symbol = activeSymbol.symbol
        self.companyName = AppFormatter.displayText(activeSymbol.companyName ?? fallbackCompanyName)
        self.assetClass = assetClass
        self.price = activeSymbol.price
        self.percentChange = activeSymbol.percentChange
        self.isPositive = activeSymbol.isPositive
    }

    init(indexQuote: MarketIndexQuote, companyName fallbackCompanyName: String?, assetClass: String? = nil) {
        self.symbol = indexQuote.symbol
        self.companyName = fallbackCompanyName ?? indexQuote.title
        self.assetClass = assetClass
        self.price = indexQuote.price
        self.percentChange = indexQuote.percentChange
        self.isPositive = indexQuote.isPositive
    }
}

private enum MarketDateFormatter {
    static func date(_ text: String?) -> Date? {
        AlpacaDateParser.date(text)
    }

    static func shortDateTime(_ date: Date?) -> String? {
        guard let date else {
            return nil
        }

        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

#Preview {
    @Previewable @State var path: [MarketsRoute] = []
    NavigationStack(path: $path) {
        MarketsView(navigationPath: $path)
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
