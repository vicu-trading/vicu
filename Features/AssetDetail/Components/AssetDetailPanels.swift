import SwiftUI

struct AssetDetailMarketDataContent: View {
    let store: AssetDetailStore
    let insightRefreshToken: Int
    let showOptions: () -> Void
    let showInsightDetail: () -> Void
    var openTheme: ((InvestmentTheme) -> Void)? = nil
    let sharePosition: (Holding) -> Void

    @Environment(AppModel.self) private var app
    @State private var isAwaitingInsight = false

    private struct InsightTaskID: Equatable {
        let symbol: String
        let isEligible: Bool
        let refreshToken: Int
    }

    var body: some View {
        if store.errorMessage != nil, store.asset == nil {
            ContentUnavailableView(
                L10n.AssetDetailEmpty.assetUnavailableTitle,
                systemImage: "exclamationmark.triangle",
                description: Text(L10n.AssetDetailEmpty.assetUnavailableDescription)
            )
            .frame(maxWidth: .infinity, minHeight: 320)
        } else {
            VStack(alignment: .leading, spacing: 20) {
                AssetHeroChartInteractionSection(store: store)
                AssetLevelOnePanel(store: store)
                AssetPositionSection(
                    store: store,
                    sharePosition: sharePosition
                )
                AssetDayStatsPanel(store: store)
                if showsInsight {
                    AssetInsightPanel(
                        symbol: store.symbol,
                        isAwaiting: isAwaitingInsight,
                        openDetail: showInsightDetail
                    )
                }
                AssetThemesPanel(symbol: store.symbol, openTheme: openTheme)
                AssetAboutPanel(store: store, showOptions: showOptions)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: InsightTaskID(symbol: store.symbol, isEligible: isInsightEligible, refreshToken: insightRefreshToken)) {
                await runInsightLoop()
            }
            .task(id: app.canBrowseMarkets) {
                guard app.canBrowseMarkets, app.investmentThemes.isEmpty else { return }
                _ = try? await app.fetchInvestmentThemes()
            }
        }
    }

    private var isInsightEligible: Bool {
        store.asset?.assetClass == "us_equity"
    }

    private var showsInsight: Bool {
        isInsightEligible && (isAwaitingInsight || app.stockInsight(for: store.symbol) != nil)
    }

    private func runInsightLoop() async {
        guard isInsightEligible else {
            isAwaitingInsight = false
            return
        }
        await app.followStockInsight(
            symbol: store.symbol,
            forceRefresh: insightRefreshToken > 0
        ) { pending in
            isAwaitingInsight = pending
        }
    }
}

private struct AssetThemesPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let symbol: String
    let openTheme: ((InvestmentTheme) -> Void)?

    var body: some View {
        let matched = app.themes(containingSymbol: symbol)
        if !matched.isEmpty, let openTheme {
            panel(themes: matched, openTheme: openTheme)
        }
    }

    private func panel(themes: [InvestmentTheme], openTheme: @escaping (InvestmentTheme) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("asset_detail.themes_title", locale: locale))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(themes) { theme in
                        Button {
                            openTheme(theme)
                        } label: {
                            HStack(spacing: 6) {
                                Text(theme.localizedName(locale: locale))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                if let quote = theme.quote {
                                    Text(AppFormatter.signedPercent(quote.changeFraction))
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                AppTheme.ColorToken.groupedSurface,
                                in: Capsule()
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.vertical, -6)
        }
    }
}

private struct AssetPositionSection: View {
    let store: AssetDetailStore
    let sharePosition: (Holding) -> Void

    var body: some View {
        if let position = store.position {
            PositionOverviewPanel(
                position: position,
                onShare: { sharePosition(position) }
            )
        }
    }
}

private struct AssetLevelOnePanel: View {
    let store: AssetDetailStore

    var body: some View {
        AssetLevelOneBook(
            bidPrice: store.bidPrice,
            askPrice: store.askPrice,
            bidSize: store.quote?.bidSize,
            askSize: store.quote?.askSize,
            spread: store.spread,
            quoteTime: store.quote?.timestamp,
            isLive: store.isOneDayLive
        )
    }
}

private struct AssetDayStatsPanel: View {
    let store: AssetDetailStore

    var body: some View {
        AssetDetailSection(title: "Key statistics") {
            AssetTodayStatsGrid(
                open: store.dayOpen,
                high: store.dayHigh,
                low: store.dayLow,
                volume: store.dayVolume,
                vwap: store.dailyBar?.vwap,
                trades: store.dailyBar?.tradeCount
            )
            .equatable()
        }
    }
}

