import Foundation
import Observation
import RxSwift

@MainActor
@Observable
final class AppModel: AssetDetailServicing {
    var selectedTab: AppTab = .home
    var pendingOrdersListRequest: OrdersListRequest?
    var pendingOrderDetailRequest: OrderDetailNavigationRequest?
    var pendingSignalRequest: SignalNavigationRequest?
    var environment: TradeEnvironment = .live {
        didSet {
            services.configurationStore.setValue(environment, for: AppConfigurationKeys.App.tradeEnvironment)
        }
    }
    var hasCredentials = false
    var isCredentialBootstrapComplete = false {
        didSet {
            noticeStore.switchScope(to: noticeScope)
            if !oldValue, isCredentialBootstrapComplete {
                openPendingLaunchRoute()
                pushAlerts.sessionDidChange()
            }
        }
    }
    @ObservationIgnored var pendingLaunchRoute: PendingLaunchRoute?
    var credentialsStatus: CredentialsStatus = .missing
    var connectionDiagnostics: ConnectionDiagnostics?
    var vicuSession: VicuSession? {
        didSet {
            noticeStore.switchScope(to: noticeScope)
            if oldValue?.userID != vicuSession?.userID || oldValue?.accountType != vicuSession?.accountType {
                isConfirmingSignOut = false
                if let challenge = emailChallenge, challenge.owner != vicuSession?.userID {
                    emailChallenge = nil
                }
            }
            if oldValue?.userID != vicuSession?.userID {
                connectableBrokers = []
                failedToLoadConnectableBrokers = false
            }
            if let vicuSession { rememberPasskeyLogin(for: vicuSession) }
        }
    }
    private var lastSessionHadPasskey = false
    var activeAccountContext: ActiveAccountContext?
    var expiredOAuthIdentity: VicuLinkedIdentity?
    var oauthReconnectPrompt: OAuthReconnectPrompt?
    var accessSheet: AccountRoute?
    var showsBrokerManager = false
    var accountNotice: String?
    var pendingEmailLink: EmailSignInLink?
    var pendingEmailLinkNonce = UUID()
    var showInvalidEmailLink = false
    var authProviders: VicuAuthProvidersConfig = .unavailable
    @ObservationIgnored private var refreshingAuthProviders = false
    var emailChallenge: EmailChallenge? {
        didSet {
            pendingEmailLink = nil
            let key = AppConfigurationKeys.Auth.emailChallenge
            if let emailChallenge {
                services.configurationStore.setValue(emailChallenge, for: key)
            } else {
                services.configurationStore.removeValue(for: key)
            }
        }
    }
    var brokerConnectPrompt: BrokerConnectPrompt?
    var paperAccountConnectedPrompt: PaperAccountConnectedPrompt?
    @ObservationIgnored var pendingPaperAccountPrompt: PaperAccountConnectedPrompt?
    @ObservationIgnored var pendingBrokerAccountChoice = false
    @ObservationIgnored var isRenewingGuestSession = false
    @ObservationIgnored var needsGuestRenewal = false
    @ObservationIgnored var lastGuestRenewalAttemptAt: Date?
    var isConfirmingSignOut = false
    var isSigningOut = false
    var isStartingGuestSession = false
    var isOAuthAuthorizing = false {
        didSet {
            if oldValue, !isOAuthAuthorizing { resumeDeferredGuestRenewal() }
        }
    }

