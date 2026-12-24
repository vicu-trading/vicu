import Foundation

protocol MarketIntelligenceServicing: Sendable {
    func computePortfolioExposures(
        positions: [Holding],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail],
        currencyCode: String
    ) -> [PortfolioThemeExposure]

    func buildThemeBrief(
        detail: InvestmentThemeDetail,
        locale: Locale
    ) -> ThemeBriefSnapshot
}

extension MarketIntelligenceServicing {
    func computePortfolioExposures(
        positions: [Holding],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail]
    ) -> [PortfolioThemeExposure] {
        computePortfolioExposures(
            positions: positions,
            themes: themes,
            detailsBySlug: detailsBySlug,
            currencyCode: "USD"
        )
    }
}

struct LocalMarketIntelligenceService: MarketIntelligenceServicing {
    static let fallbackSymbolsBySlug: [String: [String]] = [
        "magnificent-7": ["AAPL", "MSFT", "GOOGL", "AMZN", "NVDA", "META", "TSLA"],
        "largest-companies": ["NVDA", "MSFT", "AAPL", "GOOGL", "AMZN", "META", "AVGO", "TSM", "TSLA", "BRK.B", "LLY", "JPM"],
        "memory-storage": ["MU", "SNDK", "WDC", "STX", "NTAP"],
        "optical-modules": ["COHR", "LITE", "FN", "AAOI", "CIEN", "CRDO", "MRVL"],
        "ai-chips": ["NVDA", "AMD", "AVGO", "TSM", "MRVL", "ARM", "QCOM", "ALAB"],
        "semiconductor-equipment": ["ASML", "AMAT", "LRCX", "KLAC", "TER", "ONTO"],
        "ai-servers": ["ANET", "DELL", "SMCI", "CLS", "VRT"],
        "ai-power": ["VST", "CEG", "NRG", "TLN", "GEV", "ETN"],
        "nuclear": ["CEG", "CCJ", "LEU", "BWXT", "OKLO", "SMR"],
        "cybersecurity": ["CRWD", "PANW", "FTNT", "ZS", "NET", "OKTA"],
        "ai-software": ["PLTR", "MSFT", "NOW", "SNOW", "CRM", "ADBE"],
        "quantum-computing": ["IONQ", "RGTI", "QBTS", "QUBT", "IBM", "GOOGL"],
        "crypto": ["COIN", "HOOD", "MSTR", "MARA", "RIOT", "CLSK"],
        "electric-vehicles": ["TSLA", "RIVN", "LCID", "LI", "NIO", "XPEV"],
        "china-internet": ["BABA", "PDD", "JD", "BIDU", "NTES", "TCOM", "BILI"],
        "weight-loss-drugs": ["LLY", "NVO", "AMGN", "VKTX"],
        "defense": ["LMT", "RTX", "NOC", "GD", "LHX", "PLTR"],
        "robotics": ["ISRG", "ROK", "SYM", "TER", "TSLA", "NVDA"],
        "space": ["RKLB", "ASTS", "PL", "LUNR"]
    ]

    func computePortfolioExposures(
        positions: [Holding],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail],
        currencyCode: String = "USD"
    ) -> [PortfolioThemeExposure] {
        let scopedPositions = positions.inCurrency(currencyCode)
        guard !scopedPositions.isEmpty, !themes.isEmpty else {
            return []
        }

        var valueBySymbol: [String: Decimal] = [:]
        var totalGrossValue: Decimal = 0

        for position in scopedPositions where position.assetCategory != .option {
            let symbol = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !symbol.isEmpty else { continue }
            guard let marketValue = NumberParser.decimal(from: position.marketValue) else { continue }
            let absMV = abs(marketValue)
            guard absMV > 0 else { continue }
            valueBySymbol[symbol, default: 0] += absMV
            totalGrossValue += absMV
        }

        guard totalGrossValue > 0 else {
            return []
        }

        var exposures: [PortfolioThemeExposure] = []
        for theme in themes {
            let memberSymbols = resolvedMemberSymbols(for: theme, detailsBySlug: detailsBySlug)
            guard !memberSymbols.isEmpty else { continue }

            var matched: [(symbol: String, value: Decimal)] = []
            for symbol in memberSymbols {
                if let value = valueBySymbol[symbol], value > 0 {
                    matched.append((symbol, value))
                }
            }
            guard !matched.isEmpty else { continue }

            matched.sort { $0.value > $1.value }
            let matchedTotal = matched.reduce(Decimal.zero) { $0 + $1.value }
            let rawWeight = NSDecimalNumber(decimal: matchedTotal / totalGrossValue).doubleValue
            let weight = min(max(rawWeight, 0), 1)
            exposures.append(
                PortfolioThemeExposure(
                    theme: theme,
                    matchedSymbols: matched.map(\.symbol),
                    portfolioWeightFraction: weight
                )
            )
        }

        return exposures.sorted { lhs, rhs in
            if abs(lhs.portfolioWeightFraction - rhs.portfolioWeightFraction) > 0.0001 {
                return lhs.portfolioWeightFraction > rhs.portfolioWeightFraction
            }
            return (lhs.theme.quote?.changePercent ?? 0) > (rhs.theme.quote?.changePercent ?? 0)
        }
    }

    func resolvedMemberSymbols(
        for theme: InvestmentTheme,
        detailsBySlug: [String: InvestmentThemeDetail]
    ) -> [String] {
        if let detail = detailsBySlug[theme.slug], !detail.members.isEmpty {
            return detail.members.map(\.symbol)
        }
        if !theme.previewSymbols.isEmpty {
            return theme.previewSymbols
        }
        return Self.fallbackSymbolsBySlug[theme.slug] ?? []
    }

    func buildThemeBrief(
        detail: InvestmentThemeDetail,
        locale: Locale
    ) -> ThemeBriefSnapshot {
        let quote = detail.theme.quote
        let quotedMembers = detail.members
            .compactMap { member -> (ThemeMember, ThemeMemberQuote)? in
                guard let q = member.quote else { return nil }
                return (member, q)
            }
            .sorted { $0.1.changePercent > $1.1.changePercent }

        let mode = ThemeBriefMode.resolve(
            themeChangePercent: quote?.changePercent,
            memberChangePercents: quotedMembers.map(\.1.changePercent)
        )

        let headline: String
        if let quote, let leader = quotedMembers.first, let laggard = quotedMembers.last {
            let leaderText = "\(leader.0.symbol) \(AppFormatter.signedPercent(leader.1.changeFraction))"
            let laggardText = "\(laggard.0.symbol) \(AppFormatter.signedPercent(laggard.1.changeFraction))"
            switch mode {
            case .move where quote.decliners == 0 && quote.advancers > 0:
                headline = L10n.format("markets.intel.brief_all_up", locale: locale, "\(leaderText)")
            case .move where quote.advancers == 0 && quote.decliners > 0:
                headline = L10n.format("markets.intel.brief_all_down", locale: locale, "\(laggardText)")
            case .move:
                headline = L10n.format("markets.intel.brief_split", locale: locale, "\(leaderText)", "\(laggardText)")
            case .summary:
                headline = L10n.format("markets.intel.brief_quiet", locale: locale, "\(leaderText)")
            }
        } else {
            let desc = detail.theme.localizedDescription(locale: locale)
            headline = desc.isEmpty
                ? (L10n.string("markets.intel.brief_no_quotes", locale: locale))
                : desc
        }

        return ThemeBriefSnapshot(
            mode: mode,
            headline: headline,
            analysis: nil,
            watch: nil,
            sources: [],
            changePercent: quote?.changePercent,
            generatedAt: nil
        )
    }
}
