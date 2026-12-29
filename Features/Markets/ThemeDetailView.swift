import SwiftUI

struct ThemeDetailView: View {
    @Environment(\.marketColors) private var market
    private static let briefPatience: Duration = .seconds(90)

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let initialTheme: InvestmentTheme

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var memberSort: ThemeMemberSort = .editorial
    @State private var memberFilter: ThemeMemberFilter = .all
    @State private var memberLayout: ThemeMemberLayout = .list
    @State private var assistantLaunch: AssistantLaunch?
    @State private var sharePayload: ThemeSharePayload?
    @State private var isBriefDetailPresented = false
    @State private var selectedSymbolDestination: String?
    @State private var isAwaitingCloudBrief = true
    @State private var buySignalSymbols: Set<String> = []
    @State private var isSavingWatchlist = false

    init(theme: InvestmentTheme) {
        self.initialTheme = theme
    }

    private var activeTheme: InvestmentTheme {
        detail?.theme ?? app.investmentThemes.first(where: { $0.slug == initialTheme.slug }) ?? initialTheme
    }

    private var detail: InvestmentThemeDetail? {
        app.themeDetail(for: initialTheme.slug)
    }

    private var activeQuote: ThemeQuoteSummary? {
        app.resolvedThemeQuote(for: initialTheme.slug, fallback: initialTheme.quote)
    }

    private var activeHistory: ThemeHistory? {
        app.themeHistoryBySlug[initialTheme.slug.lowercased()]
    }

    private var activeNetInflow: Double? {
        app.themeNetInflow(for: initialTheme.slug)
    }

    private var heldSymbolsSet: Set<String> {
        Set(app.portfolio.positions.map { $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() })
    }

    private var matchedPortfolioExposure: PortfolioThemeExposure? {
        let exposures = app.services.marketIntelligence.computePortfolioExposures(
            positions: app.portfolio.positions,
            themes: [activeTheme],
            detailsBySlug: detail.map { [$0.theme.slug: $0] } ?? app.themeDetailsBySlug,
            currencyCode: app.portfolio.account?.currency ?? "USD"
        )
        return exposures.first
    }

    private var memberSymbolsSignature: String {
        (detail?.members ?? []).map(\.symbol).joined(separator: ",")
    }

    private var visibleMembers: [ThemeMember] {
        guard let members = detail?.members else { return [] }
        let held = heldSymbolsSet
        let filtered: [ThemeMember]
        switch activeMemberFilter {
        case .all:
            filtered = members
        case .held:
            filtered = members.filter { held.contains($0.symbol.uppercased()) }
        case .buySignals:
            filtered = members.filter { buySignalSymbols.contains($0.symbol.uppercased()) }
        }

        switch memberSort {
        case .editorial:
            return filtered
        case .gainers:
            return filtered.sorted {
                ($0.quote?.changePercent ?? -.infinity) > ($1.quote?.changePercent ?? -.infinity)
            }
        case .losers:
            return filtered.sorted {
                ($0.quote?.changePercent ?? .infinity) < ($1.quote?.changePercent ?? .infinity)
            }
        }
    }

    private var activeMemberFilter: ThemeMemberFilter {
        switch memberFilter {
        case .held where !hasHeldMembers: .all
        case .buySignals where !hasBuySignalMembers: .all
        default: memberFilter
        }
    }

    private var navigationTitle: String {
        let isUnresolvedLink = detail == nil && activeTheme.name == activeTheme.slug
        return isUnresolvedLink
            ? L10n.string("markets.themes.title", locale: locale)
            : activeTheme.localizedName(locale: locale)
    }

    private var isFollowing: Bool {
        app.isFollowingTheme(initialTheme.slug)
    }

    private var hasHeldMembers: Bool {
        guard let members = detail?.members else { return false }
        let held = heldSymbolsSet
        return members.contains { held.contains($0.symbol.uppercased()) }
    }

    private var hasBuySignalMembers: Bool {
        guard let members = detail?.members else { return false }
        return members.contains { buySignalSymbols.contains($0.symbol.uppercased()) }
    }

