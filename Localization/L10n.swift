import Foundation
import SwiftUI

enum AppLocale {
    static let defaultIdentifier = "en"
    static let simplifiedChineseIdentifier = "zh-Hans"
    static let supportedIdentifiers = [defaultIdentifier, simplifiedChineseIdentifier]

    static var current: Locale {
        resolvedLocale(for: .current)
    }

    static var system: Locale {
        let preferences = Locale.preferredLanguages.isEmpty
            ? [Locale.autoupdatingCurrent.identifier]
            : Locale.preferredLanguages

        return Locale(identifier: resolvedIdentifier(forPreferences: preferences))
    }

    static func resolvedLocale(for locale: Locale) -> Locale {
        Locale(identifier: resolvedIdentifier(for: locale))
    }

    static func resolvedIdentifier(for locale: Locale) -> String {
        resolvedIdentifier(forPreferences: localePreferences(for: locale))
    }

    static func resolvedIdentifier(forPreferences preferences: [String]) -> String {
        let normalizedPreferences = preferences.flatMap(localePreferences(forIdentifier:))
        if let preferred = Bundle.preferredLocalizations(
            from: supportedIdentifiers,
            forPreferences: normalizedPreferences
        ).first {
            return preferred
        }

        return defaultIdentifier
    }

    static func localizationCandidates(for locale: Locale) -> [String] {
        var candidates = localePreferences(for: locale)
        append(resolvedIdentifier(for: locale), to: &candidates)
        append(defaultIdentifier, to: &candidates)
        return candidates
    }

    static func acceptLanguageHeader(for locale: Locale? = nil) -> String {
        let identifier = locale.map(resolvedIdentifier(for:)) ?? resolvedIdentifier(forPreferences: Locale.preferredLanguages)
        let fallback = identifier == defaultIdentifier ? simplifiedChineseIdentifier : defaultIdentifier
        return "\(identifier), \(fallback);q=0.8"
    }

    private static func localePreferences(for locale: Locale) -> [String] {
        localePreferences(forIdentifier: locale.identifier)
    }

    private static func localePreferences(forIdentifier identifier: String) -> [String] {
        let normalizedIdentifier = normalized(identifier)
        var preferences: [String] = []
        append(normalizedIdentifier, to: &preferences)

        let locale = Locale(identifier: normalizedIdentifier)
        append(locale.language.languageCode?.identifier, to: &preferences)

        return preferences
    }

    private static func normalized(_ identifier: String) -> String {
        identifier
            .replacingOccurrences(of: "_", with: "-")
            .split(separator: "@", maxSplits: 1)
            .first
            .map(String.init) ?? identifier
    }

    private static func append(_ candidate: String?, to candidates: inout [String]) {
        guard let candidate, !candidate.isEmpty, !candidates.contains(candidate) else {
            return
        }

        candidates.append(candidate)
    }
}

enum L10n {
    static func string(_ key: String, locale: Locale = .current) -> String {
        localizedBundle(for: locale).localizedString(forKey: key, value: key, table: "Localizable")
    }

    static func format(_ key: String, locale: Locale = .current, _ arguments: CVarArg...) -> String {
        let resolvedLocale = AppLocale.resolvedLocale(for: locale)
        return String(format: string(key, locale: resolvedLocale), locale: resolvedLocale, arguments: arguments)
    }

    private static func localizedBundle(for locale: Locale) -> Bundle {
        for candidate in AppLocale.localizationCandidates(for: locale) {
            guard let path = Bundle.main.path(forResource: candidate, ofType: "lproj"),
                  let bundle = Bundle(path: path) else {
                continue
            }

            return bundle
        }

        return .main
    }

    enum Common {
        static var refresh: LocalizedStringKey { "common.refresh" }
        static var retry: LocalizedStringKey { "common.retry" }
        static var back: LocalizedStringKey { "common.back" }
        static var clear: LocalizedStringKey { "common.clear" }
        static var close: LocalizedStringKey { "common.close" }
        static var submit: LocalizedStringKey { "common.submit" }
        static var cancel: LocalizedStringKey { "common.cancel" }
        static var share: LocalizedStringKey { "common.share" }
        static var copy: LocalizedStringKey { "common.copy" }
        static var noData: LocalizedStringKey { "common.no_data" }
        static var loadingMore: LocalizedStringKey { "common.loading_more" }
        static var copyToClipboardHint: LocalizedStringKey { "common.copy_to_clipboard_hint" }
        static var noResponseBody: String { L10n.string("common.no_response_body") }
        static func copiedToClipboard(locale: Locale) -> String { L10n.string("common.copied_to_clipboard", locale: locale) }
    }

    enum Credentials {
        static func notConnected(locale: Locale = .current) -> String {
            L10n.string("credentials.not_connected", locale: locale)
        }

        static func notConnectedDescription(locale: Locale = .current) -> String {
            L10n.string("credentials.not_connected_description", locale: locale)
        }

        static func connectedDescription(locale: Locale = .current) -> String {
            L10n.string("credentials.connected_description", locale: locale)
        }

        static func testingDescription(locale: Locale = .current) -> String {
            L10n.string("credentials.testing_description", locale: locale)
        }

        static func untestedDescription(locale: Locale = .current) -> String {
            L10n.string("credentials.untested_description", locale: locale)
        }

        static func accountRequired(locale: Locale = .current) -> String {
            L10n.string("credentials.account_required", locale: locale)
        }


        static func connected(to environment: String, locale: Locale = .current) -> String {
            L10n.format("credentials.connected_format", locale: locale, environment)
        }

        static func failed(_ environment: String, locale: Locale = .current) -> String {
            L10n.format("credentials.failed_format", locale: locale, environment)
        }

        static func testing(_ environment: String, locale: Locale = .current) -> String {
            L10n.format("credentials.testing_format", locale: locale, environment)
        }

        static func untested(_ environment: String, locale: Locale = .current) -> String {
            L10n.format("credentials.untested_format", locale: locale, environment)
        }
    }

    enum Portfolio {
        static var modeValue: LocalizedStringKey { "portfolio.mode.value" }
        static var modePerformance: LocalizedStringKey { "portfolio.mode.performance" }
        static var modePickerAccessibility: LocalizedStringKey { "portfolio.mode.picker_accessibility" }
        static var chartAccessibility: LocalizedStringKey { "portfolio.chart_accessibility" }
        static var performanceChartAccessibility: LocalizedStringKey { "portfolio.chart_performance_accessibility" }
    }

    enum Home {
        static var portfolioHistoryErrorTitle: LocalizedStringKey { "home.portfolio_history.error_title" }
        static var portfolioHistoryEmptyTitle: LocalizedStringKey { "home.portfolio_history.empty_title" }
        static var portfolioHistoryEmptyDescription: LocalizedStringKey { "home.portfolio_history.empty_description" }
        static func portfolioHistoryServiceUnavailableToast(locale: Locale) -> String {
            L10n.string("home.portfolio_history.service_unavailable_toast", locale: locale)
        }
    }

    enum HomeAI {
        static var cockpitTitle: LocalizedStringKey { "home_ai.cockpit_title" }

        static var overviewSectionTitle: LocalizedStringKey { "home_ai.overview.section_title" }
        static var overviewMarketValue: LocalizedStringKey { "home_ai.overview.market_value" }
        static var unrealizedPLTitle: LocalizedStringKey { "home_ai.metric.unrealized_pl" }

        static var analysisTitle: LocalizedStringKey { "home_ai.analysis.title" }
        static var analysisFindingsTitle: LocalizedStringKey { "home_ai.analysis.findings_title" }
        static var healthTitle: LocalizedStringKey { "home_ai.health.title" }
        static var healthDiversification: LocalizedStringKey { "home_ai.health.diversification" }
        static var healthLiquidity: LocalizedStringKey { "home_ai.health.liquidity" }
        static var healthMomentum: LocalizedStringKey { "home_ai.health.momentum" }
        static var healthTopHolding: LocalizedStringKey { "home_ai.health.top_holding" }
        static var healthCashRatio: LocalizedStringKey { "home_ai.health.cash_ratio" }
        static var healthMaxDrawdown: LocalizedStringKey { "home_ai.health.max_drawdown" }
        static var holdingsGrouping: LocalizedStringKey { "home_ai.holdings.grouping" }
        static var holdingsByHolding: LocalizedStringKey { "home_ai.holdings.by_holding" }
        static var holdingsByCategory: LocalizedStringKey { "home_ai.holdings.by_category" }

        static func healthGrade(_ grade: PortfolioHealthGrade, locale: Locale = .current) -> String {
            switch grade {
            case .strong: L10n.string("home_ai.health.grade.strong", locale: locale)
            case .balanced: L10n.string("home_ai.health.grade.balanced", locale: locale)
            case .caution: L10n.string("home_ai.health.grade.caution", locale: locale)
            case .atRisk: L10n.string("home_ai.health.grade.at_risk", locale: locale)
            case .empty: AppFormatter.placeholder
            }
        }

        static func holdingsOthers(count: Int, locale: Locale = .current) -> String {
            L10n.format("home_ai.holdings.others_format", locale: locale, count)
        }

        static func holdingsUnpriced(count: Int, locale: Locale = .current) -> String {
            L10n.format("home_ai.holdings.unpriced_format", locale: locale, count)
        }

        static func holdingsStrategies(count: Int, locale: Locale = .current) -> String {
            L10n.format("home_ai.holdings.strategies_format", locale: locale, count)
        }

        static func metricUnrealizedPL(locale: Locale = .current) -> String {
            L10n.string("home_ai.metric.unrealized_pl", locale: locale)
        }

        static func metricBuyingPower(locale: Locale = .current) -> String {
            L10n.string("account.buying_power", locale: locale)
        }

        static func badgeOpportunity(locale: Locale = .current) -> String {
            L10n.string("home_ai.badge.opportunity", locale: locale)
        }

        static func badgeRisk(locale: Locale = .current) -> String {
            L10n.string("home_ai.badge.risk", locale: locale)
        }

        static func badgeRebalance(locale: Locale = .current) -> String {
            L10n.string("home_ai.badge.rebalance", locale: locale)
        }

        static func badgeExecution(locale: Locale = .current) -> String {
            L10n.string("home_ai.badge.execution", locale: locale)
        }

        static func badgeInsight(locale: Locale = .current) -> String {
            L10n.string("home_ai.badge.insight", locale: locale)
        }

        static func ctaAskCopilot(locale: Locale = .current) -> String {
            L10n.string("home_ai.cta.ask_copilot", locale: locale)
        }

        static func ctaReviewMargin(locale: Locale = .current) -> String {
            L10n.string("home_ai.cta.review_margin", locale: locale)
        }

        static func ctaInspectSymbol(symbol: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.cta.inspect_symbol_format", locale: locale, symbol)
        }

        static func ctaTrimPosition(symbol: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.cta.trim_position_format", locale: locale, symbol)
        }

        static func ctaReviewOrders(locale: Locale = .current) -> String {
            L10n.string("home_ai.cta.review_orders", locale: locale)
        }

        static func ctaPlanDeployment(locale: Locale = .current) -> String {
            L10n.string("home_ai.cta.plan_deployment", locale: locale)
        }

        static func actionEmptyTitle(locale: Locale = .current) -> String {
            L10n.string("home_ai.action.empty.title", locale: locale)
        }

        static func actionEmptyDetail(cash: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.empty.detail_format", locale: locale, cash)
        }

        static func actionMarginTitle(locale: Locale = .current) -> String {
            L10n.string("home_ai.action.margin.title", locale: locale)
        }

        static func actionMarginDetail(leverage: String, buyingPower: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.margin.detail_format", locale: locale, leverage, buyingPower)
        }

        static func actionConcentrationTitle(symbol: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.concentration.title_format", locale: locale, symbol)
        }

        static func actionConcentrationDetail(symbol: String, weight: String, trimAmount: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.concentration.detail_format", locale: locale, symbol, weight, trimAmount)
        }

        static func actionTakeProfitTitle(symbol: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.take_profit.title_format", locale: locale, symbol)
        }

        static func actionTakeProfitDetail(symbol: String, gainPercent: String, gainAmount: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.take_profit.detail_format", locale: locale, symbol, gainPercent, gainAmount)
        }

        static func actionLossReviewTitle(symbol: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.loss_review.title_format", locale: locale, symbol)
        }

        static func actionLossReviewDetail(symbol: String, lossPercent: String, lossAmount: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.loss_review.detail_format", locale: locale, symbol, lossPercent, lossAmount)
        }

        static func actionOpenOrdersTitle(count: Int, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.open_orders.title_format", locale: locale, count)
        }

        static func actionOpenOrdersDetail(count: Int, firstSymbol: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.open_orders.detail_format", locale: locale, count, firstSymbol)
        }

        static func actionCashTitle(locale: Locale = .current) -> String {
            L10n.string("home_ai.action.cash.title", locale: locale)
        }

        static func actionCashDetail(cashRatio: String, cashAmount: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.cash.detail_format", locale: locale, cashRatio, cashAmount)
        }

        static func actionBalancedTitle(locale: Locale = .current) -> String {
            L10n.string("home_ai.action.balanced.title", locale: locale)
        }

        static func actionBalancedDetail(count: Int, locale: Locale = .current) -> String {
            L10n.format("home_ai.action.balanced.detail_format", locale: locale, count)
        }

        static func briefingEmptyHeadline(locale: Locale = .current) -> String {
            L10n.string("home_ai.briefing.empty_headline", locale: locale)
        }

        static func briefingEmptySummary(locale: Locale = .current) -> String {
            L10n.string("home_ai.briefing.empty_summary", locale: locale)
        }

        static func briefingStrongHeadline(locale: Locale = .current) -> String {
            L10n.string("home_ai.briefing.strong_headline", locale: locale)
        }

        static func briefingBalancedHeadline(locale: Locale = .current) -> String {
            L10n.string("home_ai.briefing.balanced_headline", locale: locale)
        }

        static func briefingCautionHeadline(locale: Locale = .current) -> String {
            L10n.string("home_ai.briefing.caution_headline", locale: locale)
        }

        static func briefingRiskHeadline(locale: Locale = .current) -> String {
            L10n.string("home_ai.briefing.risk_headline", locale: locale)
        }

        static func briefingTopHoldingClause(symbol: String, weight: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.briefing.top_holding_format", locale: locale, symbol, weight)
        }

        static func briefingLeverageClause(leverage: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.briefing.leverage_format", locale: locale, leverage)
        }

        static func briefingLeaderClause(symbol: String, amount: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.briefing.leader_format", locale: locale, symbol, amount)
        }

        static func briefingLaggardClause(symbol: String, amount: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.briefing.laggard_format", locale: locale, symbol, amount)
        }

        static func briefingEquityClause(equity: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.briefing.equity_format", locale: locale, equity)
        }

        static func tagTopWeight(symbol: String, weight: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.tag.top_weight_format", locale: locale, symbol, weight)
        }

        static func tagLeverage(leverage: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.tag.leverage_format", locale: locale, leverage)
        }

        static func tagCash(percent: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.tag.cash_format", locale: locale, percent)
        }

        static func tagWinRate(percent: String, locale: Locale = .current) -> String {
            L10n.format("home_ai.tag.win_rate_format", locale: locale, percent)
        }

        static func tagOpenOrders(count: Int, locale: Locale = .current) -> String {
            L10n.format("home_ai.tag.open_orders_format", locale: locale, count)
        }

    }

