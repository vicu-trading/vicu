import CryptoKit
import Foundation

extension AppModel {
    func bootstrap() async {
        isCredentialBootstrapComplete = false
        Task { @MainActor [weak self] in
            await self?.refreshAuthProviders()
        }
        let generation = nextCredentialOperationGeneration()
        await loadAccountState(for: environment, generation: generation, completesBootstrap: true)
    }

    func resetActiveSessionState() async {
        portfolioHistoryTask?.cancel()
        portfolioHistoryTask = nil
        cancelHoldingPrices()
        accountRefreshGeneration &+= 1
        positionsRefreshGeneration &+= 1
        ordersRefreshGeneration &+= 1
        historyRefreshGeneration &+= 1
        await liveActivities.stop()
        pendingOrdersListRequest = nil
        pendingOrderDetailRequest = nil
        pendingSignalRequest = nil
        pendingCancellationOrderID = nil
        pendingLaunchRoute = nil
        connectionDiagnostics = nil
        clearCredentialMessage()
        portfolio.clear()
        accountStore.reset()
        resetMarketOverviewCache()
        resetMarketSearchCaches()
    }

    func testSavedConnection() async {
        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            return
        }

        let generation = nextCredentialOperationGeneration()
        await verifyManagedAccountContext(activeContext, generation: generation)
    }

    func loadAccountState(
        for environment: TradeEnvironment,
        generation: Int,
        completesBootstrap: Bool = false
    ) async {
        reloadPersistedSessionPreservingInMemory()
        guard isCurrentCredentialOperation(generation, environment: environment) else {
            completeCredentialBootstrapIfNeeded(completesBootstrap)
            return
        }
        var resolvedEnvironment = environment
        if let adopted = vicuSession.map({ selectedEnvironment($0, fallback: resolvedEnvironment) }),
           adopted != resolvedEnvironment {
            self.environment = adopted
            resolvedEnvironment = adopted
        }

        recomputeActiveAccountContext()
        if canBrowseMarkets {
            Task { @MainActor [weak self] in
                await self?.refreshBrokerConfiguration()
            }
        }

        if let activeContext = activeAccountContext {
            await hydrateCachedMarketsFromDisk()
            completeCredentialBootstrapIfNeeded(completesBootstrap)
            guard isCurrentCredentialOperation(generation, environment: resolvedEnvironment) else {
                return
            }
            await verifyManagedAccountContext(activeContext, generation: generation)
        } else {
            await liveActivities.stop()
            connectionDiagnostics = nil
            resetMarketOverviewCache()
            resetMarketSearchCaches()
            credentialsStatus = .missing
            portfolio.clear()
            if canBrowseMarkets {
                clearCredentialMessage()
                if completesBootstrap {
                    selectedTab = .markets
                }
                completeCredentialBootstrapIfNeeded(completesBootstrap)
                prewarmMarketsIfNeeded()
                return
            }
            if expiredOAuthIdentity != nil {
                setCredentialMessage(
                    L10n.VicuOAuth.reconnectRequiredError(
                        environment: resolvedEnvironment.titleText(locale: appLanguage.locale),
                        locale: appLanguage.locale
                    )
                )
            } else if vicuSession != nil {
                clearCredentialMessage()
            }
            completeCredentialBootstrapIfNeeded(completesBootstrap)
        }
    }

    func setCredentialMessage(_ message: String) {
        credentialMessage = message
        lastError = message
    }

    func clearCredentialMessage() {
        credentialMessage = nil
        lastError = nil
    }

    func credentialErrorMessage(for error: Error) -> String {
        APIErrorDisplayMessage.message(for: error, locale: appLanguage.locale)
    }

    private func completeCredentialBootstrapIfNeeded(_ shouldComplete: Bool) {
        guard shouldComplete else {
            return
        }

        isCredentialBootstrapComplete = true
    }

    func nextCredentialOperationGeneration() -> Int {
        credentialOperationGeneration += 1
        return credentialOperationGeneration
    }

    func isCurrentCredentialOperation(_ generation: Int, environment: TradeEnvironment) -> Bool {
        credentialOperationGeneration == generation && self.environment == environment
    }

    func isCurrentAccountContext(_ context: ActiveAccountContext) -> Bool {
        guard let current = activeAccountContext else {
            return false
        }
        return current.cacheScopeID == context.cacheScopeID
    }

    func verifyManagedAccountContext(_ context: ActiveAccountContext, generation: Int) async {
        guard isCurrentAccountContext(context), isCurrentCredentialOperation(generation, environment: context.environment) else {
            return
        }
        credentialsStatus = .testing(context.environment)
        clearCredentialMessage()

        let startedAt = Date()
        let endpoint = Self.connectionCheckEndpoint
        let refreshTask = Task<VicuSession?, Never> {
            guard !Task.isCancelled else { return nil }
            return try? await services.vicuAuth.fetchCurrentUser()
        }

        do {
            let account = try await services.portfolio.fetchAccount(context: context)
            let refreshedSession = await refreshTask.value

            guard isCurrentAccountContext(context), isCurrentCredentialOperation(generation, environment: context.environment) else {
                return
            }
            if let refreshedSession {
                await applyRefreshedSession(refreshedSession)
            }
            guard isCurrentAccountContext(context), isCurrentCredentialOperation(generation, environment: context.environment) else {
                return
            }
            recordConnectionDiagnostics(
                environment: context.environment,
                endpoint: endpoint,
                startedAt: startedAt,
                statusCode: 200,
                succeeded: true,
                failureMessage: nil
            )
            portfolio.applyAccount(account)
            credentialsStatus = .connected(context.environment)
            clearCredentialMessage()
            prewarmMarketsIfNeeded()
            await refresh()
        } catch where error.isRequestCancellation {
            refreshTask.cancel()
            guard isCurrentAccountContext(context), isCurrentCredentialOperation(generation, environment: context.environment) else {
                return
            }
            credentialsStatus = .untested(context.environment)
            finishPortfolioLoading()
        } catch {
            guard isCurrentCredentialOperation(generation, environment: context.environment) else {
                refreshTask.cancel()
                return
            }
            let refreshedSession = await refreshTask.value
            guard isCurrentCredentialOperation(generation, environment: context.environment),
                  vicuSession?.userID == context.ownerID,
                  activeAccountContext?.identityID == context.identityID || expiredOAuthIdentity?.id == context.identityID else {
                return
            }
            if let refreshedSession {
                let adopted = selectedEnvironment(refreshedSession, fallback: context.environment)
                await applyRefreshedSession(refreshedSession)
                if adopted != context.environment {
                    return
                }
            }
            guard isCurrentAccountContext(context), isCurrentCredentialOperation(generation, environment: context.environment) else {
                return
            }
            let message = credentialErrorMessage(for: error)
            recordConnectionDiagnostics(
                environment: context.environment,
                endpoint: endpoint,
                startedAt: startedAt,
                statusCode: apiStatusCode(from: error),
                succeeded: false,
                failureMessage: message
            )
            if error.isAuthenticationFailure {
                reloadPersistedSessionPreservingInMemory()
                recomputeActiveAccountContext()
                credentialsStatus = .failed(context.environment, message: message)
            } else {
                credentialsStatus = .untested(context.environment)
            }
            finishPortfolioLoading()
            setCredentialMessage(message)
        }
    }

    private func finishPortfolioLoading() {
        portfolio.isRefreshing = false
        portfolio.isLoadingHistory = false
    }

    static var connectionCheckEndpoint: String {
        APIPaths.VicuServer.resolvedBaseURL
            .appendingPathComponent(APIPaths.VicuServer.Trading.getAccount)
            .absoluteString
    }

    private func recordConnectionDiagnostics(
        environment: TradeEnvironment,
        endpoint: String,
        startedAt: Date,
        statusCode: Int?,
        succeeded: Bool,
        failureMessage: String?
    ) {
        let completedAt = Date()
        let latency = max(0, Int((completedAt.timeIntervalSince(startedAt) * 1_000).rounded()))
        connectionDiagnostics = ConnectionDiagnostics(
            environment: environment,
            endpoint: endpoint,
            latencyMilliseconds: latency,
            httpStatusCode: statusCode,
            checkedAt: completedAt,
            succeeded: succeeded,
            failureMessage: failureMessage
        )
    }

    private func apiStatusCode(from error: Error) -> Int? {
        if let apiError = error as? APIClientError {
            return apiError.statusCode
        }
        if let serverError = error as? VicuServerError {
            return serverError.statusCode
        }
        return nil
    }
}
