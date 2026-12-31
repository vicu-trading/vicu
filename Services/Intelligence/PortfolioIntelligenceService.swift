import Foundation

protocol PortfolioIntelligenceServicing: Sendable {
    func analyze(
        portfolio: PortfolioState,
        environment: TradeEnvironment,
        locale: Locale
    ) async -> PortfolioIntelligenceSnapshot
}

struct LocalPortfolioIntelligenceService: PortfolioIntelligenceServicing {
    private static let openOrderStatuses: Set<String> = [
        "new",
        "accepted",
        "pending_new",
        "accepted_for_bidding",
        "partially_filled",
        "pending_replace",
        "pending_cancel",
        "held",
        "calculated"
    ]

    func analyze(
        portfolio: PortfolioState,
        environment: TradeEnvironment,
        locale: Locale
    ) async -> PortfolioIntelligenceSnapshot {
        await Task.detached(priority: .userInitiated) {
            self.analyzeSync(portfolio: portfolio, environment: environment, locale: locale)
        }.value
    }

    func analyzeSync(
        portfolio: PortfolioState,
        environment: TradeEnvironment,
        locale: Locale
    ) -> PortfolioIntelligenceSnapshot {
        let account = portfolio.account
        let positions = portfolio.positions.inCurrency(account?.currency ?? "USD")
        let orders = portfolio.orders
        let history = portfolio.displayedHistory(for: portfolio.historyRange)
        let currency = account?.currency ?? "USD"

        let longMV = NumberParser.double(from: account?.longMarketValue)
            ?? positions.reduce(0.0) { $0 + max(0, NumberParser.double(from: $1.marketValue) ?? 0) }
        let shortMV = abs(
            NumberParser.double(from: account?.shortMarketValue)
                ?? positions.reduce(0.0) { $0 + min(0, NumberParser.double(from: $1.marketValue) ?? 0) }
        )
        let cash = NumberParser.double(from: account?.cash) ?? 0
        let buyingPower = NumberParser.double(from: account?.buyingPower)

        let parsedPositions: [ParsedPosition] = positions.map { position in
            let parsedMarketValue = NumberParser.double(from: position.marketValue)
            let mv = parsedMarketValue ?? 0
            let absMV = abs(mv)
            let pl = NumberParser.double(from: position.unrealizedPL) ?? 0
            let plpc = NumberParser.double(from: position.unrealizedPLPC)
            let qty = NumberParser.double(from: position.quantity) ?? 0
            let currentPrice = NumberParser.double(from: position.currentPrice)
            let avgEntry = NumberParser.double(from: position.averageEntryPrice)
            return ParsedPosition(
                position: position,
                symbol: position.symbol.uppercased(),
                category: position.assetCategory,
                isPriced: parsedMarketValue != nil,
                marketValue: mv,
                absMarketValue: absMV,
                unrealizedPL: pl,
                unrealizedPLPercent: plpc,
                quantity: qty,
                currentPrice: currentPrice,
                averageEntryPrice: avgEntry
            )
        }

        let totalPositionsGross = parsedPositions.reduce(0.0) { $0 + $1.absMarketValue }
        let pricedPositions = parsedPositions.filter(\.isPriced)
        let normalizedHistory = PortfolioEquitySeriesNormalizer.normalize(
            history: history,
            account: account,
            range: portfolio.historyRange,
            isDailySeries: portfolio.isDailyHistory,
            now: portfolio.historyUpdatedAtByRange[portfolio.historyRange] ?? Date()
        )
        let netEquity = PortfolioEquitySeriesNormalizer.liveAccountEquity(from: account)
            ?? normalizedHistory.last?.equity
            ?? (longMV - shortMV + cash)

        let weightDenominator = max(totalPositionsGross, 1e-9)
        var weightsBySymbol: [String: Double] = [:]
        for item in parsedPositions {
            let weight = totalPositionsGross > 0 ? item.absMarketValue / weightDenominator : 0
            weightsBySymbol[item.symbol, default: 0] += weight
        }

        let pricesComplete = pricedPositions.count == parsedPositions.count
        let topHolding = pricesComplete ? pricedPositions.max { left, right in
            let a = weightsBySymbol[left.symbol, default: 0]
            let b = weightsBySymbol[right.symbol, default: 0]
            return a == b ? left.symbol > right.symbol : a < b
        } : nil
        let topConcentration = topHolding.flatMap { weightsBySymbol[$0.symbol] } ?? 0
        let leverageRatio = netEquity > 0 ? totalPositionsGross / netEquity : (totalPositionsGross > 0 ? .infinity : 0)
        let cashRatio = netEquity > 0 ? cash / netEquity : 0

        let maxDrawdown = computeMaxDrawdown(history: normalizedHistory)
        let rangeReturn = normalizedHistory.last?.profitLossPercent

        let plPositions = parsedPositions.filter { NumberParser.double(from: $0.position.unrealizedPL) != nil }
        let winnersCount = plPositions.filter { $0.unrealizedPL > 0 }.count
        let winRate: Double? = plPositions.isEmpty ? nil : Double(winnersCount) / Double(plPositions.count)

        let openOrders = orders.filter { order in
            guard let status = order.status?.lowercased() else { return false }
            return Self.openOrderStatuses.contains(status)
        }

        let hasAnyData = account != nil || !positions.isEmpty || !history.isEmpty

        let health = computeHealth(
            hasAnyData: hasAnyData,
            parsedPositions: parsedPositions,
            weightsBySymbol: weightsBySymbol,
            topHolding: topHolding,
            topConcentration: topConcentration,
            netEquity: netEquity,
            cash: cash,
            buyingPower: buyingPower,
            cashRatio: cashRatio,
            leverageRatio: leverageRatio,
            rangeReturn: rangeReturn,
            maxDrawdown: maxDrawdown,
            winRate: winRate
        )

        let allocation = computeAllocation(
            parsedPositions: parsedPositions,
            netEquity: netEquity,
            cash: cash,
            buyingPower: buyingPower,
            longMV: pricesComplete ? longMV : NumberParser.double(from: account?.longMarketValue),
            shortMV: pricesComplete ? shortMV : NumberParser.double(from: account?.shortMarketValue).map(abs),
            leverageRatio: leverageRatio,
            currencyCode: currency
        )

        let attribution = computeAttribution(
            parsedPositions: parsedPositions,
            weightsBySymbol: weightsBySymbol
        )

        let actions = buildActionCards(
            hasAnyData: hasAnyData,
            parsedPositions: parsedPositions,
            weightsBySymbol: weightsBySymbol,
            topHolding: topHolding,
            topConcentration: topConcentration,
            netEquity: netEquity,
            cash: cash,
            buyingPower: buyingPower,
            cashRatio: cashRatio,
            leverageRatio: leverageRatio,
            openOrders: openOrders,
            currencyCode: currency,
            locale: locale
        )

        let briefing = buildBriefing(
            hasAnyData: hasAnyData,
            health: health,
            attribution: attribution,
            openOrdersCount: openOrders.count,
            netEquity: netEquity,
            currencyCode: currency,
            locale: locale
        )

        return PortfolioIntelligenceSnapshot(
            generatedAt: Date(),
            engineMode: .localQuant,
            health: health,
            briefing: briefing,
            actions: actions,
            allocation: allocation,
            attribution: attribution,
            positionWeightsBySymbol: weightsBySymbol,
            openOrdersCount: openOrders.count
        )
    }