    enum PortfolioEmpty {
        static var connectAlpaca: LocalizedStringKey { "portfolio.empty.connect_alpaca" }
        static var connectDescription: LocalizedStringKey { "portfolio.empty.connect_description" }
    }

    enum PortfolioRange {
        static func accessibility(title: String, locale: Locale) -> String {
            L10n.format("portfolio.range.accessibility_format", locale: locale, title)
        }
    }

    enum Account {
        static var sectionTitle: LocalizedStringKey { "account.section_title" }
        static var buyingPower: LocalizedStringKey { "account.buying_power" }
        static var cash: LocalizedStringKey { "account.cash" }
        static var longMarketValue: LocalizedStringKey { "account.long_market_value" }
        static var shortMarketValue: LocalizedStringKey { "account.short_market_value" }
    }

    enum AccountDetail {
        static var title: LocalizedStringKey { "account_detail.title" }
        static var accountNumber: LocalizedStringKey { "account_detail.account_number" }
        static var portfolioValue: LocalizedStringKey { "account_detail.portfolio_value" }
        static var margin: LocalizedStringKey { "account_detail.margin" }
        static var funds: LocalizedStringKey { "account_detail.funds" }
        static var dayProfitLoss: LocalizedStringKey { "account_detail.day_profit_loss" }
        static var unrealizedProfitLoss: LocalizedStringKey { "account_detail.unrealized_profit_loss" }
        static var cannotTrade: LocalizedStringKey { "account_detail.cannot_trade" }
        static var loadFailedTitle: LocalizedStringKey { "account_detail.load_failed_title" }
        static func netAssetsTitle(currency: String, locale: Locale) -> String {
            L10n.format("account_detail.net_assets_format", locale: locale, currency)
        }
        static var initialMargin: LocalizedStringKey { "account_detail.initial_margin" }
        static var maintenanceMargin: LocalizedStringKey { "account_detail.maintenance_margin" }
    }

    enum AccountActivity {
        static var title: LocalizedStringKey { "account_activity.title" }
        static var entryHint: LocalizedStringKey { "account_activity.entry_hint" }
        static var loading: LocalizedStringKey { "account_activity.loading" }
        static var recentSection: LocalizedStringKey { "account_activity.recent_section" }
        static var emptyTitle: LocalizedStringKey { "account_activity.empty_title" }
        static var emptyDescription: LocalizedStringKey { "account_activity.empty_description" }
        static var errorTitle: LocalizedStringKey { "account_activity.error_title" }

        static func tradeFill(locale: Locale = .current) -> String {
            L10n.string("account_activity.kind.trade_fill", locale: locale)
        }

        static func transfer(locale: Locale = .current) -> String {
            L10n.string("account_activity.kind.transfer", locale: locale)
        }

        static func dividend(locale: Locale = .current) -> String {
            L10n.string("account_activity.kind.dividend", locale: locale)
        }

        static func fee(locale: Locale = .current) -> String {
            L10n.string("account_activity.kind.fee", locale: locale)
        }

        static func optionEvent(locale: Locale = .current) -> String {
            L10n.string("account_activity.kind.option_event", locale: locale)
        }

        static func corporateAction(locale: Locale = .current) -> String {
            L10n.string("account_activity.kind.corporate_action", locale: locale)
        }
    }

    enum ActivityNotification {
        static func genericActivity(locale: Locale = .current) -> String {
            L10n.string("activity_notification.kind.generic", locale: locale)
        }

        static func tradeEventStatus(_ key: String, locale: Locale) -> String {
            L10n.string("activity_notification.trade_event.status.\(key)", locale: locale)
        }
    }

    enum Positions {
        static var title: LocalizedStringKey { "positions.title" }
        static var loadFailedTitle: LocalizedStringKey { "positions.load_failed_title" }
        static var loading: LocalizedStringKey { "positions.loading" }
        static var sectionTitle: LocalizedStringKey { "positions.section_title" }
        static var emptyTitle: LocalizedStringKey { "positions.empty.title" }
        static var emptyDescription: LocalizedStringKey { "positions.empty.description" }
        static var overview: LocalizedStringKey { "positions.overview" }
        static var totalMarketValue: LocalizedStringKey { "positions.total_market_value" }
        static var totalUnrealizedPL: LocalizedStringKey { "positions.total_unrealized_pl" }
        static var totalIntradayPL: LocalizedStringKey { "positions.total_intraday_pl" }

        static func categoryAccessibility(title: String, count: Int, locale: Locale = .current) -> String {
            L10n.format("positions.category.accessibility_format", locale: locale, title, count)
        }

        static func viewAllAccessibility(count: Int, locale: Locale = .current) -> String {
            L10n.format("positions.view_all.accessibility_format", locale: locale, count)
        }
    }

    enum PositionsShare {
        static var title: LocalizedStringKey { "positions_share.title" }
        static var previewAccessibility: LocalizedStringKey { "positions_share.preview_accessibility" }
        static func sharePreviewTitle(count: Int, locale: Locale) -> String {
            L10n.format("positions_share.preview_title_format", locale: locale, count)
        }
        static func portfolioSnapshot(locale: Locale) -> String { L10n.string("positions_share.portfolio_snapshot", locale: locale) }
        static func allocation(locale: Locale) -> String { L10n.string("positions_share.allocation", locale: locale) }
        static func holdings(locale: Locale) -> String { L10n.string("positions_share.holdings", locale: locale) }
        static func assetCode(locale: Locale) -> String { L10n.string("positions_share.asset_code", locale: locale) }
        static func entryPrice(locale: Locale) -> String { L10n.string("positions_share.entry_price", locale: locale) }
        static func latestPrice(locale: Locale) -> String { L10n.string("positions_share.latest_price", locale: locale) }
        static func unrealizedPL(locale: Locale) -> String { L10n.string("positions_share.unrealized_pl", locale: locale) }
        static func morePositions(count: Int, locale: Locale) -> String {
            L10n.format("positions_share.more_positions_format", locale: locale, count)
        }
        static func other(locale: Locale) -> String { L10n.string("positions_share.other", locale: locale) }
        static func positionCount(count: Int, locale: Locale) -> String {
            L10n.format("positions_share.position_count_format", locale: locale, count)
        }
    }

    enum ThemeShare {
        static var title: LocalizedStringKey { "theme_share.title" }
        static var previewAccessibility: LocalizedStringKey { "theme_share.preview_accessibility" }
        static func sharePreviewTitle(name: String, locale: Locale) -> String {
            L10n.format("theme_share.preview_title_format", locale: locale, name)
        }
        static func advancers(count: Int, locale: Locale) -> String {
            L10n.format("theme_share.advancers_format", locale: locale, count)
        }
        static func session(_ session: ThemeShareSession, locale: Locale) -> String {
            let key = switch session {
            case .preMarket: "markets.pre_market"
            case .regular: "chart.timeline.regular"
            case .closed: "theme_share.session_closed"
            case .afterHours: "markets.after_hours"
            case .overnight: "markets.overnight"
            }
            return L10n.string(key, locale: locale)
        }
        static func decliners(count: Int, locale: Locale) -> String {
            L10n.format("theme_share.decliners_format", locale: locale, count)
        }
    }

    enum OptionStrategy {
        static func kind(_ kind: OptionStrategyKind, locale: Locale) -> String {
            let key: String = switch kind {
            case .longCall: "option_strategy.kind.long_call"
            case .longPut: "option_strategy.kind.long_put"
            case .shortCall: "option_strategy.kind.short_call"
            case .shortPut: "option_strategy.kind.short_put"
            case .bullCallSpread: "option_strategy.kind.bull_call_spread"
            case .bearPutSpread: "option_strategy.kind.bear_put_spread"
            case .bullPutSpread: "option_strategy.kind.bull_put_spread"
            case .bearCallSpread: "option_strategy.kind.bear_call_spread"
            case .calendarSpread: "option_strategy.kind.calendar_spread"
            case .diagonalSpread: "option_strategy.kind.diagonal_spread"
            case .longStraddle: "option_strategy.kind.long_straddle"
            case .shortStraddle: "option_strategy.kind.short_straddle"
            case .longStrangle: "option_strategy.kind.long_strangle"
            case .shortStrangle: "option_strategy.kind.short_strangle"
            case .butterfly: "option_strategy.kind.butterfly"
            case .condor: "option_strategy.kind.condor"
            case .ironButterfly: "option_strategy.kind.iron_butterfly"
            case .ironCondor: "option_strategy.kind.iron_condor"
            case .reverseIronButterfly: "option_strategy.kind.reverse_iron_butterfly"
            case .reverseIronCondor: "option_strategy.kind.reverse_iron_condor"
            case .coveredCall: "option_strategy.kind.covered_call"
            case .protectivePut: "option_strategy.kind.protective_put"
            case .collar: "option_strategy.kind.collar"
            }
            return L10n.string(key, locale: locale)
        }
        static func customKind(locale: Locale) -> String {
            L10n.string("option_strategy.kind.custom", locale: locale)
        }
        static func buyShort(locale: Locale) -> String {
            L10n.string("option_strategy.buy_short", locale: locale)
        }
        static func sellShort(locale: Locale) -> String {
            L10n.string("option_strategy.sell_short", locale: locale)
        }
        static func units(_ count: Int, locale: Locale) -> String {
            L10n.format("option_strategy.units_format", locale: locale, count)
        }
        static func partialUnits(filled: Int, total: Int, locale: Locale) -> String {
            L10n.format("option_strategy.partial_units_format", locale: locale, filled, total)
        }
        static func perSet(_ price: String, locale: Locale) -> String {
            L10n.format("option_strategy.per_set_format", locale: locale, price)
        }
        static func perShare(_ price: String, locale: Locale) -> String {
            L10n.format("option_strategy.per_share_format", locale: locale, price)
        }
        static func closing(_ strategyName: String, locale: Locale) -> String {
            L10n.format("option_strategy.closing_format", locale: locale, strategyName)
        }
        static func creditPrice(_ price: String, locale: Locale) -> String {
            L10n.format("option_strategy.credit_price_format", locale: locale, price)
        }
        static func debitPrice(_ price: String, locale: Locale) -> String {
            L10n.format("option_strategy.debit_price_format", locale: locale, price)
        }
        static func unitsTitle(locale: Locale) -> String {
            L10n.string("option_strategy.units", locale: locale)
        }
        static func days(_ count: Int, locale: Locale) -> String {
            L10n.format("option_strategy.days_format", locale: locale, count)
        }
        static func expires(_ date: String, locale: Locale) -> String {
            L10n.format("option_strategy.expires_format", locale: locale, date)
        }
        static func holdShort(locale: Locale) -> String {
            L10n.string("option_strategy.hold_short", locale: locale)
        }
        static func shares(locale: Locale) -> String {
            L10n.string("option_strategy.shares", locale: locale)
        }
        static func netCost(locale: Locale) -> String {
            L10n.string("option_strategy.net_cost", locale: locale)
        }
        static func netCredit(locale: Locale) -> String {
            L10n.string("option_strategy.net_credit", locale: locale)
        }
        static func netDebit(locale: Locale) -> String {
            L10n.string("option_strategy.net_debit", locale: locale)
        }
        static func legs(locale: Locale) -> String {
            L10n.string("option_strategy.legs", locale: locale)
        }
        static func averageCost(_ price: String, locale: Locale) -> String {
            L10n.format("option_strategy.average_cost_format", locale: locale, price)
        }
        static func unavailableTitle(locale: Locale) -> String {
            L10n.string("option_strategy.unavailable_title", locale: locale)
        }
        static func unavailableMessage(locale: Locale) -> String {
            L10n.string("option_strategy.unavailable_message", locale: locale)
        }
    }

    enum PositionDetail {
        static var title: LocalizedStringKey { "position_detail.title" }
        static var loading: LocalizedStringKey { "position_detail.loading" }
        static var notFound: LocalizedStringKey { "position_detail.not_found" }
        static var viewAsset: LocalizedStringKey { "position_detail.view_asset" }
        static var share: LocalizedStringKey { "position_detail.share" }
        static var yourPosition: LocalizedStringKey { "position_detail.your_position" }
        static var overview: LocalizedStringKey { "position_detail.overview" }
        static var holdings: LocalizedStringKey { "position_detail.holdings" }
        static var performance: LocalizedStringKey { "position_detail.performance" }
        static var pricingCost: LocalizedStringKey { "position_detail.pricing_cost" }
        static var instrument: LocalizedStringKey { "position_detail.instrument" }
        static var side: LocalizedStringKey { "position_detail.side" }
        static var quantity: LocalizedStringKey { "position_detail.quantity" }
        static var available: LocalizedStringKey { "position_detail.available" }
        static var availableShort: LocalizedStringKey { "position_detail.available_short" }
        static var marketValue: LocalizedStringKey { "position_detail.market_value" }
        static var today: LocalizedStringKey { "position_detail.today" }
        static var unrealizedPL: LocalizedStringKey { "position_detail.unrealized_pl" }
        static var unrealizedPLPercent: LocalizedStringKey { "position_detail.unrealized_pl_percent" }
        static var intradayPL: LocalizedStringKey { "position_detail.intraday_pl" }
        static var intradayPLPercent: LocalizedStringKey { "position_detail.intraday_pl_percent" }
        static var changeToday: LocalizedStringKey { "position_detail.change_today" }
        static var averageEntryPrice: LocalizedStringKey { "position_detail.average_entry_price" }
        static var averageEntryPriceShort: LocalizedStringKey { "position_detail.average_entry_price_short" }
        static var currentPrice: LocalizedStringKey { "position_detail.current_price" }
        static var lastDayPrice: LocalizedStringKey { "position_detail.last_day_price" }
        static var costBasis: LocalizedStringKey { "position_detail.cost_basis" }
        static var costBasisShort: LocalizedStringKey { "position_detail.cost_basis_short" }
        static var symbol: LocalizedStringKey { "position_detail.symbol" }
        static var assetClass: LocalizedStringKey { "position_detail.asset_class" }

        static func notFoundDescription(locale: Locale = .current) -> String {
            L10n.string("position_detail.not_found_description", locale: locale)
        }

        static func closeAction(locale: Locale = .current) -> String {
            L10n.string("position_detail.close_action", locale: locale)
        }

        static func closeSheetTitle(locale: Locale = .current) -> String {
            L10n.string("position_detail.close_sheet_title", locale: locale)
        }

        static func closeConfirmAction(locale: Locale = .current) -> String {
            L10n.string("position_detail.close_confirm_action", locale: locale)
        }

        static func closeSheetMessage(symbol: String, locale: Locale = .current) -> String {
            L10n.format("position_detail.close_sheet_message_format", locale: locale, symbol)
        }

        static func closeSubmitted(symbol: String, locale: Locale = .current) -> String {
            L10n.format("position_detail.close_submitted_format", locale: locale, symbol)
        }

        static func closeUnavailable(locale: Locale = .current) -> String {
            L10n.string("position_detail.close_unavailable", locale: locale)
        }

        static func long(locale: Locale = .current) -> String {
            L10n.string("position_detail.long", locale: locale)
        }

        static func short(locale: Locale = .current) -> String {
            L10n.string("position_detail.short", locale: locale)
        }

        static func quantityUnitShare(locale: Locale = .current) -> String {
            L10n.string("position_detail.quantity_unit.share", locale: locale)
        }

        static func quantityUnitShares(locale: Locale = .current) -> String {
            L10n.string("position_detail.quantity_unit.shares", locale: locale)
        }

        static func quantityUnitContract(locale: Locale = .current) -> String {
            L10n.string("position_detail.quantity_unit.contract", locale: locale)
        }

