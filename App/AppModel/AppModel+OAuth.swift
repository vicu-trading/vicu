import Foundation
import UIKit

extension AppModel {
    func recomputeActiveAccountContext() {
        let previousContext = activeAccountContext
        let previousScope = pageCacheScopeID
        let resolution = AccountContextResolver.resolve(
            environment: environment,
            session: vicuSession,
            selectedID: vicuSession.flatMap { services.configurationStore.optionalValue(for: $0.selectionKey) }
        )

        if let session = vicuSession, let chosen = resolution.context?.identityID ?? resolution.expiredIdentity?.id,
           services.configurationStore.optionalValue(for: session.selectionKey) != chosen {
            services.configurationStore.setValue(chosen, for: session.selectionKey)
        }
        activeAccountContext = resolution.context
        syncActiveBrokerPrecision()
        brokerRuntime.activate(resolution.context, precision: activeBrokerPrecision)
        expiredOAuthIdentity = resolution.expiredIdentity
        hasCredentials = resolution.context != nil

        let currentMarketContext = marketContext
        let newScope = currentMarketContext?.cacheScopeID
        if pageCacheScopeID != newScope {
            pageCacheScopeID = newScope
        }

        if previousContext?.identityID != resolution.context?.identityID
            || previousContext?.environment != resolution.context?.environment
            || previousScope != newScope {
            portfolioHistoryTask?.cancel()
            portfolioHistoryTask = nil
            portfolio.clear()
            watchlistsStore.reset()
            accountStore.reset()
            if previousContext != nil, resolution.context == nil {
                Task {
                    if activeAccountContext == nil { await liveActivities.stop() }
                }
            }
            if previousScope != newScope {
                resetMarketSearchCaches()
                resetMarketOverviewCache()
                resetFavoriteMarketSymbols()
            }
        }

        if let context = resolution.context {
            let intraday = services.brokers.isEnabled(.intradayPortfolioHistory, for: context.brokerProvider)
            portfolio.isDailyHistory = !intraday
            let supportedRange = portfolio.historyRange.supported(intraday: intraday)
            if supportedRange != portfolio.historyRange {
                portfolio.selectHistoryRange(supportedRange)
            }
        } else {
            portfolio.isDailyHistory = false
        }

        personalSymbols = vicuSession.map { services.configurationStore.value(for: $0.personalSymbolsKey) } ?? []
        let currentSessionUserID = vicuSession?.userID
        if currentSessionUserID != lastTopicFollowSessionUserID {
            lastTopicFollowSessionUserID = currentSessionUserID
            if currentSessionUserID != nil, !topicFollows.isEmpty {
                restartActiveTopicSubscriptionsIfNeeded()
            }
        }
    }

    var activeLinkedIdentity: VicuLinkedIdentity? {
        guard let activeID = activeAccountContext?.identityID else {
            return nil
        }
        return vicuSession?.identities.first(where: { $0.id == activeID })
    }

    func activeBrokerDisplayName(locale: Locale) -> String? {
        guard let context = activeAccountContext else {
            return nil
        }
        return L10n.Broker.name(context.brokerProvider, locale: locale)
    }

    func activeBrokerAccountLabel(locale: Locale) -> String? {
        if let activeLinkedIdentity {
            return activeLinkedIdentity.localizedDisplayLabel(locale: locale)
        }
        if let accountNumber = portfolio.account?.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !accountNumber.isEmpty {
            return accountNumber
        }
        return nil
    }

    func connectedAccountDisplayID(
        for targetEnvironment: TradeEnvironment,
        provider: BrokerProvider? = nil
    ) -> String? {
        if targetEnvironment == environment,
           provider == nil || provider == activeAccountContext?.brokerProvider,
           let accountNumber = portfolio.account?.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
           !accountNumber.isEmpty {
            return accountNumber
        }

        if let identities = vicuSession?.connectedBrokerIdentities(for: targetEnvironment) {
            let candidates = provider.map { expected in
                identities.filter { $0.brokerProvider == expected }
            } ?? identities
            if let identity = candidates.first {
                return identity.localizedDisplayLabel(locale: appLanguage.locale)
            }
        }

        return nil
    }