    private func computeMaxDrawdown(history: [NormalizedPortfolioHistoryPoint]) -> Double? {
        guard history.count >= 2 else { return nil }
        var peak = history[0].equity
        var maxDD: Double = 0

        for point in history where point.equity.isFinite {
            if point.equity > peak {
                peak = point.equity
            } else if peak > 0 {
                let dd = (peak - point.equity) / peak
                if dd > maxDD {
                    maxDD = dd
                }
            }
        }

        return maxDD > 0 ? maxDD : 0
    }

    private func computeHealth(
        hasAnyData: Bool,
        parsedPositions: [ParsedPosition],
        weightsBySymbol: [String: Double],
        topHolding: ParsedPosition?,
        topConcentration: Double,
        netEquity: Double,
        cash: Double,
        buyingPower: Double?,
        cashRatio: Double,
        leverageRatio: Double,
        rangeReturn: Double?,
        maxDrawdown: Double?,
        winRate: Double?
    ) -> PortfolioHealthAssessment {
        guard hasAnyData else {
            return PortfolioHealthAssessment(
                score: 0,
                grade: .empty,
                diversificationScore: 0,
                liquidityScore: 0,
                momentumScore: 0,
                concentrationRatio: 0,
                topHoldingSymbol: nil,
                cashRatio: 0,
                leverageRatio: 0,
                maxDrawdown: nil,
                winRate: nil
            )
        }

        let pricedPositions = parsedPositions.filter(\.isPriced)
        let diversificationScore: Int
        if pricedPositions.isEmpty {
            diversificationScore = cash > 0 ? 60 : 50
        } else {
            let hhi = weightsBySymbol.values.reduce(0.0) { $0 + $1 * $1 }
            let uniqueCategories = Set(pricedPositions.map(\.category)).count
            var score: Double
            switch pricedPositions.count {
            case 1:
                score = 28
            case 2:
                score = min(58, (1.0 - hhi) * 95.0)
            default:
                score = (1.0 - hhi) * 105.0 + Double(uniqueCategories) * 4.5
            }

            if topConcentration > 0.45 {
                score -= 14
            } else if topConcentration > 0.30 {
                score -= 6
            }
            diversificationScore = clampScore(score)
        }

        var liquidity: Double = 86
        if leverageRatio > 1.80 {
            liquidity -= 36
        } else if leverageRatio > 1.35 {
            liquidity -= 22
        } else if leverageRatio > 1.05 {
            liquidity -= 10
        }

        if cash < 0 {
            liquidity -= 12
        }
        if let buyingPower, buyingPower <= 0, netEquity > 0 {
            liquidity -= 16
        }
        if cashRatio > 0.65 && !parsedPositions.isEmpty {
            liquidity -= 8
        } else if cashRatio >= 0.08 && cashRatio <= 0.35 && leverageRatio <= 1.05 {
            liquidity += 8
        }
        let liquidityScore = clampScore(liquidity)

        var momentum: Double = 68
        if let rangeReturn {
            if rangeReturn >= 0.05 {
                momentum += 18
            } else if rangeReturn >= 0.01 {
                momentum += 10
            } else if rangeReturn <= -0.05 {
                momentum -= 20
            } else if rangeReturn <= -0.01 {
                momentum -= 10
            }
        }
        if let maxDrawdown {
            if maxDrawdown >= 0.10 {
                momentum -= 14
            } else if maxDrawdown >= 0.05 {
                momentum -= 7
            }
        }
        let plPositionsCount = parsedPositions.count { NumberParser.double(from: $0.position.unrealizedPL) != nil }
        if let winRate, plPositionsCount >= 2 {
            if winRate >= 0.65 {
                momentum += 9
            } else if winRate <= 0.35 {
                momentum -= 9
            }
        }
        let momentumScore = clampScore(momentum)

        let weightedScore = Double(diversificationScore) * 0.35
            + Double(liquidityScore) * 0.35
            + Double(momentumScore) * 0.30
        let totalScore = clampScore(weightedScore)

        let grade: PortfolioHealthGrade
        switch totalScore {
        case 80...100:
            grade = .strong
        case 60..<80:
            grade = .balanced
        case 40..<60:
            grade = .caution
        default:
            grade = .atRisk
        }

        return PortfolioHealthAssessment(
            score: totalScore,
            grade: grade,
            diversificationScore: diversificationScore,
            liquidityScore: liquidityScore,
            momentumScore: momentumScore,
            concentrationRatio: topConcentration,
            topHoldingSymbol: topHolding?.symbol,
            cashRatio: cashRatio,
            leverageRatio: leverageRatio,
            maxDrawdown: maxDrawdown,
            winRate: winRate
        )
    }