private struct AssetTodayStatsGrid: View, Equatable {
    let open: Double?
    let high: Double?
    let low: Double?
    let volume: Double?
    let vwap: Double?
    let trades: Double?

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 18) {
            GridRow {
                AssetDenseMetric(title: "Volume", value: AssetDetailNumber.compact(volume))
                AssetDenseMetric(title: "Open", value: AppFormatter.price(open, category: .stock))
                AssetDenseMetric(title: "VWAP", value: AppFormatter.price(vwap, category: .stock))
            }
            GridRow {
                AssetDenseMetric(title: "High", value: AppFormatter.price(high, category: .stock))
                AssetDenseMetric(title: "Low", value: AppFormatter.price(low, category: .stock))
                AssetDenseMetric(title: "Trades", value: AssetDetailNumber.compact(trades))
            }
        }
        .padding(14)
        .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct AssetDenseMetric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)

            Text(value)
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.76)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AssetAboutPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let store: AssetDetailStore
    let showOptions: () -> Void

    private var showsTradingSupport: Bool {
        app.activeAccountContext != nil && store.asset != nil
    }

    private var showsStandaloneOptionsEntry: Bool {
        !showsTradingSupport && store.supportsOptions
    }

    var body: some View {
        AssetDetailSection(L10n.AssetDetail.aboutTitle) {
            VStack(spacing: 0) {
                AssetInfoRow(title: L10n.AssetDetail.aboutName, value: Text(verbatim: store.displayName))
                AssetInfoRow(title: L10n.AssetDetail.aboutExchange, value: Text(verbatim: AssetDetailText.exchange(store.asset?.exchange)))
                AssetInfoRow(
                    title: L10n.AssetDetail.aboutType,
                    value: AssetDetailText.assetClass(store.asset?.assetClass),
                    showsDivider: showsInactiveStatus || showsTradingSupport || showsStandaloneOptionsEntry
                )
                if showsInactiveStatus {
                    AssetInfoRow(
                        title: L10n.AssetDetail.aboutStatus,
                        value: Text(L10n.AssetDetail.aboutStatusInactive),
                        isWarning: true,
                        showsDivider: showsTradingSupport || showsStandaloneOptionsEntry
                    )
                }
                if showsTradingSupport {
                    AssetTradingSupportDisclosure(
                        items: AssetCapabilityItem.items(for: store.asset, supportsOptionsFallback: store.supportsOptions),
                        showOptions: showOptions
                    )
                } else if showsStandaloneOptionsEntry {
                    Button(action: showOptions) {
                        HStack(spacing: 12) {
                            Text(L10n.PositionCategory.title(.option, locale: locale))
                                .font(AppTypography.detail)
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 12)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(.tertiaryLabel))
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L10n.AssetDetail.capabilitiesOpensOptionsHint)
                }
            }
            .padding(.horizontal, 14)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var showsInactiveStatus: Bool {
        guard let status = store.asset?.status else { return false }
        return status.lowercased() != "active"
    }
}

struct AssetCapabilityItem: Identifiable, Equatable {
    let id: String
    let titleKey: String
    let isEnabled: Bool
    var opensOptions = false

    static func items(for asset: AlpacaAsset?, supportsOptionsFallback: Bool = false) -> [AssetCapabilityItem] {
        let hasOptions = asset?.attributes.map { $0.contains("has_options") } ?? supportsOptionsFallback
        return [
            AssetCapabilityItem(id: "tradable", titleKey: "asset_detail.capabilities.tradable", isEnabled: asset?.tradable == true),
            AssetCapabilityItem(id: "fractional", titleKey: "asset_detail.capabilities.fractional", isEnabled: asset?.fractionable == true),
            AssetCapabilityItem(id: "options", titleKey: "asset_detail.capabilities.options", isEnabled: hasOptions, opensOptions: hasOptions),
            AssetCapabilityItem(
                id: "extended-hours",
                titleKey: "asset_detail.capabilities.extended_hours",
                isEnabled: asset?.hasAttribute("fractional_eh_enabled") == true
            ),
            AssetCapabilityItem(
                id: "overnight",
                titleKey: "asset_detail.capabilities.overnight",
                isEnabled: asset?.hasAttribute("overnight_tradable") == true
            ),
            AssetCapabilityItem(id: "margin", titleKey: "asset_detail.capabilities.margin", isEnabled: asset?.marginable == true),
            AssetCapabilityItem(id: "shortable", titleKey: "asset_detail.capabilities.shortable", isEnabled: asset?.shortable == true),
            AssetCapabilityItem(id: "borrow", titleKey: "asset_detail.capabilities.easy_to_borrow", isEnabled: asset?.easyToBorrow == true)
        ]
    }