    var appearanceMode: AppearanceMode = .system {
        didSet {
            services.configurationStore.setValue(appearanceMode, for: AppConfigurationKeys.App.appearanceMode)
        }
    }
    var appLanguage: AppLanguage = .system {
        didSet {
            services.configurationStore.setValue(appLanguage, for: AppConfigurationKeys.App.appLanguage)
            if isInitialized { pushAlerts.syncDevice() }
        }
    }
    var notificationPreferences: AppNotificationPreferences = .default {
        didSet {
            notificationPreferences.save(to: services.configurationStore)
            if isInitialized, oldValue.isEnabled != notificationPreferences.isEnabled { pushAlerts.syncDevice() }
        }
    }
    var liveActivitySettings: LiveActivitySettings = .default {
        didSet {
            liveActivitySettings.save(to: services.configurationStore)
            Task { @MainActor [weak self] in
                await self?.liveActivities.settingsDidChange()
            }
        }
    }
    var pendingCancellationOrderID: String?
    var showsChartTradeMarkers = true {
        didSet {
            services.configurationStore.setValue(
                showsChartTradeMarkers,
                for: AppConfigurationKeys.Chart.showsTradeMarkers
            )
        }
    }
    var showsChartSignalMarkers = true {
        didSet {
            services.configurationStore.setValue(
                showsChartSignalMarkers,
                for: AppConfigurationKeys.Chart.showsSignalMarkers
            )
        }
    }
    var otherAccountHoldings: [String: OtherAccountHoldings] = [:]
    var technicalSnapshots: [String: CachedTechnicalSnapshot] = [:]
    @ObservationIgnored var inFlightTechnicalTasks: [String: (generation: Int, task: Task<Void, Never>)] = [:]
    @ObservationIgnored var technicalRefreshGenerations: [String: Int] = [:]
    var dismissedSignalHintIDs: [String] = [] {
        didSet {
            services.configurationStore.setValue(dismissedSignalHintIDs, for: AppConfigurationKeys.Signals.dismissedHintIDs)
        }
    }
    var allowsFractionalShares = true {
        didSet {
            services.configurationStore.setValue(
                allowsFractionalShares,
                for: AppConfigurationKeys.Trading.allowsFractionalShares
            )
        }
    }
    var brokerPrecisions: [BrokerProvider: BrokerPrecision] = BrokerPrecision.defaultMap
    private(set) var connectableBrokers: [BrokerProvider] = []
    private(set) var isLoadingConnectableBrokers = false
    private(set) var failedToLoadConnectableBrokers = false
    @ObservationIgnored private var brokerListGeneration = 0
    var cachedMarketOverview: MarketOverview?
    var isMarketOverviewFromStaleCache = false
    var themeCatalog: [InvestmentTheme] = []
    var themeQuotes: [String: VersionedThemeQuote] = [:]
    var investmentThemesUpdatedAt: Date?
    var isLoadingInvestmentThemes = false
    var hasLoadedInvestmentThemes = false
    var investmentThemesError: String?
    var themeDetailRecords: [String: ThemeDetailRecord] = [:]
    var themeHistoryBySlug: [String: ThemeHistory] = [:]
    var followedThemeSlugs: Set<String> = AppModel.loadFollowedThemeSlugs()
    var pendingThemeSlug: String?
    var cloudMarketPulse: CloudMarketPulse?
    var cloudMarketPulseUpdatedAt: Date?
    var cloudMarketTemperature: CloudMarketTemperature?
    var cloudMarketTemperatureUpdatedAt: Date?
    var cloudThemeBriefsBySlug: [String: CloudThemeBrief] = [:]
    var stockInsightsBySymbol: [String: CloudStockInsight] = [:]
    @ObservationIgnored var stockInsightOrder: [String] = []
    @ObservationIgnored var stockInsightFetchedAtBySymbol: [String: Date] = [:]
    @ObservationIgnored var stockInsightRefreshingSymbols: Set<String> = []
    var pageCacheScopeID: String?
    var portfolio = PortfolioState()
    let watchlistsStore = WatchlistsStore()
    let accountStore = AccountStore()
    let noticeStore: NoticeStore
    let symbolLogos: SymbolLogoStore
    var lastError: String?
    var credentialMessage: String?

