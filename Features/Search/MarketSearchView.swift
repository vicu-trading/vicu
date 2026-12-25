import SwiftUI

enum MarketSearchRoute: Hashable {
    case asset(symbol: String)
    case theme(ThemeNavigationDestination)
}

struct MarketSearchView: View {
    @Binding var navigationPath: [MarketSearchRoute]

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter

    @State private var store = MarketSearchStore()
    @State private var searchText = ""
    @FocusState private var isSearchFieldFocused: Bool

    private var normalizedQuery: String {
        searchText
            .replacingOccurrences(of: "\u{2006}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var favoriteSymbolSet: Set<String> {
        Set(app.watchlistsStore.defaultWatchlist?.symbols ?? [])
    }

    private var ownedSymbolSet: Set<String> {
        Set(
            app.portfolio.positions
                .filter { $0.assetCategory != .option }
                .map { $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        )
    }

    private var matchingThemes: [InvestmentTheme] {
        MarketSearchThemeMatcher.themes(
            matching: normalizedQuery,
            in: app.investmentThemes,
            detailsBySlug: app.themeDetailsBySlug
        )
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            content
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if app.canBrowseMarkets {
                    searchContent
                } else {
                    AppEmptyStateView(
                        title: "acct.noTrading",
                        message: "acct.connectBrokerDetail",
                        systemImage: "building.columns",
                        style: .page
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded(dismissKeyboard))
        .globalNotice()
        .navigationTitle(L10n.Markets.searchTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                MarketSearchField(text: $searchText, isFocused: $isSearchFieldFocused, submit: handleSubmit)
            }
        }
        .navigationDestination(for: MarketSearchRoute.self) { route in
            switch route {
            case .asset(let symbol):
                AssetDetailView(symbol: symbol)
            case .theme(let destination):
                ThemeDetailView(theme: destination.theme)
            }
        }
        .task(id: marketContextID) {
            store.updateContext(marketContextID)
            if !normalizedQuery.isEmpty {
                store.resumePendingEnrichmentIfNeeded(query: normalizedQuery, app: app)
            }
            async let storeTask: Void = store.onAppear(app: app)
            async let themesTask: Void = loadThemes()
            _ = await (storeTask, themesTask)
        }
        .onDisappear {
            dismissKeyboard()
            store.onDisappear()
        }
        .onChange(of: normalizedQuery) { _, newValue in
            if newValue.isEmpty {
                store.clearActiveSearch()
            } else {
                store.updateQuery(newValue, app: app, immediate: false)
            }
        }
        .onChange(of: store.lastCatalogErrorMessage, initial: true) { _, _ in
            if let message = store.consumeCatalogErrorMessage() {
                toastCenter.showErrorMessage(message)
            }
        }
    }

    @ViewBuilder
    private var searchContent: some View {
        if normalizedQuery.isEmpty {
            MarketSearchLandingView(
                store: store,
                favoriteSymbols: favoriteSymbolSet,
                ownedSymbols: ownedSymbolSet,
                onSelectRecent: { openAsset($0, recordRecent: true) },
                onRemoveRecent: { store.removeRecentSymbol($0, app: app) },
                onClearRecents: { store.clearRecentSymbols(app: app) },
                onExpandPopular: {
                    withAnimation(.snappy(duration: 0.2)) {
                        store.showsAllPopular = true
                    }
                },
                onSelectPopular: { openAsset($0, recordRecent: false) },
                onToggleFavorite: toggleFavorite(_:)
            )
        } else {
            MarketSearchResultsView(
                query: normalizedQuery,
                store: store,
                matchingThemes: matchingThemes,
                favoriteSymbols: favoriteSymbolSet,
                onSelectScope: { store.updateScope($0, app: app) },
                onOpenAsset: { openAsset($0, recordRecent: true) },
                onOpenTheme: { navigationPath.append(.theme(ThemeNavigationDestination(theme: $0))) },
                onToggleFavorite: toggleFavorite(_:),
                onRetry: { store.updateQuery(normalizedQuery, app: app, immediate: true, retry: true) }
            )
        }
    }

    private var marketContextID: String {
        "\(app.pageCacheScopeID ?? "none")-\(app.environment.rawValue)-\(app.canBrowseMarkets)"
    }

    private func loadThemes() async {
        guard app.canBrowseMarkets, app.investmentThemes.isEmpty else { return }
        await app.hydrateCachedThemesFromDisk()
        _ = try? await app.fetchInvestmentThemes(forceRefresh: false)
    }

    private func dismissKeyboard() {
        isSearchFieldFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func handleSubmit() {
        let query = normalizedQuery
        guard !query.isEmpty else { return }

        let ticker = MarketSearchIndex.normalizedTickerQuery(query)
        if let exact = store.results.first(where: { $0.symbol == ticker }) {
            openAsset(exact.symbol, recordRecent: true)
            return
        }
        store.updateQuery(query, app: app, immediate: true)
    }

    private func openAsset(_ symbol: String, recordRecent: Bool) {
        let normalizedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedSymbol.isEmpty else { return }

        dismissKeyboard()
        if recordRecent {
            store.recordRecentSelection(normalizedSymbol, app: app)
        }
        navigationPath.append(.asset(symbol: normalizedSymbol))
    }

    private func toggleFavorite(_ symbol: String) {
        Task {
            do {
                try await app.toggleFavoriteMarketSymbol(symbol)
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: app.appLanguage.locale)
            }
        }
    }
}

private struct MarketSearchField: View {
    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(L10n.Search.prompt, text: $text)
                .font(.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
                .onSubmit(submit)
                .accessibilityAddTraits(.isSearchField)

            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.Common.clear)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, text.isEmpty ? 14 : 0)
        .frame(idealWidth: 1000, maxWidth: .infinity)
        .frame(height: 44)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { isFocused = true }
    }
}

enum MarketSearchThemeMatcher {
    static let maxResults = 3

    static func themes(
        matching rawQuery: String,
        in themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail]
    ) -> [InvestmentTheme] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty, !themes.isEmpty else {
            return []
        }
        let intel = LocalMarketIntelligenceService()
        let matches = themes.filter { theme in
            if theme.nameZh.lowercased().contains(query) || hasWordPrefix(theme.name.lowercased(), query) {
                return true
            }
            let symbols = intel.resolvedMemberSymbols(for: theme, detailsBySlug: detailsBySlug)
            return symbols.contains { $0.lowercased() == query }
        }
        return Array(matches.prefix(maxResults))
    }

    private static func hasWordPrefix(_ text: String, _ query: String) -> Bool {
        text.hasPrefix(query) || text.contains(" " + query)
    }
}