    static func summary(of items: [AssetCapabilityItem], locale: Locale) -> String {
        let unsupported = items.filter { !$0.isEnabled }
        switch unsupported.count {
        case 0:
            return L10n.string("asset_detail.capabilities.summary_all", locale: locale)
        case 1, 2:
            let isZh = AppLocale.resolvedIdentifier(for: locale).hasPrefix("zh")
            let names = unsupported.map { L10n.string($0.titleKey, locale: locale) }.joined(separator: isZh ? "、" : ", ")
            return L10n.format("asset_detail.capabilities.summary_unsupported_format", locale: locale, names)
        default:
            return L10n.format(
                "asset_detail.capabilities.summary_count_format",
                locale: locale,
                items.count - unsupported.count,
                items.count
            )
        }
    }
}

private struct AssetTradingSupportDisclosure: View {
    @Environment(\.locale) private var locale
    @AppStorage("assetDetail.tradingSupportExpanded") private var isExpanded = false

    let items: [AssetCapabilityItem]
    let showOptions: () -> Void

    private var rows: [[AssetCapabilityItem]] {
        stride(from: 0, to: items.count, by: 2).map { Array(items[$0..<min($0 + 2, items.count)]) }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(row) { item in
                            cell(item)
                        }
                        if row.count == 1 {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .gridCellUnsizedAxes(.vertical)
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        } label: {
            HStack(spacing: 12) {
                Text(L10n.AssetDetail.capabilitiesTitle)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 12)

                Text(AssetCapabilityItem.summary(of: items, locale: locale))
                    .font(AppTypography.detail.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
            }
            .frame(minHeight: 44)
        }
        .tint(Color(.tertiaryLabel))
        .sensoryFeedback(.selection, trigger: isExpanded)
    }

    @ViewBuilder
    private func cell(_ item: AssetCapabilityItem) -> some View {
        if item.opensOptions {
            Button(action: showOptions) {
                label(item, showsChevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.AssetDetail.capabilitiesOpensOptionsHint)
        } else {
            label(item, showsChevron: false)
        }
    }

    private func label(_ item: AssetCapabilityItem, showsChevron: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.isEnabled ? "checkmark.circle.fill" : "minus.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(item.isEnabled ? Color.primary : Color(.tertiaryLabel))
                .accessibilityHidden(true)

            Text(LocalizedStringKey(item.titleKey))
                .font(AppTypography.detail.weight(item.isEnabled ? .medium : .regular))
                .foregroundStyle(item.isEnabled ? .primary : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(item.titleKey)))
        .accessibilityValue(Text(item.isEnabled ? L10n.AssetDetail.capabilitySupported : L10n.AssetDetail.capabilityUnsupported))
    }
}

private struct AssetInfoRow: View {
    let title: LocalizedStringKey
    let value: Text
    var isWarning = false
    var showsDivider = true

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(AppTypography.detail)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            if isWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(AppTheme.ColorToken.warning)
                    .accessibilityHidden(true)
            }

            value
                .font(AppTypography.detail.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Divider()
                    .opacity(0.6)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private enum AssetDetailNumber {
    static func compact(_ value: Double?) -> String {
        guard let value else {
            return AppFormatter.placeholder
        }

        return value.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)))
    }
}

private enum AssetDetailText {
    static func exchange(_ code: String?) -> String {
        guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
            return AppFormatter.placeholder
        }
        switch code.uppercased() {
        case "NASD", "NASDAQ": return "NASDAQ"
        case "NYSE": return "NYSE"
        case "ARCA": return "NYSE Arca"
        case "AMEX": return "NYSE American"
        case "BATS": return "Cboe BZX"
        case "IEX": return "IEX"
        case "OTC": return "OTC"
        default: return code
        }
    }

    static func assetClass(_ value: String?) -> Text {
        switch value?.lowercased() {
        case "us_equity": Text(L10n.AssetDetail.aboutTypeUSEquity)
        case "crypto": Text(L10n.AssetDetail.aboutTypeCrypto)
        case "us_option": Text(L10n.AssetDetail.aboutTypeOption)
        default: Text(verbatim: title(value) ?? AppFormatter.placeholder)
        }
    }

    private static func title(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        let words = value
            .split(separator: "_")
            .map { word in
                let lowercased = word.lowercased()
                return lowercased.prefix(1).uppercased() + lowercased.dropFirst()
            }

        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}

extension AlpacaAsset {
    fileprivate func hasAttribute(_ attribute: String) -> Bool {
        attributes?.contains(attribute) == true
    }
}
