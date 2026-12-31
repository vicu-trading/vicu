import Foundation

extension AppModel {
    func refresh() async {
        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            connectionDiagnostics = nil
            portfolio.clear()
            return
        }

        let portfolioService = services.portfolio
        let ordersService = services.orders
        let intraday = services.brokers.isEnabled(.intradayPortfolioHistory, for: activeContext.brokerProvider)
        let historyRange = portfolio.historyRange.supported(intraday: intraday)
        if historyRange != portfolio.historyRange {
            portfolio.selectHistoryRange(historyRange)
        }
        let accountCreatedAt = portfolio.account?.createdAt
        let portfolioRequestStartedAt = Date()
        accountRefreshGeneration &+= 1
        positionsRefreshGeneration &+= 1
        ordersRefreshGeneration &+= 1
        historyRefreshGeneration &+= 1
        let accountGen = accountRefreshGeneration
        let positionsGen = positionsRefreshGeneration
        let ordersGen = ordersRefreshGeneration
        ordersChangedDuringRefresh = []
        let historyGen = historyRefreshGeneration
        let displayLocale = appLanguage.locale
        var didReceiveValue = false
        var firstFailure: PortfolioRefreshFailure?
        var authenticationFailure: PortfolioRefreshFailure?

        portfolio.prepareForRefresh()
        defer {
            if ordersGen == ordersRefreshGeneration {
                ordersChangedDuringRefresh = nil
            }
            if isCurrentAccountContext(activeContext) {
                portfolio.isRefreshing = false
                if portfolioHistoryTask == nil {
                    portfolio.isLoadingHistory = false
                }
            }
        }

        await withTaskGroup(of: PortfolioRefreshResult.self) { group in
            group.addTask {
                do {
                    return .account(try await portfolioService.fetchAccount(context: activeContext))
                } catch {
                    return .failure(.init(segment: .account, error: error))
                }
            }

            group.addTask {
                do {
                    return .portfolio(try await portfolioService.fetchPortfolio(context: activeContext))
                } catch {
                    return .failure(.init(segment: .positions, error: error))
                }
            }

            group.addTask {
                do {
                    return .orders(try await ordersService.fetchRecentOrders(context: activeContext))
                } catch {
                    return .failure(.init(segment: .orders, error: error))
                }
            }

            group.addTask {
                do {
                    return .history(
                        range: historyRange,
                        try await portfolioService.fetchPortfolioHistory(
                            range: historyRange,
                            accountCreatedAt: accountCreatedAt,
                            context: activeContext
                        )
                    )
                } catch let serverError as VicuServerError where serverError.isUnimplemented {
                    return .history(range: historyRange, [])
                } catch {
                    return .failure(.init(
                        segment: .history,
                        error: error,
                        displayMessage: APIErrorDisplayMessage.message(for: error, locale: displayLocale)
                    ))
                }
            }

            for await result in group {
                guard isCurrentAccountContext(activeContext) else {
                    group.cancelAll()
                    return
                }

                switch result {
                case .account(let account):
                    guard accountGen == accountRefreshGeneration else { continue }
                    portfolio.applyAccount(account, fetchedAt: portfolioRequestStartedAt)
                    credentialsStatus = .connected(activeContext.environment)
                    lastError = nil
                    didReceiveValue = true
                case .portfolio(let corePortfolio):
                    guard positionsGen == positionsRefreshGeneration else { continue }
                    if let remotePrecision = corePortfolio.account.precision {
                        applyBrokerPrecision(
                            remotePrecision,
                            for: corePortfolio.account.provider ?? activeContext.brokerProvider
                        )
                    }
                    portfolio.applyPositions(corePortfolio.holdings, fetchedAt: portfolioRequestStartedAt)
                    accountStore.apply(
                        corePortfolio.account,
                        identityID: activeContext.identityID,
                        requestedAt: portfolioRequestStartedAt
                    )
                    didReceiveValue = true
                case .orders(let orders):
                    guard ordersGen == ordersRefreshGeneration else { continue }
                    let changedIDs = ordersChangedDuringRefresh ?? []
                    ordersChangedDuringRefresh = nil
                    portfolio.applyOrders(orders, preserving: changedIDs)
                    didReceiveValue = true
                case .history(let range, let history):
                    guard historyGen == historyRefreshGeneration else { continue }
                    portfolio.applyHistory(history, for: range)
                    didReceiveValue = true
                case .failure(let failure):
                    guard !failure.isCancellation else {
                        continue
                    }

                    if failure.segment == .history, let displayMessage = failure.displayMessage {
                        portfolio.markHistoryFailed(
                            historyRange,
                            message: displayMessage,
                            isServerError: failure.isServerError
                        )
                    }
                    firstFailure = firstFailure ?? failure
                    if failure.isAuthenticationFailure {
                        authenticationFailure = failure
                    }
                }
            }
        }