    @ObservationIgnored let services: AppServices
    @ObservationIgnored let preferences: UserPreferences
    @ObservationIgnored let brokerRuntime: BrokerRuntime
    @ObservationIgnored let marketCacheQueue = DispatchQueue(label: "vicu.market-page-cache", qos: .utility)
    var cachedMarketOverviewAt: Date?
    @ObservationIgnored var inFlightMarketOverviewTask: Task<MarketOverview, Error>?
    @ObservationIgnored var inFlightThemesTask: Task<InvestmentThemeList, Error>?
    var liveThemeQuoteFollowers = 0
    @ObservationIgnored var themeCatalogRefreshRequestedFor: [String]?
    @ObservationIgnored var themeDetailRefreshRequestedFor: [String: [String]] = [:]
    @ObservationIgnored var themeDetailFetchedAtBySlug: [String: Date] = [:]
    @ObservationIgnored var themeHistoryFetchedAtBySlug: [String: Date] = [:]
    @ObservationIgnored var inFlightThemeDetailTasks: [String: Task<InvestmentThemeDetail, Error>] = [:]
    @ObservationIgnored var inFlightStockInsightTasks: [String: Task<StockInsightFetch, Error>] = [:]
    @ObservationIgnored var inFlightMarketPulseTask: Task<Void, Error>?
    @ObservationIgnored var inFlightMarketTemperatureTask: Task<Void, Error>?
    @ObservationIgnored var marketIntelGeneration = 0
    @ObservationIgnored var portfolioHistoryTask: Task<Void, Never>?
    @ObservationIgnored var accountRefreshGeneration = 0
    @ObservationIgnored var positionsRefreshGeneration = 0
    @ObservationIgnored var ordersRefreshGeneration = 0
    @ObservationIgnored var ordersChangedDuringRefresh: Set<String>?
    @ObservationIgnored var historyRefreshGeneration = 0
    @ObservationIgnored var holdingPriceFollowerCount = 0
    @ObservationIgnored var holdingPriceFeedScope: [String] = []
    @ObservationIgnored var holdingPriceTask: Task<Void, Never>?
    @ObservationIgnored let assetCache = MarketAssetCache()
    @ObservationIgnored let searchCache = SearchDataCache()
    @ObservationIgnored let newsCache = NewsDataCache()
    @ObservationIgnored let optionCache = OptionDataCache()
    @ObservationIgnored var symbolOrdersCache: [String: TimedCacheEntry<[AlpacaOrder]>] = [:]
    @ObservationIgnored let symbolOrdersCacheTTL: TimeInterval = 60
    static let symbolOrdersFetchLimit = 500
    @ObservationIgnored var resolvedCompanyNameCache: [String: String] = [:]
    @ObservationIgnored var credentialOperationGeneration = 0
    @ObservationIgnored private var isInitialized = false
    @ObservationIgnored lazy var liveActivities: LiveActivityCoordinator = LiveActivityCoordinator(app: self)
    @ObservationIgnored lazy var permissions: AppPermissionCenter = AppPermissionCenter(services: services)
    @ObservationIgnored lazy var pushAlerts: PushAlertsCoordinator = PushAlertsCoordinator(app: self)

