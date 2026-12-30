import Observation
import SwiftUI

enum MarketsRoute: Hashable {
    case asset(symbol: String)
    case signals(SignalNavigationRequest)
    case buySignals
    case theme(ThemeNavigationDestination)
    case themesDirectory
    case dynamics

    init?(_ destination: AssistantDestination, themes: [InvestmentTheme]) {
        switch destination {
        case .theme(let slug):
            let theme = themes.first { $0.slug == slug } ?? InvestmentTheme(id: slug, slug: slug, name: slug)
            self = .theme(ThemeNavigationDestination(theme: theme))
        case .asset(let symbol):
            let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !normalizedSymbol.isEmpty else { return nil }
            self = .asset(symbol: normalizedSymbol)
        }
    }
}

enum MarketsSegment: String, CaseIterable, Codable, Identifiable {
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

struct MarketsTabView: View {
    @State private var watchlistSheet: WatchlistsSheet?
    @State private var activeTrade: WatchlistTradeRequest?
    @State private var watchlistPreview: String?
    @State private var previewsDynamics = false
    @UserPreference(AppConfigurationKeys.Markets.segment) private var segment
    @State private var activeOptions: AssetOptionsPresentation?
    @Binding var navigationPath: [MarketsRoute]
    @Environment(AppModel.self) private var app

    private var prefersMarketList: Bool {
        if segment == .discover { return previewsDynamics && navigationPath.first == .dynamics }
        guard segment == .watchlist, case .asset(let symbol) = navigationPath.first else { return false }
        return watchlistPreview == symbol
    }

    var body: some View {
        ListDetailSplit(path: $navigationPath, prefersSidebarWhenCompact: prefersMarketList) {
            MarketsView(
                navigationPath: $navigationPath,
                watchlistSheet: $watchlistSheet,
                activeTrade: $activeTrade,
                watchlistPreview: $watchlistPreview,
                previewsDynamics: $previewsDynamics
            )
        } destination: { route in
            switch route {
            case .asset(let symbol):
                AssetDetailView(symbol: symbol) { presentation in
                    watchlistPreview = nil
                    activeOptions = presentation
                }
                    .simultaneousGesture(TapGesture().onEnded { watchlistPreview = nil })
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
            case .themesDirectory:
                ThemesDirectoryView()
                    .hidesTabBarBesideVerticalToolbar()
            case .dynamics:
                MarketDynamicsTabDetail(navigationPath: $navigationPath) { previewsDynamics = false }
            }
        } placeholder: {
            if segment == .watchlist, app.canBrowseMarkets, !app.watchlistsStore.needsInitialLoad,
               let group = app.watchlistsStore.selectedWatchlist, group.symbols.isEmpty {
                EmptyWatchlistPrompt { watchlistSheet = .addSymbol(group) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .globalNotice()
            } else {
                AppTheme.ColorToken.pageBackground.ignoresSafeArea()
                    .globalNotice()
            }
        }
        .assetOptionsSheet($activeOptions)
        .sheet(item: $activeTrade) { request in
            NavigationStack {
                TradeView(presentedStore: request.store)
            }
        }
        .onChange(of: app.activeAccountContext?.cacheScopeID) {
            activeTrade = nil
        }
    }

    private func buySignalsList(horizon: SignalHorizon) -> some View {
        WatchlistBuySignalsView(
            store: app.watchlistsStore,
            initialHorizon: horizon,
            openAsset: { symbol in navigationPath.append(.asset(symbol: symbol)) }
        )
    }
}

private struct MarketDynamicsTabDetail: View {
    @Binding var navigationPath: [MarketsRoute]
    let onInteract: () -> Void
    @Environment(AppModel.self) private var app
    @State private var assistantLaunch: AssistantLaunch?