    var body: some View {
        ScrollView {
            AdaptiveColumns(spacing: 16) {
                heroSummaryCard
                    .adaptiveColumn(.leading)

                if let history = activeHistory, history.points.count >= 2 {
                    ThemePerformanceChartCard(history: history)
                        .equatable()
                        .adaptiveColumn(.leading)
                }

                if let detail {
                    aiThemeBriefCard(detail: detail)
                        .adaptiveColumn(.leading)
                    membersSection(members: visibleMembers, totalCount: detail.members.count)
                        .adaptiveColumn(.trailing)
                } else if isLoading {
                    membersSkeletonCard
                        .adaptiveColumn(.trailing)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label(L10n.Markets.themesLoadFailed, systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button(L10n.Markets.retry) {
                            Task { await loadDetail(forceRefresh: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                    .adaptiveColumn(.trailing)
                }
            }
            .pagePadding()
            .padding(.top, 12)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .globalNotice()
        .hidesTabBarWhenCompact()
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(navigationTitle)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.75)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .accessibilityAddTraits(.isHeader)
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    app.toggleFollowTheme(initialTheme.slug)
                } label: {
                    Label(L10n.string(isFollowing ? "markets.theme.unfollow" : "markets.theme.follow", locale: locale), systemImage: isFollowing ? "star.fill" : "star")
                        .foregroundStyle(.primary)
                }
                .disabled(detail == nil && errorMessage != nil && !isFollowing)
                .accessibilityLabel(L10n.string(isFollowing ? "markets.theme.unfollow" : "markets.theme.follow", locale: locale))
            }

            PageOverflowMenu(title: L10n.AssetDetailMore.actions(locale: locale)) {
                Button {
                    sharePayload = makeSharePayload()
                } label: {
                    Label(L10n.Common.share, systemImage: "square.and.arrow.up")
                }
                .disabled(detail == nil || activeQuote == nil)

                Button {
                    Task { await saveThemeAsWatchlist() }
                } label: {
                    Label(L10n.string("markets.theme.save_watchlist", locale: locale), systemImage: "plus.square.on.square")
                }
                .disabled(detail == nil || isSavingWatchlist)

                Button {
                    askAssistant(.theme(slug: initialTheme.slug, name: activeTheme.localizedName(locale: locale)))
                } label: {
                    Label(L10n.Assistant.title, systemImage: AppIcon.Intelligence.copilot)
                }
            }
        }
        .navigationDestination(item: $selectedSymbolDestination) { symbol in
            AssetDetailView(symbol: symbol)
        }
        .navigationDestination(isPresented: $isBriefDetailPresented) {
            ThemeBriefDetailView(slug: initialTheme.slug, themeName: activeTheme.localizedName(locale: locale))
        }
        .sheet(item: $sharePayload) { payload in
            ThemeShareSheet(payload: payload)
        }
        .assistantSheet($assistantLaunch)
        .task(id: initialTheme.slug) {
            if detail == nil {
                _ = await app.hydrateCachedThemeDetailFromDisk(slug: initialTheme.slug)
            }
            async let briefLoad: Void = loadBrief(slug: initialTheme.slug)
            async let briefUpdates: Void = app.followThemeBrief(slug: initialTheme.slug)
            async let historyLoad: ThemeHistory? = app.fetchThemeHistory(slug: initialTheme.slug, days: ThemeHistoryRange.requestedSessions)
            await loadDetail(forceRefresh: false)
            async let themeFrames: Void = app.followThemeDetail(slug: initialTheme.slug)
            _ = await historyLoad
            _ = await (briefLoad, briefUpdates, themeFrames)
        }
        .task(id: memberSymbolsSignature) {
            await loadBuySignalsForMembers()
        }
        .onChange(of: activeQuote?.sessionDateISO) { _, _ in
            Task { await requestBriefForNewSession() }
        }
        .onChange(of: detail == nil) { _, isMissing in
            if isMissing, !isLoading {
                Task { await loadDetail(forceRefresh: true) }
            }
        }
        .vicuRefreshable {
            async let briefLoad: CloudThemeBrief? = app.fetchCloudThemeBrief(slug: initialTheme.slug)
            async let historyLoad: ThemeHistory? = app.fetchThemeHistory(slug: initialTheme.slug, days: ThemeHistoryRange.requestedSessions, forceRefresh: true)
            await loadDetail(forceRefresh: true)
            _ = await (briefLoad, historyLoad)
            await loadBuySignalsForMembers()
        }
    }

    private func heatRow(_ heat: ThemeHeat) -> some View {
        let rankValue = L10n.format("markets.themes.heat.rank_format", locale: locale, heat.rank)
        let change5DValue = AppFormatter.signedPercent(heat.change5DFraction)
        let change5DTint = market.percentRatio(heat.change5DFraction)
        let change20DValue = AppFormatter.signedPercent(heat.change20DFraction)
        let change20DTint = market.percentRatio(heat.change20DFraction)

        let extraStats = extraHeatStats(heat)

        return VStack(alignment: .leading, spacing: 8) {
            Divider()
                .opacity(0.5)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    heatStatRow(title: L10n.Markets.themeHeatRank, value: rankValue, tint: .primary)
                    heatStatRow(title: L10n.Markets.themeHeatChange5D, value: change5DValue, tint: change5DTint)
                    heatStatRow(title: L10n.Markets.themeHeatChange20D, value: change20DValue, tint: change20DTint)
                    ForEach(extraStats) { stat in
                        heatStatRow(title: LocalizedStringKey(stat.key), value: stat.value, tint: stat.tint)
                    }
                }
            } else {
                HStack(alignment: .bottom, spacing: 12) {
                    heatStat(title: L10n.Markets.themeHeatRank, value: rankValue, tint: .primary)
                    heatStat(title: L10n.Markets.themeHeatChange5D, value: change5DValue, tint: change5DTint)
                    heatStat(title: L10n.Markets.themeHeatChange20D, value: change20DValue, tint: change20DTint)
                }
            }

            if !extraStats.isEmpty && !dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 12) {
                        ForEach(extraStats) { stat in
                            heatStat(title: LocalizedStringKey(stat.key), value: stat.value, tint: stat.tint)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                        ForEach(extraStats) { stat in
                            heatStat(title: LocalizedStringKey(stat.key), value: stat.value, tint: stat.tint)
                        }
                    }
                }
            }

            if let heatDate = heat.sessionDateISO, heatDate != activeQuote?.sessionDateISO {
                Text(L10n.format("markets.themes.heat.as_of_close_format", locale: locale, heatDate))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func extraHeatStats(_ heat: ThemeHeat) -> [ThemeHeatStat] {
        var stats: [ThemeHeatStat] = []
        if let excess = heat.excess5DPercent, excess.isFinite {
            stats.append(ThemeHeatStat(
                key: "markets.theme.excess_5d_short",
                value: ThemeSharePayload.formattedPercent(excess),
                tint: market.percentPoints(excess)
            ))
        }
        if let breadth = heat.breadthRatio, breadth.isFinite {
            stats.append(ThemeHeatStat(
                key: "markets.theme.above_ma20",
                value: String(format: "%.0f%%", breadth * 100),
                tint: .primary
            ))
        }
        if let volume = heat.relativeVolume, volume.isFinite, volume > 0 {
            stats.append(ThemeHeatStat(
                key: "markets.theme.rel_volume",
                value: String(format: "%.2fx", volume),
                tint: .primary
            ))
        }
        if let netInflow = activeNetInflow {
            stats.append(ThemeHeatStat(
                key: "markets.theme.net_inflow",
                value: ThemeSharePayload.formattedCompactFlow(netInflow),
                tint: market.color(for: ThemeSharePayload.flowDirection(netInflow))
            ))
        }
        return stats
    }

    private func askAssistant(_ scope: AssistantScope) {
        guard app.requireRegisteredAccount() else { return }
        assistantLaunch = AssistantLaunch(scope: scope)
    }

    private func heatStat(title: LocalizedStringKey, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heatStatRow(title: LocalizedStringKey, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var heroSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sessionMetaLine)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)

                    Text(activeQuote.map { AppFormatter.signedPercent($0.changeFraction) } ?? AppFormatter.placeholder)
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(heroChangeTint)
                }

                Spacer(minLength: 8)

                if let quote = activeQuote {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(L10n.format("markets.themes_breadth_format", locale: locale, quote.advancers, quote.decliners))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)

                        Text("\(quote.quotedCount)/\(max(quote.memberCount, activeTheme.memberCount))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            ThemeBreadthBar(quote: activeQuote, height: 5)

            if let heat = activeTheme.heat {
                heatRow(heat)
            } else if let netInflow = activeNetInflow {
                HStack {
                    Text(L10n.string("markets.theme.net_inflow", locale: locale))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(ThemeSharePayload.formattedCompactFlow(netInflow))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(market.color(for: ThemeSharePayload.flowDirection(netInflow)))
                }
            }

            let description = activeTheme.localizedDescription(locale: locale)
            if !description.isEmpty {
                Text(description)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let exposure = matchedPortfolioExposure {
                HStack(spacing: 8) {
                    Text(L10n.Markets.themeHeldPrefix)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(exposure.matchedSymbols.prefix(4).joined(separator: " · "))
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(AppFormatter.percent(exposure.portfolioWeightFraction))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func loadBrief(slug: String) async {
        if await app.fetchCloudThemeBrief(slug: slug) == nil {
            try? await Task.sleep(for: Self.briefPatience)
        }
        guard !Task.isCancelled else { return }
        isAwaitingCloudBrief = false
    }

    private func requestBriefForNewSession() async {
        guard let brief = app.cloudThemeBriefsBySlug[initialTheme.slug],
              brief.isFromOtherSession(than: activeQuote?.sessionDateISO) else { return }
        await app.fetchCloudThemeBrief(slug: initialTheme.slug)
    }

    private func resolvedBrief(detail: InvestmentThemeDetail) -> (brief: ThemeBriefSnapshot, isCloud: Bool) {
        if let cloud = app.cloudThemeBriefsBySlug[detail.theme.slug] {
            return (cloud.toBriefSnapshot(locale: locale), true)
        }
        return (app.services.marketIntelligence.buildThemeBrief(detail: detail, locale: locale), false)
    }

    private func aiThemeBriefCard(detail: InvestmentThemeDetail) -> some View {
        let resolved = resolvedBrief(detail: detail)
        let brief = resolved.brief

        let card = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label {
                    Text(L10n.Markets.themeBriefTitle)
                        .font(.caption.weight(.semibold))
                } icon: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.primary)

                Spacer(minLength: 8)

                if resolved.isCloud {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }

            Text(brief.headline)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            if let analysis = brief.analysis {
                Text(analysis)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .lineLimit(3)
            } else if !resolved.isCloud && isAwaitingCloudBrief {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(L10n.Markets.themeBriefPending)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if resolved.isCloud, brief.generatedAt != nil {
                ThemeBriefMetaLine(brief: brief)
                    .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: brief)

        return Group {
            if resolved.isCloud {
                Button {
                    isBriefDetailPresented = true
                } label: {
                    card
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text(L10n.Markets.themeBriefOpenHint))
            } else {
                card
            }
        }
    }

    private func membersTitle(count: Int) -> some View {
        Text(L10n.format("markets.theme_members_header_format", locale: locale, count))
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
    }

    private var memberSortPicker: some View {
        Picker(L10n.Markets.themesSortLabel, selection: $memberSort) {
            Text(L10n.Markets.themesSortFeatured).tag(ThemeMemberSort.editorial)
            Text(L10n.Markets.themesSortGainers).tag(ThemeMemberSort.gainers)
            Text(L10n.Markets.themesSortLosers).tag(ThemeMemberSort.losers)
        }
        .pickerStyle(.segmented)
        .appFeedback(.selection, trigger: memberSort)
    }

    private func membersSection(members: [ThemeMember], totalCount: Int) -> some View {
        let held = heldSymbolsSet
        let canShowHeatmap = members.contains { $0.quote != nil }
        let layout = canShowHeatmap ? memberLayout : .list

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                membersTitle(count: activeMemberFilter == .all ? totalCount : members.count)
                Spacer(minLength: 8)

                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        memberLayout = memberLayout == .list ? .heatmap : .list
                    }
                } label: {
                    Image(systemName: layout == .list ? "square.grid.2x2" : "list.bullet")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 30)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canShowHeatmap)
                .padding(.vertical, -7)
                .appFeedback(.selection, trigger: memberLayout)
                .accessibilityLabel(L10n.string(layout == .list ? "markets.theme.layout_heatmap" : "markets.theme.layout_list", locale: locale))
            }

            if hasHeldMembers || hasBuySignalMembers {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill(.all, title: L10n.string("markets.themes.filter_all", locale: locale))
                        if hasHeldMembers {
                            filterPill(.held, title: L10n.string("markets.theme.filter_held", locale: locale))
                        }
                        if hasBuySignalMembers {
                            filterPill(.buySignals, title: L10n.string("markets.theme.filter_buy_signals", locale: locale))
                        }
                    }
                }
                .padding(.vertical, -8)
                .appFeedback(.selection, trigger: memberFilter)
            }

            if layout == .list {
                memberSortPicker

                let lastID = members.last?.id
                LazyVStack(spacing: 0) {
                    ForEach(members) { member in
                        let isLast = member.id == lastID
                        VStack(spacing: 0) {
                            ThemeMemberRow(
                                member: member,
                                isHeld: held.contains(member.symbol.uppercased()),
                                hasBuySignal: buySignalSymbols.contains(member.symbol.uppercased()),
                                locale: locale,
                                onAddToWatchlist: {
                                    Task { await addSymbolToDefaultWatchlist(member.symbol) }
                                },
                                onAskAI: {
                                    askAssistant(.stock(symbol: member.symbol))
                                }
                            )
                            .equatable()

                            if !isLast {
                                Divider()
                                    .padding(.leading, 64)
                                    .opacity(0.6)
                            }
                        }
                        .groupedRowBackground(isFirst: member.id == members.first?.id, isLast: isLast)
                    }
                }
            } else {
                InteractiveThemeHeatmap(
                    members: members,
                    heldSymbols: held,
                    buySignalSymbols: buySignalSymbols,
                    onSelectSymbol: { symbol in
                        selectedSymbolDestination = symbol
                    }
                )
            }

            Text(L10n.Markets.themeAlpacaVerifiedFootnote)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
        }
    }

    private func filterPill(_ filter: ThemeMemberFilter, title: String) -> some View {
        ThemeFilterPill(title: title, isSelected: activeMemberFilter == filter) {
            memberFilter = filter
        }
    }

    private var membersSkeletonCard: some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { index in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.secondarySystemFill))
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                            .frame(width: 64, height: 14)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 140, height: 11)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.secondarySystemFill))
                            .frame(width: 60, height: 14)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 44, height: 11)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if index < 4 {
                    Divider()
                        .padding(.leading, 64)
                        .opacity(0.6)
                }
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
    }

    private func makeSharePayload() -> ThemeSharePayload? {
        guard let detail, let activeQuote else { return nil }
        return ThemeSharePayload(
            theme: activeTheme,
            quote: activeQuote,
            members: detail.members,
            cloudBrief: app.cloudThemeBriefsBySlug[detail.theme.slug],
            locale: locale,
            sessionIntervals: app.cachedMarketOverview.map {
                MarketSessionSchedule.intervals(from: $0.calendar, overnightDays: $0.overnightCalendar)
            } ?? [],
            heldSymbols: heldSymbolsSet,
            netInflow: activeNetInflow
        )
    }

    private var sessionMetaLine: String {
        let equalWeight = L10n.format("markets.theme_equal_weight_label", locale: locale)
        if let dateISO = activeQuote?.sessionDateISO, !dateISO.isEmpty {
            return "\(equalWeight) · \(dateISO)"
        }
        return equalWeight
    }

    private var heroChangeTint: Color {
        guard let quote = activeQuote else { return .secondary }
        return market.percentRatio(quote.changeFraction)
    }

    private func loadDetail(forceRefresh: Bool) async {
        if detail == nil {
            isLoading = true
        }
        errorMessage = nil
        defer { isLoading = false }

        do {
            _ = try await app.fetchInvestmentThemeDetail(slug: initialTheme.slug, forceRefresh: forceRefresh)
        } catch where error.isRequestCancellation {
            return
        } catch {
            if detail == nil {
                let isMissing = (error as? VicuServerError)?.statusCode == 404
                errorMessage = isMissing
                    ? L10n.string("markets.theme.not_found", locale: locale)
                    : APIErrorDisplayMessage.message(for: error, locale: locale)
            }
        }
    }

    private func loadBuySignalsForMembers() async {
        let symbols = (detail?.members ?? []).map(\.symbol)
        guard !symbols.isEmpty else {
            buySignalSymbols = []
            return
        }
        var found: Set<String> = []
        var unresolved: Set<String> = []
        let chunkSize = 50
        var start = 0
        while start < symbols.count && !Task.isCancelled {
            let end = min(start + chunkSize, symbols.count)
            let batch = Array(symbols[start..<end])
            if let list = try? await app.fetchBuySignals(symbols: batch, horizon: .medium) {
                found.formUnion(list.signals.map { $0.symbol.uppercased() })
                unresolved.formUnion(list.unavailableSymbols.map { $0.uppercased() })
            } else {
                unresolved.formUnion(batch.map { $0.uppercased() })
            }
            start = end
        }
        if !Task.isCancelled {
            buySignalSymbols = found.union(buySignalSymbols.intersection(unresolved))
        }
    }

    private func saveThemeAsWatchlist() async {
        guard let detail, !isSavingWatchlist else { return }
        guard app.requireRegisteredAccount() else { return }
        isSavingWatchlist = true
        defer { isSavingWatchlist = false }

        let symbols = detail.members.map(\.symbol)
        let themeName = activeTheme.localizedName(locale: locale)
        let groupName = WatchlistSymbolParser.normalizedName(themeName)
        let store = app.watchlistsStore
        await store.load(app: app, forceReload: false)

        do {
            if let existing = store.watchlists.first(where: {
                $0.displayName(locale: locale).caseInsensitiveCompare(groupName) == .orderedSame
            }) {
                _ = try await store.addSymbols(symbols, to: existing.id, app: app)
            } else {
                _ = try await store.create(name: themeName, symbols: symbols, app: app)
            }
            toastCenter.show(L10n.string("markets.theme.watchlist_saved", locale: locale))
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func addSymbolToDefaultWatchlist(_ symbol: String) async {
        await app.watchlistsStore.load(app: app, forceReload: false)
        guard let defaultList = app.watchlistsStore.defaultWatchlist else {
            toastCenter.showErrorMessage(L10n.string("markets.theme.watchlist_unavailable", locale: locale))
            return
        }
        do {
            _ = try await app.watchlistsStore.addSymbols([symbol], to: defaultList.id, app: app)
            toastCenter.show(L10n.string("markets.theme.watchlist_saved", locale: locale))
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }
}

private struct ThemeHeatStat: Identifiable {
    let key: String
    let value: String
    let tint: Color

    var id: String { key }
}

private enum ThemeMemberSort: String, CaseIterable, Identifiable {
    case editorial
    case gainers
    case losers

    var id: String { rawValue }
}

private enum ThemeMemberFilter: String, CaseIterable, Identifiable {
    case all
    case held
    case buySignals

    var id: String { rawValue }
}

private enum ThemeMemberLayout: String {
    case list
    case heatmap
}

private struct ThemeMemberRow: Equatable, View {
    @Environment(\.marketColors) private var market
    @Environment(\.prefersMultilineAssetName) private var prefersMultilineAssetName
    let member: ThemeMember
    let isHeld: Bool
    let hasBuySignal: Bool
    let locale: Locale
    let onAddToWatchlist: () -> Void
    let onAskAI: () -> Void
    var precision = AppPrecision.current

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.member == rhs.member
            && lhs.isHeld == rhs.isHeld
            && lhs.hasBuySignal == rhs.hasBuySignal
            && lhs.locale == rhs.locale
            && lhs.precision == rhs.precision
    }

    var body: some View {
        NavigationLink {
            AssetDetailView(symbol: member.symbol)
        } label: {
            HStack(spacing: 12) {
                SymbolLogoView(
                    symbol: member.symbol,
                    size: 38,
                    assetClass: "us_equity",
                    assetName: member.name,
                    usesGlass: false
                )

                if prefersMultilineAssetName {
                    adaptiveContent
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        memberTitle
                        memberDetails
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    quote
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onAddToWatchlist) {
                Label(L10n.string("markets.theme.add_to_watchlist", locale: locale), systemImage: "star")
            }
            Button(action: onAskAI) {
                Label(L10n.Assistant.title, systemImage: AppIcon.Intelligence.copilot)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var adaptiveContent: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    memberTitle
                    memberDetails
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                quote
            }

            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        memberTitle
                            .fixedSize()
                        Spacer(minLength: 0)
                        quote
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        memberTitle
                        quote
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                memberDetails
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var memberTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: member.symbol)
                .font(AppTypography.rowTitle.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if isHeld {
                Text(L10n.Markets.themeHeldBadge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }

            if hasBuySignal {
                Text(L10n.string("markets.theme.buy_signal_badge", locale: locale))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.ColorToken.positive)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(AppTheme.ColorToken.positive.opacity(0.12), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var memberDetails: some View {
        Text(member.name)
            .font(AppTypography.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        if let note = member.trimmedNote {
            Text(note)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var quote: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(AppFormatter.price(member.quote?.price, category: .stock))
                .font(AppTypography.rowValue)
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(member.quote.map { AppFormatter.signedPercent($0.changeFraction) } ?? AppFormatter.placeholder)
                .font(AppTypography.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(changeTint)
                .lineLimit(1)
        }
        .monospacedDigit()
        .fixedSize()
    }

    private var changeTint: Color {
        guard let quote = member.quote else { return .secondary }
        return market.percentRatio(quote.changeFraction)
    }
}
