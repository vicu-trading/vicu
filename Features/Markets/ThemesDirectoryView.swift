import SwiftUI

private enum ThemeDirectoryFilter: String, CaseIterable, Identifiable {
    case all
    case following
    case held

    var id: String { rawValue }
}

struct ThemesDirectoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    @Environment(\.placesControlsBelowTabs) private var placesControlsBelowTabs
    @State private var searchText = ""
    @State private var sort: ThemeDirectorySort = .hot
    @State private var filter: ThemeDirectoryFilter = .all
    @State private var selectedTheme: InvestmentTheme?
    @State private var rotationSharePayload: ThemeRotationSharePayload?

    private struct Listing {
        let themes: [InvestmentTheme]
        let heldCounts: [String: Int]
    }

    private func listing(using quotes: [String: VersionedThemeQuote]) -> Listing {
        let themes = app.investmentThemes(using: quotes)
        let heldCounts = Dictionary(
            app.portfolioThemeExposures(for: themes).map { ($0.theme.slug, $0.matchedSymbols.count) },
            uniquingKeysWith: { first, _ in first }
        )
        return Listing(themes: filteredThemes(themes, heldCounts: heldCounts), heldCounts: heldCounts)
    }

    private func filteredThemes(_ themes: [InvestmentTheme], heldCounts: [String: Int]) -> [InvestmentTheme] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let intel = LocalMarketIntelligenceService()
        let detailsBySlug = query.isEmpty ? [:] : app.themeMemberships

        let matched = themes.filter { theme in
            switch filter {
            case .all:
                break
            case .following:
                guard app.isFollowingTheme(theme.slug) else { return false }
            case .held:
                guard (heldCounts[theme.slug] ?? 0) > 0 else { return false }
            }

            guard !query.isEmpty else { return true }
            if theme.nameZh.lowercased().contains(query)
                || theme.name.lowercased().contains(query)
                || theme.descriptionZh.lowercased().contains(query)
                || theme.description.lowercased().contains(query)
                || theme.slug.lowercased().contains(query) {
                return true
            }
            let symbols = intel.resolvedMemberSymbols(for: theme, detailsBySlug: detailsBySlug)
            return symbols.contains { $0.lowercased().contains(query) }
        }

        switch sort {
        case .hot:
            return matched
        case .gainers:
            return matched.sorted {
                ($0.quote?.changePercent ?? -.infinity) > ($1.quote?.changePercent ?? -.infinity)
            }
        case .losers:
            return matched.sorted {
                ($0.quote?.changePercent ?? .infinity) < ($1.quote?.changePercent ?? .infinity)
            }
        case .change5D:
            return matched.sorted {
                ($0.heat?.change5DPercent ?? -.infinity) > ($1.heat?.change5DPercent ?? -.infinity)
            }
        case .change20D:
            return matched.sorted {
                ($0.heat?.change20DPercent ?? -.infinity) > ($1.heat?.change20DPercent ?? -.infinity)
            }
        case .breadth:
            return matched.sorted {
                ($0.quote?.advancerRatio ?? -1) > ($1.quote?.advancerRatio ?? -1)
            }
        }
    }

    var body: some View {
        ScrollView {
            LiveWhileVisible(selectedTheme == nil && rotationSharePayload == nil && app.selectedTab == .markets) {
                app.themeQuotes
            } content: { quotes in
                VStack(alignment: .leading, spacing: 0) {
                    directoryContent(listing(using: quotes))
                }
            }
            .pagePadding()
            .padding(.top, 12)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .holdsLiveUpdatesWhileScrolling()
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .globalNotice()
        .verticalBarsDisabled(isListDetailExpanded)
        .navigationTitle(L10n.Markets.themesTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !placesControlsBelowTabs, arrangementText != nil {
                ToolbarItem(placement: .principal) {
                    directoryTitle
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                sortMenu
            }

            PageOverflowMenu(title: L10n.AssetDetailMore.actions(locale: locale)) {
                actions
            }
        }
        .appFeedback(.selection, trigger: filter)
        .appFeedback(.selection, trigger: sort)
        .modifier(ThemeDirectorySearch(text: $searchText, title: placesControlsBelowTabs ? directoryTitle : nil))
        .navigationDestination(item: $selectedTheme) { theme in
            ThemeDetailView(theme: theme)
        }
        .sheet(item: $rotationSharePayload) { payload in
            ThemeRotationShareSheet(payload: payload)
        }
        .vicuRefreshable {
            _ = try? await app.fetchInvestmentThemes(forceRefresh: true)
        }
        .task(id: app.canBrowseMarkets) {
            guard app.canBrowseMarkets else { return }
            if app.investmentThemes.isEmpty {
                _ = try? await app.fetchInvestmentThemes()
            }
            await app.followThemeQuotes()
        }
    }

    @ViewBuilder
    private func directoryContent(_ listing: Listing) -> some View {
        if app.themeCatalog.isEmpty {
            catalogStatus
        } else if listing.themes.isEmpty {
            if !searchText.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                ContentUnavailableView {
                    Label(
                        L10n.string(filter == .following ? "markets.themes.empty_following" : "markets.themes.empty_held", locale: locale),
                        systemImage: filter == .following ? "star" : "briefcase"
                    )
                } actions: {
                    Button(L10n.string("markets.themes.show_all", locale: locale)) {
                        filter = .all
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            }
        } else {
            let lastID = listing.themes.last?.id
            ForEach(listing.themes) { theme in
                let isLast = theme.id == lastID
                VStack(spacing: 0) {
                    ThemeDirectoryRow(
                        theme: theme,
                        heldCount: listing.heldCounts[theme.slug] ?? 0,
                        isFollowing: app.isFollowingTheme(theme.slug),
                        showsMonthlyChange: sort == .change20D,
                        locale: locale,
                        onTap: { selectedTheme = theme }
                    )
                    .equatable()

                    if !isLast {
                        Divider()
                            .padding(.leading, 16)
                            .opacity(0.6)
                    }
                }
                .groupedRowBackground(isFirst: theme.id == listing.themes.first?.id, isLast: isLast)
            }
        }
    }

    @ViewBuilder
    private var catalogStatus: some View {
        if let message = app.investmentThemesError {
            ContentUnavailableView {
                Label(L10n.Markets.themesLoadFailed, systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button(L10n.Markets.retry) {
                    Task { _ = try? await app.fetchInvestmentThemes(forceRefresh: true) }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if app.hasLoadedInvestmentThemes {
            ContentUnavailableView(L10n.Markets.themesEmpty, systemImage: AppIcon.Market.overviewEmpty)
                .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            VicuLoadingView()
                .frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    private var directoryTitle: some View {
        VStack(alignment: placesControlsBelowTabs ? .leading : .center, spacing: 0) {
            Text(L10n.Markets.themesTitle)
                .font(.headline)
            if let arrangementText {
                Text(arrangementText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var arrangementText: String? {
        let parts = [
            filter == .all ? nil : filterTitle(filter),
            sort == .hot ? nil : sortTitle(sort)
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var sortMenu: some View {
        Menu {
            Picker(selection: $sort) {
                ForEach(ThemeDirectorySort.allCases) { option in
                    Text(sortTitle(option)).tag(option)
                }
            } label: {
                Text(L10n.Watchlists.sortTitle)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(L10n.Watchlists.sortTitle, systemImage: "arrow.up.arrow.down")
                .foregroundStyle(.primary)
        }
        .accessibilityLabel(L10n.Watchlists.sortTitle)
        .accessibilityValue(sortTitle(sort))
    }

    @ViewBuilder
    private var actions: some View {
        Picker(selection: $filter) {
            ForEach(ThemeDirectoryFilter.allCases) { option in
                Text(filterTitle(option)).tag(option)
            }
        } label: {
            Text(L10n.Markets.themesTitle)
        }
        .pickerStyle(.inline)
        .labelsHidden()

        Divider()

        ThemeRotationShareButton { rotationSharePayload = $0 }
    }

    private func filterTitle(_ option: ThemeDirectoryFilter) -> String {
        switch option {
        case .all: L10n.string("markets.themes.filter_all", locale: locale)
        case .following: L10n.string("markets.themes.filter_following", locale: locale)
        case .held: L10n.string("markets.themes.filter_held", locale: locale)
        }
    }

    private func sortTitle(_ option: ThemeDirectorySort) -> String {
        switch option {
        case .hot: L10n.string("markets.themes.sort.hot", locale: locale)
        case .gainers: L10n.string("markets.themes.sort.gainers", locale: locale)
        case .losers: L10n.string("markets.themes.sort.losers", locale: locale)
        case .change5D: L10n.string("markets.themes.sort.change_5d", locale: locale)
        case .change20D: L10n.string("markets.themes.sort.change_20d", locale: locale)
        case .breadth: L10n.string("markets.themes.sort.breadth", locale: locale)
        }
    }
}

private struct ThemeRotationShareButton: View {
    @Environment(AppModel.self) private var app
    let present: (ThemeRotationSharePayload) -> Void

    var body: some View {
        Button {
            present(ThemeRotationSharePayload(
                themes: app.investmentThemes,
                temperatureScore: app.cloudMarketTemperature?.score
            ))
        } label: {
            Label(L10n.Common.share, systemImage: "square.and.arrow.up")
        }
        .disabled(!app.investmentThemes.contains { $0.quote != nil })
    }
}

private struct ThemeDirectoryRow: Equatable, View {
    @Environment(\.marketColors) private var market
    let theme: InvestmentTheme
    let heldCount: Int
    let isFollowing: Bool
    let showsMonthlyChange: Bool
    let locale: Locale
    let onTap: () -> Void
    var precision = AppPrecision.current

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.theme == rhs.theme
            && lhs.heldCount == rhs.heldCount
            && lhs.isFollowing == rhs.isFollowing
            && lhs.showsMonthlyChange == rhs.showsMonthlyChange
            && lhs.locale == rhs.locale
            && lhs.precision == rhs.precision
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                if stacksMetrics {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        themeTitle
                        Spacer(minLength: 4)
                        priceChange.fixedSize()
                    }
                    themeDescription
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            membership
                            Spacer(minLength: 2)
                            statistics
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) { membership }
                            statistics
                        }
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                themeTitle
                                membership
                            }
                            themeDescription
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 3) {
                            priceChange
                            statistics
                        }
                    }
                }

                ThemeBreadthBar(quote: theme.quote, height: 3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    @Environment(\.prefersStackedMetrics) private var stacksMetrics

    private var themeTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let rank = theme.heat?.rank, rank > 0 {
                Text(verbatim: "#\(rank)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Text(theme.localizedName(locale: locale))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(stacksMetrics ? 2 : 1)

            if isFollowing {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(.primary)
            }
        }
    }

    @ViewBuilder
    private var membership: some View {
        Text(L10n.format("markets.themes_member_count_format", locale: locale, theme.memberCount))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)

        if heldCount > 0 {
            Text(L10n.format("markets.themes_held_badge_format", locale: locale, heldCount))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
    }

    @ViewBuilder
    private var themeDescription: some View {
        let description = theme.localizedDescription(locale: locale)
        if !description.isEmpty {
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var priceChange: some View {
        if let quote = theme.quote {
            Text(AppFormatter.signedPercent(quote.changeFraction))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(market.percentRatio(quote.changeFraction))
        } else {
            Text(AppFormatter.placeholder)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var statistics: some View {
        if let quote = theme.quote {
            HStack(spacing: 6) {
                if let heat = theme.heat {
                    Text("\(L10n.string(showsMonthlyChange ? "markets.themes.heat.change_20d" : "markets.themes.heat.change_5d", locale: locale)) \(ThemeSharePayload.formattedPercent(showsMonthlyChange ? heat.change20DPercent : heat.change5DPercent))")
                        .foregroundStyle(.secondary)
                }
                Text(L10n.format("markets.themes_breadth_format", locale: locale, quote.advancers, quote.decliners))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption2.monospacedDigit())
        }
    }
}

private struct ThemeDirectorySearch<Title: View>: ViewModifier {
    @Environment(\.usesPhoneNavigationBar) private var usesPhoneNavigationBar
    @FocusState private var isFocused: Bool
    @Binding var text: String
    let title: Title?

    func body(content: Content) -> some View {
        if usesPhoneNavigationBar {
            content.searchable(
                text: $text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(L10n.Markets.themesSearchPrompt)
            )
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    title
                    MarketSearchField(text: $text, isFocused: $isFocused, prompt: L10n.Markets.themesSearchPrompt) {
                        isFocused = false
                    }
                }
                .pagePadding()
                .padding(.vertical, 4)
                .background(AppTheme.ColorToken.pageBackground)
            }
        }
    }
}