    var body: some View {
        MarketDynamicsDetailView(onInteract: onInteract) {
            onInteract()
            guard app.requireRegisteredAccount() else { return }
            assistantLaunch = AssistantLaunch(scope: .market, task: AssistantLaunch.marketRotationTask)
        }
        .assistantSheet($assistantLaunch) { destination in
            if let route = MarketsRoute(destination, themes: app.investmentThemes) {
                navigationPath.append(route)
            }
        }
    }
}

struct MarketsView: View {
    @Binding var navigationPath: [MarketsRoute]
    @Binding var watchlistSheet: WatchlistsSheet?
    @Binding var activeTrade: WatchlistTradeRequest?
    @Binding var watchlistPreview: String?
    @Binding var previewsDynamics: Bool
    @UserPreference(AppConfigurationKeys.Markets.segment) private var segment
    @Environment(\.placesControlsBelowTabs) private var placesControlsBelowTabs
    @State private var lastDiscovery: MarketsRoute?
    @State private var lastWatchlist: MarketsRoute?
    @State private var isEditingWatchlist = false
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.scenePhase) private var scenePhase
    @State private var isLoading = false
    @State private var hasLoadError = false
    @State private var themeShelfSort: ThemeShelfSort = .gainers
    @State private var assistantLaunch: AssistantLaunch?
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    @Environment(\.canUpdateDetailSelection) private var canUpdateDetailSelection

    private var overview: MarketOverview? {
        app.cachedMarketOverview
    }

    private var marketContextID: String {
        "\(app.pageCacheScopeID ?? "none")-\(app.environment.rawValue)-\(app.canBrowseMarkets)"
    }

    private var showsWatchlist: Bool {
        segment == .watchlist
    }

    private func selectSegment(_ selection: MarketsSegment) {
        guard selection != segment else { return }
        if isListDetailExpanded {
            if selection == .watchlist {
                lastDiscovery = navigationPath.first
                if case .asset(let symbol) = lastWatchlist,
                   app.watchlistsStore.selectedWatchlist?.symbols.contains(symbol) != true {
                    lastWatchlist = nil
                }
                navigationPath = lastWatchlist.map { [$0] } ?? []
            } else {
                lastWatchlist = navigationPath.first
                navigationPath = lastDiscovery.map { [$0] } ?? []
            }
        }
        segment = selection
    }

    private func previewWatchlistAsset(_ symbol: String?) {
        watchlistPreview = symbol
        navigationPath = symbol.map { [.asset(symbol: $0)] } ?? []
    }

    private var selectedSymbol: String? {
        guard isListDetailExpanded, case .asset(let symbol) = navigationPath.first else { return nil }
        return symbol
    }

    private var isListVisible: Bool {
        app.selectedTab == .markets && (isListDetailExpanded || navigationPath.isEmpty)
    }

    private var isDiscoverVisible: Bool {
        isListVisible && assistantLaunch == nil
    }

    var body: some View {
        Group {
            if showsWatchlist {
                WatchlistsView(
                    store: app.watchlistsStore,
                    isEditingBinding: $isEditingWatchlist,
                    isVisible: isListVisible,
                    selectedSymbol: selectedSymbol,
                    needsDefaultSelection: isListDetailExpanded && isListVisible && navigationPath.isEmpty,
                    presentedSheet: $watchlistSheet,
                    activeTrade: $activeTrade,
                    changeGroup: { symbols in
                        guard canUpdateDetailSelection, let selectedSymbol, !symbols.contains(selectedSymbol) else { return }
                        previewWatchlistAsset(symbols.first)
                    },
                    previewAsset: { symbol in
                        guard isListDetailExpanded, navigationPath.isEmpty else { return }
                        previewWatchlistAsset(symbol)
                    },
                    manageList: { watchlistPreview = selectedSymbol },
                    openAsset: { symbol in
                        watchlistPreview = nil
                        navigationPath = [.asset(symbol: symbol)]
                    },
                    openBuySignals: { navigationPath = [.buySignals] }
                )
                .globalNotice()
            } else {
                discoverLayout
            }
        }
        .onChange(of: isListDetailExpanded && isListVisible && !showsWatchlist && navigationPath.isEmpty, initial: true) { _, needsDetail in
            if needsDetail {
                previewsDynamics = true
                navigationPath = [.dynamics]
            }
        }
        .onChange(of: marketContextID) {
            lastDiscovery = nil
            lastWatchlist = nil
            watchlistPreview = nil
        }
        .onChange(of: showsWatchlist) { _, visible in
            if !visible, isEditingWatchlist {
                isEditingWatchlist = false
            }
        }
        .navigationTitle(L10n.Markets.title)
        .navigationBarTitleDisplayMode(.inline)
        .assistantSheet($assistantLaunch) { destination in
            if let route = MarketsRoute(destination, themes: app.investmentThemes) {
                navigationPath = [route]
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsInlinePicker {
                segmentPicker
                    .padding(.vertical, 4)
            }
        }
        .toolbar {
            if !showsInlinePicker && !(showsWatchlist && isEditingWatchlist) {
                ToolbarItem(placement: .principal) {
                    segmentPicker
                }
            }

            if !showsWatchlist {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        guard app.requireRegisteredAccount() else { return }
                        assistantLaunch = AssistantLaunch(scope: .market)
                    } label: {
                        Label(L10n.Assistant.title, systemImage: AppIcon.Intelligence.copilot)
                    }
                    .accessibilityLabel(L10n.Assistant.title)
                }
            }
        }
        .task(id: marketContextID) {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else {
                return
            }

            await loadInitialOrRevalidate()
        }
        .task(id: app.cachedMarketOverviewAt) {
            await refreshMarketDataAtNextBoundary()
        }
        .task(id: liveContentID) {
            await followLiveContent()
        }
    }