        guard isCurrentAccountContext(activeContext) else {
            return
        }

        if let authenticationFailure {
            applyPortfolioRefreshFailure(authenticationFailure, context: activeContext)
        } else if didReceiveValue {
            credentialsStatus = .connected(activeContext.environment)
            lastError = nil
            Task { await watchlistsStore.load(app: self) }
        } else if let firstFailure {
            applyPortfolioRefreshFailure(firstFailure, context: activeContext)
        }

        await liveActivities.start()
        await liveActivities.portfolioDidRefresh()
    }

    func refreshPositions() async throws {
        guard let activeContext = activeAccountContext else {
            credentialsStatus = .missing
            connectionDiagnostics = nil
            portfolio.clear()
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        portfolio.isRefreshing = true
        defer {
            if isCurrentAccountContext(activeContext) { portfolio.isRefreshing = false }
        }

        let portfolioRequestStartedAt = Date()
        accountRefreshGeneration &+= 1
        positionsRefreshGeneration &+= 1
        let accountGen = accountRefreshGeneration
        let positionsGen = positionsRefreshGeneration

        do {
            async let accountRequest = services.portfolio.fetchAccount(context: activeContext)
            async let portfolioRequest = services.portfolio.fetchPortfolio(context: activeContext)
            let (account, corePortfolio) = try await (accountRequest, portfolioRequest)
            guard isCurrentAccountContext(activeContext) else {
                return
            }

            if accountGen == accountRefreshGeneration {
                portfolio.applyAccount(account, fetchedAt: portfolioRequestStartedAt)
            }
            if positionsGen == positionsRefreshGeneration {
                portfolio.applyPositions(corePortfolio.holdings, fetchedAt: portfolioRequestStartedAt)
                accountStore.apply(
                    corePortfolio.account,
                    identityID: activeContext.identityID,
                    requestedAt: portfolioRequestStartedAt
                )
            }
            credentialsStatus = .connected(activeContext.environment)
            lastError = nil
        } catch where error.isRequestCancellation {
            throw error
        } catch {
            guard isCurrentAccountContext(activeContext) else {
                return
            }

            if error.isAuthenticationFailure {
                credentialsStatus = .failed(activeContext.environment, message: error.localizedDescription)
            } else if !credentialsStatus.isConnected {
                credentialsStatus = .connected(activeContext.environment)
            }
            lastError = error.localizedDescription
            throw error
        }
    }

    var availablePortfolioHistoryRanges: [PortfolioHistoryRange] {
        guard let activeContext = activeAccountContext else {
            return PortfolioHistoryRange.allCases
        }
        return PortfolioHistoryRange.supported(
            intraday: services.brokers.isEnabled(.intradayPortfolioHistory, for: activeContext.brokerProvider)
        )
    }

    var isDailyPortfolioHistory: Bool {
        guard let activeContext = activeAccountContext else {
            return false
        }
        return !services.brokers.isEnabled(.intradayPortfolioHistory, for: activeContext.brokerProvider)
    }

    func selectPortfolioHistoryRange(_ range: PortfolioHistoryRange) async {
        guard portfolio.historyRange != range,
              availablePortfolioHistoryRanges.contains(range) else {
            return
        }

        portfolioHistoryTask?.cancel()
        portfolioHistoryTask = nil
        portfolio.selectHistoryRange(range)

        if portfolio.isHistoryFresh(for: range) {
            portfolio.isLoadingHistory = false
            return
        }

        await refreshPortfolioHistory(for: range, forceRefresh: false)
    }

    func refreshPortfolioHistory(
        for targetRange: PortfolioHistoryRange? = nil,
        forceRefresh: Bool = true,
        isUserInitiated: Bool = false
    ) async {
        guard let activeContext = activeAccountContext else {
            portfolio.history = []
            portfolio.historyLoadedRange = nil
            portfolio.hasLoadedHistory = false
            portfolio.isLoadingHistory = false
            return
        }

        let intraday = services.brokers.isEnabled(.intradayPortfolioHistory, for: activeContext.brokerProvider)
        let requestedRange = (targetRange ?? portfolio.historyRange).supported(intraday: intraday)
        if (targetRange == nil || targetRange == portfolio.historyRange),
           requestedRange != portfolio.historyRange {
            portfolio.selectHistoryRange(requestedRange)
        }

        if !forceRefresh, portfolio.isHistoryFresh(for: requestedRange) {
            if portfolio.historyRange == requestedRange {
                portfolio.selectHistoryRange(requestedRange)
                portfolio.isLoadingHistory = false
            }
            return
        }

        portfolioHistoryTask?.cancel()

        let hasCachedSeriesForRange = portfolio.historyByRange[requestedRange] != nil
        if portfolio.historyRange == requestedRange {
            portfolio.isLoadingHistory = !hasCachedSeriesForRange
        }

        let accountCreatedAt = portfolio.account?.createdAt
        let portfolioService = services.portfolio

        let task = Task { @MainActor [weak self] in
            guard let self else { return }

            do {
                let history = try await portfolioService.fetchPortfolioHistory(
                    range: requestedRange,
                    accountCreatedAt: accountCreatedAt,
                    context: activeContext
                )
                guard !Task.isCancelled,
                      self.isCurrentAccountContext(activeContext) else {
                    return
                }

                self.portfolio.applyHistory(history, for: requestedRange)
                if self.portfolio.historyRange == requestedRange {
                    self.portfolio.isLoadingHistory = false
                }
                self.lastError = nil
            } catch where error.isRequestCancellation {
                return
            } catch let serverError as VicuServerError where serverError.isUnimplemented {
                guard !Task.isCancelled,
                      self.isCurrentAccountContext(activeContext) else {
                    return
                }
                self.portfolio.applyHistory([], for: requestedRange)
                if self.portfolio.historyRange == requestedRange {
                    self.portfolio.isLoadingHistory = false
                }
                self.lastError = nil
            } catch {
                guard !Task.isCancelled,
                      self.isCurrentAccountContext(activeContext) else {
                    return
                }

                self.portfolio.markHistoryFailed(
                    requestedRange,
                    message: APIErrorDisplayMessage.message(for: error, locale: self.appLanguage.locale),
                    isServerError: error.isServerError,
                    forceNotice: isUserInitiated
                )
                if self.portfolio.historyRange == requestedRange {
                    if !hasCachedSeriesForRange {
                        self.portfolio.history = []
                        self.portfolio.historyLoadedRange = requestedRange
                    }
                    self.portfolio.isLoadingHistory = false
                }
                self.lastError = error.localizedDescription
            }
        }

        portfolioHistoryTask = task
        await task.value
        if portfolioHistoryTask == task {
            portfolioHistoryTask = nil
        }
    }

    func analyzePortfolioIntelligence() async -> PortfolioIntelligenceSnapshot {
        await services.intelligence.analyze(
            portfolio: portfolio,
            environment: environment,
            locale: appLanguage.locale
        )
    }

    func fetchAccountDetails() async throws -> AlpacaAccount {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let requestStartedAt = Date()
        let accountGen = accountRefreshGeneration &+ 1
        accountRefreshGeneration = accountGen
        let account = try await services.home.fetchAccount(context: activeContext)
        guard isCurrentAccountContext(activeContext) else { throw CancellationError() }
        if accountGen == accountRefreshGeneration {
            portfolio.applyAccount(account, fetchedAt: requestStartedAt)
        }
        return account
    }

    func fetchAccountActivities(pageSize: Int = 100, pageToken: String? = nil) async throws -> AlpacaAccountActivitiesPage {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        return try await services.home.fetchAccountActivities(
            pageSize: pageSize,
            pageToken: pageToken,
            context: activeContext
        )
    }

    func fetchOrderDetail(orderID: String) async throws -> AlpacaOrder {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let fetched = try await services.orders.fetchOrder(id: orderID, nested: true, context: activeContext)
        guard isCurrentAccountContext(activeContext) else { throw CancellationError() }
        let order = portfolio.reconcileReplacement(fetched)
        mergePortfolioOrder(order)
        return order
    }

    func cachedSymbolOrders(for symbol: String, after: Date? = nil) -> [AlpacaOrder]? {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else { return nil }
        let afterDayKey = after.map { String(Int($0.timeIntervalSince1970 / 86_400)) } ?? "all"
        let cacheKey = "\(normalizedSymbol)|\(afterDayKey)"
        guard let cached = symbolOrdersCache[cacheKey],
              Date().timeIntervalSince(cached.cachedAt) < symbolOrdersCacheTTL else {
            return nil
        }
        return mergedWithPortfolioOrders(cached.value, symbol: normalizedSymbol)
    }

    func cachedSymbolOrders(symbol: String) -> [AlpacaOrder] {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else {
            return []
        }
        let prefix = "\(normalizedSymbol)|"
        var newestEntry: TimedCacheEntry<[AlpacaOrder]>?
        for (key, entry) in symbolOrdersCache where key == normalizedSymbol || key.hasPrefix(prefix) {
            if let current = newestEntry {
                if entry.cachedAt > current.cachedAt {
                    newestEntry = entry
                }
            } else {
                newestEntry = entry
            }
        }
        let cached = newestEntry?.value ?? []
        return mergedWithPortfolioOrders(cached, symbol: normalizedSymbol)
    }

    func fetchOpenOrders() async throws -> [AlpacaOrder] {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }
        let orders = try await services.orders.fetchOpenOrders(context: activeContext)
        guard isCurrentAccountContext(activeContext) else { throw CancellationError() }
        return orders
    }

    func fetchSymbolOrders(
        symbol: String,
        after: Date? = nil,
        forceRefresh: Bool = false
    ) async throws -> [AlpacaOrder] {
        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else {
            return []
        }

        let afterDayKey = after.map { String(Int($0.timeIntervalSince1970 / 86_400)) } ?? "all"
        let cacheKey = "\(normalizedSymbol)|\(afterDayKey)"
        let now = Date()
        if !forceRefresh,
           let cached = symbolOrdersCache[cacheKey],
           now.timeIntervalSince(cached.cachedAt) < symbolOrdersCacheTTL {
            return mergedWithPortfolioOrders(cached.value, symbol: normalizedSymbol)
        }

        let fetched = try await services.orders.fetchSymbolOrders(
            symbol: normalizedSymbol,
            after: after,
            limit: AppModel.symbolOrdersFetchLimit,
            context: activeContext
        )
        guard isCurrentAccountContext(activeContext) else {
            return []
        }

        symbolOrdersCache[cacheKey] = TimedCacheEntry(value: fetched, cachedAt: Date())
        return mergedWithPortfolioOrders(fetched, symbol: normalizedSymbol)
    }

    private func mergedWithPortfolioOrders(_ fetched: [AlpacaOrder], symbol normalizedSymbol: String) -> [AlpacaOrder] {
        var ordersByID: [String: AlpacaOrder] = [:]
        ordersByID.reserveCapacity(fetched.count + 8)
        for order in fetched {
            ordersByID[order.id] = order
        }
        for order in portfolio.orders where order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == normalizedSymbol {
            ordersByID[order.id] = order
        }
        return Array(ordersByID.values)
    }

    func cancelOrder(_ order: AlpacaOrder) async throws {
        guard order.supportsCancellation else {
            throw APIClientError.underlying(L10n.Orders.actionNotCancelable(locale: appLanguage.locale))
        }

        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        try await refreshingAfterUncertainWrite(.change) {
            try await services.orders.cancelOrder(id: order.id, context: activeContext)
        }
        guard isCurrentAccountContext(activeContext) else { return }
        lastError = nil
        await refresh()
        if isCurrentAccountContext(activeContext),
           let latest = portfolio.orders.first(where: { $0.id == order.id }),
           latest.status != order.status {
            AppFeedback.shared.order(identityID: activeContext.identityID, id: latest.id, status: latest.status)
        }
    }

    @discardableResult
    func closePosition(_ position: Holding, clientOrderID: String) async throws -> AlpacaOrder {
        let symbolOrAssetID = closePositionIdentifier(for: position)
        guard position.isClosable, !symbolOrAssetID.isEmpty else {
            throw APIClientError.underlying(L10n.PositionDetail.closeUnavailable(locale: appLanguage.locale))
        }

        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let limits: PositionCloseLimits?
        if isBrokerFeatureEnabled(.guardedPositionClose) {
            if let qty = position.signedQuantity, qty.isFractional, abs(qty) > 1 {
                throw APIClientError.underlying(L10n.Trade.fractionalAboveOneShare(locale: appLanguage.locale))
            }
            guard let key = position.positionKey, !key.isEmpty,
                  let qty = position.signedQuantity, qty != 0 else {
                throw APIClientError.underlying(L10n.PositionDetail.closeUnavailable(locale: appLanguage.locale))
            }
            limits = PositionCloseLimits(
                expectedSide: position.isShort ? "short" : "long",
                maxQty: NSDecimalNumber(decimal: abs(qty)).stringValue,
                positionKey: key
            )
        } else {
            limits = nil
        }

        let order = try await refreshingAfterUncertainWrite(.submission) {
            try await services.portfolio.closeOpenPosition(
                symbolOrAssetID: symbolOrAssetID,
                clientOrderID: clientOrderID,
                limits: limits,
                context: activeContext
            )
        }
        guard isCurrentAccountContext(activeContext) else { return order }
        AppFeedback.shared.order(identityID: activeContext.identityID, id: order.id, status: order.status, submission: true)
        mergePortfolioOrder(order)
        await liveActivities.orderDidChange(order)
        if order.rejectedAtSubmission {
            throw BrokerError.brokerRejected(message: L10n.string("trade.submission.rejected", locale: appLanguage.locale))
        }
        lastError = nil

        Task { @MainActor [weak self] in
            await self?.refresh()
        }

        return order
    }

    @discardableResult
    func replaceOrder(_ order: AlpacaOrder, request: AlpacaReplaceOrderRequest) async throws -> AlpacaOrder {
        guard order.supportsPriceReplacement else {
            throw APIClientError.underlying(L10n.Orders.actionNotReplaceable(locale: appLanguage.locale))
        }

        let hasMutation = [
            request.qty,
            request.time_in_force,
            request.limit_price,
            request.stop_price,
            request.trail
        ].contains { value in
            !(value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        guard hasMutation else {
            throw APIClientError.underlying(L10n.Orders.noChanges(locale: appLanguage.locale))
        }

        guard let activeContext = activeAccountContext else {
            throw APIClientError.underlying(L10n.Credentials.accountRequired(locale: appLanguage.locale))
        }

        let replacedOrder = try await refreshingAfterUncertainWrite(.change) {
            try await services.orders.replaceOrder(
                id: order.id,
                request: request,
                context: activeContext
            )
        }
        guard isCurrentAccountContext(activeContext) else { return replacedOrder }
        announceReplacement(of: order, with: replacedOrder, request: request, identityID: activeContext.identityID)
        if replacedOrder.normalizedStatus == "pending_replace", isBrokerFeatureEnabled(.replacementReadback) {
            portfolio.pendingReplacements[replacedOrder.id] = PendingOrderReplacement(request: request)
        }
        replacePortfolioOrder(oldID: order.id, with: replacedOrder)
        await liveActivities.orderDidChange(replacedOrder)
        lastError = nil
        return replacedOrder
    }

    private func announceReplacement(
        of order: AlpacaOrder,
        with replacement: AlpacaOrder,
        request: AlpacaReplaceOrderRequest,
        identityID: String
    ) {
        let feedback = AppFeedback.shared
        guard OrderFeedbackPolicy.event(status: replacement.status) == nil else {
            feedback.order(identityID: identityID, id: replacement.id, status: replacement.status)
            return
        }
        if replacement.id == order.id {
            feedback.orderAmended(identityID: identityID, replacement: replacement, request: request)
        } else if replacement.replaces == order.id, replacement.status == "new" {
            feedback.order(identityID: identityID, id: order.id, status: "replaced")
        }
    }

    func submit(_ draft: OrderDraft, clientOrderID: String?, confirmedEnvironment: TradeEnvironment) async -> TradeSubmitResult {
        guard let activeContext = activeAccountContext else {
            let message = L10n.Trade.addCredentialsBeforeOrder(locale: appLanguage.locale)
            lastError = message
            return .failure(message)
        }

        guard environment == confirmedEnvironment, activeContext.environment == confirmedEnvironment else {
            AppFeedback.play(.warning)
            let message = L10n.string("trade.confirm.environment_changed", locale: appLanguage.locale)
            lastError = message
            return .failure(message)
        }

        if isBrokerFeatureEnabled(.guardedPositionClose), draft.positionIntent?.isClosing == true,
           draft.positionKey?.isEmpty != false {
            return .failure(L10n.PositionDetail.closeUnavailable(locale: appLanguage.locale))
        }
        do {
            let submittedOrder = try await refreshingAfterUncertainWrite(.submission) {
                try await services.trade.submitOrder(
                    draft,
                    clientOrderID: clientOrderID,
                    context: activeContext
                )
            }
            guard isCurrentAccountContext(activeContext) else {
                return submittedOrder.rejectedAtSubmission
                    ? .rejected(L10n.string("trade.submission.rejected", locale: appLanguage.locale))
                    : .success(submittedOrder)
            }
            AppFeedback.shared.order(
                identityID: activeContext.identityID, id: submittedOrder.id,
                status: submittedOrder.status, submission: true
            )
            mergePortfolioOrder(submittedOrder)
            await liveActivities.orderDidChange(submittedOrder)
            if submittedOrder.rejectedAtSubmission {
                let message = L10n.string("trade.submission.rejected", locale: appLanguage.locale)
                if isCurrentAccountContext(activeContext) { lastError = message }
                return .rejected(message)
            }
            let appNotifier = services.appNotifier
            let notificationLocale = appLanguage.locale
            let notificationPreferencesSnapshot = notificationPreferences
            Task {
                await appNotifier.notify(
                    orderSubmitted: submittedOrder,
                    locale: notificationLocale,
                    preferences: notificationPreferencesSnapshot,
                    identityID: activeContext.identityID
                )
            }
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
            lastError = nil
            return .success(submittedOrder)
        } catch {
            let message = localizedErrorDescription(error, locale: appLanguage.locale)
            if isCurrentAccountContext(activeContext) { lastError = message }
            if error.isWriteOutcomeUnknown {
                return .uncertain(L10n.VicuOAuth.outcomeUnknownError(locale: appLanguage.locale))
            }
            if case .brokerRejected? = error as? BrokerError, isBrokerFeatureEnabled(.idempotentSubmission) {
                return .rejected(message)
            }
            return .failure(message)
        }
    }

    private func refreshingAfterUncertainWrite<T: Sendable>(
        _ request: OrderFeedbackPolicy.Request,
        _ operation: () async throws -> T
    ) async throws -> T {
        let context = activeAccountContext
        do {
            return try await operation()
        } catch {
            if context == activeAccountContext, let event = OrderFeedbackPolicy.failure(error, of: request) {
                AppFeedback.play(event)
            }
            if let context, isCurrentAccountContext(context), error.isWriteOutcomeUnknown {
                Task { @MainActor [weak self] in
                    guard self?.isCurrentAccountContext(context) == true else { return }
                    await self?.refresh()
                }
            }
            throw error
        }
    }

    private func localizedErrorDescription(_ error: Error, locale: Locale) -> String {
        if let orderError = error as? OrderDraftError {
            return orderError.errorDescription(locale: locale)
        }
        return APIErrorDisplayMessage.message(for: error, locale: locale)
    }

    private func mergePortfolioOrder(_ order: AlpacaOrder) {
        ordersChangedDuringRefresh?.insert(order.id)
        if let index = portfolio.orders.firstIndex(where: { $0.id == order.id }) {
            portfolio.orders[index] = order
        } else {
            portfolio.orders.insert(order, at: 0)
        }
        let normalizedSymbol = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalizedSymbol.isEmpty {
            symbolOrdersCache = symbolOrdersCache.filter { !$0.key.hasPrefix("\(normalizedSymbol)|") }
        }
        portfolio.hasLoadedOrders = true
    }

    private func replacePortfolioOrder(oldID: String, with order: AlpacaOrder) {
        if oldID != order.id {
            removePortfolioOrder(id: oldID)
        }
        mergePortfolioOrder(order)
    }

    private func closePositionIdentifier(for position: Holding) -> String {
        let normalizedSymbol = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalizedSymbol.isEmpty {
            return normalizedSymbol
        }

        return position.assetID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func removePortfolioOrder(id: String) {
        ordersChangedDuringRefresh?.insert(id)
        portfolio.pendingReplacements.removeValue(forKey: id)
        portfolio.orders.removeAll { $0.id == id }
        portfolio.hasLoadedOrders = true
    }

    private func applyPortfolioRefreshFailure(
        _ failure: PortfolioRefreshFailure,
        context: ActiveAccountContext
    ) {
        if failure.isAuthenticationFailure {
            credentialsStatus = .failed(context.environment, message: failure.message)
        } else if !credentialsStatus.isConnected {
            credentialsStatus = .connected(context.environment)
        }

        lastError = failure.message
    }
}

private enum PortfolioRefreshSegment: Sendable {
    case account
    case positions
    case orders
    case history
}

private struct PortfolioRefreshFailure: Sendable {
    let segment: PortfolioRefreshSegment
    let message: String
    let isAuthenticationFailure: Bool
    let isCancellation: Bool
    let displayMessage: String?
    let isServerError: Bool

    init(segment: PortfolioRefreshSegment, error: Error, displayMessage: String? = nil) {
        self.segment = segment
        self.displayMessage = displayMessage
        isServerError = error.isServerError
        message = error.localizedDescription
        isAuthenticationFailure = error.isAuthenticationFailure
        isCancellation = error.isRequestCancellation
    }
}

private enum PortfolioRefreshResult: Sendable {
    case account(AlpacaAccount)
    case portfolio(BrokeragePortfolio)
    case orders([AlpacaOrder])
    case history(range: PortfolioHistoryRange, [PortfolioHistoryPoint])
    case failure(PortfolioRefreshFailure)
}

private extension Error {
    var isServerError: Bool {
        if let statusCode = (self as? APIClientError)?.statusCode {
            return (500...599).contains(statusCode)
        }
        if let statusCode = (self as? VicuServerError)?.statusCode {
            return (500...599).contains(statusCode)
        }
        return false
    }
}
