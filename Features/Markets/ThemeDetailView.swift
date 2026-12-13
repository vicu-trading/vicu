import SwiftUI

struct ThemeDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let initialTheme: InvestmentTheme

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var memberSort: ThemeMemberSort = .editorial
    @State private var isCopilotPresented = false
    @State private var sharePayload: ThemeSharePayload?
    @State private var isBriefDetailPresented = false
    @State private var selectedSymbolDestination: String?
    @State private var isAwaitingCloudBrief = true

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

    private var sortedMembers: [ThemeMember] {
        guard let members = detail?.members else { return [] }
        switch memberSort {
        case .editorial:
            return members
        case .gainers:
            return members.sorted {
                ($0.quote?.changePercent ?? -.infinity) > ($1.quote?.changePercent ?? -.infinity)
            }
        case .losers:
            return members.sorted {
                ($0.quote?.changePercent ?? .infinity) < ($1.quote?.changePercent ?? .infinity)
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                heroSummaryCard

                if let detail {
                    aiThemeBriefCard(detail: detail)
                    membersSection(members: sortedMembers)
                } else if isLoading {
                    membersSkeletonCard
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
                }
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, 12)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(activeTheme.localizedName(locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    sharePayload = makeSharePayload()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(detail == nil || activeQuote == nil)
                .accessibilityLabel(L10n.Common.share)
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    guard app.requireRegisteredAccount() else { return }
                    isCopilotPresented = true
                } label: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                }
                .accessibilityLabel(L10n.Assistant.title)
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
                .presentationDetents([.height(720)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isCopilotPresented) {
            VicuAssistantSheet(
                launch: AssistantLaunch(
                    scope: .theme(slug: initialTheme.slug, name: activeTheme.localizedName(locale: locale))
                )
            ) { destination in
                isCopilotPresented = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(220))
                    if case .asset(let symbol) = destination {
                        selectedSymbolDestination = symbol
                    }
                }
            }
        }
        .task(id: initialTheme.slug) {
            if detail == nil {
                _ = await app.hydrateCachedThemeDetailFromDisk(slug: initialTheme.slug)
            }
            async let briefLoop: Void = runThemeBriefRefreshLoop(slug: initialTheme.slug)
            async let themeFrames: Void = app.followThemeDetail(slug: initialTheme.slug)
            await loadDetail(forceRefresh: false)
            await briefLoop
            await themeFrames
        }
        .onChange(of: detail == nil) { _, isMissing in
            if isMissing, !isLoading {
                Task { await loadDetail(forceRefresh: true) }
            }
        }
        .refreshable {
            async let briefLoad: CloudThemeBrief? = app.fetchCloudThemeBrief(slug: initialTheme.slug, forceRefresh: true)
            await loadDetail(forceRefresh: true)
            _ = await briefLoad
        }
    }

    private func heatRow(_ heat: ThemeHeat) -> some View {
        let rankValue = L10n.format("markets.themes.heat.rank_format", locale: locale, heat.rank)
        let change5DValue = AppFormatter.signedPercent(heat.change5DFraction)
        let change5DTint = heat.is5DPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        let change20DValue = AppFormatter.signedPercent(heat.change20DFraction)
        let change20DTint = heat.is20DPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative

        return VStack(alignment: .leading, spacing: 6) {
            Divider()
                .opacity(0.5)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    heatStatRow(title: L10n.Markets.themeHeatRank, value: rankValue, tint: .primary)
                    heatStatRow(title: L10n.Markets.themeHeatChange5D, value: change5DValue, tint: change5DTint)
                    heatStatRow(title: L10n.Markets.themeHeatChange20D, value: change20DValue, tint: change20DTint)
                }
            } else {
                HStack(alignment: .bottom, spacing: 12) {
                    heatStat(title: L10n.Markets.themeHeatRank, value: rankValue, tint: .primary)
                    heatStat(title: L10n.Markets.themeHeatChange5D, value: change5DValue, tint: change5DTint)
                    heatStat(title: L10n.Markets.themeHeatChange20D, value: change20DValue, tint: change20DTint)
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
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.16), value: activeQuote?.changePercent)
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
                        .foregroundStyle(AppTheme.ColorToken.brandText)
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

    private func runThemeBriefRefreshLoop(slug: String) async {
        var pendingAttempts = 0
        var awaitedSlotAt: Date?
        while !Task.isCancelled {
            let brief = await app.fetchCloudThemeBrief(slug: slug, forceRefresh: true)
            let quote = activeQuote
            let pending = ThemeBriefRefreshPolicy.isPending(
                brief: brief,
                quoteSessionDateISO: quote?.sessionDateISO,
                awaitedSlotAt: awaitedSlotAt
            )
            let limit = ThemeBriefRefreshPolicy.pendingAttemptLimit(brief: brief)
            if brief != nil || pendingAttempts + 1 >= limit {
                isAwaitingCloudBrief = false
            }
            if pending, pendingAttempts < limit {
                pendingAttempts += 1
                try? await Task.sleep(for: .seconds(ThemeBriefRefreshPolicy.pendingInterval))
                continue
            }
            pendingAttempts = 0
            awaitedSlotAt = nil
            let nextUpdateAt = brief?.nextUpdateAt
            try? await Task.sleep(for: .seconds(ThemeBriefRefreshPolicy.idleDelay(brief: brief, now: Date())))
            if let nextUpdateAt, Date() >= nextUpdateAt {
                awaitedSlotAt = nextUpdateAt
            }
        }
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
                .foregroundStyle(AppTheme.ColorToken.brandText)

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
        .sensoryFeedback(.selection, trigger: memberSort)
    }

    private func membersSection(members: [ThemeMember]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    membersTitle(count: members.count)
                    Spacer(minLength: 8)
                    memberSortPicker.fixedSize()
                }

                VStack(alignment: .leading, spacing: 8) {
                    membersTitle(count: members.count)
                    memberSortPicker
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    ThemeMemberRow(
                        member: member,
                        isHeld: heldSymbolsSet.contains(member.symbol)
                    )

                    if index < members.count - 1 {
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

            Text(L10n.Markets.themeAlpacaVerifiedFootnote)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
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
            } ?? []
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
        return quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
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
                errorMessage = error.localizedDescription
            }
        }
    }
}

private enum ThemeMemberSort: String, CaseIterable, Identifiable {
    case editorial
    case gainers
    case losers

    var id: String { rawValue }
}

private struct ThemeMemberRow: View {
    let member: ThemeMember
    let isHeld: Bool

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

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: member.symbol)
                            .font(AppTypography.rowTitle.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if isHeld {
                            Text(L10n.Markets.themeHeldBadge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.ColorToken.brandText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(AppTheme.ColorToken.brand.opacity(0.12), in: Capsule())
                        }
                    }

                    Text(member.name)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let note = member.trimmedNote {
                        Text(note)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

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
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var changeTint: Color {
        guard let quote = member.quote else { return .secondary }
        return quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }
}