        static func quantityUnitContracts(locale: Locale = .current) -> String {
            L10n.string("position_detail.quantity_unit.contracts", locale: locale)
        }

        static func quantityUnitUnit(locale: Locale = .current) -> String {
            L10n.string("position_detail.quantity_unit.unit", locale: locale)
        }

        static func quantityUnitUnits(locale: Locale = .current) -> String {
            L10n.string("position_detail.quantity_unit.units", locale: locale)
        }
    }

    enum AssetDetailEmpty {
        static var newsTitle: LocalizedStringKey { "asset_detail.empty.news.title" }
        static func newsDescription(symbol: String, locale: Locale) -> String {
            L10n.format("asset_detail.empty.news.description_format", locale: locale, symbol)
        }
        static var optionsTitle: LocalizedStringKey { "asset_detail.empty.options.title" }
        static var optionsDescription: LocalizedStringKey { "asset_detail.empty.options.description" }
        static var optionTradesTitle: LocalizedStringKey { "asset_detail.empty.option_trades.title" }
        static var optionTradesDescription: LocalizedStringKey { "asset_detail.empty.option_trades.description" }
        static var assetUnavailableTitle: LocalizedStringKey { "asset_detail.empty.asset_unavailable.title" }
        static var assetUnavailableDescription: LocalizedStringKey { "asset_detail.empty.asset_unavailable.description" }
    }

    enum AssetDetailMore {
        static func news(locale: Locale) -> String { L10n.string("asset_detail.more.news", locale: locale) }
        static func actions(locale: Locale) -> String { L10n.string("asset_detail.more.actions", locale: locale) }
    }

    enum AssetDetail {
        static func newsTitle(symbol: String, locale: Locale = .current) -> String {
            L10n.format("asset_detail.news.title_format", locale: locale, symbol)
        }
        static var newsLoading: LocalizedStringKey { "asset_detail.news.loading" }

        static func optionsTitle(symbol: String, locale: Locale = .current) -> String {
            L10n.format("asset_detail.options.title_format", locale: locale, symbol)
        }
        static var optionsDelayedQuotes: LocalizedStringKey { "asset_detail.options.delayed_quotes" }
        static var optionsDelayedQuotesAccessibility: LocalizedStringKey { "asset_detail.options.delayed_quotes_accessibility" }
        static var optionsType: LocalizedStringKey { "asset_detail.options.type" }
        static var optionsAllExpirations: LocalizedStringKey { "asset_detail.options.all_expirations" }
        static var optionsMore: LocalizedStringKey { "asset_detail.options.more" }

        static func bidAskSizeAccessibility(bid: String, ask: String, locale: Locale = .current) -> String {
            L10n.format("asset_detail.l1.bid_ask_size_accessibility_format", locale: locale, bid, ask)
        }

        static var capabilitiesTitle: LocalizedStringKey { "asset_detail.capabilities.title" }
        static var aboutTitle: LocalizedStringKey { "asset_detail.about.title" }
        static var aboutName: LocalizedStringKey { "asset_detail.about.name" }
        static var aboutExchange: LocalizedStringKey { "asset_detail.about.exchange" }
        static var aboutType: LocalizedStringKey { "asset_detail.about.type" }
        static var aboutStatus: LocalizedStringKey { "asset_detail.about.status" }
        static var aboutStatusInactive: LocalizedStringKey { "asset_detail.about.status_inactive" }
        static var aboutTypeUSEquity: LocalizedStringKey { "asset_detail.about.type_us_equity" }
        static var aboutTypeCrypto: LocalizedStringKey { "asset_detail.about.type_crypto" }
        static var aboutTypeOption: LocalizedStringKey { "asset_detail.about.type_option" }
        static var capabilitySupported: LocalizedStringKey { "asset_detail.capabilities.supported" }
        static var capabilityUnsupported: LocalizedStringKey { "asset_detail.capabilities.unsupported" }
        static var capabilitiesOpensOptionsHint: LocalizedStringKey { "asset_detail.capabilities.opens_options_hint" }

        static var optionDelayedNotice: LocalizedStringKey { "asset_detail.option_detail.delayed_notice" }
        static func optionUpdated(_ time: String, locale: Locale = .current) -> String {
            L10n.format("asset_detail.option_detail.updated_format", locale: locale, time)
        }
    }

    enum SharePoster {
        static func save(locale: Locale) -> String { L10n.string("share_poster.save", locale: locale) }
        static func saving(locale: Locale) -> String { L10n.string("share_poster.saving", locale: locale) }
        static func saved(locale: Locale) -> String { L10n.string("share_poster.saved", locale: locale) }
        static func share(locale: Locale) -> String { L10n.string("share_poster.share", locale: locale) }
        static func preparingImage(locale: Locale) -> String { L10n.string("share_poster.preparing_image", locale: locale) }
        static func ok(locale: Locale) -> String { L10n.string("share_poster.ok", locale: locale) }
        static func photoAccessRestrictedTitle(locale: Locale) -> String { L10n.string("share_poster.photo_access_restricted.title", locale: locale) }
        static func photoAccessRestrictedMessage(locale: Locale) -> String { L10n.string("share_poster.photo_access_restricted.message", locale: locale) }
        static var renderFailed: LocalizedStringKey { "share_poster.render_failed" }
        static func saveFailed(locale: Locale) -> String { L10n.string("share_poster.save_failed", locale: locale) }
        static func copyLink(locale: Locale) -> String { L10n.string("share_poster.copy_link", locale: locale) }
        static func linkCopied(locale: Locale) -> String { L10n.string("share_poster.link_copied", locale: locale) }
        static func optionsMenu(locale: Locale) -> String { L10n.string("share_poster.menu.options", locale: locale) }
        static func appearanceMenu(locale: Locale) -> String { L10n.string("share_poster.menu.appearance", locale: locale) }
        static func formatMenu(locale: Locale) -> String { L10n.string("share_poster.menu.format", locale: locale) }
        static func qrCode(locale: Locale) -> String { L10n.string("share_poster.toggle.qr", locale: locale) }
        static func appearance(_ appearance: SharePosterAppearance, locale: Locale) -> String {
            L10n.string("share_poster.appearance.\(appearance.rawValue)", locale: locale)
        }
    }

    enum AssetPositionShare {
        static var title: LocalizedStringKey { "asset_position_share.title" }
        static var previewAccessibility: LocalizedStringKey { "asset_position_share.preview_accessibility" }
        static func sharePreviewTitle(symbol: String, locale: Locale) -> String {
            L10n.format("asset_position_share.preview_title_format", locale: locale, symbol)
        }
        static func prepareFailed(locale: Locale) -> String { L10n.string("asset_position_share.prepare_failed", locale: locale) }
        static func entryPrice(locale: Locale) -> String { L10n.string("asset_position_share.entry_price", locale: locale) }
        static func latestPrice(locale: Locale) -> String { L10n.string("asset_position_share.latest_price", locale: locale) }
        static func intradayPL(locale: Locale) -> String { L10n.string("asset_position_share.intraday_pl", locale: locale) }
        static func positionPL(locale: Locale) -> String { L10n.string("asset_position_share.position_pl", locale: locale) }
    }

    enum AssetShare {
        static var title: LocalizedStringKey { "asset_share.title" }
        static var previewAccessibility: LocalizedStringKey { "asset_share.preview_accessibility" }
        static func sharePreviewTitle(symbol: String, locale: Locale) -> String {
            L10n.format("asset_share.preview_title_format", locale: locale, symbol)
        }
        static func open(locale: Locale) -> String { L10n.string("asset_share.open", locale: locale) }
        static func high(locale: Locale) -> String { L10n.string("asset_share.high", locale: locale) }
        static func low(locale: Locale) -> String { L10n.string("asset_share.low", locale: locale) }
        static func volume(locale: Locale) -> String { L10n.string("asset_share.volume", locale: locale) }
    }

    enum PositionCategory {
        static func title(_ category: PositionAssetCategory, locale: Locale) -> String {
            switch category {
            case .stock:
                L10n.string("position.category.stock.title", locale: locale)
            case .etf:
                L10n.string("position.category.etf.title", locale: locale)
            case .option:
                L10n.string("position.category.option.title", locale: locale)
            case .crypto:
                L10n.string("position.category.crypto.title", locale: locale)
            }
        }

        static func chipTitle(_ category: PositionAssetCategory, locale: Locale) -> String {
            switch category {
            case .stock:
                L10n.string("position.category.stock.chip", locale: locale)
            case .etf:
                L10n.string("position.category.etf.chip", locale: locale)
            case .option:
                L10n.string("position.category.option.chip", locale: locale)
            case .crypto:
                L10n.string("position.category.crypto.chip", locale: locale)
            }
        }

        static func emptyTitle(_ category: PositionAssetCategory, locale: Locale) -> String {
            switch category {
            case .stock:
                L10n.string("position.category.stock.empty_title", locale: locale)
            case .etf:
                L10n.string("position.category.etf.empty_title", locale: locale)
            case .option:
                L10n.string("position.category.option.empty_title", locale: locale)
            case .crypto:
                L10n.string("position.category.crypto.empty_title", locale: locale)
            }
        }
    }

    enum Broker {
        static func name(_ provider: BrokerProvider, locale: Locale = .current) -> String {
            switch provider {
            case .alpaca:
                L10n.string("broker.name.alpaca", locale: locale)
            case .longbridge:
                L10n.string("broker.name.longbridge", locale: locale)
            }
        }
        static var brokerLabel: LocalizedStringKey { "broker.label" }
        static func disclosureGrant(_ provider: BrokerProvider, locale: Locale = .current) -> String {
            switch provider {
            case .alpaca:
                L10n.string("vicu_oauth.disclosure.grant", locale: locale)
            case .longbridge:
                L10n.string("broker.longbridge.disclosure_grant", locale: locale)
            }
        }
        static func disclosureDisclaimer(_ provider: BrokerProvider, locale: Locale = .current) -> String {
            switch provider {
            case .alpaca:
                L10n.string("vicu_oauth.disclosure.disclaimer", locale: locale)
            case .longbridge:
                L10n.string("broker.longbridge.disclosure_disclaimer", locale: locale)
            }
        }
        static var longbridgeNetworkNoticeTitle: LocalizedStringKey { "broker.longbridge.network_notice.title" }
        static var longbridgeNetworkNoticeMessage: LocalizedStringKey { "broker.longbridge.network_notice.message" }
        static var longbridgeNetworkNoticeHopProvider: LocalizedStringKey { "broker.longbridge.network_notice.hop_provider" }
        static var longbridgeNetworkNoticeHopLongbridge: LocalizedStringKey { "broker.longbridge.network_notice.hop_longbridge" }
        static var longbridgeNetworkNoticeIllustrationLabel: LocalizedStringKey { "broker.longbridge.network_notice.illustration_label" }
        static var longbridgeNetworkNoticeConfirm: LocalizedStringKey { "broker.longbridge.network_notice.confirm" }
        static func longbridgeLiveAccountHint(locale: Locale = .current) -> String {
            L10n.string("broker.longbridge.live_account_hint", locale: locale)
        }
        static func longbridgePaperConnectedTitle(locale: Locale = .current) -> String {
            L10n.string("broker.longbridge.paper_connected.title", locale: locale)
        }
        static func longbridgePaperConnectedMessage(locale: Locale = .current) -> String {
            L10n.string("broker.longbridge.paper_connected.message", locale: locale)
        }
        static var longbridgePaperConnectedKeepPaper: LocalizedStringKey {
            "broker.longbridge.paper_connected.keep_paper"
        }
        static var longbridgePaperConnectedSwitchLive: LocalizedStringKey {
            "broker.longbridge.paper_connected.switch_live"
        }
    }

    enum Guest {
        static var browseMarkets: LocalizedStringKey { "guest.browse_markets" }
        static var portfolioMessage: LocalizedStringKey { "guest.portfolio.message" }
        static var ordersMessage: LocalizedStringKey { "guest.orders.message" }
        static func status(locale: Locale) -> String {
            L10n.string("guest.account.status", locale: locale)
        }
    }

    enum BrokerSettings {
        static var bootstrapLoading: LocalizedStringKey { "alpaca.bootstrap_loading" }
        static var onboardingTitle: LocalizedStringKey { "alpaca.onboarding_title" }
        static var onboardingHeadline: LocalizedStringKey { "alpaca.onboarding_headline" }
        static var accountType: LocalizedStringKey { "alpaca.account_type" }
        static var connection: LocalizedStringKey { "alpaca.connection" }
        static var environment: LocalizedStringKey { "alpaca.environment" }
        static var latency: LocalizedStringKey { "alpaca.latency" }
        static var endpoint: LocalizedStringKey { "alpaca.endpoint" }
        static var httpStatus: LocalizedStringKey { "alpaca.http_status" }
        static var checkedAt: LocalizedStringKey { "alpaca.checked_at" }
        static var result: LocalizedStringKey { "alpaca.result" }
        static var success: LocalizedStringKey { "alpaca.success" }
        static var failed: LocalizedStringKey { "alpaca.failed" }
        static var accountTypeRow: LocalizedStringKey { "alpaca.account_type_row" }
        static var authorizedAt: LocalizedStringKey { "alpaca.authorized_at" }
        static var connectionChecking: LocalizedStringKey { "alpaca.connection_checking" }
        static var connectionUnchecked: LocalizedStringKey { "alpaca.connection_unchecked" }
        static var connectionFailed: LocalizedStringKey { "alpaca.connection_failed" }
        static var recheckConnection: LocalizedStringKey { "alpaca.recheck_connection" }
        static var connectionDetails: LocalizedStringKey { "alpaca.connection_details" }
        static func connectionOKText(locale: Locale) -> String { L10n.string("alpaca.connection_ok", locale: locale) }
        static func accountIDFormat(_ accountID: String, locale: Locale) -> String {
            L10n.format("alpaca.account_id_format", locale: locale, accountID)
        }
    }

    enum More {
        static var title: LocalizedStringKey { "more.title" }
        static var brokerageSection: LocalizedStringKey { "more.section.brokerage" }
        static var preferencesSection: LocalizedStringKey { "more.section.preferences" }
        static var notificationsRowTitle: LocalizedStringKey { "more.notifications.title" }
        static var settingsRowTitle: LocalizedStringKey { "more.settings.title" }
        static func notificationsOn(locale: Locale) -> String { L10n.string("more.notifications.on", locale: locale) }
        static func notificationsOff(locale: Locale) -> String { L10n.string("more.notifications.off", locale: locale) }
    }

