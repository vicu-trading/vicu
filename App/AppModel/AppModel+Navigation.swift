import Foundation

struct OrderDetailNavigationRequest: Equatable, Hashable, Identifiable, Sendable {
    let id = UUID()
    let orderID: String
    let symbol: String?

    init(orderID: String, symbol: String? = nil) {
        self.orderID = orderID.trimmingCharacters(in: .whitespacesAndNewlines)

        let normalizedSymbol = symbol?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if let normalizedSymbol, !normalizedSymbol.isEmpty {
            self.symbol = normalizedSymbol
        } else {
            self.symbol = nil
        }
    }
}

struct SignalNavigationRequest: Hashable, Identifiable, Sendable {
    let id = UUID()
    let symbol: String?
    let horizon: SignalHorizon
}

enum PendingLaunchRoute {
    case deepLink(URL)
    case notification(AppNotificationRoute)
}

extension AppModel {
    func openPendingLaunchRoute() {
        guard let route = pendingLaunchRoute else { return }
        pendingLaunchRoute = nil
        switch route {
        case .deepLink(let url): handleDeepLink(url)
        case .notification(let route): handleNotificationRoute(route)
        }
    }

    func openOrdersList(symbol: String, reason: OrdersListRequestReason) {
        guard requireBrokerAccount() else {
            return
        }
        let normalizedSymbol = normalizedMarketSymbol(symbol)
        guard !normalizedSymbol.isEmpty else {
            return
        }

        pendingOrdersListRequest = OrdersListRequest(symbol: normalizedSymbol, reason: reason)
        selectedTab = .orders
    }

    func openOrderDetail(orderID: String, symbol: String? = nil) {
        guard requireBrokerAccount() else {
            return
        }
        let request = OrderDetailNavigationRequest(orderID: orderID, symbol: symbol)
        guard !request.orderID.isEmpty else {
            return
        }

        pendingOrderDetailRequest = request
        selectedTab = .orders
    }

    func openSignals(symbol: String?, horizon: SignalHorizon) {
        guard canBrowseMarkets, vicuSession?.ready == true else { return }
        let normalized: String?
        if let symbol {
            let value = normalizedMarketSymbol(symbol)
            guard !value.isEmpty else { return }
            normalized = value
        } else {
            normalized = nil
        }
        dismissNonAuthModalSheets()
        pendingSignalRequest = SignalNavigationRequest(symbol: normalized, horizon: horizon)
        selectedTab = .markets
    }

    func consumeSignalRequest(_ request: SignalNavigationRequest) {
        guard pendingSignalRequest?.id == request.id else { return }
        pendingSignalRequest = nil
    }

    func consumeOrdersListRequest(_ request: OrdersListRequest) {
        guard pendingOrdersListRequest?.id == request.id else {
            return
        }

        pendingOrdersListRequest = nil
    }

    func consumeOrderDetailRequest(_ request: OrderDetailNavigationRequest) {
        guard pendingOrderDetailRequest?.id == request.id else {
            return
        }

        pendingOrderDetailRequest = nil
    }

    private func isRecognizedEmailAuthURL(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "vicu.trading" else {
            return false
        }
        let path = parts.percentEncodedPath
        return path == "/auth/email" || path == "/auth/email/" || path.hasPrefix("/auth/email/")
    }

    private func dismissNonAuthModalSheets() {
        showsBrokerManager = false
        dismissBrokerConnectSheet()
        dismissOAuthReconnectSheet()
        dismissPaperAccountConnectedPrompt()
    }

    @discardableResult
    func handleDeepLink(_ url: URL) -> Bool {
        if let link = EmailSignInLink(url) {
            guard !isOAuthAuthorizing, !isStartingGuestSession else { return true }
            dismissNonAuthModalSheets()
            guard currentEmailChallenge?.id == link.challengeID else {
                pendingEmailLink = nil
                showInvalidEmailLink = true
                return true
            }
            showInvalidEmailLink = false
            pendingEmailLinkNonce = UUID()
            pendingEmailLink = link
            if accessSheet == nil && vicuSession?.requiresActivation != true {
                accessSheet = vicuSession?.ready == true ? .linkEmail : .email
            }
            return true
        }
        if isRecognizedEmailAuthURL(url) {
            guard !isOAuthAuthorizing, !isStartingGuestSession else { return true }
            dismissNonAuthModalSheets()
            pendingEmailLink = nil
            showInvalidEmailLink = true
            return true
        }
        guard let destination = VicuDeepLink.destination(for: url) else {
            return false
        }
        guard isCredentialBootstrapComplete else {
            pendingLaunchRoute = .deepLink(url)
            return true
        }

        switch destination {
        case .orderDetail(let orderID, let symbol, let armsCancellation):
            guard requireBrokerAccount() else {
                return true
            }
            let cachedOrder = portfolio.orders.first { $0.id == orderID }
            if armsCancellation, cachedOrder?.supportsCancellation != false {
                pendingCancellationOrderID = orderID
                selectedTab = .orders
            } else {
                pendingCancellationOrderID = nil
                openOrderDetail(orderID: orderID, symbol: symbol)
            }
        case .theme(let slug):
            if !isOAuthAuthorizing {
                dismissNonAuthModalSheets()
            }
            selectedTab = .markets
            pendingThemeSlug = slug
        }

        return true
    }

    func handleNotificationRoute(_ route: AppNotificationRoute) {
        guard isCredentialBootstrapComplete else {
            pendingLaunchRoute = .notification(route)
            return
        }
        switch route {
        case .orderDetail(let orderID, let symbol, let identityID):
            if let identityID, !identityID.isEmpty {
                guard let session = vicuSession,
                      session.connections.contains(where: { $0.id == identityID }) else {
                    return
                }
                if activeAccountContext?.identityID != identityID {
                    showsBrokerManager = true
                    return
                }
            }
            if !isOAuthAuthorizing {
                dismissNonAuthModalSheets()
            }
            openOrderDetail(orderID: orderID, symbol: symbol)
        case .signal(let symbol, let horizon):
            openSignals(symbol: symbol, horizon: horizon)
        case .watchlistSignals(let horizon):
            openSignals(symbol: nil, horizon: horizon)
        }
    }
}
