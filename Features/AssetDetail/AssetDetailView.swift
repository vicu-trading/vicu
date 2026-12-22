import SwiftUI

struct AssetDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter

    @State private var store: AssetDetailStore
    @State private var scrollChrome = AssetDetailScrollChromeState()
    @State private var showsNews = false
    @State private var showsOptions = false
    @State private var newsSheetDetent: PresentationDetent = .fraction(Self.newsSheetCompactFraction)
    @State private var assetSharePayload: AssetSharePayload?
    @State private var assetSharePreparationTask: Task<Void, Never>?
    @State private var isPreparingAssetShare = false
    @State private var positionSharePayload: AssetPositionSharePayload?
    @State private var tradeDestination: AssetTradeDestination?
    @State private var showsStockInsightDetail = false
    @State private var showsSignals = false
    @State private var selectedThemeDestination: ThemeNavigationDestination?
    @State private var symbolSignals: SymbolSignals?
    @AppStorage("signals.selected_horizon") private var signalHorizonRaw = SignalHorizon.medium.rawValue
    @State private var insightRefreshToken = 0
    @State private var signalsHorizon: SignalHorizon?
    @State private var opensSignalsOnAppear: Bool

    private func applySignalMarkers() {
        let selected = SignalHorizon(rawValue: signalHorizonRaw) ?? .medium
        let resolved = symbolSignals?.signal(for: selected)
            ?? symbolSignals?.signal(for: .medium)
            ?? symbolSignals?.signals.first
        let periods = resolved.flatMap { $0.isAvailable ? $0.history : nil } ?? []
        store.setSignalPeriods(periods)
    }

    init(symbol: String, opensSignals horizon: SignalHorizon? = nil) {
        _store = State(initialValue: AssetDetailStore(symbol: symbol))
        _signalsHorizon = State(initialValue: horizon)
        _opensSignalsOnAppear = State(initialValue: horizon != nil)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                AssetIdentityHeader(
                    store: store,
                    signals: symbolSignals,
                    openSignal: { hint in
                        app.dismissSignalHint(hint)
                        showSignals(horizon: hint.horizon)
                    }
                )

                AssetDetailMarketDataContent(
                    store: store,
                    insightRefreshToken: insightRefreshToken,
                    showOptions: { showsOptions = true },
                    showInsightDetail: { showsStockInsightDetail = true },
                    openTheme: { theme in
                        selectedThemeDestination = ThemeNavigationDestination(theme: theme)
                    },
                    sharePosition: { position in
                        positionSharePayload = AssetPositionSharePayload(
                            symbol: store.symbol,
                            displayName: store.displayName,
                            exchange: store.exchangeText,
                            position: position
                        )
                    }
                )

                AssetDetailTradeBarBottomSpacer(store: store)
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .onScrollPhaseChange { _, newPhase in
            scrollChrome.updateScrollPhase(newPhase)
        }
        .onScrollGeometryChange(for: AssetDetailScrollMetrics.self) { geometry in
            AssetDetailScrollMetrics(geometry: geometry)
        } action: { _, metrics in
            scrollChrome.update(metrics: metrics)
        }
        .onAppear {
            scrollChrome.reset()
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                AssetDetailNavPrincipalView(
                    store: store,
                    scrollChrome: scrollChrome
                )
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if store.asset?.assetClass == "us_equity" {
                    Button {
                        showSignals()
                    } label: {
                        Image(systemName: "waveform.path.ecg")
                            .foregroundStyle(.primary)
                    }
                    .accessibilityLabel(L10n.Signals.text("toolbar", locale: app.appLanguage.locale))
                }

                AssetDetailShareToolbarButton(
                    isPreparingShare: isPreparingAssetShare,
                    action: prepareAssetShare
                )

                AssetDetailFavoriteToolbarButton(symbol: store.symbol)
            }
        }
        .overlay(alignment: .bottom) {
            AssetDetailTradeBarContainer(
                store: store,
                scrollChrome: scrollChrome,
                supportsNews: app.isBrokerFeatureEnabled(.marketNews),
                showOrders: {
                    app.openOrdersList(symbol: store.symbol, reason: .assetDetail)
                },
                showNews: {
                    showsNews = true
                },
                showOptions: {
                    showsOptions = true
                },
                requiresBrokerAccount: app.activeAccountContext == nil,
                connectBroker: { app.requireBrokerAccount() },
                openTrade: openTrade(_:)
            )
        }
        .navigationDestination(item: $tradeDestination) { destination in
            TradeView(
                symbol: destination.symbol,
                side: destination.side,
                seed: destination.seed,
                onSubmittedOrder: showSubmittedOrder(_:)
            )
        }
        .navigationDestination(isPresented: $showsSignals) {
            SymbolSignalView(
                symbol: store.symbol,
                displayName: store.displayName,
                livePrice: store.currentPrice,
                initialSignals: symbolSignals,
                initialHorizon: signalsHorizon,
                makeTradeSeed: makeSignalTradeSeed(_:),
                onSubmittedOrder: showSubmittedOrder(_:),
                onSignalsUpdated: { updated in
                    symbolSignals = updated
                    applySignalMarkers()
                }
            )
        }
        .navigationDestination(isPresented: $showsStockInsightDetail) {
            StockInsightDetailView(
                symbol: store.symbol,
                displayName: store.displayName
            )
        }
        .navigationDestination(item: $selectedThemeDestination) { destination in
            ThemeDetailView(theme: destination.theme)
        }
        .onAppear {
            store.setShowsTradeMarkers(app.showsChartTradeMarkers)
            store.setShowsSignalMarkers(app.showsChartSignalMarkers)
            store.start(service: app)
            if opensSignalsOnAppear {
                opensSignalsOnAppear = false
                showsSignals = true
            }
        }
        .task(id: store.asset?.assetClass == "us_equity") {
            guard store.asset?.assetClass == "us_equity", symbolSignals == nil else { return }
            symbolSignals = try? await app.fetchSymbolSignals(symbol: store.symbol)
            applySignalMarkers()
        }
        .onChange(of: signalHorizonRaw) { _, _ in
            applySignalMarkers()
        }
        .onChange(of: app.showsChartTradeMarkers) { _, isEnabled in
            store.setShowsTradeMarkers(isEnabled)
        }
        .onChange(of: app.showsChartSignalMarkers) { _, isEnabled in
            store.setShowsSignalMarkers(isEnabled)
        }
        .onChange(of: app.pageCacheScopeID) { oldScope, newScope in
            if oldScope != newScope, app.canBrowseMarkets {
                store.handleAccountContextChanged(service: app)
            }
        }
        .onChange(of: store.errorMessage) { _, message in
            showErrorMessage(message)
        }
        .refreshable {
            let isUSEquity = store.asset?.assetClass == "us_equity"
            async let insightRefresh: StockInsightFetch? = isUSEquity
                ? app.fetchStockInsight(symbol: store.symbol, forceRefresh: true)
                : nil
            async let signalsRefresh: SymbolSignals? = isUSEquity
                ? (try? await app.fetchSymbolSignals(symbol: store.symbol))
                : nil
            await store.refresh(service: app)
            if let refreshedSignals = await signalsRefresh {
                symbolSignals = refreshedSignals
                applySignalMarkers()
            }
            if let fetch = await insightRefresh,
               StockInsightRefreshPolicy.shouldPoll(after: fetch, attempts: 0) {
                insightRefreshToken += 1
            }
        }
        .onDisappear {
            assetSharePreparationTask?.cancel()
            assetSharePreparationTask = nil
            store.stop()
        }
        .sheet(isPresented: $showsNews) {
            AssetNewsSheet(
                symbol: store.symbol,
                displayName: store.displayName
            )
            .presentationDetents([.fraction(Self.newsSheetCompactFraction), .large], selection: $newsSheetDetent)
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsOptions) {
            AssetOptionsSheet(
                symbol: store.symbol,
                displayName: store.displayName
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $assetSharePayload) { payload in
            AssetShareSheet(payload: payload, store: store)
                .presentationDetents([.height(680)])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $positionSharePayload) { payload in
            AssetPositionShareSheet(payload: payload)
                .presentationDetents([.height(700)])
                .presentationDragIndicator(.visible)
        }
    }

    private static let newsSheetCompactFraction = 0.67

    private func showSignals(horizon: SignalHorizon? = nil) {
        signalsHorizon = horizon
        showsSignals = true
    }

    private func showSubmittedOrder(_: AlpacaOrder) {
        tradeDestination = nil
        store.invalidateTradeExecutions()
    }

    private func prepareAssetShare() {
        guard !isPreparingAssetShare else {
            return
        }

        assetSharePreparationTask?.cancel()
        assetSharePreparationTask = Task { @MainActor in
            isPreparingAssetShare = true
            defer {
                isPreparingAssetShare = false
                assetSharePreparationTask = nil
            }

            guard await store.waitForShareableChartData() else {
                guard !Task.isCancelled else {
                    return
                }

                toastCenter.showErrorMessage(
                    L10n.AssetPositionShare.prepareFailed(locale: app.appLanguage.locale)
                )
                return
            }

            store.setShowsTradeMarkers(app.showsChartTradeMarkers)
            await store.waitForTradeMarkersIfNeeded()

            guard !Task.isCancelled else {
                return
            }

            assetSharePayload = AssetSharePayload(
                store: store,
                showsTradeMarkers: app.showsChartTradeMarkers
            )
        }
    }

    private func makeSignalTradeSeed(_ signal: TradeSignalSeed) -> TradeSeedContext {
        TradeSeedContext(
            account: app.portfolio.account,
            asset: store.asset,
            position: store.position,
            latestQuote: store.quote,
            latestTrade: store.latestTrade,
            feed: store.feed,
            signal: signal
        )
    }

    private func openTrade(_ side: OrderSide) {
        tradeDestination = AssetTradeDestination(
            symbol: store.symbol,
            side: side,
            seed: TradeSeedContext(
                account: app.portfolio.account,
                asset: store.asset,
                position: store.position,
                latestQuote: store.quote,
                latestTrade: store.latestTrade,
                feed: store.feed
            )
        )
    }

    private func showErrorMessage(_ message: String?) {
        guard let message else {
            return
        }

        toastCenter.showErrorMessage(message)
    }
}

private struct AssetDetailTradeBarBottomSpacer: View {
    let store: AssetDetailStore

    var body: some View {
        Color.clear
            .frame(height: store.canShowTradeActions ? 68 : 0)
    }
}

private struct AssetTradeDestination: Identifiable, Hashable {
    let symbol: String
    let side: OrderSide
    let seed: TradeSeedContext

    var id: String {
        "\(symbol)-\(side.rawValue)"
    }

    static func == (lhs: AssetTradeDestination, rhs: AssetTradeDestination) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
