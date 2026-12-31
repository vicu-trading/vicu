import Foundation
import UIKit

extension AppModel {
    func recomputeActiveAccountContext() {
        let previousContext = activeAccountContext
        let previousScope = pageCacheScopeID
        let selectedID = vicuSession.flatMap { services.configurationStore.optionalValue(for: $0.selectionKey) }
        let resolution = AccountContextResolver.resolve(
            environment: environment,
            session: vicuSession,
            selectedID: selectedID
        )

        if let session = vicuSession, session.ready, selectedID == nil {
            if let chosen = resolution.context?.identityID ?? resolution.expiredIdentity?.id {
                services.configurationStore.setValue(chosen, for: session.selectionKey)
            } else if session.connections.count > 1 {
                services.configurationStore.setValue("", for: session.selectionKey)
            }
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
            cancelHoldingPrices()
            accountRefreshGeneration &+= 1
            positionsRefreshGeneration &+= 1
            ordersRefreshGeneration &+= 1
            historyRefreshGeneration &+= 1
            portfolio.clear()
            accountStore.reset()
            if previousContext != nil, resolution.context == nil {
                Task {
                    if activeAccountContext == nil { await liveActivities.stop() }
                }
            }
            if previousScope != newScope {
                resetMarketSearchCaches()
                resetMarketOverviewCache()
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

        watchlistsStore.activate(session: vicuSession, services: services)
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

    func connectBroker(_ target: BrokerOAuthTarget, selectConnected: Bool = false) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing, !isStartingGuestSession, let session = vicuSession, session.ready else { return .cancelled }
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }

        do {
            return try await linkBroker(target, to: session, reconnecting: nil, selectConnected: selectConnected)
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            return .failure(credentialErrorMessage(for: error))
        }
    }

    @discardableResult
    func reconnectOAuth(_ prompt: OAuthReconnectPrompt) async -> CredentialConnectResult {
        guard !isOAuthAuthorizing, !isStartingGuestSession else { return .cancelled }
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
        } catch where error.isRequestCancellation {
            return .cancelled
        } catch {
            let message = credentialErrorMessage(for: error)
            return .failure(message)
        }
    }