    enum Settings {
        static var privacyPolicy: LocalizedStringKey { "settings.privacy_policy" }
        static var termsOfUse: LocalizedStringKey { "settings.terms_of_use" }
        static var support: LocalizedStringKey { "settings.support" }
        static var privacyAndSupport: LocalizedStringKey { "settings.privacy_and_support" }
        static var about: LocalizedStringKey { "settings.about" }
        static var version: LocalizedStringKey { "settings.version" }
        static var endpoint: LocalizedStringKey { "settings.endpoint" }
        static var title: LocalizedStringKey { "settings.title" }
        static var appearance: LocalizedStringKey { "settings.appearance" }
        static var themeModeFooter: LocalizedStringKey { "settings.theme_mode_footer" }
        static var language: LocalizedStringKey { "settings.language" }
        static var appLanguage: LocalizedStringKey { "settings.app_language" }
        static var languageFooter: LocalizedStringKey { "settings.language_footer" }
        static var trading: LocalizedStringKey { "settings.trading" }
        static var fractionalShares: LocalizedStringKey { "settings.fractional_shares" }
        static var fractionalSharesFooter: LocalizedStringKey { "settings.fractional_shares_footer" }
        static var logoDev: LocalizedStringKey { "settings.logo_dev" }
        static var logoDevEnabled: LocalizedStringKey { "settings.logo_dev_enabled" }
        static var logoDevAPIKeyPlaceholder: LocalizedStringKey { "settings.logo_dev_api_key_placeholder" }
        static var logoDevFooter: LocalizedStringKey { "settings.logo_dev_footer" }
        static var clearLogoDevAPIKey: LocalizedStringKey { "settings.clear_logo_dev_api_key" }
        static var themeSystem: LocalizedStringKey { "settings.theme.system" }
        static var themeDark: LocalizedStringKey { "settings.theme.dark" }
        static var themeLight: LocalizedStringKey { "settings.theme.light" }
        static var languageSystem: LocalizedStringKey { "settings.language.system" }
        static var languageEnglish: LocalizedStringKey { "settings.language.english" }
        static var languageSimplifiedChinese: LocalizedStringKey { "settings.language.simplified_chinese" }
        static func themeSystemText(locale: Locale) -> String { L10n.string("settings.theme.system", locale: locale) }
        static func themeDarkText(locale: Locale) -> String { L10n.string("settings.theme.dark", locale: locale) }
        static func themeLightText(locale: Locale) -> String { L10n.string("settings.theme.light", locale: locale) }
        static func languageSystemText(locale: Locale) -> String { L10n.string("settings.language.system", locale: locale) }
        static func languageEnglishText(locale: Locale) -> String { L10n.string("settings.language.english", locale: locale) }
        static func languageSimplifiedChineseText(locale: Locale) -> String { L10n.string("settings.language.simplified_chinese", locale: locale) }
    }

    enum Signals {
        static var shareTitle: LocalizedStringKey { "signals.share.title" }
        static var sharePreviewAccessibility: LocalizedStringKey { "signals.share.preview_accessibility" }

        static func text(_ key: String, locale: Locale) -> String {
            L10n.string("signals.\(key)", locale: locale)
        }

        static func format(_ key: String, locale: Locale, _ arguments: CVarArg...) -> String {
            let resolvedLocale = AppLocale.resolvedLocale(for: locale)
            return String(format: text(key, locale: resolvedLocale), locale: resolvedLocale, arguments: arguments)
        }

        static func horizon(_ horizon: SignalHorizon, locale: Locale) -> String {
            text("horizon.\(horizon.rawValue)", locale: locale)
        }

        static func action(_ action: SignalAction, locale: Locale) -> String {
            text("action.\(action.rawValue)", locale: locale)
        }
    }

    enum Technicals {
        static var title: LocalizedStringKey { "technicals.title" }

        static func text(_ key: String, locale: Locale) -> String {
            L10n.string("technicals.\(key)", locale: locale)
        }

        static func format(_ key: String, locale: Locale, _ arguments: CVarArg...) -> String {
            let resolvedLocale = AppLocale.resolvedLocale(for: locale)
            return String(format: text(key, locale: resolvedLocale), locale: resolvedLocale, arguments: arguments)
        }
    }

    enum Chart {
        static var sectionTitle: LocalizedStringKey { "chart.section_title" }
        static var line: LocalizedStringKey { "chart.style.line" }
        static var candles: LocalizedStringKey { "chart.style.candles" }
        static var optionsAccessibility: LocalizedStringKey { "chart.options.accessibility" }
        static var tradeMarkers: LocalizedStringKey { "chart.trade_markers.title" }
        static var tradeMarkersFooter: LocalizedStringKey { "chart.trade_markers.footer" }
        static var signalMarkers: LocalizedStringKey { "chart.signal_markers.title" }
        static var signalMarkersFooter: LocalizedStringKey { "chart.signal_markers.footer" }
        static var markersFooter: LocalizedStringKey { "chart.markers.footer" }

        static func rangeToday(locale: Locale = .current) -> String {
            L10n.string("chart.range.today", locale: locale)
        }
        static func rangeLastSession(locale: Locale = .current) -> String {
            L10n.string("chart.range.last_session", locale: locale)
        }
        static func rangePastWeek(locale: Locale = .current) -> String {
            L10n.string("chart.range.past_week", locale: locale)
        }
        static func rangePastMonth(locale: Locale = .current) -> String {
            L10n.string("chart.range.past_month", locale: locale)
        }
        static func rangePastThreeMonths(locale: Locale = .current) -> String {
            L10n.string("chart.range.past_three_months", locale: locale)
        }
        static func rangePastYear(locale: Locale = .current) -> String {
            L10n.string("chart.range.past_year", locale: locale)
        }
        static func rangeYearToDate(locale: Locale = .current) -> String {
            L10n.string("chart.range.year_to_date", locale: locale)
        }

        static func sessionPreMarket(locale: Locale = .current) -> String {
            L10n.string("chart.session.pre_market", locale: locale)
        }
        static func sessionAfterHours(locale: Locale = .current) -> String {
            L10n.string("chart.session.after_hours", locale: locale)
        }
        static func sessionOvernight(locale: Locale = .current) -> String {
            L10n.string("chart.session.overnight", locale: locale)
        }
        static func sessionLastPreMarket(locale: Locale = .current) -> String {
            L10n.string("chart.session.last_pre_market", locale: locale)
        }
        static func sessionLastAfterHours(locale: Locale = .current) -> String {
            L10n.string("chart.session.last_after_hours", locale: locale)
        }
        static func sessionLastOvernight(locale: Locale = .current) -> String {
            L10n.string("chart.session.last_overnight", locale: locale)
        }

        static func timelineOvernight(locale: Locale = .current) -> String {
            L10n.string("chart.timeline.overnight", locale: locale)
        }
        static func timelinePreMarket(locale: Locale = .current) -> String {
            L10n.string("chart.timeline.pre_market", locale: locale)
        }
        static func timelineRegular(locale: Locale = .current) -> String {
            L10n.string("chart.timeline.regular", locale: locale)
        }
        static func timelineAfterHours(locale: Locale = .current) -> String {
            L10n.string("chart.timeline.after_hours", locale: locale)
        }
        static func timelinePrev(locale: Locale = .current) -> String {
            L10n.string("chart.timeline.prev", locale: locale)
        }
        static func timelineUnavailable(locale: Locale = .current) -> String {
            L10n.string("chart.timeline.unavailable", locale: locale)
        }
    }

    enum MarketDataStatus {
        static func liveRegular(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status.live_regular", locale: locale)
        }
        static func liveRegularIEX(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status.live_regular_iex", locale: locale)
        }
        static func closed(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status.closed", locale: locale)
        }
        static func noLive(session: String, locale: Locale = .current) -> String {
            L10n.format("asset_detail.status.no_live_format", locale: locale, session)
        }
        static func sheetTitle(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.title", locale: locale)
        }
        static func sessionLabel(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.session", locale: locale)
        }
        static func feedLabel(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.feed", locale: locale)
        }
        static func chartBasisLabel(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.chart_basis", locale: locale)
        }
        static func chartLive(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.chart_live", locale: locale)
        }
        static func chartPreviousRegular(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.chart_previous_regular", locale: locale)
        }
        static func feedIEX(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.feed_iex", locale: locale)
        }
        static func feedSIP(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.feed_sip", locale: locale)
        }
        static func feedDelayedSIP(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.feed_delayed_sip", locale: locale)
        }
        static func feedOvernight(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.feed_overnight", locale: locale)
        }
        static func feedVicuServer(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.feed_vicu_server", locale: locale)
        }
        static func iexFootnote(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.iex_footnote", locale: locale)
        }
        static func overnightFootnote(locale: Locale = .current) -> String {
            L10n.string("asset_detail.status_sheet.overnight_footnote", locale: locale)
        }
        static func indicativeQuote(locale: Locale = .current) -> String {
            L10n.string("asset_detail.l1.indicative_quote", locale: locale)
        }
        static func lastIndicativeQuote(locale: Locale = .current) -> String {
            L10n.string("asset_detail.l1.last_indicative_quote", locale: locale)
        }
        static func spread(_ value: String, locale: Locale = .current) -> String {
            L10n.format("asset_detail.l1.spread_format", locale: locale, value)
        }
        static func sharesUnit(locale: Locale = .current) -> String {
            L10n.string("asset_detail.l1.shares_unit", locale: locale)
        }
    }

    enum Permissions {
        static var openSettings: LocalizedStringKey { "permissions.open_settings" }
        static var continueAction: LocalizedStringKey { "permissions.continue" }
        static var notificationsOff: LocalizedStringKey { "permissions.notifications.off" }
        static var notificationsPrimer: LocalizedStringKey { "permissions.notifications.primer" }
        static var sampleOrder: LocalizedStringKey { "permissions.notifications.sample_order" }
        static var sampleSignal: LocalizedStringKey { "permissions.notifications.sample_signal" }
        static var sampleTime: LocalizedStringKey { "permissions.notifications.sample_time" }
        static var photosOff: LocalizedStringKey { "permissions.photos.off" }
        static var photosSetting: LocalizedStringKey { "permissions.photos.setting" }
        static var photosAddOnly: LocalizedStringKey { "permissions.photos.add_only" }
        static var liveActivitiesOff: LocalizedStringKey { "permissions.live_activities.off" }
        static var liveActivitiesSetting: LocalizedStringKey { "permissions.live_activities.setting" }
        static var signalsOff: LocalizedStringKey { "permissions.signals.off" }
    }

    enum NotificationSettings {
        static var title: LocalizedStringKey { "notifications.title" }
        static var allowNotifications: LocalizedStringKey { "notifications.allow" }
        static var tradeOrderSubmitted: LocalizedStringKey { "notifications.trade_order_submitted" }
        static var tradeOrderStatus: LocalizedStringKey { "notifications.trade_order_status" }
        static var accountActivity: LocalizedStringKey { "notifications.account_activity" }
        static var preview: LocalizedStringKey { "notifications.preview" }
        static var signalAlerts: LocalizedStringKey { "notifications.signal_alerts" }
        static var signalAlertsShort: LocalizedStringKey { "notifications.signal_alerts.short" }
    }

    enum API {
        static var invalidURL: String { L10n.string("api.invalid_url") }
        static var invalidResponse: String { L10n.string("api.invalid_response") }
        static var emptyResponse: String { L10n.string("api.empty_response") }
        static var cancelled: String { L10n.string("api.cancelled") }
        static func invalidURLText(locale: Locale = .current) -> String { L10n.string("api.invalid_url", locale: locale) }
        static func invalidResponseText(locale: Locale = .current) -> String { L10n.string("api.invalid_response", locale: locale) }
        static func cancelledText(locale: Locale = .current) -> String { L10n.string("api.cancelled", locale: locale) }
        static func transportFailed(_ message: String) -> String {
            L10n.format("api.transport_failed_format", message)
        }
        static func requestFailed(statusCode: Int, message: String) -> String {
            L10n.format("api.request_failed_format", statusCode, message)
        }
        static func requestFailed(statusCode: Int, message: String, locale: Locale) -> String {
            L10n.format("api.request_failed_format", locale: locale, statusCode, message)
        }
        static func decodingFailed(_ message: String) -> String {
            L10n.format("api.decoding_failed_format", message)
        }
        static func sessionExpired(locale: Locale = .current) -> String {
            L10n.string("api.error.session_expired", locale: locale)
        }
        static func permissionDenied(locale: Locale = .current) -> String {
            L10n.string("api.error.permission_denied", locale: locale)
        }
        static func resourceUnavailable(locale: Locale = .current) -> String {
            L10n.string("api.error.resource_unavailable", locale: locale)
        }
        static func requestRejected(locale: Locale = .current) -> String {
            L10n.string("api.error.request_rejected", locale: locale)
        }
        static func rateLimited(locale: Locale = .current) -> String {
            L10n.string("api.error.rate_limited", locale: locale)
        }
        static func serviceUnavailable(locale: Locale = .current) -> String {
            L10n.string("api.error.service_unavailable", locale: locale)
        }
        static func timeout(locale: Locale = .current) -> String {
            L10n.string("api.error.timeout", locale: locale)
        }
        static func networkUnavailable(locale: Locale = .current) -> String {
            L10n.string("api.error.network_unavailable", locale: locale)
        }
        static func networkRequestFailed(locale: Locale = .current) -> String {
            L10n.string("api.error.network_request_failed", locale: locale)
        }
        static func unexpected(locale: Locale = .current) -> String {
            L10n.string("api.error.unexpected", locale: locale)
        }
    }

    enum Tab {
        static var home: LocalizedStringKey { "tab.home" }
        static var markets: LocalizedStringKey { "tab.markets" }
        static var orders: LocalizedStringKey { "tab.orders" }
        static var more: LocalizedStringKey { "tab.more" }
    }

    enum Environment {
        static var paper: LocalizedStringKey { "environment.paper" }
        static var live: LocalizedStringKey { "environment.live" }
        static func paperText(locale: Locale) -> String { L10n.string("environment.paper", locale: locale) }
        static func liveText(locale: Locale) -> String { L10n.string("environment.live", locale: locale) }
    }

    enum Markets {
        static var title: LocalizedStringKey { "markets.title" }
        static var searchTitle: LocalizedStringKey { "markets.search_title" }
        static var segmentDiscover: LocalizedStringKey { "markets.segment.discover" }
        static var segmentWatchlist: LocalizedStringKey { "markets.segment.watchlist" }
        static var segmentTitle: LocalizedStringKey { "markets.segment.title" }
        static var searchNoResults: LocalizedStringKey { "markets.search_no_results" }
        static var searchNoResultsDescription: LocalizedStringKey { "markets.search_no_results_description" }
        static var searchPopularTradesSubtitle: LocalizedStringKey { "markets.search_popular_subtitle.trades" }
        static var searchPopularVolumeSubtitle: LocalizedStringKey { "markets.search_popular_subtitle.volume" }
        static var sortVolume: LocalizedStringKey { "markets.sort.volume" }
        static var sortTrades: LocalizedStringKey { "markets.sort.trades" }
        static var etf: LocalizedStringKey { "markets.category.etf" }
        static var dataUnavailable: LocalizedStringKey { "markets.data_unavailable" }
        static var pullToRefresh: LocalizedStringKey { "markets.pull_to_refresh" }
        static var open: LocalizedStringKey { "markets.open" }
        static var closed: LocalizedStringKey { "markets.closed" }
        static var preMarket: LocalizedStringKey { "markets.pre_market" }
        static var afterHours: LocalizedStringKey { "markets.after_hours" }
        static var overnight: LocalizedStringKey { "markets.overnight" }
        static var regularSession: LocalizedStringKey { "markets.regular_session" }
        static var extendedSession: LocalizedStringKey { "markets.extended_session" }
        static var marketClosed: LocalizedStringKey { "markets.market_closed" }
        static var nextClose: LocalizedStringKey { "markets.next_close" }
        static var nextOpen: LocalizedStringKey { "markets.next_open" }
        static var indexProxySource: LocalizedStringKey { "markets.index_proxy_source" }
        static var indexProxyDescription: LocalizedStringKey { "markets.index_proxy_description" }
        static var favorites: LocalizedStringKey { "markets.favorites" }
        static var popular: LocalizedStringKey { "markets.popular" }
        static var leaders: LocalizedStringKey { "markets.leaders" }
        static var noActivityData: LocalizedStringKey { "markets.no_activity_data" }
        static var volume: LocalizedStringKey { "markets.volume" }
        static var retry: LocalizedStringKey { "markets.retry" }

