import SwiftUI

struct MarketSearchView: View {
    let store: MarketSearchStore
    @Binding var navigationPath: [MarketsRoute]

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchText = ""
    @State private var isSearchFieldActive = false
    @State private var hasActivatedSearchField = false

    private var normalizedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if normalizedQuery.isEmpty {
                    MarketSearchLandingView(
                        store: store,
                        favoriteSymbols: favoriteSymbolSet,
                        ownedSymbols: ownedSymbolSet,
                        onSelectRecent: { openAsset($0, recordRecent: true) },
                        onRemoveRecent: { store.removeRecentSymbol($0, app: app) },
                        onClearRecents: { store.clearRecentSymbols(app: app) },
                        onChangePopularSort: { store.updatePopularSort($0, app: app) },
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.searchTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .searchable(
            text: $searchText,
            isPresented: $isSearchFieldActive,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(L10n.Search.prompt)
        )
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .onSubmit(of: .search, handleSubmit)
        .task {
            if !normalizedQuery.isEmpty {
                store.resumePendingEnrichmentIfNeeded(query: normalizedQuery, app: app)
            }
            await store.onAppear(app: app)
        }
        .task {
            guard !hasActivatedSearchField else { return }
            hasActivatedSearchField = true
            let delay = reduceMotion ? Duration.milliseconds(100) : Self.pushTransitionDuration
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            isSearchFieldActive = true
        }
        .onDisappear {
            store.onDisappear()
        }
        .onChange(of: normalizedQuery) { _, newValue in
            store.updateQuery(newValue, app: app, immediate: false)
        }
    }

    private static let pushTransitionDuration: Duration = .milliseconds(450)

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
