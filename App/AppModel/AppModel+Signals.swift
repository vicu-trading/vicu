import Foundation

struct OtherAccountHoldings: Sendable {
    let underlyings: Set<String>
    let loadedAt: Date
}

extension AppModel {
    func signalAnalysis(symbol: String) -> LiveResource<Never> {
        LiveResource(topic: .signal(symbol: symbol), realtime: services.realtime, patience: .seconds(150))
    }

    func fetchSymbolSignals(symbol: String) async throws -> SymbolSignals {
        try await services.vicuSignals.fetchSymbolSignals(symbol: symbol)
    }

    func fetchBuySignals(symbols: [String], horizon: SignalHorizon) async throws -> BuySignalList {
        try await services.vicuSignals.fetchBuySignals(symbols: symbols, horizon: horizon)
    }

    func signalHint(symbol: String, signals: SymbolSignals?, livePrice: Double?) -> SignalHint? {
        guard let hint = signalHintCandidate(signals: signals, livePrice: livePrice),
              let held = heldUnderlyings,
              !held.contains(Self.holdingComparisonKey(for: symbol)) else { return nil }
        return hint
    }

    func signalHintCandidate(signals: SymbolSignals?, livePrice: Double?) -> SignalHint? {
        SignalHint.resolve(
            signals: signals,
            price: livePrice.flatMap { $0.isFinite && $0 > 0 ? Decimal(string: String($0)) : nil },
            dismissedSignalIDs: dismissedSignalHintIDs
        )
    }

    private static let otherHoldingsRefreshAge: TimeInterval = 240

    private var heldUnderlyings: Set<String>? {
        var held = Set<String>()
        for connection in (vicuSession?.connections ?? []).filter(\.oauthConnected) {
            if connection.id == activeAccountContext?.identityID {
                guard portfolio.hasLoadedPositions else { return nil }
                held.formUnion(Self.underlyings(of: portfolio.positions))
            } else {
                guard let known = otherAccountHoldings[connection.id] else { return nil }
                held.formUnion(known.underlyings)
            }
        }
        return held
    }

    func reloadOtherAccountHoldings(of identityIDs: Set<String>) async {
        let known = identityIDs.filter { otherAccountHoldings[$0] != nil }
        guard !known.isEmpty else { return }
        for id in known {
            otherAccountHoldings[id] = nil
        }
        await loadOtherAccountHoldings()
    }

    func loadOtherAccountHoldings() async {
        guard let session = vicuSession, session.ready else { return }
        let activeID = activeAccountContext?.identityID
        let contexts = session.connections.compactMap { connection -> ActiveAccountContext? in
            guard connection.id != activeID, connection.oauthConnected,
                  let environment = connection.tradeEnvironment else { return nil }
            if let known = otherAccountHoldings[connection.id],
               Date().timeIntervalSince(known.loadedAt) < Self.otherHoldingsRefreshAge { return nil }
            return connection.accountContexts(ownerID: session.userID).first { $0.environment == environment }
        }
        let portfolioService = services.portfolio
        let requestedAt = Date()
        await withTaskGroup(of: (String, [Holding]?).self) { group in
            for context in contexts {
                group.addTask { (context.identityID, try? await portfolioService.fetchPositions(context: context)) }
            }
            for await (identityID, holdings) in group {
                guard !Task.isCancelled, vicuSession?.userID == session.userID,
                      otherAccountHoldings[identityID].map({ $0.loadedAt < requestedAt }) ?? true else { continue }
                otherAccountHoldings[identityID] = holdings.map {
                    OtherAccountHoldings(underlyings: Self.underlyings(of: $0), loadedAt: requestedAt)
                }
            }
        }
    }

    private static func underlyings(of holdings: [Holding]) -> Set<String> {
        Set(holdings.compactMap { holding in
            if let rawQty = holding.quantity?.trimmingCharacters(in: .whitespacesAndNewlines),
               let qty = Decimal(string: rawQty), qty == 0 {
                return nil
            }
            let underlying = OCCOptionSymbol.underlyingSymbol(for: holding.symbol, isOption: holding.assetCategory == .option)
            return holdingComparisonKey(for: underlying)
        })
    }

    private static func holdingComparisonKey(for raw: String) -> String {
        let base = WatchlistSymbolParser.listSymbol(from: raw)
        return base.replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    func dismissSignalHint(_ hint: SignalHint) {
        dismissedSignalHintIDs = Array((dismissedSignalHintIDs + [hint.signalID]).suffix(200))
    }

    func fetchSignalIntervalChart(
        symbol: String,
        interval: SignalInterval,
        weekly: Bool,
        asOfDate: String
    ) async throws -> SignalIntervalChart {
        guard let window = SignalIntervalChartBuilder.fetchWindow(
            for: interval,
            weekly: weekly,
            asOfDate: asOfDate,
            now: Date()
        ) else {
            throw APIClientError.emptyResponse
        }
        let bars = try await services.vicuMarket.fetchDailyBars(
            symbol: symbol,
            from: window.lowerBound,
            to: window.upperBound
        )
        guard let chart = SignalIntervalChartBuilder.build(
            interval: interval,
            dailyBars: bars,
            weekly: weekly,
            asOfDate: asOfDate
        ) else {
            throw APIClientError.emptyResponse
        }
        return chart
    }
}
