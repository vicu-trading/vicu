import SwiftUI

struct WatchlistsView: View {
    let store: WatchlistsStore
    @Binding var isEditingBinding: Bool
    let isVisible: Bool
    let openAsset: (String) -> Void
    let openSearch: () -> Void
    let openBuySignals: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("watchlists.sortOrder") private var sortOrder: WatchlistSortOrder = .custom
    @AppStorage("watchlists.changeDisplay") private var changeDisplay: WatchlistChangeDisplay = .percent
    @State private var presentedSheet: WatchlistsSheet?
    @State private var pendingDelete: UserWatchlist?
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<String>()
    @State private var isConfirmingBulkRemove = false
    @State private var activeTrade: WatchlistTradeRequest?
    @State private var completedActionCount = 0

    init(
        store: WatchlistsStore,
        isEditingBinding: Binding<Bool> = .constant(false),
        isVisible: Bool = true,
        openAsset: @escaping (String) -> Void,
        openSearch: @escaping () -> Void,
        openBuySignals: @escaping () -> Void
    ) {
        self.store = store
        self._isEditingBinding = isEditingBinding
        self.isVisible = isVisible
        self.openAsset = openAsset
        self.openSearch = openSearch
        self.openBuySignals = openBuySignals
    }

    private var selectedWatchlist: UserWatchlist? {
        store.selectedWatchlist
    }

    private var isEditing: Bool {
        editMode.isEditing
    }

    private var contextID: String {
        let connections = app.vicuSession?.connections.filter(\.oauthConnected).map(\.id) ?? []
        return "\(app.pageCacheScopeID ?? "none")-\(connections.sorted().joined(separator: ","))"
    }

    private var heldSymbols: Set<String> {
        Set(app.portfolio.positions.map { WatchlistSymbolParser.listSymbol(from: $0.symbol) })
    }

    private var selectedSymbols: [String] {
        selectedWatchlist?.symbols ?? []
    }

    private var isPollingActive: Bool {
        isVisible && scenePhase == .active
    }

    private var quotesTaskID: String {
        "\(contextID)-\(isPollingActive)-\(selectedWatchlist?.id ?? "none")-\(selectedSymbols.sorted().joined(separator: ","))"
    }