    private func computeAllocation(
        parsedPositions: [ParsedPosition],
        netEquity: Double,
        cash: Double,
        buyingPower: Double?,
        longMV: Double?,
        shortMV: Double?,
        leverageRatio: Double,
        currencyCode: String
    ) -> PortfolioAllocationBreakdown {
        var totalsByCategory: [PortfolioAllocationCategory: (value: Double, count: Int, pl: Decimal?, unpriced: Int)] = [:]
        for item in parsedPositions {
            let category = PortfolioAllocationCategory(positionCategory: item.category)
            let current = totalsByCategory[category] ?? (0, 0, 0, 0)
            totalsByCategory[category] = (
                current.value + item.absMarketValue,
                current.count + 1,
                current.pl.flatMap { total in NumberParser.decimal(from: item.position.unrealizedPL).map { total + $0 } },
                current.unpriced + (item.isPriced ? 0 : 1)
            )
        }

        if cash > 0 {
            totalsByCategory[.cash] = (cash, 0, 0, 0)
        }

        let grossTotal = totalsByCategory.values.reduce(0.0) { $0 + $1.value }
        let segments: [PortfolioAllocationSegment] = PortfolioAllocationCategory.allCases.compactMap { category in
            guard let entry = totalsByCategory[category], entry.value > 0 || entry.unpriced > 0 else {
                return nil
            }
            let weight = grossTotal > 0 ? entry.value / grossTotal : 0
            return PortfolioAllocationSegment(
                category: category,
                value: entry.value,
                weight: weight,
                count: entry.count,
                unrealizedPL: entry.pl.map { NSDecimalNumber(decimal: $0).doubleValue },
                unpricedCount: entry.unpriced
            )
        }
        .sorted { $0.value > $1.value }

        return PortfolioAllocationBreakdown(
            segments: segments,
            totalGrossValue: grossTotal,
            netEquity: netEquity,
            cashBalance: cash,
            buyingPower: buyingPower,
            longMarketValue: longMV,
            shortMarketValue: shortMV,
            leverageRatio: leverageRatio,
            currencyCode: currencyCode
        )
    }