    private var showsInlinePicker: Bool {
        placesControlsBelowTabs && !(showsWatchlist && isEditingWatchlist)
    }

    private var segmentPicker: some View {
        Picker(selection: Binding(get: { segment }, set: selectSegment)) {
            ForEach(MarketsSegment.allCases) { segment in
                Text(segment.title).tag(segment)
            }
        } label: {
            Text(L10n.Markets.segmentTitle)
        }
        .pickerStyle(.segmented)
        .frame(minWidth: 144, maxWidth: 220)
        .appFeedback(.selection, trigger: segment)
    }

    private var discoverLayout: some View {
        BasicLayout(L10n.Markets.title, titleDisplayMode: .inline, style: .scroll(spacing: 16, holdsLiveUpdates: true)) {
            if let notice = app.notice(on: .markets) {
                NoticeCard(notice: notice)
                    .accessibilityIdentifier("notice.markets")
            }
            if !app.canBrowseMarkets {
                AppEmptyStateView(
                    title: "acct.noTrading",
                    message: "acct.connectBrokerDetail",
                    systemImage: "building.columns",
                    style: .page
                )
            } else {
                AdaptiveColumns(spacing: 16) {
                    marketDiscoveryContent
                }
            }
        }
        .vicuRefreshable {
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
                    cacheIsStale: app.isMarketOverviewFromStaleCache,
                    showsLiveQuotes: isDiscoverVisible,
                    onSelectIndex: { symbol in
                        previewsDynamics = false
                        navigationPath = [.asset(symbol: symbol)]
                    }
                )
            }
            .adaptiveColumn(.leading)

            MarketDynamicsCard(
                pulse: app.cloudMarketPulse,
                temperature: app.cloudMarketTemperature,
                isPulsePending: app.cloudMarketPulseUpdatedAt == nil,
                isTemperaturePending: app.cloudMarketTemperatureUpdatedAt == nil,
                onOpenDetail: {
                    previewsDynamics = false
                    navigationPath = [.dynamics]
                },
                onRetry: {
                    async let pulseTask: Void = app.fetchCloudMarketPulse(forceRefresh: true)
                    async let temperatureTask: Void = app.fetchCloudMarketTemperature(forceRefresh: true)
                    _ = await (pulseTask, temperatureTask)
                }
            )
            .adaptiveColumn(.leading)