    init(services: AppServices = .live) {
        self.services = services
        self.preferences = UserPreferences(storage: services.configurationStore)
        self.brokerRuntime = BrokerRuntime(catalog: services.brokers, core: services.brokerCore)
        let configurationStore = services.configurationStore
        let clock = services.sessionCoordinator.signer.clock
        self.noticeStore = NoticeStore(
            service: services.vicuNotices,
            configurationStore: configurationStore,
            now: { clock.serverNow() }
        )
        self.symbolLogos = SymbolLogoStore(
            service: services.vicuCompany,
            configurationStore: configurationStore,
            onLogoRemoved: { SymbolBrandColorStore.shared.remove(symbol: $0) }
        )
        self.environment = configurationStore.value(for: AppConfigurationKeys.App.tradeEnvironment)
        self.appearanceMode = configurationStore.value(for: AppConfigurationKeys.App.appearanceMode)
        self.appLanguage = configurationStore.value(for: AppConfigurationKeys.App.appLanguage)
        self.showsChartTradeMarkers = configurationStore.value(for: AppConfigurationKeys.Chart.showsTradeMarkers)
        self.showsChartSignalMarkers = configurationStore.value(for: AppConfigurationKeys.Chart.showsSignalMarkers)
        self.dismissedSignalHintIDs = configurationStore.value(for: AppConfigurationKeys.Signals.dismissedHintIDs)
        self.allowsFractionalShares = configurationStore.value(for: AppConfigurationKeys.Trading.allowsFractionalShares)
        self.brokerPrecisions = Self.loadBrokerPrecisions(from: configurationStore)
        self.notificationPreferences = AppNotificationPreferences.load(from: configurationStore)
        self.liveActivitySettings = LiveActivitySettings.load(from: configurationStore)
        self.authProviders = configurationStore.value(for: AppConfigurationKeys.Auth.authProviders)
        self.lastSessionHadPasskey = configurationStore.value(for: AppConfigurationKeys.Auth.lastSessionHadPasskey)
        self.vicuSession = try? services.vicuSessionStore.load()
        if let vicuSession { rememberPasskeyLogin(for: vicuSession) }
        if let challenge = configurationStore.value(for: AppConfigurationKeys.Auth.emailChallenge) {
            if challenge.isValid(for: vicuSession?.userID, at: services.sessionCoordinator.signer.clock.serverNow()) {
                self.emailChallenge = challenge
            } else {
                configurationStore.removeValue(for: AppConfigurationKeys.Auth.emailChallenge)
            }
        }
        let initialResolution = AccountContextResolver.resolve(
            environment: self.environment,
            session: self.vicuSession
        )
        AppPrecision.update(
            activeProvider: initialResolution.context?.brokerProvider,
            precisions: self.brokerPrecisions,
            ownerID: ObjectIdentifier(self)
        )
        self.brokerRuntime.setPrecision(
            self.brokerPrecisions[initialResolution.context?.brokerProvider ?? .alpaca]
                ?? BrokerPrecision.defaultPrecision(for: initialResolution.context?.brokerProvider)
        )

        if let notificationCenter = services.appNotifier as? AppNotificationCenter {
            notificationCenter.setResponseHandler { [weak self] route in
                self?.handleNotificationRoute(route)
            }
        }

        services.sessionCoordinator.setHandlers(.init(
            invalidated: { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.handleServerSessionInvalidated()
                }
            },
            restriction: { [weak self] session, requirement in
                Task { @MainActor [weak self] in
                    guard let self, self.vicuSession?.userID == session.userID else { return }
                    if let requirement {
                        let trimmed = requirement.trimmingCharacters(in: .whitespacesAndNewlines)
                        let locale = self.appLanguage.locale
                        if let tier = VicuMembershipTier(rawValue: trimmed.lowercased()) {
                            self.accountNotice = L10n.string("acct.required", locale: locale) + " " + tier.displayTitle(locale: locale)
                        } else {
                            self.accountNotice = L10n.string("acct.upgradeRequired", locale: locale)
                        }
                    } else if let current = await self.services.sessionCoordinator.currentSession(), current.userID == session.userID,
                              current.profile.status == session.profile.status {
                        await self.applyRefreshedSession(current)
                    }
                }
            },
            registrationRequired: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.accessSheet == nil, !self.isOAuthAuthorizing else { return }
                    self.requireRegisteredAccount()
                }
            },
            refreshed: { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.refreshVicuUserSessionSilently()
                }
            },
            oauthReconnect: { [weak self] env, identityID in
                Task { @MainActor [weak self] in
                    self?.handleServerOAuthReconnectRequired(environment: env, identityID: identityID)
                }
            }
        ))
        isInitialized = true
    }

    var canOfferPasskeyLogin: Bool {
        vicuSession == nil && lastSessionHadPasskey && authProviders.passkeyEnabled
    }

    func rememberPasskeyLogin(for session: VicuSession?) {
        let eligible = session?.ready == true && session?.hasPasskey == true
        guard lastSessionHadPasskey != eligible else { return }
        lastSessionHadPasskey = eligible
        services.configurationStore.setValue(eligible, for: AppConfigurationKeys.Auth.lastSessionHadPasskey)
    }

    var canUseAlpacaAPI: Bool {
        hasCredentials && credentialsStatus.isConnected
    }

    func isBrokerFeatureEnabled(_ feature: BrokerFeature) -> Bool {
        brokerRuntime.isEnabled(feature)
    }

    var credentialGateState: CredentialGateState {
        guard isCredentialBootstrapComplete else {
            return .loading
        }

        guard let session = vicuSession else { return .requiresCredentials }
        if session.profile.status == .disabled { return .disabled }
        if session.requiresActivation { return .requiresActivation }
        return .unlocked
    }

    func reloadPersistedSessionPreservingInMemory() {
        let previous = vicuSession
        do {
            vicuSession = try services.vicuSessionStore.load()
        } catch KeychainError.invalidData {
            try? services.vicuSessionStore.clear()
            vicuSession = nil
            setCredentialMessage(L10n.API.sessionExpired(locale: appLanguage.locale))
        } catch {
            return
        }
        if previous?.userID != vicuSession?.userID || previous?.accountType != vicuSession?.accountType ||
            previous?.profile.status != vicuSession?.profile.status {
            services.realtime.restart()
        }
    }

    var preferredLocale: Locale {
        appLanguage.locale
    }

    var activeBrokerPrecision: BrokerPrecision {
        let provider = activeAccountContext?.brokerProvider ?? .alpaca
        return brokerPrecisions[provider] ?? BrokerPrecision.defaultPrecision(for: provider)
    }

    func precision(for provider: BrokerProvider?) -> BrokerPrecision {
        let resolved = provider ?? activeAccountContext?.brokerProvider ?? .alpaca
        return brokerPrecisions[resolved] ?? BrokerPrecision.defaultPrecision(for: resolved)
    }

    deinit {
        AppPrecision.resetIfOwned(by: ObjectIdentifier(self))
    }

    func syncActiveBrokerPrecision() {
        AppPrecision.update(
            activeProvider: activeAccountContext?.brokerProvider,
            precisions: brokerPrecisions,
            ownerID: ObjectIdentifier(self)
        )
        brokerRuntime.setPrecision(activeBrokerPrecision)
    }

    func applyBrokerPrecisions(_ remote: [BrokerProvider: BrokerPrecision]) {
        guard !remote.isEmpty else {
            return
        }
        var next = brokerPrecisions
        var changed = false
        for (provider, rule) in remote {
            let normalized = rule.normalized()
            if next[provider] != normalized {
                next[provider] = normalized
                changed = true
            }
        }
        guard changed else {
            return
        }
        brokerPrecisions = next
        persistBrokerPrecisions(next)
        syncActiveBrokerPrecision()
    }

    func applyBrokerPrecision(_ rule: BrokerPrecision, for provider: BrokerProvider) {
        applyBrokerPrecisions([provider: rule])
    }

    func refreshBrokerConfiguration() async {
        async let precisions: Void = refreshBrokerPrecisions()
        async let brokers: Void = refreshConnectableBrokers()
        _ = await (precisions, brokers)
    }

    func refreshConnectableBrokers() async {
        guard canBrowseMarkets else { return }
        brokerListGeneration &+= 1
        let generation = brokerListGeneration
        let userID = vicuSession?.userID
        isLoadingConnectableBrokers = true
        defer {
            if generation == brokerListGeneration { isLoadingConnectableBrokers = false }
        }
        let listed: [BrokerProvider]
        do {
            listed = try await services.brokerage.listConnectableBrokers()
        } catch let error as VicuServerError where error.isUnimplemented {
            listed = BrokerProvider.defaultConnectable
        } catch {
            guard !error.isRequestCancellation, generation == brokerListGeneration, userID == vicuSession?.userID else { return }
            failedToLoadConnectableBrokers = true
            return
        }
        guard generation == brokerListGeneration, userID == vicuSession?.userID else { return }
        failedToLoadConnectableBrokers = false
        connectableBrokers = BrokerProvider.connectable(from: listed)
    }

    func refreshBrokerPrecisions() async {
        guard canBrowseMarkets else {
            return
        }
        if let fetched = try? await services.brokerage.getBrokerPrecisions(), !fetched.isEmpty {
            applyBrokerPrecisions(fetched)
        }
    }

    var currentEmailChallenge: EmailChallenge? {
        guard let emailChallenge, emailChallenge.isValid(
            for: vicuSession?.userID, at: services.sessionCoordinator.signer.clock.serverNow()
        ) else { return nil }
        return emailChallenge
    }

    func refreshAuthProviders() async {
        guard !refreshingAuthProviders else { return }
        refreshingAuthProviders = true
        defer { refreshingAuthProviders = false }
        guard let fetched = try? await services.vicuAuth.fetchAuthProviders(),
              fetched != authProviders else { return }
        authProviders = fetched
        services.configurationStore.setValue(fetched, for: AppConfigurationKeys.Auth.authProviders)
    }

    private static func loadBrokerPrecisions(from store: any AppConfigurationStoring) -> [BrokerProvider: BrokerPrecision] {
        let stored = store.value(for: AppConfigurationKeys.Trading.brokerPrecisions)
        var merged = BrokerPrecision.defaultMap
        for (rawProvider, rule) in stored {
            if let provider = BrokerProvider(rawValue: rawProvider) {
                merged[provider] = rule.normalized()
            }
        }
        return merged
    }

    private func persistBrokerPrecisions(_ map: [BrokerProvider: BrokerPrecision]) {
        var raw: [String: BrokerPrecision] = [:]
        for (provider, rule) in map {
            raw[provider.rawValue] = rule.normalized()
        }
        services.configurationStore.setValue(raw, for: AppConfigurationKeys.Trading.brokerPrecisions)
    }
}