    private func computeAttribution(
        parsedPositions: [ParsedPosition],
        weightsBySymbol: [String: Double]
    ) -> PortfolioAttributionSummary {
        let groups = Dictionary(grouping: parsedPositions, by: \.symbol)
        let items = groups.keys.sorted().compactMap { symbol -> PortfolioAttributionItem? in
            guard let group = groups[symbol], group.allSatisfy({ $0.isPriced && $0.position.unrealizedPL != nil }) else {
                return nil
            }
            return PortfolioAttributionItem(
                symbol: symbol,
                marketValue: group.reduce(0) { $0 + $1.marketValue },
                weight: weightsBySymbol[symbol] ?? 0,
                unrealizedPL: group.reduce(0) { $0 + $1.unrealizedPL },
                unrealizedPLPercent: group.count == 1 ? group.first?.unrealizedPLPercent : nil
            )
        }

        let contributors = items
            .filter { $0.unrealizedPL > 0 }
            .sorted { $0.unrealizedPL > $1.unrealizedPL }
            .prefix(3)

        let detractors = items
            .filter { $0.unrealizedPL < 0 }
            .sorted { $0.unrealizedPL < $1.unrealizedPL }
            .prefix(3)

        let profits = parsedPositions.compactMap { NumberParser.decimal(from: $0.position.unrealizedPL) }
        let totalPL = profits.count == parsedPositions.count && !profits.isEmpty ? profits.reduce(Decimal.zero, +) : nil

        return PortfolioAttributionSummary(
            topContributors: Array(contributors),
            topDetractors: Array(detractors),
            totalUnrealizedPL: totalPL
        )
    }

