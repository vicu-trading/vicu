import Observation
import SwiftUI

struct WatchlistsView: View {
    let store: WatchlistsStore
    @Binding var isEditingBinding: Bool
    let isVisible: Bool
    let selectedSymbol: String?
    let needsDefaultSelection: Bool
    @Binding var presentedSheet: WatchlistsSheet?
    @Binding var activeTrade: WatchlistTradeRequest?
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    let changeGroup: ([String]) -> Void
    @Environment(\.usesSidebarControls) private var usesSidebarControls
    let previewAsset: (String) -> Void
    let manageList: () -> Void
    let openAsset: (String) -> Void
    let openBuySignals: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @UserPreference(AppConfigurationKeys.Watchlists.sortOrder) private var sortOrder
    @UserPreference(AppConfigurationKeys.Watchlists.changeDisplay) private var changeDisplay
    @State private var pendingDelete: UserWatchlist?
    @State private var editMode: EditMode = .inactive
    @State private var editingWatchlistID: String?
    @State private var draftName = ""
    @State private var isSavingName = false
    @FocusState private var isNameFocused: Bool

    private var selectedWatchlist: UserWatchlist? {
        store.selectedWatchlist
    }

    private var isEditing: Bool {
        editMode.isEditing
    }

    private var defaultSymbol: String? {
        guard needsDefaultSelection, app.canBrowseMarkets, !store.needsInitialLoad else { return nil }
        return store.sortedSymbols(selectedSymbols, by: sortOrder).first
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

    private var isActive: Bool {
        isVisible && scenePhase == .active
    }

    private var quotesTaskID: String {
        "\(contextID)-\(isActive)-\(selectedWatchlist?.id ?? "none")-\(selectedSymbols.sorted().joined(separator: ","))"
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
            .onChange(of: defaultSymbol, initial: true) { _, symbol in
                if let symbol { previewAsset(symbol) }
            }
            .onChange(of: isEditing || presentedSheet != nil || pendingDelete != nil || activeTrade != nil) { _, managing in
                if managing { manageList() }
            }
            .task(id: quotesTaskID) {
                await followQuotes()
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
            .onChange(of: selectedWatchlist) { old, current in
                guard let current, let selectedSymbol, !current.contains(selectedSymbol),
                      old?.id != current.id || old?.contains(selectedSymbol) == true else { return }
                changeGroup(store.sortedSymbols(current.symbols, by: sortOrder))
            }
            .onChange(of: store.selectedWatchlistID) { _, watchlistID in
                if watchlistID != editingWatchlistID {
                    endEditing()
                }
            }
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .create(let draft):
                    WatchlistCreateSheet(store: store, draft: draft)
                case .addSymbol(let watchlist, let search):
                    WatchlistSymbolSheet(store: store, watchlist: watchlist, search: search)
                }
            }
            .sheet(item: $pendingDelete) { watchlist in
                WatchlistDeleteConfirmationSheet(watchlist: watchlist) {
                    await delete(watchlist)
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
            ToolbarItem(placement: .principal) {
                if store.isStoredOnServer {
                    WatchlistNameField(
                        name: $draftName,
                        isFocused: $isNameFocused,
                        isDisabled: isSavingName,
                        submit: finishEditing
                    )
                } else {
                    Text(verbatim: draftName)
                        .font(.headline)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                if isSavingName {
                    ProgressView()
                } else {
                    Button(L10n.Watchlists.editDone, action: finishEditing)
                        .fontWeight(.semibold)
                }
            }
        } else {
            PageOverflowMenu(title: L10n.string("watchlists.actions.title", locale: locale)) {
                WatchlistsMenuItems(
                    selectedWatchlist: selectedWatchlist,
                    canEdit: store.isStoredOnServer || !selectedSymbols.isEmpty,
                    canDelete: store.isStoredOnServer,
                    importConnections: store.isStoredOnServer ? app.watchlistImportConnections : [],
                    canAddSymbol: !store.needsInitialLoad,
                    addSymbol: { presentedSheet = .addSymbol($0) },
                    create: presentCreate,
                    edit: beginEditing,
                    delete: { pendingDelete = $0 },
                    importFromBroker: importFromBroker
                )
            }
        }
    }

    private var displaysWatchlist: Bool {
        app.canBrowseMarkets && !store.needsInitialLoad
    }

    private var content: some View {
        VStack(spacing: 0) {
            if displaysWatchlist, !isEditing, usesSidebarControls, let selectedWatchlist {
                sidebarControls(selectedWatchlist)
            } else if displaysWatchlist && !isEditing {
                WatchlistChipBar(
                    watchlists: store.watchlists,
                    selectedWatchlistID: store.selectedWatchlist?.id,
                    canEditLists: store.isStoredOnServer,
                    select: { store.select($0) },
                    addSymbol: { presentedSheet = .addSymbol($0) },
                    edit: beginEditing,
                    delete: { pendingDelete = $0 }
                )
                .transition(.identity)
            }

            watchlistBody
                .vicuRefreshable {
                    if displaysWatchlist {
                        await refresh()
                    } else {
                        await store.load(app: app, forceReload: true, isUserInitiated: true)
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if displaysWatchlist, !usesSidebarControls, !isEditing, !selectedSymbols.isEmpty {
                        WatchlistListHeader(
                            openBuySignals: openBuySignals,
                            sortOrder: $sortOrder
                        )
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal + 4)
                        .background(AppTheme.ColorToken.pageBackground)
                        .transition(.identity)
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func sidebarControls(_ current: UserWatchlist) -> some View {
        HStack(spacing: 0) {
            Menu {
                Picker(L10n.Watchlists.title, selection: Binding(
                    get: { current.id },
                    set: { id in
                        guard id != current.id else { return }
                        AppFeedback.play(.selection)
                        store.select(id)
                    }
                )) {
                    ForEach(store.watchlists) { list in
                        Text(verbatim: list.displayName(locale: locale)).tag(list.id)
                    }
                }
                .pickerStyle(.inline)
                Button(action: presentCreate) {
                    Label(L10n.Watchlists.createTitle, systemImage: "plus.rectangle.on.rectangle")
                }
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: current.displayName(locale: locale))
                        .font(.headline)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityValue(L10n.Watchlists.assetCount(current.symbols.count, locale: locale))

            Spacer(minLength: 4)

            if !selectedSymbols.isEmpty {
                Button(action: openBuySignals) {
                    Label(L10n.Signals.text("buys.title", locale: locale), systemImage: "waveform.path.ecg")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .help(L10n.Signals.text("buys.title", locale: locale))
                WatchlistSortMenu(sortOrder: $sortOrder, iconOnly: true)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .padding(.leading, AppTheme.Spacing.pageHorizontal + 4)
        .padding(.trailing, AppTheme.Spacing.pageHorizontal)
    }

    @ViewBuilder
    private var watchlistBody: some View {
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
        } else if let selectedWatchlist {
            if selectedWatchlist.symbols.isEmpty {
                emptyWatchlist(selectedWatchlist)
            } else {
                symbolsList(selectedWatchlist)
            }
        }
    }

    private func symbolsList(_ watchlist: UserWatchlist) -> some View {
        let displayedSymbols = isEditing ? watchlist.symbols : store.sortedSymbols(watchlist.symbols, by: sortOrder)
        let otherWatchlists = store.watchlists.filter { $0.id != watchlist.id }
        let held = heldSymbols

        return List {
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
                    .listRowInsets(usesSidebarControls ? AppTheme.Spacing.sidebarAssetRowInsets : AppTheme.Spacing.assetRowInsets)
                    .listRowBackground(symbol == selectedSymbol ? AppTheme.ColorToken.selectedRow : AppTheme.ColorToken.groupedSurface)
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
                .onDelete { offsets in
                    offsets.map { displayedSymbols[$0] }.forEach { remove($0, from: watchlist) }
                }
                .onMove { source, destination in
                    moveSymbols(source, destination, in: watchlist)
                }
                .moveDisabled(!isEditing)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, isEditing ? 8 : 4, for: .scrollContent)
        .preservesListEnd(lastID: displayedSymbols.last)
        .scrollDismissesKeyboard(.interactively)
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
            if !isListDetailExpanded || !needsDefaultSelection {
                Section {
                    EmptyWatchlistPrompt { presentedSheet = .addSymbol(watchlist) }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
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
                                WatchlistAddIcon()
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L10n.Watchlists.addSymbolNamed(symbol, locale: locale))
                        }
                        .frame(minHeight: 48)
                        .listRowBackground(AppTheme.ColorToken.groupedSurface)
                    }
                } header: {
                    Text(L10n.Watchlists.fromPositionsTitle)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private var quotesState: WatchlistQuotesState {
        if store.quotesFailed {
            return .failed
        }

        return store.isLoadingQuotes ? .loading : .idle
    }

    private func followQuotes() async {
        let symbols = selectedSymbols
        store.subscribeRealtime(symbols: symbols, isActive: isActive, app: app)
        guard isActive, app.canBrowseMarkets, !symbols.isEmpty else {
            return
        }
        await store.loadQuotes(for: symbols, app: app)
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
                .pagePadding()
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
    }

    private func presentCreate() {
        guard app.requireRegisteredAccount() else {
            return
        }
        presentedSheet = .create(WatchlistCreationDraft())
    }

    private func beginEditing(_ watchlist: UserWatchlist) {
        draftName = watchlist.displayName(locale: locale)
        editingWatchlistID = watchlist.id
        store.select(watchlist.id)
        withAnimation(.easeOut(duration: 0.15)) {
            editMode = .active
        }
    }

    private func finishEditing() {
        guard !isSavingName else {
            return
        }
        let normalizedName = WatchlistSymbolParser.normalizedName(draftName)
        guard store.isStoredOnServer,
              let editingWatchlistID,
              let watchlist = store.watchlist(id: editingWatchlistID),
              normalizedName.isEmpty || normalizedName != watchlist.displayName(locale: locale) else {
            endEditing()
            return
        }

        isSavingName = true
        Task { @MainActor in
            defer { isSavingName = false }

            do {
                try await store.rename(watchlist, to: draftName, app: app)
                AppFeedback.play(.watchlistSaved)
                endEditing()
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
                if self.editingWatchlistID == watchlist.id && isEditing {
                    isNameFocused = true
                }
            }
        }
    }

    private func endEditing() {
        guard isEditing else {
            return
        }

        editingWatchlistID = nil
        isNameFocused = false
        withAnimation(.easeOut(duration: 0.15)) {
            editMode = .inactive
        }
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
        perform {
            try await store.removeSymbols([symbol], from: watchlist.id, app: app)
            if !isEditing {
                toastCenter.show(
                    L10n.Watchlists.symbolRemovedToast(symbol: symbol, locale: locale),
                    systemImage: "minus.circle.fill"
                )
            }
        }
    }

    private func add(_ symbols: [String], to watchlist: UserWatchlist) {
        perform {
            guard try await store.addSymbols(symbols, to: watchlist.id, app: app) else {
                return
            }
            toastCenter.show(
                L10n.Watchlists.symbolsAddedToast(name: watchlist.displayName(locale: locale), locale: locale),
                systemImage: "plus.circle.fill"
            )
        }
    }

    private func moveToTop(_ symbol: String, in watchlist: UserWatchlist) {
        perform {
            try await store.moveSymbolToTop(symbol, in: watchlist.id, app: app)
        }
    }

    private func moveSymbols(_ source: IndexSet, _ destination: Int, in watchlist: UserWatchlist) {
        perform {
            try await store.moveSymbols(in: watchlist.id, from: source, to: destination, app: app)
        }
    }

    private func importFromBroker(_ identity: VicuLinkedIdentity) {
        perform {
            do {
                let notice = try await store.importFromBroker(identity, app: app)
                if notice.hasChanges {
                    AppFeedback.play(.watchlistSaved)
                }
                toastCenter.show(notice.message(locale: locale), systemImage: "tray.and.arrow.down.fill")
            } catch WatchlistServiceError.permissionRequired {
                return
            }
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await operation()
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }
}

struct WatchlistTradeRequest: Identifiable {
    let id = UUID()
    let store: TradeStore

    @MainActor
    init(symbol: String, side: OrderSide) {
        store = TradeStore(symbol: symbol, side: side, orderType: .market, sizingMode: .shares, seed: nil)
    }
}

private enum WatchlistQuotesState {
    case idle
    case loading
    case failed
}

private struct WatchlistsMenuItems: View {
    let selectedWatchlist: UserWatchlist?
    let canEdit: Bool
    let canDelete: Bool
    let importConnections: [VicuLinkedIdentity]
    let canAddSymbol: Bool
    let addSymbol: (UserWatchlist) -> Void
    let create: () -> Void
    let edit: (UserWatchlist) -> Void
    let delete: (UserWatchlist) -> Void
    let importFromBroker: (VicuLinkedIdentity) -> Void
    @Environment(\.locale) private var locale

    @ViewBuilder
    var body: some View {
        Button {
            if let selectedWatchlist { addSymbol(selectedWatchlist) }
        } label: {
            Label(L10n.Watchlists.addSymbolTitle, systemImage: "plus")
        }
        .disabled(selectedWatchlist == nil || !canAddSymbol)

        Button(action: create) {
            Label(L10n.Watchlists.createTitle, systemImage: "plus.rectangle.on.rectangle")
        }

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

        Divider()

        Button {
            if let selectedWatchlist { edit(selectedWatchlist) }
        } label: {
            Label(L10n.Watchlists.editTitle, systemImage: "pencil")
        }
        .disabled(selectedWatchlist == nil || !canEdit)

        if let selectedWatchlist, canDelete, !selectedWatchlist.isDefault {
            Button(role: .destructive) {
                delete(selectedWatchlist)
            } label: {
                Label(L10n.Watchlists.deleteListAction, systemImage: "trash")
            }
        }
    }
}

private struct WatchlistNameField: View {
    @Binding var name: String
    @FocusState.Binding var isFocused: Bool
    let isDisabled: Bool
    let submit: () -> Void

    var body: some View {
        TextField(L10n.Watchlists.namePlaceholder, text: $name)
            .font(.headline)
            .multilineTextAlignment(.center)
            .focused($isFocused)
            .textInputAutocapitalization(.words)
            .submitLabel(.done)
            .onSubmit(submit)
            .disabled(isDisabled)
            .padding(.horizontal, 16)
            .frame(minWidth: 160, idealWidth: 200, maxWidth: 240)
            .frame(minHeight: 36)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture { isFocused = true }
            .accessibilityLabel(L10n.Watchlists.nameTitle)
    }
}

enum WatchlistChipMetrics {
    static let height: CGFloat = 34
    static let hitHeight: CGFloat = 44
    static let barTopPadding = AppTheme.Spacing.pageTop - (hitHeight - height) / 2
}

private struct WatchlistChipBar: View {
    let watchlists: [UserWatchlist]
    let selectedWatchlistID: String?
    let canEditLists: Bool
    let select: (String) -> Void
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
                }
                .pagePadding()
            }
            .clipped()
            .onChange(of: selectedWatchlistID) { _, watchlistID in
                guard let watchlistID else {
                    return
                }

                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(watchlistID, anchor: .center)
                }
            }
        }
        .padding(.top, WatchlistChipMetrics.barTopPadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.Watchlists.title)
    }

    private func chip(_ watchlist: UserWatchlist) -> some View {
        let isSelected = watchlist.id == selectedWatchlistID

        return Button {
            if !isSelected { AppFeedback.play(.selection) }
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
            .frame(height: WatchlistChipMetrics.height)
            .background(
                isSelected ? AppTheme.ColorToken.actionPrimary : AppTheme.ColorToken.groupedSurface,
                in: Capsule()
            )
            .frame(minHeight: WatchlistChipMetrics.hitHeight)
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

private struct WatchlistListHeader: View {
    let openBuySignals: () -> Void
    @Binding var sortOrder: WatchlistSortOrder
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 16) {
            Button(action: openBuySignals) {
                HStack(spacing: 4) {
                    Text(verbatim: L10n.Signals.text("buys.title", locale: locale))
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            WatchlistSortMenu(sortOrder: $sortOrder)
        }
        .textCase(nil)
    }
}

private struct WatchlistSortMenu: View {
    @Binding var sortOrder: WatchlistSortOrder
    var iconOnly = false

    var body: some View {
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
            if iconOnly {
                Image(systemName: sortOrder == .custom ? "arrow.up.arrow.down" : "arrow.up.arrow.down.circle.fill")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 4) {
                    Text(sortOrder.title)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        }
        .accessibilityLabel(L10n.Watchlists.sortTitle)
        .accessibilityValue(Text(sortOrder.title))
        .help(L10n.Watchlists.sortTitle)
        .appFeedback(.selection, trigger: sortOrder)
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
        .equatable()
    }
}

private struct WatchlistAssetName: View {
    let name: String
    var isCompact = false

    var body: some View {
        Text(verbatim: name)
            .font(AppTypography.caption)
            .foregroundStyle(.secondary)
            .lineLimit(isCompact ? 1 : nil)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
    }
}

private struct WatchlistQuoteRow: Equatable, View {
    @Environment(\.usesSidebarControls) private var usesSidebarControls
    @Environment(\.marketColors) private var market
    let symbol: String
    let companyName: String?
    let quote: MarketActiveSymbol?
    let isHeld: Bool
    let quotesState: WatchlistQuotesState
    let changeDisplay: WatchlistChangeDisplay
    let isEditing: Bool
    let open: () -> Void
    let toggleChange: () -> Void
    var precision = AppPrecision.current

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.symbol == rhs.symbol
            && lhs.companyName == rhs.companyName
            && lhs.quote == rhs.quote
            && lhs.isHeld == rhs.isHeld
            && lhs.quotesState == rhs.quotesState
            && lhs.changeDisplay == rhs.changeDisplay
            && lhs.isEditing == rhs.isEditing
            && lhs.precision == rhs.precision
    }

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
        HStack(spacing: usesSidebarControls ? 8 : 12) {
            SymbolLogoView(
                symbol: symbol,
                size: usesSidebarControls ? 32 : 36,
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
                        .minimumScaleFactor(usesSidebarControls ? 0.78 : 1)
                        .layoutPriority(1)

                    if isHeld {
                        HeldSymbolBadge()
                    }
                }

                if let companyName, !companyName.isEmpty {
                    WatchlistAssetName(name: companyName, isCompact: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var trailing: some View {
        if let quote, let price = quote.price {
            Button(action: toggleChange) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(AppFormatter.price(price, category: .stock))
                        .font(AppTypography.rowTitle.weight(.medium).monospacedDigit())
                        .foregroundStyle(.primary)

                    Text(changeText(for: quote))
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(changeTint(for: quote))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 72, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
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
        switch changeDisplay {
        case .percent: market.percentRatio(quote.percentChange)
        case .amount: market.money(quote.change)
        }
    }
}

@MainActor
@Observable
final class WatchlistAssetSearch {
    var text = ""
    private(set) var results: [AlpacaAsset] = []
    private(set) var errorMessage: String?
    private(set) var isSearching = false

    var query: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func run(app: AppModel, locale: Locale) async {
        let query = query
        errorMessage = nil
        guard !query.isEmpty else {
            results = []
            isSearching = false
            return
        }

        isSearching = true
        do {
            try await Task.sleep(for: .milliseconds(240))
            let found = try await app.searchWatchlistAssets(query: query)
            guard !Task.isCancelled else {
                return
            }
            results = found
        } catch where error.isRequestCancellation {
            return
        } catch {
            results = []
            errorMessage = APIErrorDisplayMessage.message(for: error, locale: locale)
        }
        isSearching = false
    }
}

@MainActor
@Observable
final class WatchlistCreationDraft {
    var name = ""
    var selectedAssets: [AlpacaAsset] = []
    var isSaving = false
    let search = WatchlistAssetSearch()
}

private struct WatchlistCreateSheet: View {
    let store: WatchlistsStore
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Bindable var draft: WatchlistCreationDraft
    @FocusState private var isNameFocused: Bool

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.isSaving
    }

    private var selectedSymbols: [String] {
        draft.selectedAssets.map { WatchlistSymbolParser.listSymbol(from: $0.symbol) }
    }

    private var selectedSymbolSet: Set<String> {
        Set(selectedSymbols)
    }

    var body: some View {
        @Bindable var search = draft.search
        NavigationStack {
            Form {
                if search.query.isEmpty {
                    Section {
                        TextField(L10n.Watchlists.namePlaceholder, text: $draft.name)
                            .focused($isNameFocused)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.done)
                    } header: {
                        Text(L10n.Watchlists.nameTitle)
                    }

                    Section {
                        if draft.selectedAssets.isEmpty {
                            Text(L10n.Watchlists.noAssetsTitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(draft.selectedAssets) { asset in
                                WatchlistAssetIdentity(asset: asset)
                                    .frame(minHeight: 52)
                                    .listRowInsets(AppTheme.Spacing.assetRowInsets)
                                    .accessibilityElement(children: .combine)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button(role: .destructive) {
                                            draft.selectedAssets.removeAll { $0.id == asset.id }
                                        } label: {
                                            Label(L10n.Watchlists.removeSymbolAction, systemImage: "trash")
                                        }
                                        .tint(AppTheme.ColorToken.negative)
                                    }
                            }
                        }
                    } header: {
                        Text(L10n.Watchlists.currentAssetsTitle)
                    }
                } else {
                    WatchlistAssetSearchResultsSection(
                        search: search,
                        addedSymbols: selectedSymbolSet,
                        toggle: toggleAsset
                    )
                }
            }
            .disabled(draft.isSaving)
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .navigationTitle(L10n.Watchlists.createTitle)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $search.text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: L10n.Search.prompt
            )
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(draft.isSaving)
            .verticalBarsDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(isDisabled: draft.isSaving)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if draft.isSaving {
                        ProgressView()
                    } else {
                        Button(L10n.Watchlists.createAction) {
                            Task { await save() }
                        }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                    }
                }
            }
            .onAppear {
                isNameFocused = search.query.isEmpty && draft.name.isEmpty
            }
            .task(id: search.query) {
                await search.run(app: app, locale: locale)
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func save() async {
        guard canSave else {
            return
        }

        draft.isSaving = true
        defer { draft.isSaving = false }

        do {
            let watchlist = try await store.create(name: draft.name, symbols: selectedSymbols, app: app)
            toastCenter.show(L10n.Watchlists.createdToast(name: watchlist.displayName(locale: locale), locale: locale))
            dismiss()
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func toggleAsset(_ asset: AlpacaAsset) {
        let symbol = WatchlistSymbolParser.listSymbol(from: asset.symbol)
        AppFeedback.play(.selection)
        if selectedSymbolSet.contains(symbol) {
            draft.selectedAssets.removeAll { WatchlistSymbolParser.listSymbol(from: $0.symbol) == symbol }
        } else {
            draft.selectedAssets.append(asset)
        }
    }
}

private struct WatchlistAssetIdentity: View {
    let asset: AlpacaAsset

    var body: some View {
        HStack(spacing: 12) {
            SymbolLogoView(
                symbol: asset.symbol,
                size: 36,
                assetClass: asset.assetClass,
                assetName: asset.name,
                exchange: asset.exchange
            )
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: asset.symbol)
                        .font(AppTypography.rowTitle.weight(.semibold))
                        .foregroundStyle(.primary)

                    if let exchange = asset.exchange, !exchange.isEmpty {
                        SearchMicroTag(text: LocalizedStringKey(exchange), tint: .secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                if let name = asset.name, !name.isEmpty {
                    WatchlistAssetName(name: name)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct WatchlistAddIcon: View {
    var body: some View {
        Image(systemName: "plus")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 30, height: 30)
            .background(Color(.tertiarySystemFill), in: Circle())
    }
}

private struct WatchlistAddAssetRow: View {
    let asset: AlpacaAsset
    let isAdded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                WatchlistAssetIdentity(asset: asset)
                status
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isAdded ? .isSelected : [])
        .listRowInsets(AppTheme.Spacing.assetRowInsets)
    }

    @ViewBuilder
    private var status: some View {
        if isAdded {
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)

                Text(L10n.Watchlists.addedStatus)
                    .font(.footnote.weight(.medium))
            }
            .foregroundStyle(.secondary)
            .fixedSize()
        } else {
            WatchlistAddIcon()
                .accessibilityLabel(L10n.Watchlists.addAction)
        }
    }
}

private struct WatchlistSymbolSheet: View {
    let store: WatchlistsStore
    let watchlist: UserWatchlist
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @Bindable var search: WatchlistAssetSearch
    @State private var suggestedAssets: [AlpacaAsset] = []

    private var currentWatchlist: UserWatchlist {
        store.watchlist(id: watchlist.id) ?? watchlist
    }

    private var currentSymbolSet: Set<String> {
        Set(currentWatchlist.symbols)
    }

    private func makeSuggestedAssets() -> [AlpacaAsset] {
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
                if search.query.isEmpty {
                    if suggestedAssets.isEmpty {
                        Section {
                            Text(L10n.Search.prompt)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Section {
                            ForEach(suggestedAssets) { asset in
                                WatchlistAddAssetRow(
                                    asset: asset,
                                    isAdded: currentSymbolSet.contains(WatchlistSymbolParser.listSymbol(from: asset.symbol)),
                                    toggle: { toggleAsset(asset) }
                                )
                            }
                        } header: {
                            Text(L10n.Watchlists.suggestedAssetsTitle)
                        }
                    }
                } else {
                    WatchlistAssetSearchResultsSection(
                        search: search,
                        addedSymbols: currentSymbolSet,
                        toggle: toggleAsset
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
                text: $search.text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: L10n.Search.prompt
            )
            .verticalBarsDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton()
                }
            }
            .onChange(of: app.cachedMarketOverviewAt, initial: true) { _, _ in
                if suggestedAssets.isEmpty {
                    suggestedAssets = makeSuggestedAssets()
                }
            }
            .task(id: search.query) {
                await search.run(app: app, locale: locale)
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func toggleAsset(_ asset: AlpacaAsset) {
        let symbol = WatchlistSymbolParser.listSymbol(from: asset.symbol)
        let isAdded = currentSymbolSet.contains(symbol)
        Task { @MainActor in
            do {
                if isAdded {
                    try await store.removeSymbols([symbol], from: watchlist.id, app: app)
                } else {
                    try await store.addSymbols([symbol], to: watchlist.id, app: app)
                }
            } catch where error.isRequestCancellation {
                return
            } catch {
                toastCenter.showError(error, locale: locale)
            }
        }
    }
}

private struct WatchlistAssetSearchResultsSection: View {
    let search: WatchlistAssetSearch
    let addedSymbols: Set<String>
    let toggle: (AlpacaAsset) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        Section {
            if !search.results.isEmpty {
                ForEach(search.results) { asset in
                    WatchlistAddAssetRow(
                        asset: asset,
                        isAdded: addedSymbols.contains(WatchlistSymbolParser.listSymbol(from: asset.symbol)),
                        toggle: { toggle(asset) }
                    )
                }
            } else if let errorMessage = search.errorMessage {
                HStack(spacing: 12) {
                    Text(verbatim: errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(L10n.Common.retry) {
                        Task { await search.run(app: app, locale: locale) }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            } else if search.isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 52)
            } else {
                Text(L10n.Markets.searchNoResults)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct EmptyWatchlistPrompt: View {
    let add: () -> Void

    var body: some View {
        AppEmptyStateView(
            title: L10n.Watchlists.noAssetsTitle,
            message: L10n.Watchlists.noAssetsDescription,
            systemImage: AppIcon.Market.watchlists,
            style: .page
        ) {
            Button(action: add) {
                AppEmptyStateActionButton(L10n.Watchlists.addSymbolTitle, systemImage: "plus")
            }
        }
    }
}

enum WatchlistsSheet: Identifiable {
    case create(WatchlistCreationDraft)
    case addSymbol(UserWatchlist, WatchlistAssetSearch)

    @MainActor
    static func addSymbol(_ watchlist: UserWatchlist) -> Self {
        .addSymbol(watchlist, WatchlistAssetSearch())
    }

    var id: String {
        switch self {
        case .create:
            "create"
        case .addSymbol(let watchlist, _):
            "add-symbol-\(watchlist.id)"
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