        static var pulseAskCopilot: LocalizedStringKey { "markets.pulse.ask_copilot" }
        static var dynamicsTitle: LocalizedStringKey { "markets.dynamics.title" }
        static var dynamicsOpenHint: LocalizedStringKey { "markets.dynamics.open_hint" }
        static var dynamicsUnavailable: LocalizedStringKey { "markets.dynamics.unavailable" }
        static var dynamicsSegmentInsights: LocalizedStringKey { "markets.dynamics.segment_insights" }
        static var dynamicsSegmentTemperature: LocalizedStringKey { "markets.dynamics.segment_temperature" }
        static var dynamicsIndexChange: LocalizedStringKey { "markets.dynamics.index_change" }
        static var temperatureSectionDimensions: LocalizedStringKey { "markets.temperature.section_dimensions" }
        static var temperatureSectionHistory: LocalizedStringKey { "markets.temperature.section_history" }
        static var temperatureSectionContribution: LocalizedStringKey { "markets.temperature.section_contribution" }
        static var temperatureRangeMonth: LocalizedStringKey { "markets.temperature.range_month" }
        static var temperatureRangeAll: LocalizedStringKey { "markets.temperature.range_all" }
        static var temperatureRangeLabel: LocalizedStringKey { "markets.temperature.range_label" }
        static var temperatureLevelFreezing: LocalizedStringKey { "markets.temperature.level_freezing" }
        static var temperatureLevelCold: LocalizedStringKey { "markets.temperature.level_cold" }
        static var temperatureLevelMild: LocalizedStringKey { "markets.temperature.level_mild" }
        static var temperatureLevelWarm: LocalizedStringKey { "markets.temperature.level_warm" }
        static var temperatureLevelHot: LocalizedStringKey { "markets.temperature.level_hot" }
        static var temperatureKindFear: LocalizedStringKey { "markets.temperature.kind_fear" }
        static var temperatureKindTrend: LocalizedStringKey { "markets.temperature.kind_trend" }
        static var temperatureKindBreadth: LocalizedStringKey { "markets.temperature.kind_breadth" }
        static var temperatureKindFlow: LocalizedStringKey { "markets.temperature.kind_flow" }
        static var temperatureKindOptions: LocalizedStringKey { "markets.temperature.kind_options" }
        static var temperatureKindHaven: LocalizedStringKey { "markets.temperature.kind_haven" }
        static var pulseSectionNews: LocalizedStringKey { "markets.pulse.section_news" }
        static var pulseSectionWatch: LocalizedStringKey { "markets.pulse.section_watch" }
        static var pulseSectionTape: LocalizedStringKey { "markets.pulse.section_tape" }
        static var pulseSectionMainLines: LocalizedStringKey { "markets.pulse.section_main_lines" }
        static var pulseFlowInflow: LocalizedStringKey { "markets.pulse.flow_inflow" }
        static var pulseFlowOutflow: LocalizedStringKey { "markets.pulse.flow_outflow" }
        static var pulseFlowDivergence: LocalizedStringKey { "markets.pulse.flow_divergence" }
        static var pulseIndexVsMA20: LocalizedStringKey { "markets.pulse.index_vs_ma20" }
        static var themesTitle: LocalizedStringKey { "markets.themes.title" }
        static var themesSortLabel: LocalizedStringKey { "markets.themes.sort_label" }
        static var themesSortGainers: LocalizedStringKey { "markets.themes.sort.gainers" }
        static var themesSortLosers: LocalizedStringKey { "markets.themes.sort.losers" }
        static var themesSortFeatured: LocalizedStringKey { "markets.themes.sort.featured" }
        static var themesSortHot: LocalizedStringKey { "markets.themes.sort.hot" }
        static var themesSortBreadth: LocalizedStringKey { "markets.themes.sort.breadth" }
        static var themeHeatRank: LocalizedStringKey { "markets.themes.heat.rank_label" }
        static var themeHeatChange5D: LocalizedStringKey { "markets.themes.heat.change_5d" }
        static var themeHeatChange20D: LocalizedStringKey { "markets.themes.heat.change_20d" }
        static var themesSearchPrompt: LocalizedStringKey { "markets.themes.search_prompt" }
        static var themesEmpty: LocalizedStringKey { "markets.themes.empty" }
        static var themesLoadFailed: LocalizedStringKey { "markets.themes.load_failed" }
        static var portfolioExposureTitle: LocalizedStringKey { "markets.portfolio_exposure.title" }
        static var portfolioExposureSubtitle: LocalizedStringKey { "markets.portfolio_exposure.subtitle" }
        static var themeHeldPrefix: LocalizedStringKey { "markets.theme.held_prefix" }
        static var themeHeldBadge: LocalizedStringKey { "markets.theme.held_badge" }
        static var themeBriefTitle: LocalizedStringKey { "markets.theme.brief_title" }
        static var themeBriefPending: LocalizedStringKey { "markets.theme.brief_pending" }
        static var themeBriefSlotPreMarket: LocalizedStringKey { "markets.theme.brief_slot_pre_market" }
        static var themeBriefSlotIntraday: LocalizedStringKey { "markets.theme.brief_slot_intraday" }
        static var themeBriefSlotPostMarket: LocalizedStringKey { "markets.theme.brief_slot_post_market" }
        static var themeBriefSectionWhyUp: LocalizedStringKey { "markets.theme.brief_section_why_up" }
        static var themeBriefSectionWhyDown: LocalizedStringKey { "markets.theme.brief_section_why_down" }
        static var themeBriefSectionSummary: LocalizedStringKey { "markets.theme.brief_section_summary" }
        static var themeBriefSectionPoints: LocalizedStringKey { "markets.theme.brief_section_points" }
        static var themeBriefSectionWatch: LocalizedStringKey { "markets.theme.brief_section_watch" }
        static var themeBriefSectionSources: LocalizedStringKey { "markets.theme.brief_section_sources" }
        static var themeBriefChangeWhenWritten: LocalizedStringKey { "markets.theme.brief_change_when_written" }
        static var themeBriefDisclaimer: LocalizedStringKey { "markets.theme.brief_disclaimer" }
        static var themeBriefOpenHint: LocalizedStringKey { "markets.theme.brief_open_hint" }
        static var themeBriefUnavailable: LocalizedStringKey { "markets.theme.brief_unavailable" }

        static var insightTitle: LocalizedStringKey { "markets.insight.title" }
        static var insightPending: LocalizedStringKey { "markets.insight.pending" }
        static var insightUnavailable: LocalizedStringKey { "markets.insight.unavailable" }
        static var insightOpenHint: LocalizedStringKey { "markets.insight.open_hint" }
        static var insightSectionDrivers: LocalizedStringKey { "markets.insight.section_drivers" }
        static var insightSectionValuation: LocalizedStringKey { "markets.insight.section_valuation" }
        static var insightSectionLevels: LocalizedStringKey { "markets.insight.section_levels" }
        static var insightSectionTrendFigures: LocalizedStringKey { "markets.insight.section_trend_figures" }
        static var insightSectionValuationFigures: LocalizedStringKey { "markets.insight.section_valuation_figures" }
        static var insightFigurePrice: LocalizedStringKey { "markets.insight.figure_price" }
        static var insightFigureDayChange: LocalizedStringKey { "markets.insight.figure_day_change" }
        static var insightFigureMA20: LocalizedStringKey { "markets.insight.figure_ma20" }
        static var insightFigureMA50: LocalizedStringKey { "markets.insight.figure_ma50" }
        static var insightFigureRange20: LocalizedStringKey { "markets.insight.figure_range_20" }
        static var insightFigureRange60: LocalizedStringKey { "markets.insight.figure_range_60" }
        static var insightFigureChange5: LocalizedStringKey { "markets.insight.figure_change_5" }
        static var insightFigureChange10: LocalizedStringKey { "markets.insight.figure_change_10" }
        static var insightFigureChange30: LocalizedStringKey { "markets.insight.figure_change_30" }
        static var insightFigureChangeHalfYear: LocalizedStringKey { "markets.insight.figure_change_half_year" }
        static var insightFigureChangeYTD: LocalizedStringKey { "markets.insight.figure_change_ytd" }
        static var insightFigureUpDownVolume: LocalizedStringKey { "markets.insight.figure_up_down_volume" }
        static var insightFigureMarketCap: LocalizedStringKey { "markets.insight.figure_market_cap" }
        static var insightFigurePE: LocalizedStringKey { "markets.insight.figure_pe" }
        static var insightFigurePB: LocalizedStringKey { "markets.insight.figure_pb" }
        static var insightFigureDividendYield: LocalizedStringKey { "markets.insight.figure_dividend_yield" }
        static var insightFigureTurnoverRate: LocalizedStringKey { "markets.insight.figure_turnover_rate" }
        static var insightFigureVolumeRatio: LocalizedStringKey { "markets.insight.figure_volume_ratio" }
        static var insightFigureNetInflow: LocalizedStringKey { "markets.insight.figure_net_inflow" }
        static var insightFigureLargeNetInflow: LocalizedStringKey { "markets.insight.figure_large_net_inflow" }
        static var insightLevelHigh60: LocalizedStringKey { "markets.insight.level_high_60" }
        static var insightLevelHigh20: LocalizedStringKey { "markets.insight.level_high_20" }
        static var insightLevelMA50: LocalizedStringKey { "markets.insight.level_ma50" }
        static var insightLevelMA20: LocalizedStringKey { "markets.insight.level_ma20" }
        static var insightLevelPrice: LocalizedStringKey { "markets.insight.level_price" }
        static var insightLevelLow20: LocalizedStringKey { "markets.insight.level_low_20" }
        static var insightLevelLow60: LocalizedStringKey { "markets.insight.level_low_60" }
        static var themeAlpacaVerifiedFootnote: LocalizedStringKey { "markets.theme.alpaca_verified_footnote" }
    }

    enum Assistant {
        static var title: LocalizedStringKey { "assistant.title" }
        static var scopePickerLabel: LocalizedStringKey { "assistant.scope_picker.label" }
        static var composerPlaceholder: LocalizedStringKey { "assistant.composer.placeholder" }
        static var composerLimit: LocalizedStringKey { "assistant.composer.limit" }
        static var generating: LocalizedStringKey { "assistant.generating" }
        static var send: LocalizedStringKey { "assistant.send" }
        static var stop: LocalizedStringKey { "assistant.stop" }
        static var regenerate: LocalizedStringKey { "assistant.regenerate" }
        static var interrupted: LocalizedStringKey { "assistant.interrupted" }
        static var stopped: LocalizedStringKey { "assistant.stopped" }
        static var truncated: LocalizedStringKey { "assistant.truncated" }
        static var newTask: LocalizedStringKey { "assistant.new_task" }
        static var unavailableTitle: LocalizedStringKey { "assistant.unavailable.title" }
        static var unavailableSignIn: LocalizedStringKey { "assistant.unavailable.sign_in" }
        static var unavailableLoadFailed: LocalizedStringKey { "assistant.unavailable.load_failed" }
    }

    enum Search {
        static var recentTitle: LocalizedStringKey { "search.recent_title" }
        static var badgeHeld: LocalizedStringKey { "search.badge.held" }
        static var showMoreTrending: LocalizedStringKey { "search.show_more_trending" }
        static var scopeAll: LocalizedStringKey { "search.scope.all" }
        static var scopeSaved: LocalizedStringKey { "search.scope.saved" }
        static var scopeFractional: LocalizedStringKey { "search.scope.fractional" }
        static var syncingCatalog: LocalizedStringKey { "search.syncing_catalog" }
        static var resetScope: LocalizedStringKey { "search.reset_scope" }
        static var directOpenSubtitle: LocalizedStringKey { "search.direct_open.subtitle" }
        static var prompt: LocalizedStringKey { "search.prompt" }
        static var loadFailedTitle: LocalizedStringKey { "search.load_failed.title" }
        static var loadFailedDescription: LocalizedStringKey { "search.load_failed.description" }

        static func directOpenTitle(symbol: String, locale: Locale = .current) -> String {
            L10n.format("search.direct_open.title_format", locale: locale, symbol)
        }
    }

    enum Watchlists {
        static var title: LocalizedStringKey { "watchlists.title" }
        static var actionsTitle: LocalizedStringKey { "watchlists.actions.title" }
        static var createTitle: LocalizedStringKey { "watchlists.create.title" }
        static var editTitle: LocalizedStringKey { "watchlists.edit.title" }
        static var createAction: LocalizedStringKey { "watchlists.create.action" }
        static var saveAction: LocalizedStringKey { "watchlists.save.action" }
        static var deleteAction: LocalizedStringKey { "watchlists.delete.action" }
        static var deleteConfirmTitle: LocalizedStringKey { "watchlists.delete.confirm.title" }
        static var nameTitle: LocalizedStringKey { "watchlists.name.title" }
        static var namePlaceholder: LocalizedStringKey { "watchlists.name.placeholder" }
        static var currentAssetsTitle: LocalizedStringKey { "watchlists.current_assets.title" }
        static var availableAssetsTitle: LocalizedStringKey { "watchlists.available_assets.title" }
        static var assetSearchPrompt: LocalizedStringKey { "watchlists.asset_search.prompt" }
        static var addSymbolTitle: LocalizedStringKey { "watchlists.add_symbol.title" }
        static var removeSymbolAction: LocalizedStringKey { "watchlists.remove_symbol.action" }
        static var noAssetsTitle: LocalizedStringKey { "watchlists.no_assets.title" }
        static var noAssetsDescription: LocalizedStringKey { "watchlists.no_assets.description" }
        static var sortTitle: LocalizedStringKey { "watchlists.sort.title" }
        static var sortCustom: LocalizedStringKey { "watchlists.sort.custom" }
        static var sortGainers: LocalizedStringKey { "watchlists.sort.gainers" }
        static var sortLosers: LocalizedStringKey { "watchlists.sort.losers" }
        static var sortSymbol: LocalizedStringKey { "watchlists.sort.symbol" }
        static var quotesFailed: LocalizedStringKey { "watchlists.quotes_failed" }
        static var priceUnavailable: LocalizedStringKey { "watchlists.price_unavailable" }
        static var changeToggleHint: LocalizedStringKey { "watchlists.change_toggle.hint" }
        static var editSymbolsAction: LocalizedStringKey { "watchlists.edit_symbols.action" }
        static var addToListAction: LocalizedStringKey { "watchlists.add_to_list.action" }
        static var moveToTopAction: LocalizedStringKey { "watchlists.move_to_top.action" }
        static var deleteListAction: LocalizedStringKey { "watchlists.delete_list.action" }
        static var selectAll: LocalizedStringKey { "watchlists.select_all" }
        static var deselectAll: LocalizedStringKey { "watchlists.deselect_all" }
        static var editDone: LocalizedStringKey { "watchlists.edit.done" }
        static var fromPositionsTitle: LocalizedStringKey { "watchlists.from_positions.title" }

        static func sessionEnds(session: String, time: String, locale: Locale) -> String {
            L10n.format("watchlists.session.ends_format", locale: locale, session, time)
        }

        static func sessionOpens(session: String, time: String, locale: Locale) -> String {
            L10n.format("watchlists.session.opens_format", locale: locale, session, time)
        }

        static func removeSelected(_ count: Int, locale: Locale) -> String {
            L10n.format("watchlists.remove_selected_format", locale: locale, count)
        }