    private func buildActionCards(
        hasAnyData: Bool,
        parsedPositions: [ParsedPosition],
        weightsBySymbol: [String: Double],
        topHolding: ParsedPosition?,
        topConcentration: Double,
        netEquity: Double,
        cash: Double,
        buyingPower: Double?,
        cashRatio: Double,
        leverageRatio: Double,
        openOrders: [AlpacaOrder],
        currencyCode: String,
        locale: Locale
    ) -> [PortfolioAIActionCard] {
        guard hasAnyData else {
            return []
        }

        if parsedPositions.isEmpty {
            return [
                PortfolioAIActionCard(
                    id: "empty-portfolio",
                    kind: .emptyPortfolio,
                    severity: .opportunity,
                    badge: L10n.HomeAI.badgeOpportunity(locale: locale),
                    title: L10n.HomeAI.actionEmptyTitle(locale: locale),
                    detail: L10n.HomeAI.actionEmptyDetail(
                        cash: AppFormatter.compactMoney(cash, currencyCode: currencyCode),
                        locale: locale
                    ),
                    metricLabel: AppFormatter.compactMoney(buyingPower, currencyCode: currencyCode),
                    ctaTitle: L10n.HomeAI.ctaAskCopilot(locale: locale),
                    destination: .assistant
                )
            ]
        }

        var cards: [PortfolioAIActionCard] = []

        let lowBuyingPower = buyingPower.map { $0 <= max(netEquity * 0.05, 100) } ?? false
        let noBuyingPower = buyingPower.map { $0 <= 0 } ?? false
        if leverageRatio > 1.30 || (cash < 0 && lowBuyingPower) {
            let leverageText = Self.leverageText(leverageRatio)
            cards.append(
                PortfolioAIActionCard(
                    id: "margin-pressure",
                    kind: .marginPressure,
                    severity: leverageRatio > 1.75 || noBuyingPower ? .critical : .attention,
                    badge: L10n.HomeAI.badgeRisk(locale: locale),
                    title: L10n.HomeAI.actionMarginTitle(locale: locale),
                    detail: L10n.HomeAI.actionMarginDetail(
                        leverage: leverageText,
                        buyingPower: AppFormatter.compactMoney(buyingPower, currencyCode: currencyCode),
                        locale: locale
                    ),
                    metricLabel: leverageText,
                    ctaTitle: L10n.HomeAI.ctaReviewMargin(locale: locale),
                    destination: .account
                )
            )
        }

        let pricedPositions = parsedPositions.filter(\.isPriced)
        if let topHolding, (topConcentration >= 0.30 && pricedPositions.count >= 2) || (pricedPositions.count == 1 && topConcentration > 0) {
            let pctText = AppFormatter.percent(topConcentration, fractionLength: 1)
            let detail = rebalanceDetail(
                position: topHolding.position,
                positions: pricedPositions,
                weight: topConcentration,
                currencyCode: currencyCode,
                locale: locale
            )
            let severity: PortfolioActionSeverity = topConcentration >= 0.45 ? .critical : .attention
            cards.append(
                PortfolioAIActionCard(
                    id: "concentration-\(topHolding.symbol)",
                    kind: .concentrationRisk,
                    severity: severity,
                    badge: L10n.HomeAI.badgeRebalance(locale: locale),
                    title: L10n.HomeAI.actionConcentrationTitle(symbol: topHolding.symbol, locale: locale),
                    detail: detail,
                    metricLabel: pctText,
                    ctaTitle: L10n.HomeAI.ctaInspectSymbol(symbol: topHolding.symbol, locale: locale),
                    destination: .position(symbol: topHolding.symbol)
                )
            )
        }

        if let topWinner = parsedPositions
            .filter({ ($0.unrealizedPLPercent ?? 0) >= 0.15 && $0.unrealizedPL > 0 })
            .sorted(by: { ($0.unrealizedPLPercent ?? 0) > ($1.unrealizedPLPercent ?? 0) })
            .first {
            let gainPct = AppFormatter.signedPercent(topWinner.unrealizedPLPercent, fractionLength: 1)
            cards.append(
                PortfolioAIActionCard(
                    id: "take-profit-\(topWinner.symbol)",
                    kind: .takeProfit,
                    severity: .opportunity,
                    badge: L10n.HomeAI.badgeOpportunity(locale: locale),
                    title: L10n.HomeAI.actionTakeProfitTitle(symbol: topWinner.symbol, locale: locale),
                    detail: L10n.HomeAI.actionTakeProfitDetail(
                        symbol: topWinner.symbol,
                        gainPercent: gainPct,
                        gainAmount: AppFormatter.signedCompactMoney(topWinner.unrealizedPL, currencyCode: currencyCode),
                        locale: locale
                    ),
                    metricLabel: gainPct,
                    ctaTitle: L10n.HomeAI.ctaTrimPosition(symbol: topWinner.symbol, locale: locale),
                    destination: topWinner.position.trimDestination
                )
            )
        }

        if let topLoser = parsedPositions
            .filter({ ($0.unrealizedPLPercent ?? 0) <= -0.08 && $0.unrealizedPL < 0 })
            .sorted(by: { ($0.unrealizedPLPercent ?? 0) < ($1.unrealizedPLPercent ?? 0) })
            .first {
            let lossPct = AppFormatter.signedPercent(topLoser.unrealizedPLPercent, fractionLength: 1)
            cards.append(
                PortfolioAIActionCard(
                    id: "loss-review-\(topLoser.symbol)",
                    kind: .lossReview,
                    severity: .attention,
                    badge: L10n.HomeAI.badgeRisk(locale: locale),
                    title: L10n.HomeAI.actionLossReviewTitle(symbol: topLoser.symbol, locale: locale),
                    detail: L10n.HomeAI.actionLossReviewDetail(
                        symbol: topLoser.symbol,
                        lossPercent: lossPct,
                        lossAmount: AppFormatter.signedCompactMoney(topLoser.unrealizedPL, currencyCode: currencyCode),
                        locale: locale
                    ),
                    metricLabel: lossPct,
                    ctaTitle: L10n.HomeAI.ctaInspectSymbol(symbol: topLoser.symbol, locale: locale),
                    destination: .position(symbol: topLoser.symbol)
                )
            )
        }

        if !openOrders.isEmpty {
            let count = openOrders.count
            cards.append(
                PortfolioAIActionCard(
                    id: "open-orders",
                    kind: .openOrdersReview,
                    severity: .insight,
                    badge: L10n.HomeAI.badgeExecution(locale: locale),
                    title: L10n.HomeAI.actionOpenOrdersTitle(count: count, locale: locale),
                    detail: L10n.HomeAI.actionOpenOrdersDetail(
                        count: count,
                        firstSymbol: openOrders.first?.symbol ?? "--",
                        locale: locale
                    ),
                    metricLabel: "\(count)",
                    ctaTitle: L10n.HomeAI.ctaReviewOrders(locale: locale),
                    destination: .orders
                )
            )
        }

        if cashRatio >= 0.35 && cash >= 500 {
            let cashPct = AppFormatter.percent(cashRatio, fractionLength: 0)
            cards.append(
                PortfolioAIActionCard(
                    id: "cash-deployment",
                    kind: .cashDeployment,
                    severity: .opportunity,
                    badge: L10n.HomeAI.badgeOpportunity(locale: locale),
                    title: L10n.HomeAI.actionCashTitle(locale: locale),
                    detail: L10n.HomeAI.actionCashDetail(
                        cashRatio: cashPct,
                        cashAmount: AppFormatter.compactMoney(cash, currencyCode: currencyCode),
                        locale: locale
                    ),
                    metricLabel: cashPct,
                    ctaTitle: L10n.HomeAI.ctaPlanDeployment(locale: locale),
                    destination: .assistant
                )
            )
        }

        if cards.isEmpty {
            cards.append(
                PortfolioAIActionCard(
                    id: "balanced-checkup",
                    kind: .balancedCheckup,
                    severity: .insight,
                    badge: L10n.HomeAI.badgeInsight(locale: locale),
                    title: L10n.HomeAI.actionBalancedTitle(locale: locale),
                    detail: L10n.HomeAI.actionBalancedDetail(count: parsedPositions.count, locale: locale),
                    metricLabel: "\(parsedPositions.count)",
                    ctaTitle: L10n.HomeAI.ctaAskCopilot(locale: locale),
                    destination: .assistant
                )
            )
        }

        return Array(cards.sorted { $0.severity > $1.severity }.prefix(4))
    }

