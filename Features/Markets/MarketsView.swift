import Observation
import SwiftUI

enum MarketsRoute: Hashable {
    case asset(symbol: String)
    case signals(SignalNavigationRequest)
    case buySignals
    case theme(ThemeNavigationDestination)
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

struct MarketsView: View {
    @Binding var navigationPath: [MarketsRoute]
    @UserPreference(AppConfigurationKeys.Markets.segment) private var segment
    @State private var isEditingWatchlist = false
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.scenePhase) private var scenePhase
    @State private var isLoading = false
    @State private var hasLoadError = false
    @State private var themeShelfSort: ThemeShelfSort = .gainers
    @State private var isThemesDirectoryPresented = false
    @State private var assistantLaunch: AssistantLaunch?
    @State private var isDynamicsDetailPresented = false

    private var overview: MarketOverview? {
        app.cachedMarketOverview
    }

    private var marketContextID: String {
        "\(app.pageCacheScopeID ?? "none")-\(app.environment.rawValue)-\(app.canBrowseMarkets)"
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

    private var isDiscoverVisible: Bool {
        navigationPath.isEmpty && !isThemesDirectoryPresented && !isDynamicsDetailPresented && assistantLaunch == nil && app.selectedTab == .markets
    }

    var body: some View {
        Group {
            if showsWatchlist {
                WatchlistsView(
                    store: app.watchlistsStore,
                    isEditingBinding: $isEditingWatchlist,
                    isVisible: navigationPath.isEmpty && app.selectedTab == .markets,
                    openAsset: { symbol in navigationPath.append(.asset(symbol: symbol)) },
                    openBuySignals: { navigationPath.append(.buySignals) }
                )
                .globalNotice()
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
                    .appFeedback(.selection, trigger: segment)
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
                marketDiscoveryContent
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
                    showsLiveQuotes: isDiscoverVisible
                )
            }

            MarketDynamicsCard(
                pulse: app.cloudMarketPulse,
                temperature: app.cloudMarketTemperature,
                isPulsePending: app.cloudMarketPulseUpdatedAt == nil,
                isTemperaturePending: app.cloudMarketTemperatureUpdatedAt == nil,
                onOpenDetail: {
                    isDynamicsDetailPresented = true
                },
                onRetry: {
                    async let pulseTask: Void = app.fetchCloudMarketPulse(forceRefresh: true)
                    async let temperatureTask: Void = app.fetchCloudMarketTemperature(forceRefresh: true)
                    _ = await (pulseTask, temperatureTask)
                }
            )

            MarketThemesContent(
                isVisible: isDiscoverVisible,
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
        let age = cachedAt.map { referenceDate.timeIntervalSince($0) } ?? 0
        let canUseCalendar = !usesSkeletonStyle && !cacheIsStale && (-120..<PageCachePolicy.marketOverview.maximumAge).contains(age)
        let events = canUseCalendar ? MarketCalendarEvent.upcoming(
            in: overview.calendar,
            intervals: intervals,
            now: referenceDate
        ) : []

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

            if !events.isEmpty {
                MarketCalendarRows(events: events, now: referenceDate)
            }

            if let cachedAt, cacheIsStale || referenceDate.timeIntervalSince(cachedAt) >= PageCachePolicy.marketOverview.freshTimeToLive {
                Text(L10n.format("markets.cached_as_of_format", locale: locale,
                                 cachedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            MarketIndexProxyPanel(overview: overview, session: session, showsLiveQuotes: showsLiveQuotes)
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