    private var companyNamesTaskID: String {
        "\(contextID)-\(app.appLanguage.rawValue)-\(selectedWatchlist?.id ?? "none")-\(selectedSymbols.sorted().joined(separator: ","))"
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .toolbar { toolbarContent }
            .environment(\.editMode, $editMode)
            .task(id: contextID) {
                await store.load(app: app)
            }
            .task(id: quotesTaskID) {
                await pollQuotes()
            }
            .task(id: companyNamesTaskID) {
                await store.loadCompanyNames(for: selectedSymbols, app: app)
            }
            .onChange(of: store.loadErrorNoticeID) { _, _ in
                guard let message = store.loadError else {
                    return
                }

                toastCenter.showErrorMessage(message)
            }
            .onChange(of: store.importNotice, initial: true) { _, notice in
                guard notice != nil, let notice = store.consumeImportNotice() else {
                    return
                }

                if notice.localSkippedSymbols > 0 {
                    toastCenter.show(
                        notice.message(locale: locale),
                        systemImage: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                } else {
                    toastCenter.show(notice.message(locale: locale), systemImage: "tray.and.arrow.down.fill")
                }
            }
            .onDisappear(perform: store.stopRealtime)
            .onChange(of: editMode) { _, newValue in
                let editing = newValue.isEditing
                if isEditingBinding != editing {
                    isEditingBinding = editing
                }
            }
            .onChange(of: store.selectedWatchlistID) { _, _ in
                endEditing()
            }
            .sensoryFeedback(.success, trigger: completedActionCount)
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .create:
                    WatchlistEditorSheet(store: store, mode: .create, locale: locale)
                case .edit(let watchlist):
                    WatchlistEditorSheet(store: store, mode: .edit(watchlist), locale: locale)
                case .addSymbol(let watchlist):
                    WatchlistSymbolSheet(store: store, watchlist: watchlist)
                }
            }
            .sheet(item: $pendingDelete) { watchlist in
                WatchlistDeleteConfirmationSheet(watchlist: watchlist) {
                    await delete(watchlist)
                }
            }
            .sheet(item: $activeTrade) { trade in
                NavigationStack {
                    TradeView(symbol: trade.symbol, side: trade.side, showsCloseButton: true)
                }
            }
            .alert(
                L10n.Watchlists.reauthorizeTitle,
                isPresented: Binding(
                    get: { store.reconnectPromptConnection != nil },
                    set: { if !$0 { store.reconnectPromptConnection = nil } }
                ),
                presenting: store.reconnectPromptConnection
            ) { connection in
                Button("acct.reconnect") {
                    store.reconnectPromptConnection = nil
                    app.presentOAuthReconnectSheet(
                        provider: connection.brokerProvider,
                        targetEnvironment: connection.tradeEnvironment,
                        connection: connection
                    )
                }
                Button("acct.cancel", role: .cancel) {
                    store.reconnectPromptConnection = nil
                }
            } message: { connection in
                Text(verbatim: L10n.Watchlists.permissionRequired(provider: connection.brokerName(locale), locale: locale))
            }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isEditing {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == selectedSymbols.count ? L10n.Watchlists.deselectAll : L10n.Watchlists.selectAll) {
                    toggleSelectAll()
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.Watchlists.editDone, action: endEditing)
                    .fontWeight(.semibold)
            }
        } else {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button(action: openSearch) {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel(L10n.Markets.searchTitle)

                Button(action: openBuySignals) {
                    Image(systemName: "waveform.path.ecg")
                }
                .accessibilityLabel(L10n.Signals.text("buys.title", locale: locale))
                .disabled(store.needsInitialLoad || store.allSymbols.isEmpty)
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(action: presentPrimaryAdd) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(L10n.Watchlists.addSymbolTitle)
                .disabled(selectedWatchlist == nil || store.needsInitialLoad)

                WatchlistsMenuButton(
                    selectedWatchlist: selectedWatchlist,
                    canEditSymbols: !selectedSymbols.isEmpty,
                    canEditList: store.isStoredOnServer,
                    importConnections: store.isStoredOnServer ? app.watchlistImportConnections : [],
                    editSymbols: beginEditing,
                    create: presentCreate,
                    edit: presentSelectedWatchlistEditor,
                    delete: presentSelectedWatchlistDelete,
                    importFromBroker: importFromBroker,
                    refresh: { Task { await refresh() } }
                )
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !app.canBrowseMarkets {
            paddedEmptyState {
                AppEmptyStateView(
                    title: "acct.noTrading",
                    message: "acct.connectBrokerDetail",
                    systemImage: "building.columns",
                    style: .page
                )
            }
        } else if store.needsInitialLoad {
            if let loadError = store.loadError, !store.isLoading {
                paddedEmptyState {
                    AppEmptyStateView(
                        title: L10n.Markets.dataUnavailable,
                        message: LocalizedStringKey(loadError),
                        systemImage: AppIcon.Market.watchlists,
                        style: .page
                    ) {
                        Button {
                            Task { await store.load(app: app, forceReload: true, isUserInitiated: true) }
                        } label: {
                            AppEmptyStateActionButton(L10n.Common.retry, systemImage: "arrow.clockwise")
                        }
                    }
                }
            } else {
                WatchlistsLoadingView()
            }
        } else {
            VStack(spacing: 0) {
                if !isEditing {
                    WatchlistChipBar(
                        watchlists: store.watchlists,
                        selectedWatchlistID: store.selectedWatchlist?.id,
                        canEditLists: store.isStoredOnServer,
                        select: { store.select($0) },
                        create: presentCreate,
                        addSymbol: { presentedSheet = .addSymbol($0) },
                        edit: { presentedSheet = .edit($0) },
                        delete: { pendingDelete = $0 }
                    )
                }

                if let selectedWatchlist {
                    if selectedWatchlist.symbols.isEmpty {
                        emptyWatchlist(selectedWatchlist)
                    } else {
                        symbolsList(selectedWatchlist)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func symbolsList(_ watchlist: UserWatchlist) -> some View {
        let displayedSymbols = isEditing ? watchlist.symbols : store.sortedSymbols(watchlist.symbols, by: sortOrder)
        let otherWatchlists = store.watchlists.filter { $0.id != watchlist.id }
        let held = heldSymbols

        return List(selection: $selection) {
            Section {
                if store.quotesFailed && !isEditing {
                    WatchlistQuotesErrorRow {
                        Task { await store.loadQuotes(for: watchlist.symbols, app: app) }
                    }
                }

                ForEach(displayedSymbols, id: \.self) { symbol in
                    WatchlistSymbolRowContainer(
                        store: store,
                        symbol: symbol,
                        isHeld: held.contains(symbol),
                        quotesState: quotesState,
                        changeDisplay: changeDisplay,
                        isEditing: isEditing,
                        open: { openAsset(symbol) },
                        toggleChange: { changeDisplay = changeDisplay.toggled }
                    )
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            remove(symbol, from: watchlist)
                        } label: {
                            Label(L10n.Watchlists.removeSymbolAction, systemImage: "minus.circle")
                        }
                        .tint(AppTheme.ColorToken.negative)
                    }
                    .contextMenu {
                        rowMenu(
                            symbol: symbol,
                            isHeld: held.contains(symbol),
                            isFirst: watchlist.symbols.first == symbol,
                            watchlist: watchlist,
                            otherWatchlists: otherWatchlists
                        )
                    }
                }
                .onMove { source, destination in
                    moveSymbols(source, destination, in: watchlist)
                }
                .moveDisabled(!isEditing)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 4, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !isEditing {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    WatchlistSummaryHeader(
                        summary: summaryText(for: watchlist, at: context.date),
                        sortOrder: $sortOrder
                    )
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal + 4)
                .background(AppTheme.ColorToken.pageBackground)
            }
        }
        .refreshable {
            await refresh()
        }
        .safeAreaInset(edge: .bottom) {
            if isEditing {
                WatchlistEditBar(
                    selectionCount: selection.count,
                    otherWatchlists: otherWatchlists,
                    addToList: { addSelection(to: $0) },
                    remove: { isConfirmingBulkRemove = true }
                )
            }
        }
        .confirmationDialog(
            L10n.Watchlists.removeSelectedConfirm(selection.count, name: watchlist.displayName(locale: locale), locale: locale),
            isPresented: $isConfirmingBulkRemove,
            titleVisibility: .visible
        ) {
            Button(L10n.Watchlists.removeSelected(selection.count, locale: locale), role: .destructive) {
                removeSelection(from: watchlist)
            }
        }
    }

    @ViewBuilder
    private func rowMenu(
        symbol: String,
        isHeld: Bool,
        isFirst: Bool,
        watchlist: UserWatchlist,
        otherWatchlists: [UserWatchlist]
    ) -> some View {
        if app.hasCredentials {
            Button {
                activeTrade = WatchlistTradeRequest(symbol: symbol, side: .buy)
            } label: {
                Label(OrderSide.buy.titleText(locale: locale), systemImage: "plus.circle")
            }

            if isHeld {
                Button {
                    activeTrade = WatchlistTradeRequest(symbol: symbol, side: .sell)
                } label: {
                    Label(OrderSide.sell.titleText(locale: locale), systemImage: "minus.circle")
                }
            }

            Divider()
        }

        if !otherWatchlists.isEmpty {
            Menu {
                ForEach(otherWatchlists) { other in
                    Button {
                        add([symbol], to: other)
                    } label: {
                        Text(verbatim: other.displayName(locale: locale))
                    }
                    .disabled(other.contains(symbol))
                }
            } label: {
                Label(L10n.Watchlists.addToListAction, systemImage: "text.badge.plus")
            }
        }

        if !isFirst {
            Button {
                moveToTop(symbol, in: watchlist)
            } label: {
                Label(L10n.Watchlists.moveToTopAction, systemImage: "arrow.up.to.line")
            }
        }

        Divider()

        Button(role: .destructive) {
            remove(symbol, from: watchlist)
        } label: {
            Label(L10n.Watchlists.removeSymbolAction, systemImage: "minus.circle")
        }
    }

    private func emptyWatchlist(_ watchlist: UserWatchlist) -> some View {
        let uniqueCandidates = WatchlistSymbolParser.quotableEquitySymbols(
            from: app.portfolio.positions.map(\.symbol)
        )

        return List {
            Section {
                AppEmptyStateView(
                    title: L10n.Watchlists.noAssetsTitle,
                    message: L10n.Watchlists.noAssetsDescription,
                    systemImage: AppIcon.Market.watchlists,
                    style: .page
                ) {
                    Button {
                        presentedSheet = .addSymbol(watchlist)
                    } label: {
                        AppEmptyStateActionButton(L10n.Watchlists.addSymbolTitle, systemImage: "plus")
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if !uniqueCandidates.isEmpty {
                Section {
                    ForEach(uniqueCandidates, id: \.self) { symbol in
                        HStack(spacing: 12) {
                            SymbolLogoView(symbol: symbol, size: 32)
                                .accessibilityHidden(true)

                            Text(verbatim: symbol)
                                .font(AppTypography.rowTitle.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                add([symbol], to: watchlist)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.ColorToken.brandText)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L10n.Watchlists.addSymbolNamed(symbol, locale: locale))
                        }
                        .frame(minHeight: 48)
                    }
                } header: {
                    Text(L10n.Watchlists.fromPositionsTitle)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await refresh()
        }
    }

    private var quotesState: WatchlistQuotesState {
        if store.quotesFailed {
            return .failed
        }

        return store.isLoadingQuotes ? .loading : .idle
    }

    private func currentMarketSession(at date: Date) -> MarketSession? {
        guard let overview = app.cachedMarketOverview else {
            return nil
        }
        return MarketSessionSnapshot.current(for: overview, now: date).session
    }

    private func summaryText(for watchlist: UserWatchlist, at date: Date) -> String {
        guard let overview = app.cachedMarketOverview else {
            return L10n.Watchlists.assetCount(watchlist.symbols.count, locale: locale)
        }

        let snapshot = MarketSessionSnapshot.current(for: overview, now: date)
        switch snapshot.session {
        case .regular, .unknown:
            return L10n.Watchlists.assetCount(watchlist.symbols.count, locale: locale)
        case .preMarket, .afterHours, .overnight:
            let label = sessionLabel(snapshot.session)
            guard let time = Self.easternTime(snapshot.nextBoundary) else {
                return label
            }

            return L10n.Watchlists.sessionEnds(session: label, time: time, locale: locale)
        case .closed:
            let label = L10n.string("markets.closed", locale: locale)
            guard let time = Self.easternTime(snapshot.nextBoundary) else {
                return label
            }

            return L10n.Watchlists.sessionOpens(session: label, time: time, locale: locale)
        }
    }

    private func sessionLabel(_ session: MarketSession) -> String {
        switch session {
        case .preMarket:
            L10n.string("markets.pre_market", locale: locale)
        case .afterHours:
            L10n.string("markets.after_hours", locale: locale)
        case .overnight:
            L10n.string("markets.overnight", locale: locale)
        case .regular:
            L10n.string("markets.regular_session", locale: locale)
        case .closed, .unknown:
            L10n.string("markets.closed", locale: locale)
        }
    }

    private static let easternTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600)
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func easternTime(_ date: Date?) -> String? {
        guard let date else {
            return nil
        }
        return easternTimeFormatter.string(from: date)
    }

    private func pollQuotes() async {
        let symbols = selectedSymbols
        store.subscribeRealtime(symbols: symbols, isActive: isPollingActive, app: app)
        guard isPollingActive, app.canBrowseMarkets, !symbols.isEmpty else {
            return
        }

        while !Task.isCancelled {
            await store.loadQuotes(for: symbols, app: app)
            store.subscribeRealtime(symbols: symbols, isActive: isPollingActive, app: app)
            let session = currentMarketSession(at: Date())
            let isClosed = session == nil || session == .closed || session == .unknown
            let interval: Duration = isClosed ? .seconds(60) : .seconds(15)
            do {
                try await Task.sleep(for: interval)
            } catch {
                return
            }
        }
    }

    private func refresh() async {
        await store.load(app: app, forceReload: true, isUserInitiated: true)
        async let quotesTask: Void = store.loadQuotes(for: selectedSymbols, app: app)
        async let namesTask: Void = store.loadCompanyNames(for: selectedSymbols, app: app)
        _ = await (quotesTask, namesTask)
    }

    private func paddedEmptyState<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .refreshable {
            await store.load(app: app, forceReload: true, isUserInitiated: true)
        }
    }

    private func presentPrimaryAdd() {
        if let selectedWatchlist {
            presentedSheet = .addSymbol(selectedWatchlist)
        }
    }

    private func presentCreate() {
        guard app.requireRegisteredAccount() else {
            return
        }
        presentedSheet = .create
    }

    private func presentSelectedWatchlistEditor() {
        guard let selectedWatchlist else {
            return
        }

        presentedSheet = .edit(selectedWatchlist)
    }

    private func presentSelectedWatchlistDelete() {
        guard let selectedWatchlist else {
            return
        }

        pendingDelete = selectedWatchlist
    }

    private func beginEditing() {
        guard !selectedSymbols.isEmpty else {
            return
        }

        selection = []
        withAnimation(.easeOut(duration: 0.15)) {
            editMode = .active
        }
    }

    private func endEditing() {
        guard isEditing || !selection.isEmpty else {
            return
        }

        selection = []
        withAnimation(.easeOut(duration: 0.15)) {
            editMode = .inactive
        }
    }

    private func toggleSelectAll() {
        let all = Set(selectedSymbols)
        selection = selection.count == all.count ? [] : all
    }

    private func delete(_ watchlist: UserWatchlist) async -> Bool {
        do {
            try await store.delete(watchlist, app: app)
            endEditing()
            toastCenter.show(
                L10n.Watchlists.deletedToast(name: watchlist.displayName(locale: locale), locale: locale),
                systemImage: "trash"
            )
            return true
        } catch {
            toastCenter.showError(error, locale: locale)
            return false
        }
    }

    private func remove(_ symbol: String, from watchlist: UserWatchlist) {
        Task { @MainActor in
            do {
                try await store.removeSymbols([symbol], from: watchlist.id, app: app)
                toastCenter.show(
                    L10n.Watchlists.symbolRemovedToast(symbol: symbol, locale: locale),
                    systemImage: "minus.circle.fill"
                )
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    private func add(_ symbols: [String], to watchlist: UserWatchlist) {
        Task { @MainActor in
            do {
                let added = try await store.addSymbols(symbols, to: watchlist.id, app: app)
                guard added else {
                    return
                }
                completedActionCount += 1
                toastCenter.show(
                    L10n.Watchlists.symbolsAddedToast(name: watchlist.displayName(locale: locale), locale: locale),
                    systemImage: "plus.circle.fill"
                )
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    private func addSelection(to watchlist: UserWatchlist) {
        let symbols = selectedSymbols.filter(selection.contains)
        guard !symbols.isEmpty else {
            return
        }

        add(symbols, to: watchlist)
        endEditing()
    }

    private func removeSelection(from watchlist: UserWatchlist) {
        let symbols = selection
        guard !symbols.isEmpty else {
            return
        }

        Task { @MainActor in
            do {
                try await store.removeSymbols(symbols, from: watchlist.id, app: app)
                completedActionCount += 1
                endEditing()
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    private func moveToTop(_ symbol: String, in watchlist: UserWatchlist) {
        Task { @MainActor in
            do {
                try await store.moveSymbolToTop(symbol, in: watchlist.id, app: app)
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    private func moveSymbols(_ source: IndexSet, _ destination: Int, in watchlist: UserWatchlist) {
        Task { @MainActor in
            do {
                try await store.moveSymbols(in: watchlist.id, from: source, to: destination, app: app)
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    private func importFromBroker(_ identity: VicuLinkedIdentity) {
        Task { @MainActor in
            do {
                let notice = try await store.importFromBroker(identity, app: app)
                if notice.hasChanges {
                    completedActionCount += 1
                }
                toastCenter.show(notice.message(locale: locale), systemImage: "tray.and.arrow.down.fill")
            } catch where error.isRequestCancellation {
                return
            } catch WatchlistServiceError.permissionRequired {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }
}

private struct WatchlistTradeRequest: Identifiable {
    let symbol: String
    let side: OrderSide

    var id: String { "\(symbol)-\(side.rawValue)" }
}

private enum WatchlistQuotesState {
    case idle
    case loading
    case failed
}

private struct WatchlistsMenuButton: View {
    let selectedWatchlist: UserWatchlist?
    let canEditSymbols: Bool
    let canEditList: Bool
    let importConnections: [VicuLinkedIdentity]
    let editSymbols: () -> Void
    let create: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    let importFromBroker: (VicuLinkedIdentity) -> Void
    let refresh: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        Menu {
            Button(action: editSymbols) {
                Label(L10n.Watchlists.editSymbolsAction, systemImage: "checklist")
            }
            .disabled(!canEditSymbols)

            Divider()

            Button(action: create) {
                Label(L10n.Watchlists.createTitle, systemImage: "plus.rectangle.on.rectangle")
            }

            if let selectedWatchlist, canEditList {
                Button(action: edit) {
                    Label(L10n.Watchlists.editTitle, systemImage: "pencil")
                }

                if !selectedWatchlist.isDefault {
                    Button(role: .destructive, action: delete) {
                        Label(L10n.Watchlists.deleteListAction, systemImage: "trash")
                    }
                }
            }

            Divider()

            if importConnections.count == 1, let connection = importConnections.first {
                Button {
                    importFromBroker(connection)
                } label: {
                    Label(L10n.Watchlists.importAction, systemImage: "tray.and.arrow.down")
                }
            } else if !importConnections.isEmpty {
                Menu {
                    ForEach(importConnections) { connection in
                        Button(connection.localizedDisplayLabel(locale: locale)) {
                            importFromBroker(connection)
                        }
                    }
                } label: {
                    Label(L10n.Watchlists.importAction, systemImage: "tray.and.arrow.down")
                }
            }

            Button(action: refresh) {
                Label(L10n.Common.refresh, systemImage: "arrow.clockwise")
            }
        } label: {
            Image(systemName: AppIcon.Market.more)
        }
        .accessibilityLabel(L10n.Watchlists.actionsTitle)
    }
}

private struct WatchlistChipBar: View {
    let watchlists: [UserWatchlist]
    let selectedWatchlistID: String?
    let canEditLists: Bool
    let select: (String) -> Void
    let create: () -> Void
    let addSymbol: (UserWatchlist) -> Void
    let edit: (UserWatchlist) -> Void
    let delete: (UserWatchlist) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(watchlists) { watchlist in
                        chip(watchlist)
                            .id(watchlist.id)
                    }

                    Button(action: create) {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 34)
                            .background(AppTheme.ColorToken.groupedSurface, in: Circle())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.Watchlists.createTitle)
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            }
            .scrollClipDisabled()
            .sensoryFeedback(.selection, trigger: selectedWatchlistID)
            .onChange(of: selectedWatchlistID) { _, watchlistID in
                guard let watchlistID else {
                    return
                }

                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(watchlistID, anchor: .center)
                }
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.Watchlists.title)
    }

    private func chip(_ watchlist: UserWatchlist) -> some View {
        let isSelected = watchlist.id == selectedWatchlistID

        return Button {
            select(watchlist.id)
        } label: {
            HStack(spacing: 6) {
                if watchlist.isDefault {
                    Image(systemName: "heart.fill")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }

                Text(verbatim: watchlist.displayName(locale: locale))
                    .lineLimit(1)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? AppTheme.ColorToken.actionPrimaryForeground : .primary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(
                isSelected ? AppTheme.ColorToken.actionPrimary : AppTheme.ColorToken.groupedSurface,
                in: Capsule()
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                addSymbol(watchlist)
            } label: {
                Label(L10n.Watchlists.addSymbolTitle, systemImage: "plus")
            }

            if canEditLists {
                Button {
                    edit(watchlist)
                } label: {
                    Label(L10n.Watchlists.editTitle, systemImage: "pencil")
                }

                if !watchlist.isDefault {
                    Divider()

                    Button(role: .destructive) {
                        delete(watchlist)
                    } label: {
                        Label(L10n.Watchlists.deleteListAction, systemImage: "trash")
                    }
                }
            }
        }
        .accessibilityValue(L10n.Watchlists.assetCount(watchlist.symbols.count, locale: locale))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct WatchlistSummaryHeader: View {
    let summary: String
    @Binding var sortOrder: WatchlistSortOrder

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: summary)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                Picker(selection: $sortOrder) {
                    ForEach(WatchlistSortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                } label: {
                    Text(L10n.Watchlists.sortTitle)
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Text(sortOrder.title)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.ColorToken.brandText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(L10n.Watchlists.sortTitle)
            .accessibilityValue(Text(sortOrder.title))
        }
        .textCase(nil)
        .sensoryFeedback(.selection, trigger: sortOrder)
    }
}

private extension WatchlistSortOrder {
    var title: LocalizedStringKey {
        switch self {
        case .custom:
            L10n.Watchlists.sortCustom
        case .gainers:
            L10n.Watchlists.sortGainers
        case .losers:
            L10n.Watchlists.sortLosers
        case .symbol:
            L10n.Watchlists.sortSymbol
        }
    }
}

private struct WatchlistQuotesErrorRow: View {
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTheme.ColorToken.warning)
                .accessibilityHidden(true)

            Text(L10n.Watchlists.quotesFailed)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(L10n.Common.retry, action: retry)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct WatchlistSymbolRowContainer: View {
    @Environment(AppModel.self) private var app
    let store: WatchlistsStore
    let symbol: String
    let isHeld: Bool
    let quotesState: WatchlistQuotesState
    let changeDisplay: WatchlistChangeDisplay
    let isEditing: Bool
    let open: () -> Void
    let toggleChange: () -> Void

    var body: some View {
        WatchlistQuoteRow(
            symbol: symbol,
            companyName: store.companyName(for: symbol, app: app),
            quote: store.quote(for: symbol) ?? app.cachedSearchQuote(forSymbol: symbol),
            isHeld: isHeld,
            quotesState: quotesState,
            changeDisplay: changeDisplay,
            isEditing: isEditing,
            open: open,
            toggleChange: toggleChange
        )
    }
}

private struct WatchlistQuoteRow: View {
    let symbol: String
    let companyName: String?
    let quote: MarketActiveSymbol?
    let isHeld: Bool
    let quotesState: WatchlistQuotesState
    let changeDisplay: WatchlistChangeDisplay
    let isEditing: Bool
    let open: () -> Void
    let toggleChange: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if isEditing {
                identity
            } else if hasQuote {
                Button(action: open) {
                    identity
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                trailing
            } else {
                Button(action: open) {
                    HStack(spacing: 12) {
                        identity
                        trailing
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 52)
    }

    private var hasQuote: Bool {
        quote?.price != nil
    }

    private var identity: some View {
        HStack(spacing: 12) {
            SymbolLogoView(
                symbol: symbol,
                size: 36,
                assetClass: "us_equity",
                assetName: companyName
            )
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: symbol)
                        .font(AppTypography.rowTitle.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if isHeld {
                        SearchMicroTag(text: L10n.Search.badgeHeld, tint: AppTheme.ColorToken.brand)
                    }
                }

                if let companyName, !companyName.isEmpty {
                    Text(verbatim: companyName)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func animationPriceValue(_ price: Double) -> Double {
        guard let decimal = AppPrecision.decimal(from: price) else {
            return 0
        }
        let truncated = AppPrecision.truncatePrice(decimal, category: .stock)
        return NSDecimalNumber(decimal: truncated).doubleValue
    }

    @ViewBuilder
    private var trailing: some View {
        if let quote, let price = quote.price {
            let animatedPrice = animationPriceValue(price)
            Button(action: toggleChange) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(AppFormatter.price(price, category: .stock))
                        .font(AppTypography.rowTitle.weight(.medium).monospacedDigit())
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText(value: animatedPrice))

                    Text(changeText(for: quote))
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(changeTint(for: quote))
                        .contentTransition(.numericText())
                }
                .lineLimit(1)
                .frame(minWidth: 72, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.16), value: animatedPrice)
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.Watchlists.changeToggleHint)
        } else if quotesState == .loading {
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: "000.00")
                    .font(AppTypography.rowTitle.weight(.medium).monospacedDigit())
                Text(verbatim: "+0.00%")
                    .font(.footnote.weight(.medium).monospacedDigit())
            }
            .foregroundStyle(.secondary)
            .redacted(reason: .placeholder)
            .accessibilityHidden(true)
        } else {
            Text(verbatim: AppFormatter.placeholder)
                .font(AppTypography.rowTitle.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.Watchlists.priceUnavailable)
        }
    }

    private func changeText(for quote: MarketActiveSymbol) -> String {
        switch changeDisplay {
        case .percent:
            AppFormatter.signedPercent(quote.percentChange)
        case .amount:
            AppFormatter.signedMoney(quote.change)
        }
    }

    private func changeTint(for quote: MarketActiveSymbol) -> Color {
        guard let change = quote.change, change != 0 else {
            return .secondary
        }

        return change > 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }
}

private struct WatchlistEditBar: View {
    let selectionCount: Int
    let otherWatchlists: [UserWatchlist]
    let addToList: (UserWatchlist) -> Void
    let remove: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(otherWatchlists) { watchlist in
                    Button {
                        addToList(watchlist)
                    } label: {
                        Text(verbatim: watchlist.displayName(locale: locale))
                    }
                }
            } label: {
                Label(L10n.Watchlists.addToListAction, systemImage: "text.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .disabled(selectionCount == 0 || otherWatchlists.isEmpty)

            Button(role: .destructive, action: remove) {
                Label(L10n.Watchlists.removeSelected(selectionCount, locale: locale), systemImage: "trash")
                    .foregroundStyle(selectionCount == 0 ? Color.secondary : AppTheme.ColorToken.negative)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .disabled(selectionCount == 0)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(4)
        .modifier(AppGlassCapsuleModifier())
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.bottom, 8)
    }
}

private struct WatchlistEditorSheet: View {
    let store: WatchlistsStore
    let mode: WatchlistEditorMode
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var name: String
    @State private var selectedAssets: [WatchlistEditorAsset]
    @State private var assetSearchText = ""
    @State private var assetSearchResults: [AlpacaAsset] = []
    @State private var assetSearchError: String?
    @State private var isSearchingAssets = false
    @State private var isSaving = false
    @FocusState private var isNameFocused: Bool

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
    }

    private var normalizedAssetSearchQuery: String {
        assetSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var selectedSymbols: [String] {
        selectedAssets.map(\.symbol)
    }

    private var selectedSymbolSet: Set<String> {
        Set(selectedSymbols)
    }

    private var visibleAssetSearchResults: [AlpacaAsset] {
        assetSearchResults.filter { asset in
            !selectedSymbolSet.contains(WatchlistSymbolParser.listSymbol(from: asset.symbol))
        }
    }

    private var visibleSelectedAssets: [WatchlistEditorAsset] {
        guard !normalizedAssetSearchQuery.isEmpty else {
            return selectedAssets
        }

        return selectedAssets.filter { asset in
            asset.matches(normalizedAssetSearchQuery)
        }
    }

    init(store: WatchlistsStore, mode: WatchlistEditorMode, locale: Locale) {
        self.store = store
        self.mode = mode

        switch mode {
        case .create:
            _name = State(initialValue: "")
            _selectedAssets = State(initialValue: [])
        case .edit(let watchlist):
            _name = State(initialValue: watchlist.displayName(locale: locale))
            _selectedAssets = State(initialValue: watchlist.symbols.map {
                WatchlistEditorAsset(symbol: $0, assetClass: "us_equity", name: store.companyNames[$0])
            })
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.Watchlists.namePlaceholder, text: $name)
                        .focused($isNameFocused)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                } header: {
                    Text(L10n.Watchlists.nameTitle)
                }

                Section {
                    if selectedAssets.isEmpty {
                        Text(L10n.Watchlists.noAssetsTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if visibleSelectedAssets.isEmpty {
                        Text(L10n.Markets.searchNoResults)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleSelectedAssets) { asset in
                            WatchlistEditorAssetRow(asset: asset)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        removeSelectedAsset(asset)
                                    } label: {
                                        Label(L10n.Watchlists.removeSymbolAction, systemImage: "trash")
                                    }
                                    .tint(AppTheme.ColorToken.negative)
                                }
                                .disabled(isSaving)
                        }
                    }
                } header: {
                    Text(L10n.Watchlists.currentAssetsTitle)
                }

                if !normalizedAssetSearchQuery.isEmpty {
                    WatchlistAssetSearchResultsSection(
                        isSearching: isSearchingAssets,
                        errorMessage: assetSearchError,
                        results: visibleAssetSearchResults,
                        isSaving: isSaving,
                        select: addAsset
                    )
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $assetSearchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: L10n.Watchlists.assetSearchPrompt
            )
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(isDisabled: isSaving)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button(mode.actionTitle) {
                            Task { await save() }
                        }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                    }
                }
            }
            .tint(.accentColor)
            .onAppear {
                if case .create = mode {
                    isNameFocused = true
                }
            }
            .task(id: normalizedAssetSearchQuery) {
                await searchAssets()
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func save() async {
        guard canSave else {
            return
        }

        isSaving = true
        defer { isSaving = false }

        do {
            switch mode {
            case .create:
                let watchlist = try await store.create(name: name, symbols: selectedSymbols, app: app)
                toastCenter.show(L10n.Watchlists.createdToast(name: watchlist.displayName(locale: locale), locale: locale))
            case .edit(let watchlist):
                try await store.update(
                    watchlist,
                    name: name,
                    symbols: selectedSymbols,
                    app: app
                )
                toastCenter.show(L10n.Watchlists.updatedToast(name: WatchlistSymbolParser.normalizedName(name), locale: locale))
            }

            dismiss()
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func searchAssets() async {
        let query = normalizedAssetSearchQuery
        guard !query.isEmpty else {
            assetSearchResults = []
            assetSearchError = nil
            isSearchingAssets = false
            return
        }

        isSearchingAssets = true
        assetSearchError = nil

        do {
            try await Task.sleep(nanoseconds: 240_000_000)
            let results = try await app.searchWatchlistAssets(query: query)
            guard !Task.isCancelled else {
                return
            }

            assetSearchResults = results
        } catch is CancellationError {
            return
        } catch {
            assetSearchResults = []
            assetSearchError = APIErrorDisplayMessage.message(for: error, locale: locale)
        }

        isSearchingAssets = false
    }

    private func addAsset(_ asset: AlpacaAsset) {
        let editorAsset = WatchlistEditorAsset(asset: asset)
        guard !selectedSymbolSet.contains(editorAsset.symbol) else {
            toastCenter.show(
                L10n.Watchlists.duplicateSymbol(symbol: editorAsset.symbol, locale: locale),
                systemImage: "exclamationmark.triangle.fill",
                tone: .warning
            )
            return
        }

        selectedAssets.append(editorAsset)
        assetSearchError = nil
    }

    private func removeSelectedAsset(_ asset: WatchlistEditorAsset) {
        selectedAssets.removeAll { $0.id == asset.id }
    }
}

private struct WatchlistEditorAsset: Identifiable, Equatable {
    let id: String
    let symbol: String
    let assetClass: String?
    let name: String?
    let exchange: String?

    init(asset: AlpacaAsset) {
        symbol = WatchlistSymbolParser.listSymbol(from: asset.symbol)
        id = symbol
        assetClass = asset.assetClass
        name = asset.name
        exchange = asset.exchange
    }

    init(symbol: String, assetClass: String? = nil, name: String? = nil, exchange: String? = nil) {
        self.symbol = WatchlistSymbolParser.listSymbol(from: symbol)
        id = self.symbol
        self.assetClass = assetClass
        self.name = name
        self.exchange = exchange
    }

    func matches(_ query: String) -> Bool {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else {
            return true
        }

        let foldedQuery = normalizedQuery.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let foldedName = (name ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return symbol.localizedCaseInsensitiveContains(normalizedQuery)
            || foldedName.localizedCaseInsensitiveContains(foldedQuery)
            || (exchange ?? "").localizedCaseInsensitiveContains(normalizedQuery)
    }
}

private struct WatchlistEditorAssetRow: View {
    let asset: WatchlistEditorAsset

    var body: some View {
        HStack(spacing: 14) {
            SymbolLogoView(
                symbol: asset.symbol,
                size: 34,
                assetClass: asset.assetClass,
                assetName: asset.name,
                exchange: asset.exchange
            )
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: asset.symbol)
                    .font(AppTypography.rowTitle.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(AppFormatter.displayText(asset.name))
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let exchange = asset.exchange, !exchange.isEmpty {
                Text(verbatim: exchange)
                    .font(AppTypography.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 56)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct WatchlistEditorAssetSearchRow: View {
    let asset: AlpacaAsset

    var body: some View {
        HStack(spacing: 14) {
            SymbolLogoView(
                symbol: asset.symbol,
                size: 34,
                assetClass: asset.assetClass,
                assetName: asset.name,
                exchange: asset.exchange
            )
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: asset.symbol)
                    .font(AppTypography.rowTitle.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(AppFormatter.displayText(asset.name))
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "plus.circle.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.ColorToken.brandText)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct WatchlistSymbolSheet: View {
    let store: WatchlistsStore
    let watchlist: UserWatchlist
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @State private var assetSearchText = ""
    @State private var assetSearchResults: [AlpacaAsset] = []
    @State private var assetSearchError: String?
    @State private var isSearchingAssets = false
    @State private var isSaving = false

    private var currentWatchlist: UserWatchlist {
        store.watchlist(id: watchlist.id) ?? watchlist
    }

    private var normalizedAssetSearchQuery: String {
        assetSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentSymbolSet: Set<String> {
        Set(currentWatchlist.symbols)
    }

    private var visibleAssetSearchResults: [AlpacaAsset] {
        assetSearchResults.filter { asset in
            !currentSymbolSet.contains(WatchlistSymbolParser.listSymbol(from: asset.symbol))
        }
    }

    private var suggestedAssets: [AlpacaAsset] {
        var seen = currentSymbolSet
        var candidates: [AlpacaAsset] = []

        func appendCandidate(symbol: String, name: String? = nil, exchange: String? = nil, assetClass: String? = "us_equity") {
            guard let normalized = WatchlistSymbolParser.canonicalEquitySymbol(from: symbol), seen.insert(normalized).inserted else {
                return
            }
            let cached = app.lookupSearchAsset(symbol: normalized)
            let resolvedName = name ?? app.cachedCompanyName(for: normalized) ?? cached?.displayName
            candidates.append(
                AlpacaAsset(
                    id: normalized,
                    assetClass: assetClass ?? cached?.assetClass ?? "us_equity",
                    exchange: exchange ?? cached?.exchange,
                    symbol: normalized,
                    name: resolvedName,
                    status: "active",
                    tradable: true,
                    marginable: nil,
                    maintenanceMarginRequirement: nil,
                    marginRequirementLong: nil,
                    marginRequirementShort: nil,
                    shortable: nil,
                    easyToBorrow: nil,
                    borrowStatus: nil,
                    fractionable: cached?.fractionable,
                    attributes: nil
                )
            )
        }

        for position in app.portfolio.positions where position.assetCategory != .option {
            appendCandidate(symbol: position.symbol, exchange: position.exchange, assetClass: position.assetClass)
        }
        for recent in app.recentSearchSymbols() {
            appendCandidate(symbol: recent)
        }
        for leader in app.cachedMarketOverview?.mostActive ?? [] {
            appendCandidate(symbol: leader.symbol, name: leader.companyName)
        }
        return Array(candidates.prefix(12))
    }

    var body: some View {
        NavigationStack {
            List {
                if normalizedAssetSearchQuery.isEmpty {
                    if suggestedAssets.isEmpty {
                        Section {
                            Text(L10n.Watchlists.assetSearchPrompt)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Section {
                            ForEach(suggestedAssets) { asset in
                                Button {
                                    addAsset(asset)
                                } label: {
                                    WatchlistEditorAssetSearchRow(asset: asset)
                                }
                                .buttonStyle(.plain)
                                .disabled(isSaving)
                            }
                        } header: {
                            Text(L10n.Watchlists.availableAssetsTitle)
                        }
                    }
                } else {
                    WatchlistAssetSearchResultsSection(
                        isSearching: isSearchingAssets,
                        errorMessage: assetSearchError,
                        results: visibleAssetSearchResults,
                        isSaving: isSaving,
                        select: addAsset
                    )
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .navigationTitle(L10n.Watchlists.addSymbolTitle)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $assetSearchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: L10n.Watchlists.assetSearchPrompt
            )
            .interactiveDismissDisabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton(isDisabled: isSaving)
                }
            }
            .tint(.accentColor)
            .task(id: normalizedAssetSearchQuery) {
                await searchAssets()
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func searchAssets() async {
        let query = normalizedAssetSearchQuery
        guard !query.isEmpty else {
            assetSearchResults = []
            assetSearchError = nil
            isSearchingAssets = false
            return
        }

        isSearchingAssets = true
        assetSearchError = nil

        do {
            try await Task.sleep(nanoseconds: 240_000_000)
            let results = try await app.searchWatchlistAssets(query: query)
            guard !Task.isCancelled else {
                return
            }

            assetSearchResults = results
        } catch is CancellationError {
            return
        } catch {
            assetSearchResults = []
            assetSearchError = APIErrorDisplayMessage.message(for: error, locale: locale)
        }

        isSearchingAssets = false
    }

    private func addAsset(_ asset: AlpacaAsset) {
        let normalizedSymbol = WatchlistSymbolParser.listSymbol(from: asset.symbol)
        guard !currentSymbolSet.contains(normalizedSymbol) else {
            toastCenter.show(
                L10n.Watchlists.duplicateSymbol(symbol: normalizedSymbol, locale: locale),
                systemImage: "exclamationmark.triangle.fill",
                tone: .warning
            )
            return
        }

        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }

            do {
                try await store.addSymbols([normalizedSymbol], to: currentWatchlist.id, app: app)
                toastCenter.show(
                    L10n.Watchlists.symbolAddedToast(symbol: normalizedSymbol, locale: locale),
                    systemImage: "plus.circle.fill"
                )
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }
}

private struct WatchlistAssetSearchResultsSection: View {
    let isSearching: Bool
    let errorMessage: String?
    let results: [AlpacaAsset]
    let isSaving: Bool
    let select: (AlpacaAsset) -> Void

    var body: some View {
        Section {
            if isSearching {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.Markets.searchTitle)
                        .foregroundStyle(.secondary)
                }
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.ColorToken.negative)
            } else if results.isEmpty {
                Text(L10n.Markets.searchNoResults)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(results) { asset in
                    Button {
                        select(asset)
                    } label: {
                        WatchlistEditorAssetSearchRow(asset: asset)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)
                }
            }
        } header: {
            Text(L10n.Watchlists.availableAssetsTitle)
        }
    }
}

private enum WatchlistsSheet: Identifiable {
    case create
    case edit(UserWatchlist)
    case addSymbol(UserWatchlist)

    var id: String {
        switch self {
        case .create:
            "create"
        case .edit(let watchlist):
            "edit-\(watchlist.id)"
        case .addSymbol(let watchlist):
            "add-symbol-\(watchlist.id)"
        }
    }
}

private enum WatchlistEditorMode {
    case create
    case edit(UserWatchlist)

    var title: LocalizedStringKey {
        switch self {
        case .create:
            L10n.Watchlists.createTitle
        case .edit:
            L10n.Watchlists.editTitle
        }
    }

    var actionTitle: LocalizedStringKey {
        switch self {
        case .create:
            L10n.Watchlists.createAction
        case .edit:
            L10n.Watchlists.saveAction
        }
    }
}


private struct WatchlistDeleteConfirmationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let watchlist: UserWatchlist
    let onConfirm: () async -> Bool

    @State private var isSubmitting = false

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Watchlists.deleteConfirmTitle,
            isSubmitting: isSubmitting,
            minHeight: 260,
            maxHeight: 520,
            fallbackHeight: 290
        ) {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Text(verbatim: watchlist.displayName(locale: locale))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.68)

                    Text(L10n.Watchlists.deleteConfirmDetail(symbolCount: watchlist.symbols.count, locale: locale))
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .padding(.bottom, 8)

                AppSheetActionButton(
                    title: L10n.Watchlists.deleteAction,
                    submittingTitle: L10n.Trade.simpleSubmitting(locale: locale),
                    tint: AppTheme.ColorToken.negative,
                    isSubmitting: isSubmitting
                ) {
                    await submit()
                }
                .padding(.top, 20)
                .padding(.bottom, 4)
            }
        }
    }

    private func submit() async {
        guard !isSubmitting else {
            return
        }

        isSubmitting = true
        let succeeded = await onConfirm()
        isSubmitting = false

        if succeeded {
            dismiss()
        }
    }
}