            MarketThemesContent(
                isVisible: isDiscoverVisible,
                sort: $themeShelfSort,
                onSelectTheme: { theme in
                    navigationPath = [.theme(ThemeNavigationDestination(theme: theme))]
                },
                onOpenDirectory: {
                    navigationPath = [.themesDirectory]
                },
                onRetry: {
                    Task {
                        await loadInvestmentThemes(forceRefresh: true)
                    }
                }
            )
            .adaptiveColumn(.trailing)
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
        _ = await (overviewTask, themesTask, pulseTask, temperatureTask, watchlistsTask)
    }

    private func loadInvestmentThemes(forceRefresh: Bool) async {
        do {
            _ = try await app.fetchInvestmentThemes(forceRefresh: forceRefresh)
        } catch where error.isRequestCancellation {
            return
        } catch {
        }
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

    private var liveContentID: String {
        app.canBrowseMarkets ? marketContextID : "disabled"
    }

    private func followLiveContent() async {
        guard app.canBrowseMarkets else { return }
        async let themeQuotes: Void = app.followThemeQuotes()
        async let marketContent: Void = app.followMarketContent()
        _ = await (themeQuotes, marketContent)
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

private struct MarketThemesContent: View {
    @Environment(AppModel.self) private var app
    let isVisible: Bool
    @Binding var sort: ThemeShelfSort
    let onSelectTheme: (InvestmentTheme) -> Void
    let onOpenDirectory: () -> Void
    let onRetry: () -> Void

    var body: some View {
        LiveWhileVisible(isVisible) {
            app.themeQuotes
        } content: { quotes in
            let themes = app.investmentThemes(using: quotes)
            let exposures = app.portfolioThemeExposures(for: themes)
            InvestmentThemesSection(
                themes: themes,
                heldCountBySlug: Dictionary(
                    exposures.map { ($0.theme.slug, $0.matchedSymbols.count) },
                    uniquingKeysWith: { first, _ in first }
                ),
                followedSlugs: app.followedThemeSlugs,
                isLoading: app.isLoadingInvestmentThemes,
                hasLoadedThemes: app.hasLoadedInvestmentThemes,
                errorMessage: app.investmentThemesError,
                sort: $sort,
                onSelectTheme: onSelectTheme,
                onOpenDirectory: onOpenDirectory,
                onRetry: onRetry
            )

            PortfolioThemeLensCard(exposures: exposures, onSelectTheme: onSelectTheme)
        }
    }
}

struct ThemeNavigationDestination: Identifiable, Hashable {
    let theme: InvestmentTheme
    var id: String { theme.slug }
}

struct MarketStatusCard: View {
    let overview: MarketOverview
    @Environment(\.locale) private var locale
    var referenceDate = Date()
    var cachedAt: Date?
    var cacheIsStale = false
    var usesSkeletonStyle = false
    var showsLiveQuotes = false
    var onSelectIndex: (String) -> Void = { _ in }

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
        let nextTime = snapshot.nextBoundary?.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
        ) ?? AppFormatter.placeholder
        let sessionAccent = usesSkeletonStyle ? Color(.tertiarySystemFill) : session.tint
        let age = cachedAt.map { referenceDate.timeIntervalSince($0) } ?? 0
        let canUseCalendar = !usesSkeletonStyle && !cacheIsStale && (-120..<PageCachePolicy.marketOverview.maximumAge).contains(age)
        let events = canUseCalendar ? MarketCalendarEvent.upcoming(
            in: overview.calendar,
            intervals: intervals,
            now: referenceDate
        ) : []

        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    sessionLabel(session, tint: sessionAccent)
                    Spacer(minLength: 8)
                    if session != .unknown {
                        NextMarketBoundaryBadge(label: nextTimeLabel, time: nextTime)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    sessionLabel(session, tint: sessionAccent)
                    if session != .unknown {
                        NextMarketBoundaryBadge(label: nextTimeLabel, time: nextTime)
                    }
                }
            }

            MarketSessionTimelineView(
                timeline: timeline,
                selectedDate: nil,
                usesSkeletonStyle: usesSkeletonStyle
            )
            .frame(height: 22)

            if !events.isEmpty {
                MarketCalendarRows(events: events, now: referenceDate)
            }

            if let cachedAt, cacheIsStale || referenceDate.timeIntervalSince(cachedAt) >= PageCachePolicy.marketOverview.freshTimeToLive {
                Text(L10n.format("markets.cached_as_of_format", locale: locale,
                                 cachedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            MarketIndexProxyPanel(overview: overview, session: session, showsLiveQuotes: showsLiveQuotes, onSelect: onSelectIndex)
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                .fill(AppTheme.ColorToken.groupedSurface)
        }
    }

    private func sessionLabel(_ session: MarketSession, tint: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 9, height: 9)
            Text(session.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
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
                .lineLimit(2)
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
            AppTheme.ColorToken.positive
        case .preMarket:
            Color.yellow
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

#Preview {
    @Previewable @State var path: [MarketsRoute] = []
    NavigationStack(path: $path) {
        MarketsView(navigationPath: $path, watchlistSheet: .constant(nil), activeTrade: .constant(nil), watchlistPreview: .constant(nil), previewsDynamics: .constant(false))
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
