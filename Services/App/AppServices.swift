import Foundation

struct AppServices: Sendable {
    let broker: any BrokerGateway
    let brokers: BrokerCatalog
    let brokerage: any BrokerageServicing
    let brokerCore: BrokerCoreServices
    let vicuAuth: any VicuAuthServicing
    let account: VicuAuthClient
    let vicuTrading: any VicuTradingServicing
    let vicuMarket: any VicuMarketServicing
    let vicuTheme: any VicuThemeServicing
    let vicuCompany: any VicuCompanyServicing
    let vicuMarketIntelligence: any VicuMarketIntelligenceServicing
    let vicuSignals: any VicuSignalsServicing
    let vicuNotifications: any VicuNotificationsServicing
    let vicuNotices: any VicuNoticeServicing
    let vicuAssistant: any VicuAssistantServicing
    let realtime: any RealtimeServicing
    let publicNoticeUpdates: any RealtimeSubscribing
    let vicuSessionStore: any VicuSessionStoring
    let deviceKeyStore: any DeviceKeyStoring
    let sessionCoordinator: VicuSessionCoordinator
    let oauthCoordinator: any AlpacaOAuthCoordinating

    let home: any HomeServicing
    let intelligence: any PortfolioIntelligenceServicing
    let marketIntelligence: any MarketIntelligenceServicing
    let portfolio: any PortfolioServicing
    let orders: any OrdersServicing
    let markets: any MarketsServicing
    let watchlists: any WatchlistsServicing
    let trade: any TradeServicing
    let appNotifier: any AppNotifying
    let pushRegistrar: any PushRegistering
    let configurationStore: any AppConfigurationStoring
    let pageCache: any PageCacheStoring