        static func removeSelectedConfirm(_ count: Int, name: String, locale: Locale) -> String {
            L10n.format("watchlists.remove_selected.confirm_format", locale: locale, count, name)
        }

        static func addSymbolNamed(_ symbol: String, locale: Locale) -> String {
            L10n.format("watchlists.add_symbol_named_format", locale: locale, symbol)
        }

        static func addToListsTitle(symbol: String, locale: Locale) -> String {
            L10n.format("watchlists.add_to_lists.title_format", locale: locale, symbol)
        }

        static func symbolsAddedToast(name: String, locale: Locale) -> String {
            L10n.format("watchlists.symbols_added_format", locale: locale, name)
        }

        static func assetCount(_ count: Int, locale: Locale) -> String {
            L10n.format("watchlists.asset_count_format", locale: locale, count)
        }

        static func createdToast(name: String, locale: Locale) -> String {
            L10n.format("watchlists.toast.created_format", locale: locale, name)
        }

        static func updatedToast(name: String, locale: Locale) -> String {
            L10n.format("watchlists.toast.updated_format", locale: locale, name)
        }

        static func deletedToast(name: String, locale: Locale) -> String {
            L10n.format("watchlists.toast.deleted_format", locale: locale, name)
        }

        static func symbolAddedToast(symbol: String, locale: Locale) -> String {
            L10n.format("watchlists.toast.symbol_added_format", locale: locale, symbol)
        }

        static func symbolRemovedToast(symbol: String, locale: Locale) -> String {
            L10n.format("watchlists.toast.symbol_removed_format", locale: locale, symbol)
        }

        static func deleteConfirmDetail(symbolCount: Int, locale: Locale) -> String {
            guard symbolCount > 0 else {
                return L10n.string("watchlists.delete.confirm.detail_empty", locale: locale)
            }
            return L10n.format("watchlists.delete.confirm.detail_format", locale: locale, symbolCount)
        }

        static func duplicateSymbol(symbol: String, locale: Locale) -> String {
            L10n.format("watchlists.duplicate_symbol_format", locale: locale, symbol)
        }

        static func invalidSymbol(locale: Locale) -> String {
            L10n.string("watchlists.invalid_symbol", locale: locale)
        }

        static func nameRequired(locale: Locale) -> String {
            L10n.string("watchlists.name.required", locale: locale)
        }

        static func nameTaken(locale: Locale) -> String {
            L10n.string("watchlists.name.taken", locale: locale)
        }

        static func limitReached(locale: Locale) -> String {
            L10n.string("watchlists.limit_reached", locale: locale)
        }

        static func defaultName(locale: Locale) -> String {
            L10n.string("watchlists.default_name", locale: locale)
        }

        static var importAction: LocalizedStringKey { "watchlists.import.action" }

        static func imported(symbolCount: Int, broker: String, locale: Locale) -> String {
            L10n.format("watchlists.import.added_format", locale: locale, symbolCount, broker)
        }

        static func importSkipped(symbolCount: Int, locale: Locale) -> String {
            L10n.format("watchlists.import.skipped_format", locale: locale, symbolCount)
        }

        static func importNothingNew(locale: Locale) -> String {
            L10n.string("watchlists.import.nothing_new", locale: locale)
        }

        static var reauthorizeTitle: LocalizedStringKey { "watchlists.reauthorize.title" }

        static func permissionRequired(provider: String, locale: Locale) -> String {
            let trimmed = provider.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return L10n.string("watchlists.error.permission_required", locale: locale)
            }
            return L10n.format("watchlists.error.permission_required_provider_format", locale: locale, trimmed)
        }