    private func buildBriefing(
        hasAnyData: Bool,
        health: PortfolioHealthAssessment,
        attribution: PortfolioAttributionSummary,
        openOrdersCount: Int,
        netEquity: Double,
        currencyCode: String,
        locale: Locale
    ) -> PortfolioAIBriefing {
        guard hasAnyData else {
            return PortfolioAIBriefing(
                headline: L10n.HomeAI.briefingEmptyHeadline(locale: locale),
                summary: L10n.HomeAI.briefingEmptySummary(locale: locale),
                tags: []
            )
        }

        let headline: String
        switch health.grade {
        case .strong:
            headline = L10n.HomeAI.briefingStrongHeadline(locale: locale)
        case .balanced:
            headline = L10n.HomeAI.briefingBalancedHeadline(locale: locale)
        case .caution:
            headline = L10n.HomeAI.briefingCautionHeadline(locale: locale)
        case .atRisk:
            headline = L10n.HomeAI.briefingRiskHeadline(locale: locale)
        case .empty:
            headline = L10n.HomeAI.briefingEmptyHeadline(locale: locale)
        }

        var parts: [String] = []
        if let topSymbol = health.topHoldingSymbol, health.concentrationRatio > 0 {
            parts.append(
                L10n.HomeAI.briefingTopHoldingClause(
                    symbol: topSymbol,
                    weight: AppFormatter.percent(health.concentrationRatio, fractionLength: 0),
                    locale: locale
                )
            )
        }

        if health.leverageRatio > 1.25 {
            parts.append(
                L10n.HomeAI.briefingLeverageClause(
                    leverage: Self.leverageText(health.leverageRatio),
                    locale: locale
                )
            )
        } else if let leader = attribution.topContributors.first {
            parts.append(
                L10n.HomeAI.briefingLeaderClause(
                    symbol: leader.symbol,
                    amount: AppFormatter.signedCompactMoney(leader.unrealizedPL, currencyCode: currencyCode),
                    locale: locale
                )
            )
        } else if let laggard = attribution.topDetractors.first {
            parts.append(
                L10n.HomeAI.briefingLaggardClause(
                    symbol: laggard.symbol,
                    amount: AppFormatter.signedCompactMoney(laggard.unrealizedPL, currencyCode: currencyCode),
                    locale: locale
                )
            )
        } else {
            parts.append(
                L10n.HomeAI.briefingEquityClause(
                    equity: AppFormatter.compactMoney(netEquity, currencyCode: currencyCode),
                    locale: locale
                )
            )
        }

        let summary = parts.joined(separator: " ")

        var tags: [PortfolioBriefingTag] = []
        if let topSymbol = health.topHoldingSymbol, health.concentrationRatio > 0 {
            tags.append(
                PortfolioBriefingTag(
                    id: "top-weight",
                    label: L10n.HomeAI.tagTopWeight(
                        symbol: topSymbol,
                        weight: AppFormatter.percent(health.concentrationRatio, fractionLength: 0),
                        locale: locale
                    ),
                    tone: health.concentrationRatio >= 0.35 ? .warning : .neutral
                )
            )
        }

        if health.leverageRatio > 1.05 {
            tags.append(
                PortfolioBriefingTag(
                    id: "leverage",
                    label: L10n.HomeAI.tagLeverage(
                        leverage: Self.leverageText(health.leverageRatio),
                        locale: locale
                    ),
                    tone: health.leverageRatio > 1.4 ? .negative : .warning
                )
            )
        } else if health.cashRatio >= 0 {
            tags.append(
                PortfolioBriefingTag(
                    id: "cash",
                    label: L10n.HomeAI.tagCash(
                        percent: AppFormatter.percent(health.cashRatio, fractionLength: 0),
                        locale: locale
                    ),
                    tone: .neutral
                )
            )
        }

        if let winRate = health.winRate {
            tags.append(
                PortfolioBriefingTag(
                    id: "win-rate",
                    label: L10n.HomeAI.tagWinRate(
                        percent: AppFormatter.percent(winRate, fractionLength: 0),
                        locale: locale
                    ),
                    tone: winRate >= 0.55 ? .positive : (winRate <= 0.35 ? .negative : .neutral)
                )
            )
        }

        if openOrdersCount > 0 {
            tags.append(
                PortfolioBriefingTag(
                    id: "open-orders",
                    label: L10n.HomeAI.tagOpenOrders(count: openOrdersCount, locale: locale),
                    tone: .neutral
                )
            )
        }

        return PortfolioAIBriefing(headline: headline, summary: summary, tags: tags)
    }

