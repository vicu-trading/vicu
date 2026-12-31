import SwiftUI

enum MarketSearchRoute: Hashable {
    case asset(symbol: String)
    case theme(ThemeNavigationDestination)
}

struct MarketSearchView: View {
    @State private var activeOptions: AssetOptionsPresentation?
    @Binding var navigationPath: [MarketSearchRoute]
    @Binding var isFocusRequested: Bool

    @State private var isBrowsingResults = false

    var body: some View {
        ListDetailSplit(path: $navigationPath, prefersSidebarWhenCompact: isBrowsingResults) {
            MarketSearchListView(
                navigationPath: $navigationPath,
                isBrowsingResults: $isBrowsingResults,
                isFocusRequested: $isFocusRequested
            )
        } destination: { route in
            Group {
                switch route {
                case .asset(let symbol):
                    AssetDetailView(symbol: symbol) { presentation in
                        isBrowsingResults = false
                        activeOptions = presentation
                    }
                case .theme(let destination):
                    ThemeDetailView(theme: destination.theme)
                }
            }
            .simultaneousGesture(TapGesture().onEnded { isBrowsingResults = false })
        } placeholder: {
            AppTheme.ColorToken.pageBackground.ignoresSafeArea()
                .globalNotice()
        }
        .assetOptionsSheet($activeOptions)
        .onChange(of: navigationPath.isEmpty) { _, isEmpty in
            if isEmpty { isFocusRequested = false }
        }
    }
}

private struct MarketSearchListView: View {
    @Binding var navigationPath: [MarketSearchRoute]
    @Binding var isBrowsingResults: Bool
    @Binding var isFocusRequested: Bool
    @FocusState private var isSearchFieldFocused: Bool

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    @Environment(\.listColumnWidth) private var listColumnWidth

    @Environment(\.placesControlsBelowTabs) private var placesControlsBelowTabs

    @State private var store = MarketSearchStore()
    @State private var fieldAnchor = SearchFieldAnchor()
    @State private var searchText = ""
    @State private var listContentWidth: CGFloat?
    @State private var lastPreview: MarketSearchRoute?

    private var searchField: some View {
        MarketSearchField(
            text: $searchText,
            isFocused: $isSearchFieldFocused,
            onTap: { _ = fieldAnchor.focus() },
            submit: handleSubmit
        )
        .background { SearchFieldAnchorView(anchor: fieldAnchor).accessibilityHidden(true) }
    }

    private var toolbarFieldWidth: CGFloat {
        if let listContentWidth { return listContentWidth }
        let available = listColumnWidth - 2 * AppTheme.Spacing.pageHorizontal
        return available > 0 ? available : 1000
    }

    private var isSearchFieldVisible: Bool {
        isListDetailExpanded || navigationPath.isEmpty || isBrowsingResults
    }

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

    private var selectedSymbol: String? {
        guard isListDetailExpanded, case .asset(let symbol) = navigationPath.first else { return nil }
        return symbol
    }

    private var defaultRoute: MarketSearchRoute? {
        guard isListDetailExpanded,
              app.selectedTab == .search,
              app.canBrowseMarkets,
              navigationPath.isEmpty else { return nil }
        if isBrowsingResults, let lastPreview { return lastPreview }
        if !normalizedQuery.isEmpty {
            let ticker = MarketSearchIndex.normalizedTickerQuery(normalizedQuery)
            return store.results.first(where: { $0.symbol == ticker }).map { .asset(symbol: $0.symbol) }
        }
        return store.displayedPopularSymbols.first.map { .asset(symbol: $0.symbol) }
    }