    private func linkBroker(_ target: BrokerOAuthTarget, to session: VicuSession, reconnecting id: String?, selectConnected: Bool = false) async throws -> CredentialConnectResult {
        guard session.ready else { return .cancelled }
        pendingBrokerAccountChoice = false
        let previousSelection = session.connections.isEmpty
            ? nil
            : services.configurationStore.optionalValue(for: session.selectionKey)
        let challenge = try await services.account.beginBrokerLink(target, theme: resolvedOAuthConsentTheme)
        let result = try await services.oauthCoordinator.authenticate(authorizeURL: challenge.authorizeURL, expectedState: challenge.state)
        guard case let .authorized(code, state) = result, state == challenge.state,
              vicuSession?.userID == session.userID, vicuSession?.ready == true else { return .cancelled }
        let linked = try await services.account.finishBrokerLink(target, code: code, state: state)
        guard linked.userID == session.userID, vicuSession?.userID == session.userID else { return .cancelled }
        let updated = try await services.account.connections()
        guard updated.userID == session.userID, vicuSession?.userID == session.userID else { return .cancelled }
        let env = id == nil ? linked.authorizedEnvironment(for: target) : session.connections.first { $0.id == id }?.tradeEnvironment
        let coversSeveralAccounts = services.brokers.isEnabled(.multiAccountAuthorization, for: target.provider)
        let reauthorized = updated.connections.first { $0.id == id && $0.oauthConnected }
        let isMismatch = if let previous = session.connections.first(where: { $0.id == id && $0.oauthConnected }) {
            (reauthorized?.lastLoginAt.timeIntervalSince(previous.lastLoginAt) ?? 0) <= 0
        } else if let id, !coversSeveralAccounts || reauthorized == nil,
                  updated.connections.contains(where: { item in
                      item.oauthConnected && item.id != id && item.brokerProvider == target.provider &&
                          !session.connections.contains(where: { $0.id == item.id && $0.oauthConnected })
                  }) {
            true
        } else {
            false
        }
        let restorePreviousSelection = {
            if let previousSelection {
                self.services.configurationStore.setValue(previousSelection, for: session.selectionKey)
            } else {
                self.services.configurationStore.removeValue(for: session.selectionKey)
            }
        }
        if isMismatch {
            restorePreviousSelection()
            await applyRefreshedSession(updated)
            return .failure(L10n.string("acct.mismatch", locale: appLanguage.locale))
        }
        if selectConnected, let env {
            let candidates = updated.connectedBrokerIdentities(for: env).filter {
                $0.brokerProvider == target.provider && (id == nil || $0.id == id)
            }
            let previousIDs = Set(session.connections.filter(\.oauthConnected).map(\.id))
            if let chosen = candidates.first(where: { !previousIDs.contains($0.id) }) ?? candidates.first {
                services.configurationStore.setValue(chosen.id, for: session.selectionKey)
            } else {
                restorePreviousSelection()
            }
        } else {
            restorePreviousSelection()
        }
        await applyRefreshedSession(updated)
        guard let env, updated.connectedBrokerIdentities(for: env).contains(where: {
            $0.brokerProvider == target.provider && (id == nil || $0.id == id)
        }) else { return .failure(L10n.string("acct.mismatch", locale: appLanguage.locale)) }
        if id == nil, target.provider == .longbridge,
           session.connections.isEmpty || paperAccountConnectedPrompt != nil {
            recordLongbridgePaperPromptIfNeeded(authorizedEnvironment: env)
        }
        if id == nil, coversSeveralAccounts {
            let knownIDs = Set(session.connections.map(\.id))
            pendingBrokerAccountChoice = updated.connectedBrokerIdentities(for: env)
                .filter { $0.brokerProvider == target.provider && !knownIDs.contains($0.id) }
                .count > 1
        }
        AppFeedback.play(.authenticated)
        watchlistsStore.noteBrokerReauthorized(identityID: id)
        Task { [weak self] in
            guard let self else { return }
            await watchlistsStore.load(app: self, forceReload: true)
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
        if selectedTab != .markets, selectedTab != .search { selectedTab = .home }
        showsBrokerManager = false
        AppFeedback.play(.accountChanged)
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

        let connectionLabel = connection.map {
            $0.brokerProvider?.namesAccountsByType == true ? $0.accountIDLabel : $0.shortAccountSuffix
        }
        oauthReconnectPrompt = OAuthReconnectPrompt(
            provider: resolvedProvider,
            environment: resolvedEnv,
            currentAccountLabel: connectionLabel ?? currentLabel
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

    func syncPasskeyCount(_ count: Int) async {
        guard let userID = vicuSession?.userID else { return }
        vicuSession?.applyPasskeyCount(count)
        rememberPasskeyLogin(for: vicuSession)
        if let persisted = await services.sessionCoordinator.updatePasskeyCount(count, userID: userID),
           vicuSession?.userID == persisted.userID {
            vicuSession?.applyPasskeyCount(persisted.profile.passkeyCount)
            rememberPasskeyLogin(for: vicuSession)
        }
    }

    func applyRefreshedSession(_ updated: VicuSession, loginReplaced: Bool = false) async {
        guard vicuSession?.userID == updated.userID else { return }
        if vicuSession?.profile.status != updated.profile.status ||
            vicuSession?.accountType != updated.accountType {
            await applyAuthenticatedSession(updated, environment: environment, previousSession: vicuSession)
            return
        }
        let previous = activeAccountContext
        let previousEnvironment = environment
        vicuSession = updated
        if loginReplaced { services.realtime.restart() }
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
        for ctx in identity.accountContexts(ownerID: ownerID) {
            services.pageCache.clear(scope: ctx.cacheScopeID)
            if removeLocalWatchlists {
                services.configurationStore.removeValue(for: AppConfigurationKeys.Watchlists.localWatchlists(scope: ctx.cacheScopeID))
            }
        }
    }

    private func moveGuestFavorites(from guest: VicuSession, to session: VicuSession) {
        let saved = services.configurationStore.value(for: guest.personalSymbolsKey)
        services.configurationStore.removeValue(for: guest.personalSymbolsKey)
        guard !saved.isEmpty else { return }
        let existing = services.configurationStore.value(for: session.personalSymbolsKey)
        services.configurationStore.setValue(
            WatchlistSymbolParser.quotableEquitySymbols(from: existing + saved),
            for: session.personalSymbolsKey
        )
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
        if deletingAccount {
            services.configurationStore.removeValue(for: AppConfigurationKeys.Watchlists.pendingLegacyWatchlists(userID: session.userID))
            services.configurationStore.removeValue(for: AppConfigurationKeys.Notifications.pushAlerts(userID: session.userID))
            services.configurationStore.removeValue(for: AppConfigurationKeys.Notifications.signalsOffReminderDismissed(userID: session.userID))
            services.configurationStore.removeValue(for: AppConfigurationKeys.Notifications.orderUpdatesPromptShown(userID: session.userID))
            permissions.restoreReminder(for: .notifications, context: "signals.\(session.userID)")
            rememberPasskeyLogin(for: nil)
        }
    }

    func logoutVicuSession() async {
        guard !isSigningOut else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        lastGuestRenewalAttemptAt = nil
        let exiting = vicuSession
        await pushAlerts.prepareForSignOut()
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
        services.configurationStore.removeValue(for: AppConfigurationKeys.Auth.lastSignInEmail)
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
                moveGuestFavorites(from: previousGuest, to: renewed)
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
            services.realtime.restart()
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

    func authenticateWithPasskey(using authenticator: any VicuPasskeyAuthenticating) async throws {
        guard !isOAuthAuthorizing, !isStartingGuestSession, canOfferPasskeyLogin else {
            throw APIClientError.cancelled
        }
        let previous = vicuSession
        isOAuthAuthorizing = true
        defer { isOAuthAuthorizing = false }
        let session = try await services.vicuAuth.loginWithPasskey(using: authenticator, deviceName: UIDevice.current.name)
        guard session.hasPasskey, session.ready else { throw APIClientError.invalidResponse }
        let target = session.environmentHoldingBrokerAccount(preferring: environment)
        await applyAuthenticatedSession(session, environment: target, previousSession: previous)
        if session.ready, vicuSession?.userID == session.userID { AppFeedback.play(.authenticated) }
    }

    func applyAuthenticatedSession(
        _ updatedSession: VicuSession,
        environment preferredEnvironment: TradeEnvironment,
        previousSession: VicuSession?
    ) async {
        let targetEnvironment = selectedEnvironment(updatedSession, fallback: preferredEnvironment)
        emailChallenge = nil
        pendingBrokerAccountChoice = false
        let generation = nextCredentialOperationGeneration()
        accountNotice = nil
        accessSheet = nil
        showsBrokerManager = false
        await resetActiveSessionState()
        guard generation == credentialOperationGeneration else { return }
        if let previousSession, previousSession.isGuest, previousSession.userID != updatedSession.userID {
            moveGuestFavorites(from: previousSession, to: updatedSession)
            purgeScopedCaches(for: previousSession, deletingAccount: false)
        }
        resetInvestmentThemesState()
        environment = targetEnvironment
        vicuSession = updatedSession
        services.realtime.restart()
        if !updatedSession.ready {
            dismissOAuthReconnectSheet()
            dismissPaperAccountConnectedPrompt()
        }
        recomputeActiveAccountContext()
        if canBrowseMarkets {
            Task { @MainActor [weak self] in
                await self?.refreshBrokerConfiguration()
            }
        }
        if isCredentialBootstrapComplete {
            pushAlerts.sessionDidChange()
        } else {
            isCredentialBootstrapComplete = true
        }
        brokerConnectPrompt = nil
        lastGuestRenewalAttemptAt = nil
        if previousSession?.userID != updatedSession.userID, previousSession?.isGuest != true {
            selectedTab = .home
        }

        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            if canBrowseMarkets {
                if selectedTab != .search { selectedTab = .markets }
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
        pendingBrokerAccountChoice = false
        showsBrokerManager = false
        vicuSession = nil
        resetInvestmentThemesState()
        services.realtime.restart()
        recomputeActiveAccountContext()
        await resetActiveSessionState()
        otherAccountHoldings = [:]
        pushAlerts.sessionDidChange()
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
        guard !isOAuthAuthorizing, vicuSession?.ready == true, brokerConnectPrompt == nil else {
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

    func presentPendingBrokerAccountChoice() {
        guard pendingBrokerAccountChoice else { return }
        pendingBrokerAccountChoice = false
        guard vicuSession?.ready == true else { return }
        showsBrokerManager = true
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
        guard requireRegisteredAccount() else { return false }
        guard activeAccountContext == nil else { return true }
        showsBrokerManager = true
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
        services.realtime.restart()
        recomputeActiveAccountContext()
        credentialsStatus = .missing
        selectedTab = .markets
        isCredentialBootstrapComplete = true
        prewarmMarketsIfNeeded()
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
}