    func connectedAccountToastMessage(
        for targetEnvironment: TradeEnvironment,
        provider: BrokerProvider? = nil,
        locale: Locale
    ) -> String {
        let fallbackLabel = provider.map { L10n.Broker.name($0, locale: locale) }
            ?? targetEnvironment.titleText(locale: locale)
        let targetLabel = connectedAccountDisplayID(for: targetEnvironment, provider: provider)
            ?? fallbackLabel
        return L10n.Credentials.connected(to: targetLabel, locale: locale)
    }

    private var acceptsBrokerAuthorization: Bool {
        guard let session = vicuSession else { return true }
        return session.isGuest || session.ready
    }

    func signInWithBrokerOAuth(_ target: BrokerOAuthTarget) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing, !isStartingGuestSession, acceptsBrokerAuthorization else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            let previousSession = vicuSession
            if let previousSession, !previousSession.isGuest {
                return try await linkBroker(target, to: previousSession, reconnecting: nil)
            }
            let updatedSession = try await loginWithOAuth(target: target)
            let authorizedEnvironment = updatedSession.authorizedEnvironment(for: target)
            await applyAuthenticatedSession(updatedSession, environment: authorizedEnvironment, previousSession: previousSession)
            guard updatedSession.ready else { return .success(authorizedEnvironment) }
            if target.provider == .longbridge {
                recordLongbridgePaperPromptIfNeeded(authorizedEnvironment: authorizedEnvironment)
            } else {
                dismissPaperAccountConnectedPrompt()
            }
            return .success(authorizedEnvironment)
        } catch OAuthFlowCancellationError.userCancelled {
            return .cancelled
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            return .failure(credentialErrorMessage(for: error))
        }
    }

    @discardableResult
    func reconnectOAuth(_ prompt: OAuthReconnectPrompt) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing, !isStartingGuestSession, acceptsBrokerAuthorization else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            guard let session = vicuSession, session.ready, let id = prompt.connectionID,
                  session.connections.contains(where: {
                      $0.id == id && $0.brokerProvider == prompt.provider && $0.tradeEnvironment == prompt.environment
                  }) else { return .cancelled }
            let target = BrokerOAuthTarget(provider: prompt.provider, environment: prompt.environment)
            let result = try await linkBroker(target, to: session, reconnecting: id)
            if case .success = result { dismissOAuthReconnectSheet() }
            return result
        } catch OAuthFlowCancellationError.userCancelled {
            return .cancelled
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            let message = credentialErrorMessage(for: error)
            return .failure(message)
        }
    }

    private func linkBroker(_ target: BrokerOAuthTarget, to session: VicuSession, reconnecting id: String?) async throws -> CredentialConnectResult {
        guard session.ready else { return .cancelled }
        let previousSelection = session.connections.isEmpty
            ? nil
            : services.configurationStore.optionalValue(for: session.selectionKey)
        let challenge = try await services.account.beginBrokerLink(target, theme: resolvedOAuthConsentTheme)
        let result = try await services.oauthCoordinator.authenticate(authorizeURL: challenge.authorizeURL, expectedState: challenge.state)
        guard case let .authorized(code, state) = result, state == challenge.state,
              vicuSession?.userID == session.userID, vicuSession?.ready == true else { return .cancelled }
        let linked = try await services.account.finishBrokerLink(target, code: code, state: state)
        guard linked.userID == session.userID, vicuSession?.userID == session.userID else { return .cancelled }
        if let previousSelection {
            services.configurationStore.setValue(previousSelection, for: session.selectionKey)
        } else {
            services.configurationStore.removeValue(for: session.selectionKey)
        }
        let updated = try await services.account.connections()
        guard updated.userID == session.userID, vicuSession?.userID == session.userID else { return .cancelled }
        await applyRefreshedSession(updated)
        let env = id == nil ? linked.authorizedEnvironment(for: target) : session.connections.first { $0.id == id }?.tradeEnvironment
        if let id, !session.connections.contains(where: { $0.id == id && $0.oauthConnected }),
           updated.connections.contains(where: { item in
               item.oauthConnected && item.id != id && item.brokerProvider == target.provider &&
                   !session.connections.contains(where: { $0.id == item.id && $0.oauthConnected })
           }) {
            return .failure(L10n.string("acct.mismatch", locale: appLanguage.locale))
        }
        guard let env, updated.connectedBrokerIdentities(for: env).contains(where: {
            $0.brokerProvider == target.provider && (id == nil || $0.id == id)
        }) else { return .failure(L10n.string("acct.mismatch", locale: appLanguage.locale)) }
        if id == nil, session.connections.isEmpty, target.provider == .longbridge {
            recordLongbridgePaperPromptIfNeeded(authorizedEnvironment: env)
        }
        return .success(env)
    }

    func selectBroker(_ identity: VicuLinkedIdentity) async throws {
        guard let session = vicuSession, session.ready, let env = identity.tradeEnvironment,
              let context = AccountContextResolver.resolve(environment: env, session: session, selectedID: identity.id).context,
              context.brokerAccountID == identity.subject else { throw APIClientError.invalidResponse }
        let generation = nextCredentialOperationGeneration()
        let account: AlpacaAccount
        do {
            account = try await services.portfolio.fetchAccount(context: context)
        } catch {
            if generation == credentialOperationGeneration, credentialsStatus.isTesting, let current = activeAccountContext {
                Task { await verifyManagedAccountContext(current, generation: generation) }
            }
            throw error
        }
        guard generation == credentialOperationGeneration, vicuSession?.userID == session.userID,
              AccountContextResolver.resolve(environment: env, session: vicuSession, selectedID: identity.id).context == context else {
            throw APIClientError.cancelled
        }
        await resetActiveSessionState()
        guard generation == credentialOperationGeneration, vicuSession?.userID == session.userID,
              AccountContextResolver.resolve(environment: env, session: vicuSession, selectedID: identity.id).context == context else {
            throw APIClientError.cancelled
        }
        services.configurationStore.setValue(identity.id, for: session.selectionKey)
        environment = env
        recomputeActiveAccountContext()
        portfolio.applyAccount(account)
        credentialsStatus = .connected(env)
        if selectedTab != .markets { selectedTab = .home }
        showsBrokerManager = false
        await refresh()
    }

    func selectedEnvironment(_ session: VicuSession, fallback: TradeEnvironment) -> TradeEnvironment {
        if let id = services.configurationStore.optionalValue(for: session.selectionKey), !id.isEmpty {
            return session.connections.first { $0.id == id }?.tradeEnvironment ?? fallback
        }
        if services.configurationStore.optionalValue(for: session.selectionKey) != nil {
            return fallback
        }
        return session.environmentHoldingBrokerAccount(preferring: fallback)
    }

    func presentOAuthReconnectSheet(
        provider: BrokerProvider? = nil,
        targetEnvironment: TradeEnvironment? = nil,
        connection: VicuLinkedIdentity? = nil
    ) {
        guard vicuSession?.ready == true else { return }
        let resolvedEnv = targetEnvironment ?? environment
        guard let resolvedProvider = provider
            ?? (resolvedEnv == environment ? (expiredOAuthIdentity?.brokerProvider ?? activeAccountContext?.brokerProvider) : nil)
            ?? vicuSession?.brokerIdentities(for: resolvedEnv).first?.brokerProvider else {
            return
        }

        let currentProvider = expiredOAuthIdentity?.brokerProvider ?? activeAccountContext?.brokerProvider
        let currentLabel: String? = if resolvedEnv == environment,
                                         resolvedProvider == currentProvider {
            portfolio.account?.accountNumber
                ?? activeAccountContext?.displayLabel
                ?? expiredOAuthIdentity?.accountIDLabel
        } else {
            nil
        }

        oauthReconnectPrompt = OAuthReconnectPrompt(
            provider: resolvedProvider,
            environment: resolvedEnv,
            currentAccountLabel: connection?.shortAccountSuffix ?? currentLabel
        )
        oauthReconnectPrompt?.connectionID = connection?.id ?? expiredOAuthIdentity?.id ?? activeAccountContext?.identityID
    }

    func dismissOAuthReconnectSheet() {
        oauthReconnectPrompt = nil
    }

    func refreshVicuUserSession() async throws {
        let updated = try await services.vicuAuth.fetchCurrentUser()
        await applyRefreshedSession(updated)
    }

    func refreshVicuUserSessionSilently() async {
        guard let session = vicuSession, session.profile.status != .disabled, !isOAuthAuthorizing else { return }
        if let updated = try? await services.vicuAuth.fetchCurrentUser() {
            await applyRefreshedSession(updated)
        }
    }

    func applyRefreshedSession(_ updated: VicuSession) async {
        guard vicuSession?.userID == updated.userID else { return }
        if vicuSession?.profile.status != updated.profile.status ||
            vicuSession?.requiresPasskey != updated.requiresPasskey {
            await applyAuthenticatedSession(updated, environment: environment, previousSession: vicuSession)
            return
        }
        let previous = activeAccountContext
        let previousEnvironment = environment
        vicuSession = updated
        environment = selectedEnvironment(updated, fallback: environment)
        recomputeActiveAccountContext()
        if previousEnvironment != environment { dismissOAuthReconnectSheet() }
        if previous?.cacheScopeID != activeAccountContext?.cacheScopeID {
            _ = nextCredentialOperationGeneration()
            await resetActiveSessionState()
            credentialsStatus = .missing
            if let context = activeAccountContext {
                let generation = credentialOperationGeneration
                Task { await self.verifyManagedAccountContext(context, generation: generation) }
            }
        }
    }

    func purgeBrokerConnectionCaches(ownerID: String, identity: VicuLinkedIdentity, removeLocalWatchlists: Bool) {
        guard let provider = identity.brokerProvider else { return }
        for env in [TradeEnvironment.live, .paper] {
            let ctx = ActiveAccountContext(
                environment: env,
                brokerProvider: provider,
                identityID: identity.id,
                brokerAccountID: identity.subject,
                displayLabel: identity.accountIDLabel,
                ownerID: ownerID
            )
            services.pageCache.clear(scope: ctx.cacheScopeID)
            if removeLocalWatchlists {
                services.configurationStore.removeValue(for: AppConfigurationKeys.Watchlists.localWatchlists(scope: ctx.cacheScopeID))
            }
        }
    }

    private func purgeScopedCaches(for session: VicuSession, deletingAccount: Bool) {
        services.pageCache.clear(scope: MarketContext(userID: session.userID, isGuest: false).cacheScopeID)
        services.pageCache.clear(scope: MarketContext(userID: session.userID, isGuest: true).cacheScopeID)
        for identity in session.connections {
            purgeBrokerConnectionCaches(ownerID: session.userID, identity: identity, removeLocalWatchlists: deletingAccount)
        }
        if deletingAccount || session.isGuest {
            services.configurationStore.removeValue(for: session.selectionKey)
            services.configurationStore.removeValue(for: session.personalSymbolsKey)
            services.configurationStore.removeValue(for: AppConfigurationKeys.Search.recentSymbols(context: MarketContext(userID: session.userID, isGuest: false)))
            services.configurationStore.removeValue(for: AppConfigurationKeys.Search.recentSymbols(context: MarketContext(userID: session.userID, isGuest: true)))
        }
        if deletingAccount { rememberPasskeyLogin(for: nil) }
    }

    func logoutVicuSession() async {
        guard !isSigningOut else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        lastGuestRenewalAttemptAt = nil
        let exiting = vicuSession
        await services.vicuAuth.logout()
        if let exiting {
            purgeScopedCaches(for: exiting, deletingAccount: false)
        }
        await clearLocalSessionState(credentialMessage: nil)
    }

    func deleteVicuAccount() async throws {
        lastGuestRenewalAttemptAt = nil
        let deleted = vicuSession
        try await services.vicuAuth.deleteAccount()
        if let deleted {
            purgeScopedCaches(for: deleted, deletingAccount: true)
        }
        await clearLocalSessionState(credentialMessage: nil)
    }

    func handleServerSessionInvalidated() async {
        if isGuestSession {
            await renewGuestSessionSilently()
            return
        }
        if let current = vicuSession {
            purgeScopedCaches(for: current, deletingAccount: false)
        }
        let hadSession = vicuSession != nil || activeAccountContext != nil
        await clearLocalSessionState(
            credentialMessage: hadSession ? L10n.API.sessionExpired(locale: appLanguage.locale) : nil
        )
    }

    func resumeDeferredGuestRenewal() {
        guard needsGuestRenewal else { return }
        needsGuestRenewal = false
        Task { await renewGuestSessionSilently() }
    }

    private func renewGuestSessionSilently() async {
        guard !isRenewingGuestSession, isGuestSession else {
            return
        }
        guard !isOAuthAuthorizing else {
            needsGuestRenewal = true
            return
        }
        let previousGuest = vicuSession
        let now = Date()
        if let lastAttempt = lastGuestRenewalAttemptAt,
           now.timeIntervalSince(lastAttempt) < 10.0 {
            await services.sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
            if let previousGuest { purgeScopedCaches(for: previousGuest, deletingAccount: false) }
            await clearLocalSessionState(
                credentialMessage: L10n.API.sessionExpired(locale: appLanguage.locale)
            )
            return
        }

        isRenewingGuestSession = true
        lastGuestRenewalAttemptAt = now
        defer { isRenewingGuestSession = false }

        await services.sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)

        do {
            let renewed = try await services.vicuAuth.startGuestSession(deviceName: UIDevice.current.name)
            let persistedUserID = await services.sessionCoordinator.currentSession()?.userID
            guard isGuestSession, (!isOAuthAuthorizing || persistedUserID == renewed.userID) else {
                return
            }
            let generation = credentialOperationGeneration
            await resetActiveSessionState()
            guard generation == credentialOperationGeneration, isGuestSession,
                  vicuSession?.userID == previousGuest?.userID else { return }
            if let previousGuest, previousGuest.isGuest, previousGuest.userID != renewed.userID {
                let savedFavorites = services.configurationStore.value(for: previousGuest.personalSymbolsKey)
                if !savedFavorites.isEmpty {
                    services.configurationStore.setValue(savedFavorites, for: renewed.personalSymbolsKey)
                }
                services.configurationStore.removeValue(for: previousGuest.personalSymbolsKey)
                let oldSearchKey = AppConfigurationKeys.Search.recentSymbols(context: MarketContext(userID: previousGuest.userID, isGuest: true))
                let savedSearches = services.configurationStore.value(for: oldSearchKey)
                if !savedSearches.isEmpty {
                    let newSearchKey = AppConfigurationKeys.Search.recentSymbols(context: MarketContext(userID: renewed.userID, isGuest: true))
                    services.configurationStore.setValue(savedSearches, for: newSearchKey)
                }
                services.configurationStore.removeValue(for: oldSearchKey)
                services.pageCache.clear(scope: MarketContext(userID: previousGuest.userID, isGuest: true).cacheScopeID)
            }
            resetInvestmentThemesState()
            vicuSession = renewed
            recomputeActiveAccountContext()
        } catch where error.isRequestCancellation {
            return
        } catch {
            if isGuestSession {
                guard !isOAuthAuthorizing else {
                    needsGuestRenewal = true
                    return
                }
                await services.sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
                if let previousGuest { purgeScopedCaches(for: previousGuest, deletingAccount: false) }
                await clearLocalSessionState(
                    credentialMessage: L10n.API.sessionExpired(locale: appLanguage.locale)
                )
            }
        }
    }

    func requirePasskey(for session: VicuSession) async {
        guard session.requiresPasskey, let current = vicuSession, current.userID == session.userID,
              !current.requiresPasskey else { return }
        guard let stored = await services.sessionCoordinator.currentSession(), stored.requiresPasskey,
              stored.userID == session.userID, vicuSession?.userID == current.userID else { return }
        await applyAuthenticatedSession(stored, environment: environment, previousSession: current)
    }

    func authenticateWithPasskey(
        using authenticator: any VicuPasskeyAuthenticating,
        enrolling: Bool,
        retry: Bool = false
    ) async throws {
        let allowed = enrolling ? vicuSession?.requiresPasskey == true : canOfferPasskeyLogin
        guard !isOAuthAuthorizing, !isStartingGuestSession, allowed else {
            throw APIClientError.cancelled
        }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }
        let previous = vicuSession
        let session: VicuSession
        if enrolling {
            if retry, let recovered = try? await services.vicuAuth.fetchCurrentUser(), recovered.hasPasskey {
                session = recovered
            } else {
                session = try await services.vicuAuth.registerPasskey(using: authenticator)
            }
        } else {
            session = try await services.vicuAuth.loginWithPasskey(using: authenticator, deviceName: UIDevice.current.name)
        }
        guard session.hasPasskey, !session.isGuest, !enrolling || session.userID == previous?.userID else {
            throw APIClientError.invalidResponse
        }
        let target = session.environmentHoldingBrokerAccount(preferring: environment)
        await applyAuthenticatedSession(session, environment: target, previousSession: previous)
    }

    func applyAuthenticatedSession(
        _ updatedSession: VicuSession,
        environment preferredEnvironment: TradeEnvironment,
        previousSession: VicuSession?
    ) async {
        let targetEnvironment = selectedEnvironment(updatedSession, fallback: preferredEnvironment)
        emailChallenge = nil
        let generation = nextCredentialOperationGeneration()
        accountNotice = nil
        accessSheet = nil
        showsBrokerManager = false
        await resetActiveSessionState()
        guard generation == credentialOperationGeneration else { return }
        if let previousSession, previousSession.isGuest, previousSession.userID != updatedSession.userID {
            purgeScopedCaches(for: previousSession, deletingAccount: false)
        }
        resetInvestmentThemesState()
        environment = targetEnvironment
        vicuSession = updatedSession
        if !updatedSession.ready {
            dismissOAuthReconnectSheet()
            dismissPaperAccountConnectedPrompt()
        }
        recomputeActiveAccountContext()
        if canBrowseMarkets {
            Task { @MainActor [weak self] in
                await self?.refreshBrokerPrecisions()
            }
        }
        isCredentialBootstrapComplete = true
        brokerConnectPrompt = nil
        lastGuestRenewalAttemptAt = nil
        if previousSession?.userID != updatedSession.userID, previousSession?.isGuest != true {
            selectedTab = .home
        }

        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            if canBrowseMarkets {
                selectedTab = .markets
                prewarmMarketsIfNeeded()
            }
            return
        }

        credentialsStatus = .testing(targetEnvironment)
        portfolio.prepareForRefresh()
        Task { @MainActor [weak self] in
            guard let self,
                  self.isCurrentCredentialOperation(generation, environment: targetEnvironment)
            else {
                return
            }
            await self.hydrateCachedMarketsFromDisk()
            guard self.isCurrentCredentialOperation(generation, environment: targetEnvironment) else {
                return
            }
            await self.verifyManagedAccountContext(activeContext, generation: generation)
        }
    }

    private func clearLocalSessionState(credentialMessage message: String?) async {
        dismissOAuthReconnectSheet()
        brokerConnectPrompt = nil
        dismissPaperAccountConnectedPrompt()
        _ = nextCredentialOperationGeneration()
        accessSheet = nil
        accountNotice = nil
        emailChallenge = nil
        showsBrokerManager = false
        vicuSession = nil
        services.vicuMarketStream.reset()
        resetInvestmentThemesState()
        recomputeActiveAccountContext()
        await resetActiveSessionState()
        credentialsStatus = .missing
        if let message {
            setCredentialMessage(message)
        }
    }

    func handleServerOAuthReconnectRequired(environment targetEnvironment: TradeEnvironment, identityID: String?) {
        guard vicuSession?.ready == true else { return }
        let trimmedIdentityID = identityID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedInMemory = trimmedIdentityID.flatMap { id in
            vicuSession?.identities.first(where: { $0.id == id })
        }
        reloadPersistedSessionPreservingInMemory()
        recomputeActiveAccountContext()

        let matchedStored = trimmedIdentityID.flatMap { id in
            vicuSession?.identities.first(where: { $0.id == id })
        }
        if let trimmedIdentityID, !trimmedIdentityID.isEmpty,
           matchedStored == nil && matchedInMemory == nil {
            return
        }
        guard targetEnvironment == environment else { return }
        if let id = trimmedIdentityID, !id.isEmpty, id != (expiredOAuthIdentity?.id ?? activeAccountContext?.identityID) { return }
        guard let resolvedProvider = (matchedStored ?? matchedInMemory)?.brokerProvider
            ?? expiredOAuthIdentity?.brokerProvider
            ?? activeAccountContext?.brokerProvider else {
            return
        }
        if oauthReconnectPrompt == nil {
            presentOAuthReconnectSheet(
                provider: resolvedProvider,
                targetEnvironment: targetEnvironment
            )
        }
    }

    var isGuestSession: Bool {
        activeAccountContext == nil && vicuSession?.isGuest == true
    }

    var marketContext: MarketContext? {
        if let activeAccountContext { return activeAccountContext.market }
        guard let session = vicuSession, session.profile.status == .active, session.ready || session.isGuest else { return nil }
        return MarketContext(userID: session.userID, isGuest: session.isGuest)
    }

    var canBrowseMarkets: Bool { marketContext != nil }

    func isCurrentMarketContext(_ context: MarketContext) -> Bool { marketContext == context }

    func presentBrokerConnectSheet() {
        guard !isOAuthAuthorizing, acceptsBrokerAuthorization, brokerConnectPrompt == nil else {
            return
        }
        brokerConnectPrompt = BrokerConnectPrompt()
    }

    private func recordLongbridgePaperPromptIfNeeded(authorizedEnvironment: TradeEnvironment) {
        if authorizedEnvironment == .paper {
            let label = connectedAccountDisplayID(for: .paper, provider: .longbridge)
            if let existing = paperAccountConnectedPrompt {
                paperAccountConnectedPrompt = PaperAccountConnectedPrompt(
                    id: existing.id,
                    provider: .longbridge,
                    accountLabel: label
                )
                pendingPaperAccountPrompt = nil
            } else {
                pendingPaperAccountPrompt = PaperAccountConnectedPrompt(
                    provider: .longbridge,
                    accountLabel: label
                )
            }
        } else {
            pendingPaperAccountPrompt = nil
            paperAccountConnectedPrompt = nil
        }
    }

    func flushPendingPaperAccountPrompt() {
        guard let pending = pendingPaperAccountPrompt,
              oauthReconnectPrompt == nil,
              brokerConnectPrompt == nil,
              paperAccountConnectedPrompt == nil
        else {
            return
        }
        pendingPaperAccountPrompt = nil
        paperAccountConnectedPrompt = pending
    }

    func dismissPaperAccountConnectedPrompt() {
        pendingPaperAccountPrompt = nil
        paperAccountConnectedPrompt = nil
    }

    func dismissBrokerConnectSheet() {
        brokerConnectPrompt = nil
    }

    @discardableResult
    func requireRegisteredAccount() -> Bool {
        if vicuSession?.ready == true {
            return true
        }
        if isGuestSession {
            accessSheet = .signIn
        }
        return false
    }

    @discardableResult
    func requireBrokerAccount() -> Bool {
        guard acceptsBrokerAuthorization else { return false }
        guard activeAccountContext == nil else {
            return true
        }
        if isGuestSession {
            accessSheet = .signIn
        } else if vicuSession?.ready == true {
            showsBrokerManager = true
        }
        return false
    }

    func startGuestSession() async throws {
        guard !isStartingGuestSession, !isOAuthAuthorizing, vicuSession == nil else {
            throw APIClientError.cancelled
        }
        isStartingGuestSession = true
        defer { isStartingGuestSession = false }
        lastGuestRenewalAttemptAt = nil

        let session = try await services.vicuAuth.startGuestSession(deviceName: UIDevice.current.name)
        guard session.isGuest else { throw APIClientError.invalidResponse }
        _ = nextCredentialOperationGeneration()
        await resetActiveSessionState()
        resetInvestmentThemesState()
        vicuSession = session
        recomputeActiveAccountContext()
        credentialsStatus = .missing
        selectedTab = .markets
        isCredentialBootstrapComplete = true
        prewarmMarketsIfNeeded()
    }

    private enum OAuthFlowCancellationError: Error {
        case userCancelled
    }

    private var resolvedOAuthConsentTheme: OAuthConsentTheme {
        switch appearanceMode {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            let style = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }?
                .traitCollection.userInterfaceStyle
                ?? UITraitCollection.current.userInterfaceStyle
            return style == .dark ? .dark : .light
        }
    }

    private func startOAuth(target: BrokerOAuthTarget) async throws -> AlpacaOAuthStartChallenge {
        switch target {
        case .alpaca(let environment):
            try await services.vicuAuth.startAlpacaOAuth(environment: environment)
        case .longbridge:
            try await services.vicuAuth.startBrokerOAuth(
                provider: target.provider,
                theme: resolvedOAuthConsentTheme
            )
        }
    }

    private func loginWithOAuth(target: BrokerOAuthTarget) async throws -> VicuSession {
        let loginChallenge = try await startOAuth(target: target)
        let result = try await services.oauthCoordinator.authenticate(
            authorizeURL: loginChallenge.authorizeURL,
            expectedState: loginChallenge.state
        )
        switch result {
        case .cancelled:
            throw OAuthFlowCancellationError.userCancelled
        case .authorized(let code, let state):
            switch target {
            case .alpaca:
                return try await services.vicuAuth.loginWithAlpacaOAuth(
                    code: code,
                    state: state,
                    deviceName: UIDevice.current.name
                )
            case .longbridge:
                return try await services.vicuAuth.loginWithBrokerOAuth(
                    provider: target.provider,
                    code: code,
                    state: state,
                    deviceName: UIDevice.current.name
                )
            }
        }
    }
}