        static func localMergeSkipped(symbolCount: Int, locale: Locale) -> String {
            L10n.format("watchlists.notice.local_skipped_format", locale: locale, symbolCount)
        }
    }

    enum Orders {
        static var title: LocalizedStringKey { "orders.title" }
        static var loadFailedTitle: LocalizedStringKey { "orders.load_failed_title" }
        static var recentTitle: LocalizedStringKey { "orders.recent.title" }
        static var recentEmptyTitle: LocalizedStringKey { "orders.recent.empty.title" }
        static var recentEmptyDescription: LocalizedStringKey { "orders.recent.empty.description" }
        static var emptyTitle: LocalizedStringKey { "orders.empty.title" }
        static var emptyDescription: LocalizedStringKey { "orders.empty.description" }
        static var filteredEmptyTitle: LocalizedStringKey { "orders.filtered.empty.title" }
        static var filteredEmptyDescription: LocalizedStringKey { "orders.filtered.empty.description" }
        static var filterReset: LocalizedStringKey { "orders.filter.reset" }
        static var filterApply: LocalizedStringKey { "orders.filter.apply" }
        static var filterStatus: LocalizedStringKey { "orders.filter.status" }
        static var filterTime: LocalizedStringKey { "orders.filter.time" }
        static var filterStartDate: LocalizedStringKey { "orders.filter.start_date" }
        static var filterEndDate: LocalizedStringKey { "orders.filter.end_date" }
        static var filterSymbols: LocalizedStringKey { "orders.filter.symbols" }
        static var filterNoSymbols: LocalizedStringKey { "orders.filter.no_symbols" }
        static var filterSide: LocalizedStringKey { "orders.filter.side" }
        static var replacePriceTitle: LocalizedStringKey { "orders.replace_price.title" }
        static var currentPrice: LocalizedStringKey { "orders.price.current" }
        static func filterTitle(locale: Locale) -> String { L10n.string("orders.filter.title", locale: locale) }
        static func filterActiveCount(_ count: Int, locale: Locale) -> String { L10n.format("orders.filter.active_count_format", locale: locale, count) }
        static func filterReset(locale: Locale) -> String { L10n.string("orders.filter.reset", locale: locale) }
        static func filterApply(locale: Locale) -> String { L10n.string("orders.filter.apply", locale: locale) }
        static func filterStatus(locale: Locale) -> String { L10n.string("orders.filter.status", locale: locale) }
        static func filterTime(locale: Locale) -> String { L10n.string("orders.filter.time", locale: locale) }
        static func filterStartDate(locale: Locale) -> String { L10n.string("orders.filter.start_date", locale: locale) }
        static func filterEndDate(locale: Locale) -> String { L10n.string("orders.filter.end_date", locale: locale) }
        static func filterSymbols(locale: Locale) -> String { L10n.string("orders.filter.symbols", locale: locale) }
        static func filterNoSymbols(locale: Locale) -> String { L10n.string("orders.filter.no_symbols", locale: locale) }
        static func filterSide(locale: Locale) -> String { L10n.string("orders.filter.side", locale: locale) }
        static func filterAll(locale: Locale) -> String { L10n.string("orders.filter.all", locale: locale) }
        static func filterOpen(locale: Locale) -> String { L10n.string("orders.filter.open", locale: locale) }
        static func filterFilled(locale: Locale) -> String { L10n.string("orders.filter.filled", locale: locale) }
        static func filterCanceled(locale: Locale) -> String { L10n.string("orders.filter.canceled", locale: locale) }
        static func filterOther(locale: Locale) -> String { L10n.string("orders.filter.other", locale: locale) }
        static func filterTimeAll(locale: Locale) -> String { L10n.string("orders.filter.time.all", locale: locale) }
        static func filterTimeLastWeek(locale: Locale) -> String { L10n.string("orders.filter.time.last_week", locale: locale) }
        static func filterTimeLastMonth(locale: Locale) -> String { L10n.string("orders.filter.time.last_month", locale: locale) }
        static func filterTimeLastThreeMonths(locale: Locale) -> String { L10n.string("orders.filter.time.last_three_months", locale: locale) }
        static func filterTimeCustom(locale: Locale) -> String { L10n.string("orders.filter.time.custom", locale: locale) }
        static func filterAllSymbols(locale: Locale) -> String { L10n.string("orders.filter.all_symbols", locale: locale) }
        static func filterSymbolSearchPlaceholder(locale: Locale) -> String { L10n.string("orders.filter.symbol_search_placeholder", locale: locale) }
        static func filterSymbolNoMatches(locale: Locale) -> String { L10n.string("orders.filter.symbol_no_matches", locale: locale) }
        static func filterSymbolSelectionCount(_ count: Int, locale: Locale) -> String { L10n.format("orders.filter.symbol_selection_count_format", locale: locale, count) }
        static func filterSideAll(locale: Locale) -> String { L10n.string("orders.filter.side.all", locale: locale) }
        static func filterSideBuy(locale: Locale) -> String { L10n.string("orders.filter.side.buy", locale: locale) }
        static func filterSideSell(locale: Locale) -> String { L10n.string("orders.filter.side.sell", locale: locale) }
        static func quantityPrefix(locale: Locale) -> String { L10n.string("orders.quantity_prefix", locale: locale) }
        static func notionalPrefix(locale: Locale) -> String { L10n.string("orders.notional_prefix", locale: locale) }
        static func extendedHoursTag(locale: Locale) -> String { L10n.string("orders.extended_hours_tag", locale: locale) }
        static func actionMenu(locale: Locale) -> String { L10n.string("orders.action.menu", locale: locale) }
        static func cancelOrder(locale: Locale) -> String { L10n.string("orders.action.cancel", locale: locale) }
        static func replacePrice(locale: Locale) -> String { L10n.string("orders.action.replace_price", locale: locale) }
        static func savePrice(locale: Locale) -> String { L10n.string("orders.action.save_price", locale: locale) }
        static func cancelSheetTitle(locale: Locale) -> String { L10n.string("orders.cancel.sheet.title", locale: locale) }
        static func cancelHoldSubmitting(locale: Locale) -> String { L10n.string("orders.cancel.sheet.hold_submitting", locale: locale) }
        static func cancelRequestedToast(symbol: String, locale: Locale) -> String { L10n.format("orders.toast.cancel_requested_format", locale: locale, symbol) }
        static func priceReplacedToast(symbol: String, locale: Locale) -> String { L10n.format("orders.toast.price_replaced_format", locale: locale, symbol) }
        static func actionNotCancelable(locale: Locale) -> String { L10n.string("orders.error.not_cancelable", locale: locale) }
        static func actionNotReplaceable(locale: Locale) -> String { L10n.string("orders.error.not_replaceable", locale: locale) }
        static func invalidPrice(locale: Locale) -> String { L10n.string("orders.error.invalid_price", locale: locale) }
        static func noChanges(locale: Locale) -> String { L10n.string("orders.error.no_changes", locale: locale) }
        static func invalidQuantity(locale: Locale) -> String { L10n.string("orders.error.invalid_quantity", locale: locale) }
        static func quantityBelowFilled(_ filled: String, locale: Locale) -> String { L10n.format("orders.error.quantity_below_filled_format", locale: locale, filled) }
        static func gtcRequiresWholeShares(locale: Locale) -> String { L10n.string("orders.error.gtc_requires_whole_shares", locale: locale) }
        static func modifyFilledHint(_ filled: String, locale: Locale) -> String { L10n.format("orders.modify.filled_hint_format", locale: locale, filled) }

        enum Detail {
            static var navigationTitle: LocalizedStringKey { "orders.detail.navigation_title" }
            static var errorTitle: LocalizedStringKey { "orders.detail.error_title" }
            static var retry: LocalizedStringKey { "orders.detail.retry" }
            static var quantity: LocalizedStringKey { "orders.detail.quantity" }
            static var notional: LocalizedStringKey { "orders.detail.notional" }
            static var filledQuantity: LocalizedStringKey { "orders.detail.filled_quantity" }
            static var timeInForce: LocalizedStringKey { "orders.detail.time_in_force" }
            static var extendedHours: LocalizedStringKey { "orders.detail.extended_hours" }
            static var orderType: LocalizedStringKey { "orders.detail.order_type" }
            static var orderClass: LocalizedStringKey { "orders.detail.order_class" }
            static var limitPrice: LocalizedStringKey { "orders.detail.limit_price" }
            static var stopPrice: LocalizedStringKey { "orders.detail.stop_price" }
            static var takeProfitPrice: LocalizedStringKey { "orders.detail.take_profit_price" }
            static var stopLossPrice: LocalizedStringKey { "orders.detail.stop_loss_price" }
            static var trailPrice: LocalizedStringKey { "orders.detail.trail_price" }
            static var trailPercent: LocalizedStringKey { "orders.detail.trail_percent" }
            static var highWaterMark: LocalizedStringKey { "orders.detail.high_water_mark" }
            static var createdAt: LocalizedStringKey { "orders.detail.created_at" }
            static var updatedAt: LocalizedStringKey { "orders.detail.updated_at" }
            static var submittedAt: LocalizedStringKey { "orders.detail.submitted_at" }
            static var filledAt: LocalizedStringKey { "orders.detail.filled_at" }
            static var expiredAt: LocalizedStringKey { "orders.detail.expired_at" }
            static var canceledAt: LocalizedStringKey { "orders.detail.canceled_at" }
            static var failedAt: LocalizedStringKey { "orders.detail.failed_at" }
            static var replacedAt: LocalizedStringKey { "orders.detail.replaced_at" }
            static var expiresAt: LocalizedStringKey { "orders.detail.expires_at" }
            static var orderID: LocalizedStringKey { "orders.detail.order_id" }
            static var clientOrderID: LocalizedStringKey { "orders.detail.client_order_id" }
            static var assetID: LocalizedStringKey { "orders.detail.asset_id" }
            static var assetClass: LocalizedStringKey { "orders.detail.asset_class" }
            static var positionIntent: LocalizedStringKey { "orders.detail.position_intent" }
            static var replacedBy: LocalizedStringKey { "orders.detail.replaced_by" }
            static var replaces: LocalizedStringKey { "orders.detail.replaces" }
            static var source: LocalizedStringKey { "orders.detail.source" }
            static var subtag: LocalizedStringKey { "orders.detail.subtag" }
            static var legs: LocalizedStringKey { "orders.detail.legs" }
            static var side: LocalizedStringKey { "orders.detail.side" }
            static var averageFillPrice: LocalizedStringKey { "orders.detail.average_fill_price" }
            static var status: LocalizedStringKey { "orders.detail.status" }
            static var orderAmount: LocalizedStringKey { "orders.detail.order_amount" }
            static var filledAmount: LocalizedStringKey { "orders.detail.filled_amount" }
            static var session: LocalizedStringKey { "orders.detail.session" }
            static var additionalDetails: LocalizedStringKey { "orders.detail.additional_details" }
            static var realizedPL: LocalizedStringKey { "orders.detail.realized_pl" }
            static var unrealizedPL: LocalizedStringKey { "orders.detail.unrealized_pl" }
            static var avgBuyPrice: LocalizedStringKey { "orders.detail.avg_buy_price" }
            static var avgSellPrice: LocalizedStringKey { "orders.detail.avg_sell_price" }
            static var avgEntryPrice: LocalizedStringKey { "orders.detail.avg_entry_price" }
            static var avgExitPrice: LocalizedStringKey { "orders.detail.avg_exit_price" }
            static var marketValue: LocalizedStringKey { "orders.detail.market_value" }
            static var livePrice: LocalizedStringKey { "orders.detail.live_price" }
            static var priceGap: LocalizedStringKey { "orders.detail.price_gap" }
            static func closedQuantity(_ quantity: String, locale: Locale) -> String {
                L10n.format("orders.detail.closed_quantity_format", locale: locale, quantity)
            }
            static func openQuantity(_ quantity: String, locale: Locale) -> String {
                L10n.format("orders.detail.open_quantity_format", locale: locale, quantity)
            }
            static func matchedQuantity(_ quantity: String, locale: Locale) -> String {
                L10n.format("orders.detail.matched_quantity_format", locale: locale, quantity)
            }
            static func positionIntentBuyToOpen(locale: Locale) -> String { L10n.string("orders.detail.position_intent.buy_to_open", locale: locale) }
            static func positionIntentBuyToClose(locale: Locale) -> String { L10n.string("orders.detail.position_intent.buy_to_close", locale: locale) }
            static func positionIntentSellToOpen(locale: Locale) -> String { L10n.string("orders.detail.position_intent.sell_to_open", locale: locale) }
            static func positionIntentSellToClose(locale: Locale) -> String { L10n.string("orders.detail.position_intent.sell_to_close", locale: locale) }
            static func assetClassEquity(locale: Locale) -> String { L10n.string("orders.detail.asset_class.us_equity", locale: locale) }
            static func assetClassOption(locale: Locale) -> String { L10n.string("orders.detail.asset_class.us_option", locale: locale) }
            static func assetClassCrypto(locale: Locale) -> String { L10n.string("orders.detail.asset_class.crypto", locale: locale) }
            static func yes(locale: Locale) -> String { L10n.string("orders.detail.yes", locale: locale) }
            static func no(locale: Locale) -> String { L10n.string("orders.detail.no", locale: locale) }
            static func sideBuy(locale: Locale) -> String { L10n.string("orders.detail.side.buy", locale: locale) }
            static func sideSell(locale: Locale) -> String { L10n.string("orders.detail.side.sell", locale: locale) }
            static func statusFilled(locale: Locale) -> String { L10n.string("orders.detail.status.filled", locale: locale) }
            static func statusPartiallyFilled(locale: Locale) -> String { L10n.string("orders.detail.status.partially_filled", locale: locale) }
            static func statusAccepted(locale: Locale) -> String { L10n.string("orders.detail.status.accepted", locale: locale) }
            static func statusHeld(locale: Locale) -> String { L10n.string("orders.detail.status.held", locale: locale) }
            static func statusPendingCancel(locale: Locale) -> String { L10n.string("orders.detail.status.pending_cancel", locale: locale) }
            static func statusPendingReplace(locale: Locale) -> String { L10n.string("orders.detail.status.pending_replace", locale: locale) }
            static func statusReplaced(locale: Locale) -> String { L10n.string("orders.detail.status.replaced", locale: locale) }
            static func statusStopped(locale: Locale) -> String { L10n.string("orders.detail.status.stopped", locale: locale) }
            static func statusSuspended(locale: Locale) -> String { L10n.string("orders.detail.status.suspended", locale: locale) }
            static func statusCanceled(locale: Locale) -> String { L10n.string("orders.detail.status.canceled", locale: locale) }
            static func roleTakeProfit(locale: Locale) -> String { L10n.string("orders.role.take_profit", locale: locale) }
            static func roleStopLoss(locale: Locale) -> String { L10n.string("orders.role.stop_loss", locale: locale) }
            static func roleBracket(locale: Locale) -> String { L10n.string("orders.role.bracket", locale: locale) }
            static var linkedLegs: LocalizedStringKey { "orders.detail.linked_legs" }
            static func orderClassSimple(locale: Locale) -> String { L10n.string("orders.detail.order_class.simple", locale: locale) }
            static func orderClassBracket(locale: Locale) -> String { L10n.string("orders.detail.order_class.bracket", locale: locale) }
            static func orderClassOCO(locale: Locale) -> String { L10n.string("orders.detail.order_class.oco", locale: locale) }
            static func orderClassOTO(locale: Locale) -> String { L10n.string("orders.detail.order_class.oto", locale: locale) }
            static func orderClassMultiLeg(locale: Locale) -> String { L10n.string("orders.detail.order_class.mleg", locale: locale) }
            static func statusExpired(locale: Locale) -> String { L10n.string("orders.detail.status.expired", locale: locale) }
            static func statusFailed(locale: Locale) -> String { L10n.string("orders.detail.status.failed", locale: locale) }
            static func orderTypeMarket(locale: Locale) -> String { L10n.string("orders.detail.order_type.market", locale: locale) }
            static func orderTypeLimit(locale: Locale) -> String { L10n.string("orders.detail.order_type.limit", locale: locale) }
            static func orderTypeStop(locale: Locale) -> String { L10n.string("orders.detail.order_type.stop", locale: locale) }
            static func orderTypeStopLimit(locale: Locale) -> String { L10n.string("orders.detail.order_type.stop_limit", locale: locale) }
            static func orderTypeTrailingStop(locale: Locale) -> String { L10n.string("orders.detail.order_type.trailing_stop", locale: locale) }
            static func timeInForceDay(locale: Locale) -> String { L10n.string("orders.detail.time_in_force.day", locale: locale) }
            static func timeInForceGTC(locale: Locale) -> String { L10n.string("orders.detail.time_in_force.gtc", locale: locale) }
            static func timeInForceOPG(locale: Locale) -> String { L10n.string("orders.detail.time_in_force.opg", locale: locale) }
            static func timeInForceCLS(locale: Locale) -> String { L10n.string("orders.detail.time_in_force.cls", locale: locale) }
            static func timeInForceIOC(locale: Locale) -> String { L10n.string("orders.detail.time_in_force.ioc", locale: locale) }
            static func timeInForceFOK(locale: Locale) -> String { L10n.string("orders.detail.time_in_force.fok", locale: locale) }
            static func regularSession(locale: Locale) -> String { L10n.string("orders.detail.session.regular", locale: locale) }
            static func extendedSession(locale: Locale) -> String { L10n.string("orders.detail.session.extended", locale: locale) }
            static func timezoneET(locale: Locale) -> String { L10n.string("orders.detail.timezone.et", locale: locale) }
        }
    }

    enum Trade {
        static func confirmEstimatedPrice(locale: Locale) -> String {
            L10n.string("trade.confirm.estimated_price", locale: locale)
        }
        static func confirmLimitPrice(locale: Locale) -> String {
            L10n.string("trade.confirm.limit_price", locale: locale)
        }
        static func confirmProtectiveLimitPrice(locale: Locale) -> String {
            L10n.string("trade.confirm.protective_limit_price", locale: locale)
        }
        static func confirmTakeProfitPrice(locale: Locale) -> String {
            L10n.string("trade.confirm.take_profit_price", locale: locale)
        }
        static func confirmStopLossPrice(locale: Locale) -> String {
            L10n.string("trade.confirm.stop_loss_price", locale: locale)
        }
        static func confirmTakeProfitStopLossTag(locale: Locale) -> String {
            L10n.string("trade.confirm.take_profit_stop_loss_tag", locale: locale)
        }
        static func confirmTakeProfitTag(locale: Locale) -> String {
            L10n.string("trade.confirm.take_profit_tag", locale: locale)
        }
        static func confirmStopLossTag(locale: Locale) -> String {
            L10n.string("trade.confirm.stop_loss_tag", locale: locale)
        }
        static func confirmTimeInForce(locale: Locale) -> String {
            L10n.string("trade.confirm.time_in_force", locale: locale)
        }
        static func confirmSession(locale: Locale) -> String {
            L10n.string("trade.confirm.session", locale: locale)
        }
        static func confirmMarginBuyTag(locale: Locale) -> String {
            L10n.string("trade.confirm.margin_buy_tag", locale: locale)
        }
        static func confirmMarginBuyWarning(locale: Locale) -> String {
            L10n.string("trade.confirm.margin_buy_warning", locale: locale)
        }
        static func confirmShortSellTag(locale: Locale) -> String {
            L10n.string("trade.confirm.short_sell_tag", locale: locale)
        }
        static func confirmShortSellWarning(locale: Locale) -> String {
            L10n.string("trade.confirm.short_sell_warning", locale: locale)
        }
        static func addCredentialsBeforeOrder(locale: Locale) -> String {
            L10n.string("trade.add_credentials_before_order", locale: locale)
        }
        static func contextNotLoaded(locale: Locale) -> String {
            L10n.string("trade.error.context_not_loaded", locale: locale)
        }
        static func accountTradingBlocked(locale: Locale) -> String {
            L10n.string("trade.error.account_trading_blocked", locale: locale)
        }
        static func assetNotTradable(locale: Locale) -> String {
            L10n.string("trade.error.asset_not_tradable", locale: locale)
        }
        static func assetNotFractionable(locale: Locale) -> String {
            L10n.string("trade.error.asset_not_fractionable", locale: locale)
        }
        static func fractionalEnabledByInput(locale: Locale) -> String {
            L10n.string("trade.toast.fractional_enabled", locale: locale)
        }
        static func fractionalRequiresDay(locale: Locale) -> String {
            L10n.string("trade.error.fractional_requires_day", locale: locale)
        }
        static func notionalRequiresDay(locale: Locale) -> String {
            L10n.string("trade.error.notional_requires_day", locale: locale)
        }
        static func notionalBelowMinimum(locale: Locale) -> String {
            L10n.string("trade.error.notional_below_minimum", locale: locale)
        }
        static func notionalBelowOneShare(locale: Locale) -> String {
            L10n.string("trade.error.notional_below_one_share", locale: locale)
        }
        static func notionalBelowOneShareShort(locale: Locale) -> String {
            L10n.string("trade.simple.notional_below_one_share_short", locale: locale)
        }
        static func buyExceedsBuyingPower(locale: Locale) -> String {
            L10n.string("trade.error.buy_exceeds_buying_power", locale: locale)
        }
        static func sellExceedsPosition(locale: Locale) -> String {
            L10n.string("trade.error.sell_exceeds_position", locale: locale)
        }
        static func fractionalShortUnsupported(locale: Locale) -> String {
            L10n.string("trade.error.fractional_short_unsupported", locale: locale)
        }
        static func shortExceedsBuyingPower(locale: Locale) -> String {
            L10n.string("trade.error.short_exceeds_buying_power", locale: locale)
        }
        static func executionPriceUnavailable(locale: Locale) -> String {
            L10n.string("trade.warning.execution_price_unavailable", locale: locale)
        }
        static func orderSubmitted(locale: Locale) -> String {
            L10n.string("trade.order_submitted", locale: locale)
        }
        static func simpleShares(locale: Locale) -> String {
            L10n.string("trade.simple.shares", locale: locale)
        }
        static func simpleMarketOrder(locale: Locale) -> String {
            L10n.string("trade.simple.market_order", locale: locale)
        }
        static func simpleOrderTypeTitle(orderType: String, locale: Locale) -> String {
            L10n.format("trade.simple.order_type_title_format", locale: locale, orderType)
        }
        static func simpleMax(locale: Locale) -> String {
            L10n.string("trade.simple.max", locale: locale)
        }
        static func simpleEstimatedDebit(locale: Locale) -> String {
            L10n.string("trade.simple.estimated_debit", locale: locale)
        }
        static func simpleEstimatedCredit(locale: Locale) -> String {
            L10n.string("trade.simple.estimated_credit", locale: locale)
        }
        static func simpleReviewOrder(locale: Locale) -> String {
            L10n.string("trade.simple.review_order", locale: locale)
        }
        static func simpleReviewSide(side: String, locale: Locale) -> String {
            L10n.format("trade.simple.review_side_format", locale: locale, side)
        }
        static func simpleExtendedHoursProtectiveHint(locale: Locale) -> String {
            L10n.string("trade.simple.extended_hours_protective_hint", locale: locale)
        }
        static func limitTimeInForce(locale: Locale) -> String {
            L10n.string("trade.limit.time_in_force", locale: locale)
        }
        static func simpleInsufficientBuyingPower(locale: Locale) -> String {
            L10n.string("trade.simple.insufficient_buying_power", locale: locale)
        }
        static func simpleExceedsPosition(locale: Locale) -> String {
            L10n.string("trade.simple.exceeds_position", locale: locale)
        }
        static func simpleShortUnavailable(locale: Locale) -> String {
            L10n.string("trade.simple.short_unavailable", locale: locale)
        }
        static func simpleEnterAmount(locale: Locale) -> String {
            L10n.string("trade.simple.enter_amount", locale: locale)
        }
        static func simpleOrderUnavailable(locale: Locale) -> String {
            L10n.string("trade.simple.order_unavailable", locale: locale)
        }
        static func simpleSubmitting(locale: Locale) -> String {
            L10n.string("trade.simple.submitting", locale: locale)
        }
        static func simpleDecimalPoint(locale: Locale) -> String {
            L10n.string("trade.simple.decimal_point", locale: locale)
        }
        static func simpleDelete(locale: Locale) -> String {
            L10n.string("trade.simple.delete", locale: locale)
        }
        static func simpleCashBuyingPower(locale: Locale) -> String {
            L10n.string("trade.simple.cash_buying_power", locale: locale)
        }
        static func simpleMarginBuyingPower(locale: Locale) -> String {
            L10n.string("trade.simple.margin_buying_power", locale: locale)
        }
        static func simpleShortBuyingPower(locale: Locale) -> String {
            L10n.string("trade.simple.short_buying_power", locale: locale)
        }
        static func marginToggleBuy(locale: Locale) -> String {
            L10n.string("trade.margin.toggle_buy", locale: locale)
        }
        static func marginToggleSell(locale: Locale) -> String {
            L10n.string("trade.margin.toggle_sell", locale: locale)
        }
        static func simpleNotionalMinShort(locale: Locale) -> String {
            L10n.string("trade.simple.notional_min_short", locale: locale)
        }
        static func simpleAvailablePosition(locale: Locale) -> String {
            L10n.string("trade.simple.available_position", locale: locale)
        }
        static func simpleWholeSharesOnly(locale: Locale) -> String {
            L10n.string("trade.simple.whole_shares_only", locale: locale)
        }
        static func simpleSwitchUnit(locale: Locale) -> String {
            L10n.string("trade.simple.switch_unit", locale: locale)
        }
        static func limitTitle(side: String, symbol: String, locale: Locale) -> String {
            L10n.format("trade.limit.title_format", locale: locale, side, symbol)
        }
        static func limitNumberOfShares(locale: Locale) -> String {
            L10n.string("trade.limit.number_of_shares", locale: locale)
        }
        static func limitPrice(locale: Locale) -> String {
            L10n.string("trade.limit.price", locale: locale)
        }
        static func limitBid(locale: Locale) -> String {
            L10n.string("trade.limit.bid", locale: locale)
        }
        static func limitMid(locale: Locale) -> String {
            L10n.string("trade.limit.mid", locale: locale)
        }
        static func limitAsk(locale: Locale) -> String {
            L10n.string("trade.limit.ask", locale: locale)
        }
        static func limitMarketPrice(_ value: String, locale: Locale) -> String {
            L10n.format("trade.limit.market_price_format", locale: locale, value)
        }
        static func limitVsMarket(_ delta: String, locale: Locale) -> String {
            L10n.format("trade.limit.vs_market_format", locale: locale, delta)
        }
        static func limitExtendedHours(locale: Locale) -> String {
            L10n.string("trade.limit.extended_hours", locale: locale)
        }
        static func limitDecreasePrice(locale: Locale) -> String {
            L10n.string("trade.limit.decrease_price", locale: locale)
        }
        static func limitIncreasePrice(locale: Locale) -> String {
            L10n.string("trade.limit.increase_price", locale: locale)
        }
        static func limitTakeProfitStopLoss(locale: Locale) -> String {
            L10n.string("trade.limit.take_profit_stop_loss", locale: locale)
        }
        static func limitTakeProfitStopLossHint(locale: Locale) -> String {
            L10n.string("trade.limit.take_profit_stop_loss_hint", locale: locale)
        }
        static func limitTakeProfitPrice(locale: Locale) -> String {
            L10n.string("trade.limit.take_profit_price", locale: locale)
        }
        static func limitStopLossPrice(locale: Locale) -> String {
            L10n.string("trade.limit.stop_loss_price", locale: locale)
        }
        static func limitOptionalPricePlaceholder(locale: Locale) -> String {
            L10n.string("trade.limit.optional_price_placeholder", locale: locale)
        }
        static func limitRiskRewardRatio(locale: Locale) -> String {
            L10n.string("trade.limit.risk_reward_ratio", locale: locale)
        }
        static func limitTakeProfitStopLossRegularHoursOnly(locale: Locale) -> String {
            L10n.string("trade.limit.take_profit_stop_loss_regular_hours_only", locale: locale)
        }
        static func limitSetTakeProfitOrStopLoss(locale: Locale) -> String {
            L10n.string("trade.limit.set_take_profit_or_stop_loss", locale: locale)
        }
        static func limitCheckTakeProfitStopLoss(locale: Locale) -> String {
            L10n.string("trade.limit.check_take_profit_stop_loss", locale: locale)
        }
        static func optionContracts(locale: Locale) -> String {
            L10n.string("trade.option.contracts", locale: locale)
        }
        static func optionContractUnit(locale: Locale) -> String {
            L10n.string("trade.option.contract_unit", locale: locale)
        }
        static func optionBuyingPower(locale: Locale) -> String {
            L10n.string("trade.option.buying_power", locale: locale)
        }
        static func optionLongAvailable(locale: Locale) -> String {
            L10n.string("trade.option.long_available", locale: locale)
        }
        static func optionShortAvailable(locale: Locale) -> String {
            L10n.string("trade.option.short_available", locale: locale)
        }
        static func optionSharesAvailable(locale: Locale) -> String {
            L10n.string("trade.option.shares_available", locale: locale)
        }
        static func optionMultiplier(locale: Locale) -> String {
            L10n.string("trade.option.multiplier", locale: locale)
        }
        static func optionMultiplierValue(locale: Locale) -> String {
            L10n.string("trade.option.multiplier_value", locale: locale)
        }
        static func optionContractSymbol(locale: Locale) -> String {
            L10n.string("trade.option.contract_symbol", locale: locale)
        }
        static func optionExpiration(_ date: String, locale: Locale) -> String {
            L10n.format("trade.option.expiration_format", locale: locale, date)
        }
        static func optionIntentTitle(_ intent: OrderPositionIntent, locale: Locale) -> String {
            switch intent {
            case .buyToOpen:
                L10n.string("trade.option.intent.buy_to_open", locale: locale)
            case .buyToClose:
                L10n.string("trade.option.intent.buy_to_close", locale: locale)
            case .sellToOpen:
                L10n.string("trade.option.intent.sell_to_open", locale: locale)
            case .sellToClose:
                L10n.string("trade.option.intent.sell_to_close", locale: locale)
            }
        }
        static func optionPayoffTitle(locale: Locale) -> String {
            L10n.string("trade.option.payoff.title", locale: locale)
        }
        static func optionPayoffPreviewBadge(locale: Locale) -> String {
            L10n.string("trade.option.payoff.preview_badge", locale: locale)
        }
        static func optionPayoffScrubHint(locale: Locale) -> String {
            L10n.string("trade.option.payoff.scrub_hint", locale: locale)
        }
        static func optionPayoffAtExpiryPrice(symbol: String, price: String, locale: Locale) -> String {
            L10n.format("trade.option.payoff.at_expiry_price_format", locale: locale, symbol, price)
        }
        static func optionPayoffAtCurrentSpot(locale: Locale) -> String {
            L10n.string("trade.option.payoff.at_current_spot", locale: locale)
        }
        static func optionPayoffMaxProfit(locale: Locale) -> String {
            L10n.string("trade.option.payoff.max_profit", locale: locale)
        }
        static func optionPayoffBreakeven(locale: Locale) -> String {
            L10n.string("trade.option.payoff.breakeven", locale: locale)
        }
        static func optionPayoffMaxLoss(locale: Locale) -> String {
            L10n.string("trade.option.payoff.max_loss", locale: locale)
        }
        static func optionPayoffUnlimited(locale: Locale) -> String {
            L10n.string("trade.option.payoff.unlimited", locale: locale)
        }
        static func optionDone(locale: Locale) -> String {
            L10n.string("trade.option.done", locale: locale)
        }
        static func optionErrorDisabled(locale: Locale) -> String {
            L10n.string("trade.option.error.disabled", locale: locale)
        }
        static func optionErrorLevel2Required(locale: Locale) -> String {
            L10n.string("trade.option.error.level2_required", locale: locale)
        }
        static func optionErrorLevel1Required(locale: Locale) -> String {
            L10n.string("trade.option.error.level1_required", locale: locale)
        }
        static func optionErrorCloseRequiresAccess(locale: Locale) -> String {
            L10n.string("trade.option.error.close_requires_access", locale: locale)
        }
        static func optionErrorBuyToCloseExceedsShort(locale: Locale) -> String {
            L10n.string("trade.option.error.buy_to_close_exceeds_short", locale: locale)
        }
        static func optionErrorSellToCloseExceedsLong(locale: Locale) -> String {
            L10n.string("trade.option.error.sell_to_close_exceeds_long", locale: locale)
        }
        static func optionErrorCspExceedsBuyingPower(locale: Locale) -> String {
            L10n.string("trade.option.error.csp_exceeds_buying_power", locale: locale)
        }
        static func optionErrorCoveredCallShares(shares: String, symbol: String, locale: Locale) -> String {
            L10n.format("trade.option.error.covered_call_shares_format", locale: locale, shares, symbol)
        }
    }

    enum Order {
        static func sideBuyText(locale: Locale) -> String { L10n.string("order.side.buy", locale: locale) }
        static func sideSellText(locale: Locale) -> String { L10n.string("order.side.sell", locale: locale) }
        static func typeMarketText(locale: Locale) -> String { L10n.string("order.type.market", locale: locale) }
        static func typeLimitText(locale: Locale) -> String { L10n.string("order.type.limit", locale: locale) }
        static func missingSymbol(locale: Locale = .current) -> String { L10n.string("order.error.missing_symbol", locale: locale) }
        static func missingSize(locale: Locale = .current) -> String { L10n.string("order.error.missing_size", locale: locale) }
        static func conflictingSize(locale: Locale = .current) -> String { L10n.string("order.error.conflicting_size", locale: locale) }
        static func invalidQuantity(locale: Locale = .current) -> String { L10n.string("order.error.invalid_quantity", locale: locale) }
        static func invalidQuantityFormat(locale: Locale = .current) -> String { L10n.string("order.error.invalid_quantity_format", locale: locale) }
        static func invalidNotional(locale: Locale = .current) -> String { L10n.string("order.error.invalid_notional", locale: locale) }
        static func missingLimitPrice(locale: Locale = .current) -> String { L10n.string("order.error.missing_limit_price", locale: locale) }
        static func invalidLimitPrice(locale: Locale = .current) -> String { L10n.string("order.error.invalid_limit_price", locale: locale) }
        static func invalidLimitPriceIncrement(locale: Locale = .current) -> String { L10n.string("order.error.invalid_limit_price_increment", locale: locale) }
        static func notionalRequiresDay(locale: Locale = .current) -> String { L10n.string("order.error.notional_requires_day", locale: locale) }
        static func extendedHoursRequiresLimitDayOrGTC(locale: Locale = .current) -> String { L10n.string("order.error.extended_hours_requires_limit_day_or_gtc", locale: locale) }
        static func takeProfitStopLossRequiresLimitOrder(locale: Locale = .current) -> String { L10n.string("order.error.take_profit_stop_loss_requires_limit_order", locale: locale) }
        static func takeProfitStopLossIncompatibleWithExtendedHours(locale: Locale = .current) -> String { L10n.string("order.error.take_profit_stop_loss_incompatible_with_extended_hours", locale: locale) }
        static func takeProfitStopLossRequiresDayOrGTC(locale: Locale = .current) -> String { L10n.string("order.error.take_profit_stop_loss_requires_day_or_gtc", locale: locale) }
        static func takeProfitStopLossRequiresWholeShares(locale: Locale = .current) -> String { L10n.string("order.error.take_profit_stop_loss_requires_whole_shares", locale: locale) }
        static func missingTakeProfitOrStopLoss(locale: Locale = .current) -> String { L10n.string("order.error.missing_take_profit_or_stop_loss", locale: locale) }
        static func invalidTakeProfitPrice(locale: Locale = .current) -> String { L10n.string("order.error.invalid_take_profit_price", locale: locale) }
        static func invalidTakeProfitPriceIncrement(locale: Locale = .current) -> String { L10n.string("order.error.invalid_take_profit_price_increment", locale: locale) }
        static func takeProfitMustBeAboveLimitPrice(locale: Locale = .current) -> String { L10n.string("order.error.take_profit_must_be_above_limit_price", locale: locale) }
        static func takeProfitMustBeBelowLimitPrice(locale: Locale = .current) -> String { L10n.string("order.error.take_profit_must_be_below_limit_price", locale: locale) }
        static func invalidStopLossPrice(locale: Locale = .current) -> String { L10n.string("order.error.invalid_stop_loss_price", locale: locale) }
        static func invalidStopLossPriceIncrement(locale: Locale = .current) -> String { L10n.string("order.error.invalid_stop_loss_price_increment", locale: locale) }
        static func stopLossMustBeBelowLimitPrice(locale: Locale = .current) -> String { L10n.string("order.error.stop_loss_must_be_below_limit_price", locale: locale) }
        static func stopLossMustBeAboveLimitPrice(locale: Locale = .current) -> String { L10n.string("order.error.stop_loss_must_be_above_limit_price", locale: locale) }
    }

    enum LiveActivity {
        static func orderStatus(_ phase: OrderActivityPhase, locale: Locale) -> String {
            L10n.string("live_activity.order.status.\(orderStatusKey(phase))", locale: locale)
        }

        private static func orderStatusKey(_ phase: OrderActivityPhase) -> String {
            switch phase {
            case .submitted: "submitted"
            case .working: "working"
            case .partiallyFilled: "partially_filled"
            case .cancelRequested: "cancel_requested"
            case .filled: "filled"
            case .canceled: "canceled"
            case .rejected: "rejected"
            case .expired: "expired"
            case .replaced: "replaced"
            }
        }

        static func detailAveragePrice(_ price: String, locale: Locale) -> String {
            L10n.format("live_activity.order.detail.average_price_format", locale: locale, price)
        }

        static func detailLimitPrice(_ price: String, locale: Locale) -> String {
            L10n.format("live_activity.order.detail.limit_price_format", locale: locale, price)
        }

        static func detailPrice(_ price: String, locale: Locale) -> String {
            L10n.format("live_activity.order.detail.price_format", locale: locale, price)
        }

        static func detailNotional(_ amount: String, locale: Locale) -> String {
            L10n.format("live_activity.order.detail.notional_format", locale: locale, amount)
        }

        static func asOf(_ time: String, locale: Locale) -> String {
            L10n.format("live_activity.order.as_of_format", locale: locale, time)
        }

        static func additionalWorking(_ count: Int, locale: Locale) -> String {
            L10n.format("live_activity.order.additional_working_format", locale: locale, count)
        }

        static func quantityShares(_ quantity: String, locale: Locale) -> String {
            L10n.format("live_activity.order.quantity_shares_format", locale: locale, quantity)
        }

        static func cancelActionText(locale: Locale) -> String {
            L10n.string("live_activity.order.action.cancel", locale: locale)
        }

        static func viewActionText(locale: Locale) -> String {
            L10n.string("live_activity.order.action.view", locale: locale)
        }

        static func sessionPhase(_ session: MarketSessionKind, locale: Locale) -> String {
            L10n.string("live_activity.session.phase.\(sessionPhaseKey(session))", locale: locale)
        }

        static func sessionPhaseShort(_ session: MarketSessionKind, locale: Locale) -> String {
            L10n.string("live_activity.session.phase_short.\(sessionPhaseKey(session))", locale: locale)
        }

        private static func sessionPhaseKey(_ session: MarketSessionKind) -> String {
            switch session {
            case .overnight: "overnight"
            case .preMarket: "pre_market"
            case .regular: "regular"
            case .afterHours: "after_hours"
            }
        }

        static func sessionCloses(locale: Locale) -> String {
            L10n.string("live_activity.session.closes", locale: locale)
        }

        static func sessionOpens(locale: Locale) -> String {
            L10n.string("live_activity.session.opens", locale: locale)
        }

        static func workingOrders(_ count: Int, locale: Locale) -> String {
            L10n.format("live_activity.session.working_orders_format", locale: locale, count)
        }

        static func noWorkingOrders(locale: Locale) -> String {
            L10n.string("live_activity.session.no_working_orders", locale: locale)
        }

        static var settingsTitle: LocalizedStringKey { "live_activity.settings.title" }
        static var settingsEnabled: LocalizedStringKey { "live_activity.settings.enabled" }
        static var settingsOrderCard: LocalizedStringKey { "live_activity.settings.order_card" }
        static var settingsSessionCard: LocalizedStringKey { "live_activity.settings.session_card" }
        static var settingsPreview: LocalizedStringKey { "live_activity.settings.preview" }
        static var previewTitle: LocalizedStringKey { "live_activity.preview.title" }
        static var previewFootnote: LocalizedStringKey { "live_activity.preview.footnote" }
    }

    enum VicuOAuth {
        static func disclosureTitle(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.disclosure.title", locale: locale)
        }
        static var disclosureScopeRead: LocalizedStringKey { "vicu_oauth.disclosure.scope_read" }
        static var disclosureScopeTrade: LocalizedStringKey { "vicu_oauth.disclosure.scope_trade" }
        static var disclosureAllow: LocalizedStringKey { "vicu_oauth.disclosure.allow" }

        static var reconnectAction: LocalizedStringKey { "vicu_oauth.settings.reconnect_action" }
        static var logoutAction: LocalizedStringKey { "vicu_oauth.settings.logout_action" }
        static var logoutConfirmTitle: LocalizedStringKey { "vicu_oauth.settings.logout_confirm_title" }
        static var deleteCloudAccountAction: LocalizedStringKey { "vicu_oauth.settings.delete_account_action" }
        static var deleteCloudAccountConfirmTitle: LocalizedStringKey { "vicu_oauth.settings.delete_account_confirm_title" }
        static var deleteCloudAccountConfirmButton: LocalizedStringKey { "vicu_oauth.settings.delete_account_confirm_button" }

        static func reconnectRequiredError(environment: String, locale: Locale = .current) -> String {
            L10n.format("vicu_oauth.error.reconnect_required_format", locale: locale, environment)
        }
        static func outcomeUnknownError(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.error.outcome_unknown", locale: locale)
        }
        static func featureUnsupportedInManaged(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.error.feature_unsupported", locale: locale)
        }
        static func bracketUnsupportedInManaged(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.error.bracket_unsupported", locale: locale)
        }
        static func invalidAuthorizeURL(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.error.invalid_authorize_url", locale: locale)
        }
        static func stateMismatchError(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.error.state_mismatch", locale: locale)
        }
        static func missingCodeError(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.error.missing_code", locale: locale)
        }
        static func sessionStartFailedError(locale: Locale = .current) -> String {
            L10n.string("vicu_oauth.error.session_start_failed", locale: locale)
        }
    }
}