    init(
        broker: (any BrokerGateway)? = nil,
        brokers: BrokerCatalog = .app,
        brokerage: (any BrokerageServicing)? = nil,
        vicuAuth: (any VicuAuthServicing)? = nil,
        vicuTrading: (any VicuTradingServicing)? = nil,
        vicuMarket: (any VicuMarketServicing)? = nil,
        vicuTheme: (any VicuThemeServicing)? = nil,
        vicuCompany: (any VicuCompanyServicing)? = nil,
        vicuMarketIntelligence: (any VicuMarketIntelligenceServicing)? = nil,
        vicuSignals: (any VicuSignalsServicing)? = nil,
        vicuNotifications: (any VicuNotificationsServicing)? = nil,
        vicuNotices: (any VicuNoticeServicing)? = nil,
        vicuAssistant: (any VicuAssistantServicing)? = nil,
        realtime: any RealtimeServicing = NoopRealtimeClient(),
        publicNoticeUpdates: any RealtimeSubscribing = NoopRealtimeClient(),
        vicuSessionStore: any VicuSessionStoring = InMemoryVicuSessionStore(),
        deviceKeyStore: any DeviceKeyStoring = InMemoryDeviceKeyStore(),
        signer: VicuRequestSigner? = nil,
        sessionCoordinator: VicuSessionCoordinator? = nil,
        oauthCoordinator: (any AlpacaOAuthCoordinating)? = nil,
        home: (any HomeServicing)? = nil,
        intelligence: (any PortfolioIntelligenceServicing)? = nil,
        marketIntelligence: (any MarketIntelligenceServicing)? = nil,
        portfolio: (any PortfolioServicing)? = nil,
        orders: (any OrdersServicing)? = nil,
        markets: (any MarketsServicing)? = nil,
        watchlists: (any WatchlistsServicing)? = nil,
        trade: (any TradeServicing)? = nil,
        appNotifier: any AppNotifying = AppNotificationCenter.shared,
        pushRegistrar: any PushRegistering = NoopPushRegistrar(),
        configurationStore: any AppConfigurationStoring = AppConfigurationStoreFactory.live(),
        pageCache: any PageCacheStoring = PageCacheStoreFactory.live(),
        connect: VicuConnectTransport? = nil
    ) {
        let resolvedSigner = signer ?? sessionCoordinator?.signer ?? VicuRequestSigner(keyStore: deviceKeyStore)
        let resolvedSessionCoordinator = sessionCoordinator ?? VicuSessionCoordinator(
            sessionStore: vicuSessionStore,
            signer: resolvedSigner
        )
        let connectTransport = connect ?? VicuConnectTransport(
            signer: resolvedSigner,
            sessionCoordinator: resolvedSessionCoordinator
        )
        let account = (vicuAuth as? VicuAuthClient) ?? VicuAuthClient(
            connect: connectTransport,
            keyStore: resolvedSigner.keyStore,
            sessionCoordinator: resolvedSessionCoordinator
        )
        let resolvedVicuTrading = vicuTrading ?? VicuTradingClient(
            connect: connectTransport,
            sessionCoordinator: resolvedSessionCoordinator
        )
        let resolvedVicuMarket = vicuMarket ?? VicuMarketClient(connect: connectTransport)
        let resolvedVicuTheme = vicuTheme ?? VicuThemeClient(connect: connectTransport)
        let resolvedVicuMarketIntelligence = vicuMarketIntelligence ?? VicuMarketIntelligenceClient(connect: connectTransport)
        let resolvedBrokerage = brokerage ?? VicuBrokerageClient(
            connect: connectTransport,
            sessionCoordinator: resolvedSessionCoordinator
        )
        let resolvedBroker = broker ?? VicuTradingBrokerAdapter(
            trading: resolvedVicuTrading,
            brokerage: resolvedBrokerage
        )
        let resolvedMarkets = markets ?? MarketsService(
            vicuMarket: resolvedVicuMarket,
            broker: resolvedBroker
        )

        self.broker = resolvedBroker
        self.brokers = brokers
        self.brokerage = resolvedBrokerage
        self.brokerCore = BrokerCoreServices(
            rpc: VicuBrokerRPC(connect: connectTransport, sessionCoordinator: resolvedSessionCoordinator),
            trading: resolvedVicuTrading
        )
        self.vicuAuth = vicuAuth ?? account
        self.account = account
        self.vicuTrading = resolvedVicuTrading
        self.vicuMarket = resolvedVicuMarket
        self.vicuTheme = resolvedVicuTheme
        self.vicuCompany = vicuCompany ?? VicuCompanyClient(connect: connectTransport)
        self.vicuMarketIntelligence = resolvedVicuMarketIntelligence
        self.vicuSignals = vicuSignals ?? VicuSignalsClient(connect: connectTransport)
        self.vicuNotifications = vicuNotifications ?? VicuNotificationsClient(connect: connectTransport)
        self.vicuNotices = vicuNotices ?? VicuNoticeClient(connect: connectTransport)
        self.vicuAssistant = vicuAssistant ?? VicuAssistantClient(connect: connectTransport)
        self.realtime = realtime
        self.publicNoticeUpdates = publicNoticeUpdates
        self.vicuSessionStore = vicuSessionStore
        self.deviceKeyStore = resolvedSigner.keyStore
        self.sessionCoordinator = resolvedSessionCoordinator
        self.oauthCoordinator = oauthCoordinator ?? MainActor.assumeIsolated { NoopAlpacaOAuthCoordinator() }

        self.home = home ?? HomeService(broker: resolvedBroker)
        self.intelligence = intelligence ?? LocalPortfolioIntelligenceService()
        self.marketIntelligence = marketIntelligence ?? LocalMarketIntelligenceService()
        self.portfolio = portfolio ?? PortfolioService(broker: resolvedBroker)
        self.orders = orders ?? OrdersService(broker: resolvedBroker)
        self.markets = resolvedMarkets
        self.watchlists = watchlists ?? WatchlistsService(connect: connectTransport)
        self.trade = trade ?? TradeService(broker: resolvedBroker)
        self.appNotifier = appNotifier
        self.pushRegistrar = pushRegistrar
        self.configurationStore = configurationStore
        self.pageCache = pageCache
    }

    @MainActor
    static var live: AppServices {
        let sessionStore = KeychainVicuSessionStore()
        let deviceKeyStore = KeychainDeviceKeyStore()
        let signer = VicuRequestSigner(keyStore: deviceKeyStore)
        let sessionCoordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer
        )
        let connectTransport = VicuConnectTransport(
            signer: signer,
            sessionCoordinator: sessionCoordinator
        )
        return AppServices(
            realtime: RealtimeClient(connect: connectTransport),
            publicNoticeUpdates: RealtimeConnection(transport: PublicNoticeTransport(baseURL: connectTransport.baseURL)),
            vicuSessionStore: sessionStore,
            deviceKeyStore: deviceKeyStore,
            signer: signer,
            sessionCoordinator: sessionCoordinator,
            oauthCoordinator: AlpacaOAuthCoordinator(),
            pushRegistrar: ApplicationPushRegistrar.shared
        )
    }
}