    var body: some View {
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
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width.rounded(.down)
            } action: { width in
                if width > 0 { listContentWidth = width }
            }
            .pagePadding()
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded(dismissKeyboard))
        .globalNotice()
        .navigationTitle(placesControlsBelowTabs ? Text("") : Text(L10n.Markets.searchTitle))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            if placesControlsBelowTabs {
                searchField
                    .pagePadding()
                    .padding(.vertical, 4)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                if !placesControlsBelowTabs {
                    searchField
                        .avoidsToolbarOcclusions(enabled: !isListDetailExpanded)
                        .frame(maxWidth: listContentWidth ?? .infinity)
                        .frame(idealWidth: toolbarFieldWidth, maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onChange(of: navigationPath.first, initial: true) { _, route in
            if let route { lastPreview = route }
        }
        .onChange(of: defaultRoute, initial: true) { _, route in
            guard let route, navigationPath.isEmpty else { return }
            isBrowsingResults = true
            navigationPath = [route]
        }
        .onChange(of: marketContextID) { _, _ in
            lastPreview = nil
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
        .task(id: isFocusRequested) {
            await focusSearchFieldIfRequested()
        }
        .onDisappear {
            dismissKeyboard()
            store.onDisappear()
        }
        .onChange(of: isSearchFieldFocused) { _, focused in
            if focused { isBrowsingResults = true }
        }
        .onChange(of: normalizedQuery) { _, newValue in
            isBrowsingResults = true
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
                selectedSymbol: selectedSymbol,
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
                selectedSymbol: selectedSymbol,
                onSelectScope: { store.updateScope($0, app: app) },
                onOpenAsset: { openAsset($0, recordRecent: true) },
                onOpenTheme: {
                    isBrowsingResults = false
                    dismissKeyboard()
                    navigationPath = [.theme(ThemeNavigationDestination(theme: $0))]
                },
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

    private func focusSearchFieldIfRequested() async {
        guard isFocusRequested else { return }
        if isSearchFieldVisible, app.canBrowseMarkets {
            for _ in 0..<20 {
                if fieldAnchor.focus() { break }
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
            }
        }
        isFocusRequested = false
    }

    private func dismissKeyboard() {
        isSearchFieldFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func handleSubmit() {
        dismissKeyboard()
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

        isBrowsingResults = false
        dismissKeyboard()
        if recordRecent {
            store.recordRecentSelection(normalizedSymbol, app: app)
        }
        navigationPath = [.asset(symbol: normalizedSymbol)]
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

@MainActor
private final class SearchFieldAnchor {
    weak var view: UIView?

    func focus() -> Bool {
        var ancestor = view?.superview
        while let current = ancestor {
            if let field = textField(in: current) {
                return field.isFirstResponder || field.becomeFirstResponder()
            }
            ancestor = current.superview
        }
        return false
    }

    private func textField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField { return field }
        for child in view.subviews {
            if let field = textField(in: child) { return field }
        }
        return nil
    }
}

private struct SearchFieldAnchorView: UIViewRepresentable {
    let anchor: SearchFieldAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        anchor.view = view
    }
}

struct MarketSearchField: View {
    static let height: CGFloat = 44

    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    @State private var needsShortPrompt = false
    var prompt: LocalizedStringKey = L10n.Search.prompt
    var onTap: () -> Void = {}
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(prompt, text: $text, prompt: Text(needsShortPrompt ? L10n.Markets.searchTitle : prompt))
                .font(.body)
                .background {
                    GeometryReader { field in
                        let availableWidth = field.size.width
                        Text(prompt)
                            .font(.body)
                            .fixedSize()
                            .hidden()
                            .onGeometryChange(for: Bool.self) { label in
                                label.size.width > availableWidth
                            } action: { needsShortPrompt = $0 }
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
                .onSubmit(submit)
                .accessibilityAddTraits(.isSearchField)

            if !text.isEmpty {
                Button {
                    UIApplication.shared.sendAction(#selector(UITextField.vicuClearSearchComposition), to: nil, from: nil, for: nil)
                    text = ""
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
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture {
            isFocused = true
            onTap()
        }
    }
}

private extension UITextField {
    @objc func vicuClearSearchComposition() {
        guard isFirstResponder, markedTextRange != nil else { return }
        setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        unmarkText()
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