    private func rebalanceDetail(position: Holding, positions: [ParsedPosition], weight: Double, currencyCode: String, locale: Locale) -> String {
        guard weight < 1 else {
            return L10n.format("home_ai.rebalance.sole_holding", locale: locale, position.symbol)
        }
        var gross = Decimal.zero
        var holding = Decimal.zero
        for item in positions {
            guard let amount = NumberParser.decimal(from: item.position.marketValue) else { continue }
            gross += abs(amount)
            if item.symbol == position.symbol.uppercased() { holding += abs(amount) }
        }
        let trim = max(0, (4 * holding - gross) / 3)
        if trim == 0 {
            return L10n.format("home_ai.rebalance.within_limit", locale: locale, position.symbol)
        }
        return L10n.HomeAI.actionConcentrationDetail(
            symbol: position.symbol,
            weight: AppFormatter.percent(weight, fractionLength: 1),
            trimAmount: AppFormatter.compactMoney(NSDecimalNumber(decimal: trim).doubleValue, currencyCode: currencyCode),
            locale: locale
        )
    }

    private static func leverageText(_ ratio: Double) -> String {
        ratio.isFinite ? String(format: "%.2fx", ratio) : "∞"
    }

    private func clampScore(_ value: Double) -> Int {
        min(99, max(12, Int(value.rounded())))
    }
}

private extension Holding {
    var trimDestination: PortfolioAIActionDestination {
        guard isClosable else { return .position(symbol: symbol) }
        switch assetCategory {
        case .option:
            return .closeOption(symbol: symbol, intent: isShort ? .buyToClose : .sellToClose)
        case .stock, .etf:
            return .trade(symbol: symbol, side: isShort ? .buy : .sell)
        case .crypto:
            return .position(symbol: symbol)
        }
    }
}

private struct ParsedPosition {
    let position: Holding
    let symbol: String
    let category: PositionAssetCategory
    let isPriced: Bool
    let marketValue: Double
    let absMarketValue: Double
    let unrealizedPL: Double
    let unrealizedPLPercent: Double?
    let quantity: Double
    let currentPrice: Double?
    let averageEntryPrice: Double?
}
