import Foundation
import Observation
import RxSwift

@MainActor
@Observable
final class WatchlistsStore {
    private static let freshTimeToLive: TimeInterval = 60
    private static let realtimeRefreshInterval = RxTimeInterval.milliseconds(1_000)
    private static let realtimeMaxBatchSize = 256
    private static let realtimeSymbolLimit = 150

    private struct Owner: Equatable {
        let userID: String
        let isRegistered: Bool
    }

    private struct PendingEdit {
        let id: UUID
        let apply: (inout [UserWatchlist]) -> Void
    }

    private(set) var watchlists: [UserWatchlist] = []
    private(set) var selectedWatchlistID: String?
    private(set) var isLoading = false
    private(set) var hasLoadedOnce = false
    private(set) var isStoredOnServer = false
    private(set) var loadError: String?
    private(set) var loadErrorNoticeID = 0
    private(set) var importNotice: WatchlistImportNotice?
    var reconnectPromptConnection: VicuLinkedIdentity?
    private(set) var isLoadingQuotes = false
    private(set) var quotesFailed = false
    var quotes: [String: MarketActiveSymbol] = [:]
    private(set) var companyNames: [String: String] = [:]

    @ObservationIgnored private var owner: Owner?
    @ObservationIgnored private var confirmed: [UserWatchlist] = []
    @ObservationIgnored private var pendingEdits: [PendingEdit] = []
    @ObservationIgnored private var operationTail: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadingConnections: Set<String>?
    @ObservationIgnored private var loadedConnections: Set<String>?
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var lastSkippedUploadSignature: String?
    @ObservationIgnored private var attemptedImports = Set<String>()
    @ObservationIgnored private var contextGeneration = 0
    @ObservationIgnored private var quotesRequestID = 0
    @ObservationIgnored private var streamedDuringLoad: Set<String> = []
    @ObservationIgnored private var streamedPreviousCloses: [String: Double] = [:]
    @ObservationIgnored private var companyNamesRequestID = 0
    @ObservationIgnored private var companyNamesLanguage: AppLanguage?
    @ObservationIgnored private var realtimeDisposeBag = DisposeBag()
    @ObservationIgnored private var realtimeSignature = ""

    var selectedWatchlist: UserWatchlist? {
        selectedWatchlistID.flatMap(watchlist(id:)) ?? watchlists.first
    }

    var defaultWatchlist: UserWatchlist? {
        watchlists.first(where: \.isDefault)
    }

    var allSymbols: Set<String> {
        Set(watchlists.flatMap(\.symbols))
    }

    var needsInitialLoad: Bool {
        !hasLoadedOnce && !isStoredOnServer && watchlists.allSatisfy(\.symbols.isEmpty)
    }

    func reset() {
        contextGeneration += 1
        owner = nil
        confirmed = []
        pendingEdits = []
        operationTail = nil
        loadTask = nil
        loadingConnections = nil
        loadedConnections = nil
        loadedAt = nil
        lastSkippedUploadSignature = nil
        attemptedImports = []
        watchlists = []
        selectedWatchlistID = nil
        isLoading = false
        hasLoadedOnce = false
        isStoredOnServer = false
        loadError = nil
        importNotice = nil
        reconnectPromptConnection = nil
        companyNamesRequestID += 1
        companyNames = [:]
        companyNamesLanguage = nil
        resetQuotes()
        stopRealtime()
    }

    func activate(session: VicuSession?, services: AppServices) {
        let next = session.flatMap { session in
            session.profile.status == .active && (session.ready || session.isGuest)
                ? Owner(userID: session.userID, isRegistered: session.ready)
                : nil
        }
        guard next != owner else {
            return
        }

        reset()
        owner = next
        guard let next, let session else {
            return
        }

        if next.isRegistered,
           let cached = services.pageCache.value(
               [UserWatchlist].self,
               for: AppPageCacheKeys.watchlists(userID: next.userID),
               allowStale: true
           ), !cached.value.isEmpty {
            confirmed = cached.value
            isStoredOnServer = true
        } else {
            let saved = services.configurationStore.value(for: session.personalSymbolsKey)
            confirmed = [Self.localWatchlist(symbols: saved)]
            hasLoadedOnce = !next.isRegistered
        }
        rebuild()
    }

    func load(app: AppModel, forceReload: Bool = false, isUserInitiated: Bool = false) async {
        activate(session: app.vicuSession, services: app.services)
        guard let session = app.vicuSession, owner?.isRegistered == true else {
            return
        }

        let connections = Set(session.connections.filter(\.oauthConnected).map(\.id))
        if !forceReload {
            if let loadTask, loadingConnections == connections {
                await loadTask.value
                return
            }
            if loadedConnections == connections, let loadedAt,
               Date().timeIntervalSince(loadedAt) < Self.freshTimeToLive {
                return
            }
        }

        let previous = loadTask
        let generation = contextGeneration
        let task = Task { @MainActor in
            await previous?.value
            await performLoad(
                session: session,
                connections: connections,
                generation: generation,
                isUserInitiated: isUserInitiated,
                app: app
            )
        }
        loadTask = task
        loadingConnections = connections
        await task.value
        if loadTask == task {
            loadTask = nil
            loadingConnections = nil
        }
    }

    private func performLoad(
        session: VicuSession,
        connections: Set<String>,
        generation: Int,
        isUserInitiated: Bool,
        app: AppModel
    ) async {
        guard generation == contextGeneration else {
            return
        }

        isLoading = true
        defer {
            if generation == contextGeneration {
                isLoading = false
            }
        }
        if isUserInitiated || connections != loadedConnections {
            attemptedImports = []
        }

        do {
            try await uploadLocalWatchlists(session: session, isUserInitiated: isUserInitiated, app: app)
            let signatureBeforeList = localUploadSignature(session: session, app: app)
            let service = app.services.watchlists
            let snapshot = try await serialized { try await service.listWatchlists() }
            confirm(snapshot.watchlists, app: app)
            if localUploadSignature(session: session, app: app) != signatureBeforeList,
               hasPendingLocalUpload(session: session, app: app) {
                try await uploadLocalWatchlists(session: session, isUserInitiated: isUserInitiated, app: app)
            }
            finishLoad(connections: connections)
            await importPendingWatchlists(snapshot.pendingImportIdentityIDs, session: session, app: app)
        } catch where error.isRequestCancellation || error is CancellationError {
            return
        } catch let error as VicuServerError where error.isUnimplemented {
            guard generation == contextGeneration else {
                return
            }
            finishLoad(connections: connections)
        } catch {
            guard generation == contextGeneration else {
                return
            }
            if needsInitialLoad || isUserInitiated {
                loadError = APIErrorDisplayMessage.message(for: error, locale: app.appLanguage.locale)
            }
            if isUserInitiated, !needsInitialLoad {
                loadErrorNoticeID &+= 1
            }
        }
    }

    private func finishLoad(connections: Set<String>) {
        hasLoadedOnce = true
        loadError = nil
        loadedAt = Date()
        loadedConnections = connections
    }

    static func hasUnsyncedBrokerWatchlists(identity: VicuLinkedIdentity, ownerID: String, services: AppServices) -> Bool {
        identity.accountContexts(ownerID: ownerID).contains { context in
            !services.configurationStore.value(
                for: AppConfigurationKeys.Watchlists.localWatchlists(scope: context.cacheScopeID)
            ).isEmpty
        }
    }

    static func preserveUnsyncedBrokerWatchlists(identity: VicuLinkedIdentity, ownerID: String, services: AppServices) {
        let unsynced = identity.accountContexts(ownerID: ownerID).flatMap { context in
            services.configurationStore.value(
                for: AppConfigurationKeys.Watchlists.localWatchlists(scope: context.cacheScopeID)
            )
        }
        guard !unsynced.isEmpty else {
            return
        }
        let pendingKey = AppConfigurationKeys.Watchlists.pendingLegacyWatchlists(userID: ownerID)
        let existing = services.configurationStore.value(for: pendingKey)
        services.configurationStore.setValue(existing + unsynced, for: pendingKey)
    }

    private func legacyUploadKeys(for session: VicuSession) -> [AppConfigurationKey<[AlpacaWatchlist]>] {
        session.connections
            .flatMap { $0.accountContexts(ownerID: session.userID) }
            .map { AppConfigurationKeys.Watchlists.localWatchlists(scope: $0.cacheScopeID) }
            + [AppConfigurationKeys.Watchlists.pendingLegacyWatchlists(userID: session.userID)]
    }

    private func hasPendingLocalUpload(session: VicuSession, app: AppModel) -> Bool {
        let configuration = app.services.configurationStore
        let savedSymbols = WatchlistSymbolParser.quotableEquitySymbols(
            from: configuration.value(for: session.personalSymbolsKey)
        )
        let legacyWatchlists = legacyUploadKeys(for: session).flatMap { configuration.value(for: $0) }
        return !WatchlistGroup.uploadGroups(favorites: savedSymbols, legacy: legacyWatchlists).isEmpty
    }

    private func localUploadSignature(session: VicuSession, app: AppModel) -> String {
        let configuration = app.services.configurationStore
        let favorites = WatchlistSymbolParser.quotableEquitySymbols(
            from: configuration.value(for: session.personalSymbolsKey)
        )
        let legacy = legacyUploadKeys(for: session).flatMap { configuration.value(for: $0) }.map { list in
            "\(WatchlistSymbolParser.normalizedName(list.name)):\(WatchlistSymbolParser.quotableEquitySymbols(from: list.symbols).joined(separator: ","))"
        }
        return ([favorites.joined(separator: ",")] + legacy).joined(separator: "|")
    }

    private func uploadLocalWatchlists(session: VicuSession, isUserInitiated: Bool, app: AppModel) async throws {
        let configuration = app.services.configurationStore
        let savedSymbols = WatchlistSymbolParser.quotableEquitySymbols(
            from: configuration.value(for: session.personalSymbolsKey)
        )
        let legacyKeys = legacyUploadKeys(for: session)
        let legacyByKey = legacyKeys.map { key in (key: key, lists: configuration.value(for: key)) }
        let legacyWatchlists = legacyByKey.flatMap(\.lists)

        let groups = WatchlistGroup.uploadGroups(favorites: savedSymbols, legacy: legacyWatchlists)
        guard !groups.isEmpty else {
            return
        }

        let savedSignature = localUploadSignature(session: session, app: app)
        let currentSignature = "\(savedSignature)|\(confirmed.count)|\(confirmed.reduce(0) { $0 + $1.symbols.count })"
        if !isUserInitiated, isStoredOnServer, lastSkippedUploadSignature == currentSignature {
            return
        }

        let generation = contextGeneration
        let service = app.services.watchlists
        let merged = try await serialized { try await service.mergeWatchlists(groups) }
        guard generation == contextGeneration else {
            throw CancellationError()
        }

        let serverDefaultSymbols = Set(merged.watchlists.first(where: \.isDefault)?.symbols ?? [])
        var serverNamedSymbols: [String: Set<String>] = [:]
        for watchlist in merged.watchlists where !watchlist.name.isEmpty {
            let key = WatchlistSymbolParser.normalizedName(watchlist.name).lowercased()
            serverNamedSymbols[key, default: []].formUnion(watchlist.symbols)
        }

        let currentSymbols = WatchlistSymbolParser.quotableEquitySymbols(
            from: configuration.value(for: session.personalSymbolsKey)
        )
        let removed = savedSymbols.filter { !currentSymbols.contains($0) }
        let added = currentSymbols.filter { !savedSymbols.contains($0) }

        confirm(merged.watchlists, app: app)

        let unmergedFavorites = savedSymbols.filter { !serverDefaultSymbols.contains($0) }
        var survivingFavorites = unmergedFavorites.filter { !removed.contains($0) }
        for symbol in added where !survivingFavorites.contains(symbol) {
            survivingFavorites.append(symbol)
        }
        if survivingFavorites.isEmpty {
            configuration.removeValue(for: session.personalSymbolsKey)
        } else {
            configuration.setValue(survivingFavorites, for: session.personalSymbolsKey)
        }

        var sentLegacyCount = savedSymbols.isEmpty ? 0 : 1
        for entry in legacyByKey {
            var remainingLists: [AlpacaWatchlist] = []
            for list in entry.lists {
                let wasSent = sentLegacyCount < WatchlistGroup.maximumGroupsLimit
                sentLegacyCount += 1
                let normalizedName = WatchlistSymbolParser.normalizedName(list.name)
                let equities = WatchlistSymbolParser.quotableEquitySymbols(from: list.symbols)
                let targetSet: Set<String>? = if normalizedName.isEmpty || normalizedName.caseInsensitiveCompare("favorites") == .orderedSame {
                    serverDefaultSymbols
                } else {
                    serverNamedSymbols[normalizedName.lowercased()]
                }

                if let targetSet {
                    let missing = equities.filter { !targetSet.contains($0) }
                    if !missing.isEmpty {
                        remainingLists.append(Self.filteringLegacyWatchlist(list, keeping: Set(missing)))
                    }
                } else if !equities.isEmpty || !wasSent {
                    remainingLists.append(Self.filteringLegacyWatchlist(list, keeping: Set(equities)))
                }
            }
            if remainingLists.isEmpty {
                configuration.removeValue(for: entry.key)
            } else {
                configuration.setValue(remainingLists, for: entry.key)
            }
        }

        if merged.skippedSymbols > 0 {
            let remainingSignature = localUploadSignature(session: session, app: app)
            lastSkippedUploadSignature = "\(remainingSignature)|\(merged.watchlists.count)|\(merged.watchlists.reduce(0) { $0 + $1.symbols.count })"
            if importNotice == nil, isUserInitiated || remainingSignature != savedSignature {
                importNotice = WatchlistImportNotice(localSkippedSymbols: merged.skippedSymbols)
            }
        } else {
            lastSkippedUploadSignature = nil
        }

        guard let defaultID = defaultWatchlist?.id else {
            return
        }
        if !removed.isEmpty {
            try await removeSymbols(Set(removed), from: defaultID, app: app, playsFeedback: false)
        }
        if !added.isEmpty {
            try await addSymbols(added, to: defaultID, app: app, playsFeedback: false)
            if generation == contextGeneration {
                if unmergedFavorites.isEmpty {
                    configuration.removeValue(for: session.personalSymbolsKey)
                } else {
                    let afterAdd = unmergedFavorites.filter { !removed.contains($0) }
                    if afterAdd.isEmpty {
                        configuration.removeValue(for: session.personalSymbolsKey)
                    } else {
                        configuration.setValue(afterAdd, for: session.personalSymbolsKey)
                    }
                }
            }
        }
    }

    private static func filteringLegacyWatchlist(_ list: AlpacaWatchlist, keeping allowed: Set<String>) -> AlpacaWatchlist {
        var seen = Set<String>()
        let keptAssets = (list.assets ?? []).filter { asset in
            guard let canonical = WatchlistSymbolParser.canonicalEquitySymbol(from: asset.symbol),
                  allowed.contains(canonical),
                  seen.insert(canonical).inserted else {
                return false
            }
            return true
        }
        return AlpacaWatchlist(
            id: list.id,
            accountID: list.accountID,
            name: list.name,
            assets: keptAssets,
            createdAt: list.createdAt,
            updatedAt: list.updatedAt
        )
    }

    private func importPendingWatchlists(_ identityIDs: [String], session: VicuSession, app: AppModel) async {
        let allowedIDs = Set(app.watchlistImportConnections.map(\.id))
        var notice = WatchlistImportNotice()
        for identityID in identityIDs where allowedIDs.contains(identityID) && attemptedImports.insert(identityID).inserted {
            do {
                let result = try await importWatchlists(identityID: identityID, automatic: true, app: app)
                notice.add(result)
                if notice.provider == nil {
                    notice.provider = session.connections.first { $0.id == identityID }?.brokerProvider
                }
            } catch where error.isRequestCancellation {
                return
            } catch {
                continue
            }
        }
        if notice.hasChanges {
            importNotice = notice
        }
    }

    func importFromBroker(_ identity: VicuLinkedIdentity, app: AppModel) async throws -> WatchlistImportNotice {
        do {
            let result = try await importWatchlists(identityID: identity.id, automatic: false, app: app)
            var notice = WatchlistImportNotice(provider: identity.brokerProvider)
            notice.add(result)
            return notice
        } catch WatchlistServiceError.permissionRequired {
            reconnectPromptConnection = identity
            throw WatchlistServiceError.permissionRequired(provider: identity.brokerName(app.appLanguage.locale))
        }
    }

    func noteBrokerReauthorized(identityID: String?) {
        if let identityID {
            attemptedImports.remove(identityID)
        } else {
            attemptedImports.removeAll()
        }
        loadedAt = nil
    }

    func consumeImportNotice() -> WatchlistImportNotice? {
        defer { importNotice = nil }
        return importNotice
    }

    private func importWatchlists(identityID: String, automatic: Bool, app: AppModel) async throws -> WatchlistsMergeResult {
        let generation = contextGeneration
        let service = app.services.watchlists
        let result = try await service.importBrokerWatchlists(identityID: identityID, automatic: automatic)
        guard generation == contextGeneration else {
            throw CancellationError()
        }
        do {
            let latest = try await serialized { try await service.listWatchlists() }
            confirm(latest.watchlists, app: app)
        } catch {
            guard generation == contextGeneration else {
                throw CancellationError()
            }
            loadedAt = nil
        }
        return result
    }

    func watchlist(id: String) -> UserWatchlist? {
        if id == UserWatchlist.localID {
            return defaultWatchlist
        }
        return watchlists.first { $0.id == id }
    }

    func select(_ watchlistID: String) {
        guard watchlists.contains(where: { $0.id == watchlistID }) else {
            return
        }
        selectedWatchlistID = watchlistID
    }

    func isFavorite(_ symbol: String) -> Bool {
        defaultWatchlist?.contains(symbol) == true
    }

    func toggleFavorite(_ symbol: String, app: AppModel) async throws {
        guard let defaultWatchlist else {
            return
        }
        if defaultWatchlist.contains(symbol) {
            try await removeSymbols([symbol], from: defaultWatchlist.id, app: app)
        } else {
            try await addSymbols([symbol], to: defaultWatchlist.id, app: app)
        }
    }

    func create(name: String, symbols: [String], app: AppModel) async throws -> UserWatchlist {
        let name = try Self.validatedName(name, app: app)
        let symbols = WatchlistSymbolParser.quotableEquitySymbols(from: symbols)
        let service = app.services.watchlists
        let created = try await perform(app: app) {
            try await service.createWatchlist(name: name, symbols: symbols)
        }
        select(created.id)
        AppFeedback.play(.watchlistSaved)
        return created
    }

    func rename(_ watchlist: UserWatchlist, to name: String, app: AppModel) async throws {
        let name = try Self.validatedName(name, app: app)
        guard isStoredOnServer, name != watchlist.displayName(locale: app.appLanguage.locale) else {
            return
        }
        let service = app.services.watchlists
        _ = try await perform(app: app) {
            try await service.renameWatchlist(id: watchlist.id, name: name)
        }
    }

    func delete(_ watchlist: UserWatchlist, app: AppModel) async throws {
        let service = app.services.watchlists
        try await serialized { try await service.deleteWatchlist(id: watchlist.id) }
        confirm(confirmed.filter { $0.id != watchlist.id }, app: app)
    }

    @discardableResult
    func addSymbols(
        _ symbols: [String], to watchlistID: String, app: AppModel, playsFeedback: Bool = true
    ) async throws -> Bool {
        guard !symbols.isEmpty, let current = watchlist(id: watchlistID) else {
            return false
        }
        let valid = WatchlistSymbolParser.quotableEquitySymbols(from: symbols)
        guard !valid.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.invalidSymbol(locale: app.appLanguage.locale))
        }
        let additions = valid.filter { !current.symbols.contains($0) }
        guard !additions.isEmpty else {
            return false
        }

        let edit: (inout [String]) -> Void = { symbols in
            symbols.append(contentsOf: additions.filter { !symbols.contains($0) })
        }
        if playsFeedback { AppFeedback.play(.favoriteAdded) }
        guard isStoredOnServer else {
            saveLocally(edit, app: app)
            return true
        }
        let service = app.services.watchlists
        try await announcingFailure(playsFeedback) {
            _ = try await perform(editing: current.id, edit, app: app) {
                try await service.addSymbols(additions, toWatchlist: current.id)
            }
        }
        return true
    }

    func removeSymbols(
        _ symbols: Set<String>, from watchlistID: String, app: AppModel, playsFeedback: Bool = true
    ) async throws {
        guard let current = watchlist(id: watchlistID) else {
            return
        }
        let keys = Set(symbols.map(WatchlistSymbolParser.listSymbol(from:)))
        let removals = current.symbols.filter(keys.contains)
        guard !removals.isEmpty else {
            return
        }

        let edit: (inout [String]) -> Void = { symbols in
            symbols.removeAll(where: keys.contains)
        }
        if playsFeedback { AppFeedback.play(.favoriteRemoved) }
        guard isStoredOnServer else {
            saveLocally(edit, app: app)
            return
        }
        let service = app.services.watchlists
        try await announcingFailure(playsFeedback) {
            _ = try await perform(editing: current.id, edit, app: app) {
                try await service.removeSymbols(removals, fromWatchlist: current.id)
            }
        }
    }

    private func announcingFailure(_ playsFeedback: Bool, _ operation: () async throws -> Void) async throws {
        do {
            try await operation()
        } catch {
            if playsFeedback, !error.isRequestCancellation { AppFeedback.play(.error) }
            throw error
        }
    }

    func moveSymbols(
        in watchlistID: String,
        from source: IndexSet,
        to destination: Int,
        app: AppModel
    ) async throws {
        guard let current = watchlist(id: watchlistID) else {
            return
        }
        let order = Self.reordered(current.symbols, from: source, to: destination)
        guard order != current.symbols else {
            return
        }

        let edit: (inout [String]) -> Void = { symbols in
            let present = Set(symbols)
            let named = Set(order)
            symbols = order.filter(present.contains) + symbols.filter { !named.contains($0) }
        }
        guard isStoredOnServer else {
            saveLocally(edit, app: app)
            return
        }
        let service = app.services.watchlists
        _ = try await perform(editing: current.id, edit, app: app) {
            try await service.reorderSymbols(order, inWatchlist: current.id)
        }
    }

    func moveSymbolToTop(_ symbol: String, in watchlistID: String, app: AppModel) async throws {
        let key = WatchlistSymbolParser.listSymbol(from: symbol)
        guard let index = watchlist(id: watchlistID)?.symbols.firstIndex(of: key) else {
            return
        }
        try await moveSymbols(in: watchlistID, from: IndexSet(integer: index), to: 0, app: app)
    }

    private func saveLocally(_ edit: (inout [String]) -> Void, app: AppModel) {
        guard let session = app.vicuSession, let index = confirmed.firstIndex(where: \.isDefault) else {
            return
        }
        edit(&confirmed[index].symbols)
        app.services.configurationStore.setValue(confirmed[index].symbols, for: session.personalSymbolsKey)
        rebuild()
    }

    private func perform(
        editing watchlistID: String? = nil,
        _ edit: ((inout [String]) -> Void)? = nil,
        app: AppModel,
        operation: @escaping @MainActor () async throws -> UserWatchlist
    ) async throws -> UserWatchlist {
        let pending = edit.map { edit in
            PendingEdit(id: UUID()) { lists in
                guard let index = lists.firstIndex(where: { $0.id == watchlistID }) else {
                    return
                }
                edit(&lists[index].symbols)
            }
        }
        if let pending {
            pendingEdits.append(pending)
            rebuild()
        }

        do {
            let updated = try await serialized(operation)
            pendingEdits.removeAll { $0.id == pending?.id }
            var next = confirmed
            if let index = next.firstIndex(where: { $0.id == updated.id }) {
                next[index] = updated
            } else {
                next.append(updated)
            }
            confirm(next, app: app)
            return updated
        } catch {
            if let pending, pendingEdits.contains(where: { $0.id == pending.id }) {
                pendingEdits.removeAll { $0.id == pending.id }
                rebuild()
            }
            throw error
        }
    }

    private func serialized<Value: Sendable>(
        _ operation: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        let generation = contextGeneration
        let previous = operationTail
        let task = Task { @MainActor in
            await previous?.value
            guard generation == contextGeneration else {
                throw CancellationError()
            }
            return try await operation()
        }
        operationTail = Task { _ = await task.result }
        let value = try await task.value
        guard generation == contextGeneration else {
            throw CancellationError()
        }
        return value
    }

    private func confirm(_ lists: [UserWatchlist], app: AppModel) {
        confirmed = lists
        isStoredOnServer = true
        if let owner {
            app.services.pageCache.setValue(
                lists,
                for: AppPageCacheKeys.watchlists(userID: owner.userID),
                policy: .watchlists
            )
        }
        rebuild()
    }

    private func rebuild() {
        var next = confirmed
        pendingEdits.forEach { $0.apply(&next) }
        if next != watchlists {
            watchlists = next
        }
        if !next.contains(where: { $0.id == selectedWatchlistID }), selectedWatchlistID != next.first?.id {
            selectedWatchlistID = next.first?.id
        }
    }

    private static func localWatchlist(symbols: [String]) -> UserWatchlist {
        UserWatchlist(
            id: UserWatchlist.localID,
            name: "",
            isDefault: true,
            symbols: WatchlistSymbolParser.quotableEquitySymbols(from: symbols)
        )
    }

    private static func validatedName(_ name: String, app: AppModel) throws -> String {
        let normalized = WatchlistSymbolParser.normalizedName(name)
        guard !normalized.isEmpty else {
            throw APIClientError.underlying(L10n.Watchlists.nameRequired(locale: app.appLanguage.locale))
        }
        return normalized
    }

    private static func reordered(_ symbols: [String], from source: IndexSet, to destination: Int) -> [String] {
        let moving = source.filter(symbols.indices.contains).map { symbols[$0] }
        var remaining = symbols.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertion = min(max(destination - source.filter { $0 < destination }.count, 0), remaining.count)
        remaining.insert(contentsOf: moving, at: insertion)
        return remaining
    }

    func resetQuotes() {
        beginQuotesRequest()
        quotes = [:]
        isLoadingQuotes = false
        quotesFailed = false
    }

    private func beginQuotesRequest() {
        quotesRequestID += 1
        streamedDuringLoad.removeAll(keepingCapacity: true)
        streamedPreviousCloses.removeAll(keepingCapacity: true)
    }

    static func keepingStreamedPrice(
        of current: MarketActiveSymbol,
        previousClose: Double?,
        over snapshot: MarketActiveSymbol
    ) -> MarketActiveSymbol {
        guard let price = current.price else { return snapshot }
        let move = RealtimePriceChange(
            price: price,
            previousClose: previousClose,
            priorPrice: snapshot.price,
            priorChange: snapshot.change,
            priorPercent: snapshot.percentChange
        )
        return MarketActiveSymbol(
            symbol: current.symbol,
            companyName: snapshot.companyName ?? current.companyName,
            price: price,
            change: move.change ?? current.change,
            percentChange: move.percentChange ?? current.percentChange,
            volume: snapshot.volume ?? current.volume
        )
    }

    func loadQuotes(for symbols: [String], app: AppModel) async {
        guard !symbols.isEmpty else {
            quotesFailed = false
            return
        }

        beginQuotesRequest()
        let requestID = quotesRequestID
        isLoadingQuotes = true
        defer {
            if requestID == quotesRequestID {
                isLoadingQuotes = false
            }
        }

        do {
            let fetched = try await app.fetchWatchlistQuotes(symbols: symbols)
            guard requestID == quotesRequestID else {
                return
            }

            guard !Task.isCancelled else { return }
            quotes.merge(fetched) { current, snapshot in
                guard streamedDuringLoad.contains(current.symbol) else { return snapshot }
                return Self.keepingStreamedPrice(
                    of: current,
                    previousClose: streamedPreviousCloses[current.symbol],
                    over: snapshot
                )
            }
            quotesFailed = false
        } catch where error.isRequestCancellation || error is CancellationError {
            return
        } catch {
            guard requestID == quotesRequestID else {
                return
            }

            quotesFailed = true
        }
    }

    func loadCompanyNames(for symbols: [String], app: AppModel) async {
        let equitySymbols = WatchlistSymbolParser.quotableEquitySymbols(from: symbols)
        guard !equitySymbols.isEmpty else {
            return
        }

        if companyNamesLanguage != app.appLanguage {
            companyNames = [:]
            companyNamesLanguage = app.appLanguage
        }

        let missing = equitySymbols.filter { companyNames[$0] == nil }
        guard !missing.isEmpty else {
            return
        }

        companyNamesRequestID += 1
        let requestID = companyNamesRequestID
        let fetched = await app.fetchWatchlistCompanyNames(symbols: missing)
        guard requestID == companyNamesRequestID, !fetched.isEmpty else {
            return
        }

        companyNames.merge(fetched) { _, new in new }
    }

    func quote(for symbol: String) -> MarketActiveSymbol? {
        quotes[WatchlistSymbolParser.listSymbol(from: symbol)]
    }

    func companyName(for symbol: String, app: AppModel) -> String? {
        let key = WatchlistSymbolParser.listSymbol(from: symbol)
        return cleanName(companyNames[key]) ?? cleanName(app.cachedCompanyName(for: key))
    }

    private func cleanName(_ candidate: String?) -> String? {
        guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != AppFormatter.placeholder else {
            return nil
        }
        return trimmed
    }

    func sortedSymbols(_ symbols: [String], by order: WatchlistSortOrder) -> [String] {
        switch order {
        case .custom:
            return symbols
        case .symbol:
            return symbols.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        case .gainers, .losers:
            let indexed = symbols.enumerated().map { ($0.offset, $0.element, quote(for: $0.element)?.percentChange) }
            return indexed.sorted { lhs, rhs in
                switch (lhs.2, rhs.2) {
                case let (left?, right?):
                    if left == right { return lhs.0 < rhs.0 }
                    return order == .gainers ? left > right : left < right
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    return lhs.0 < rhs.0
                }
            }
            .map(\.1)
        }
    }

    func subscribeRealtime(symbols: [String], isActive: Bool, app: AppModel) {
        let equitySymbols = Array(WatchlistSymbolParser.quotableEquitySymbols(from: symbols).prefix(Self.realtimeSymbolLimit))
        guard isActive, app.canBrowseMarkets, !equitySymbols.isEmpty else {
            stopRealtime()
            return
        }
        let feed: AlpacaMarketDataFeed = app.cachedMarketOverview.map {
            MarketSessionSnapshot.current(for: $0).session == .overnight ? .overnight : .iex
        } ?? .iex
        let signature = "\(app.pageCacheScopeID ?? "none")|\(feed.rawValue)|\(equitySymbols.sorted().joined(separator: ","))"
        guard signature != realtimeSignature else {
            return
        }

        do {
            let source = try app.streamAssetMarketData(
                symbols: equitySymbols,
                feed: feed,
                channels: AlpacaRealtimeChannel.tradeQuote
            )
            let bag = DisposeBag()
            let previousBag = realtimeDisposeBag
            defer { withExtendedLifetime(previousBag) {} }
            realtimeDisposeBag = bag
            realtimeSignature = signature
            realtimeTradeBatches(from: source, every: Self.realtimeRefreshInterval, limit: Self.realtimeMaxBatchSize)
                .observe(on: MainScheduler.instance)
                .subscribe(
                    onNext: { [weak self, weak app, weak bag] update in
                        guard let self, let app, self.realtimeDisposeBag === bag else { return }
                        self.applyRealtimePrices(update.trades, app: app)
                        if update.hasResumed {
                            Task { @MainActor [weak self, weak app, weak bag] in
                                guard let self, let app, self.realtimeDisposeBag === bag else { return }
                                await self.loadQuotes(for: symbols, app: app)
                            }
                        }
                    },
                    onError: { [weak self, weak bag] _ in
                        if self?.realtimeDisposeBag === bag { self?.realtimeSignature = "" }
                    },
                    onCompleted: { [weak self, weak bag] in
                        if self?.realtimeDisposeBag === bag { self?.realtimeSignature = "" }
                    }
                )
                .disposed(by: bag)
        } catch {
            stopRealtime()
        }
    }

    func stopRealtime() {
        realtimeDisposeBag = DisposeBag()
        realtimeSignature = ""
    }

    private func applyRealtimePrices(_ updates: [String: AlpacaRealtimeTrade], app: AppModel) {
        if isLoadingQuotes {
            streamedDuringLoad.formUnion(updates.keys)
            streamedPreviousCloses.merge(updates.compactMapValues(\.previousClose)) { _, latest in latest }
        }
        var next = quotes
        var hasChanges = false
        for (symbol, trade) in updates {
            guard let price = trade.price else { continue }
            let baseline = next[symbol] ?? app.cachedSearchQuote(forSymbol: symbol)
            let move = RealtimePriceChange(
                price: price,
                previousClose: trade.previousClose,
                priorPrice: baseline?.price,
                priorChange: baseline?.change,
                priorPercent: baseline?.percentChange
            )
            let quote = MarketActiveSymbol(
                symbol: symbol,
                companyName: baseline?.companyName,
                price: price,
                change: move.change,
                percentChange: move.percentChange,
                volume: baseline?.volume
            )
            guard quote != next[symbol] else { continue }
            next[symbol] = quote
            hasChanges = true
        }
        if hasChanges {
            quotes = next
        }
    }
}

struct WatchlistImportNotice: Equatable {
    var provider: BrokerProvider?
    private(set) var addedSymbols = 0
    private(set) var skippedSymbols = 0
    var localSkippedSymbols = 0

    init(provider: BrokerProvider? = nil, localSkippedSymbols: Int = 0) {
        self.provider = provider
        self.localSkippedSymbols = localSkippedSymbols
    }

    var hasChanges: Bool {
        addedSymbols > 0
    }

    mutating func add(_ result: WatchlistsMergeResult) {
        addedSymbols += result.addedSymbols
        skippedSymbols += result.skippedSymbols
    }

    func message(locale: Locale) -> String {
        if localSkippedSymbols > 0, provider == nil, !hasChanges {
            return L10n.Watchlists.localMergeSkipped(symbolCount: localSkippedSymbols, locale: locale)
        }
        let broker = provider.map { L10n.Broker.name($0, locale: locale) } ?? L10n.string("broker.label", locale: locale)
        guard hasChanges else {
            let base = L10n.Watchlists.importNothingNew(locale: locale)
            return skippedSymbols > 0
                ? base + L10n.Watchlists.importSkipped(symbolCount: skippedSymbols, locale: locale)
                : base
        }
        var message = L10n.Watchlists.imported(symbolCount: addedSymbols, broker: broker, locale: locale)
        if skippedSymbols > 0 {
            message += L10n.Watchlists.importSkipped(symbolCount: skippedSymbols, locale: locale)
        }
        return message
    }
}

extension WatchlistGroup {
    static let maximumGroupsLimit = 100
    private static let maximumGroups = maximumGroupsLimit
    private static let maximumSymbols = 1_000

    static func uploadGroups(favorites: [String], legacy: [AlpacaWatchlist]) -> [WatchlistGroup] {
        let favoriteSymbols = WatchlistSymbolParser.quotableEquitySymbols(from: favorites)
        let favoriteGroup = favoriteSymbols.isEmpty ? [] : [WatchlistGroup(name: "", symbols: favoriteSymbols)]
        let legacyGroups = legacy.map { list in
            WatchlistGroup(
                name: WatchlistSymbolParser.normalizedName(list.name),
                symbols: WatchlistSymbolParser.quotableEquitySymbols(from: list.symbols)
            )
        }
        return (favoriteGroup + legacyGroups).prefix(maximumGroups).map { group in
            WatchlistGroup(name: group.name, symbols: Array(group.symbols.prefix(maximumSymbols)))
        }
    }
}

enum WatchlistSortOrder: String, CaseIterable, Codable, Identifiable {
    case custom
    case gainers
    case losers
    case symbol

    var id: String { rawValue }
}

enum WatchlistChangeDisplay: String, Codable {
    case percent
    case amount

    var toggled: WatchlistChangeDisplay {
        self == .percent ? .amount : .percent
    }
}

enum WatchlistSymbolParser {
    private static let occOptionRegex = try? NSRegularExpression(pattern: "^([A-Z][A-Z0-9]*(?:\\.[A-Z0-9]+)?)([0-9]{6})([CP])([0-9]{1,8})$")

    private static let minimumOptionSymbolLength = 9

    private static func isOptionSymbol(_ candidate: String) -> Bool {
        guard let occOptionRegex else {
            return false
        }
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
        guard let match = occOptionRegex.firstMatch(in: candidate, range: range),
              let rootRange = Range(match.range(at: 1), in: candidate),
              let dateRange = Range(match.range(at: 2), in: candidate),
              let strikeRange = Range(match.range(at: 4), in: candidate) else {
            return false
        }
        guard candidate[rootRange].count <= 6,
              candidate[strikeRange].contains(where: { $0 != "0" }) else {
            return false
        }
        let yymmdd = candidate[dateRange]
        let monthIndex = yymmdd.index(yymmdd.startIndex, offsetBy: 2)
        let dayIndex = yymmdd.index(monthIndex, offsetBy: 2)
        let month = yymmdd[monthIndex..<dayIndex]
        let day = yymmdd[dayIndex..<yymmdd.endIndex]
        return month >= "01" && month <= "12" && day >= "01" && day <= "31"
    }

    static func symbol(from text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func listSymbol(from raw: String) -> String {
        canonicalEquitySymbol(from: raw) ?? symbol(from: raw)
    }

    static func normalizedName(_ raw: String, maximumScalars: Int = UserWatchlist.maximumNameLength) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        var result = ""
        var scalarCount = 0
        for character in collapsed {
            let count = character.unicodeScalars.count
            if scalarCount + count > maximumScalars {
                break
            }
            result.append(character)
            scalarCount += count
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isPlainTicker(_ raw: String) -> Bool {
        (1...16).contains(raw.utf8.count) && raw.utf8.allSatisfy { (65...90).contains($0) }
    }

    static func canonicalEquitySymbol(from raw: String) -> String? {
        guard !isPlainTicker(raw) else {
            return raw
        }

        var candidate = symbol(from: raw)
        guard !candidate.isEmpty, !candidate.contains("/") else {
            return nil
        }

        if candidate.hasSuffix(".US") {
            candidate.removeLast(3)
        }

        let dotNormalized = candidate.replacingOccurrences(of: "-", with: ".")
        for suffix in [".HK", ".SH", ".SZ", ".SG", ".USD", ".USDT", ".USDC"] {
            if dotNormalized.hasSuffix(suffix) {
                return nil
            }
        }

        guard (1...16).contains(dotNormalized.count),
              let first = dotNormalized.first,
              first.isASCII && first.isLetter,
              let last = dotNormalized.last,
              last != ".",
              !dotNormalized.contains(".."),
              dotNormalized.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }) else {
            return nil
        }

        if dotNormalized.utf8.count >= minimumOptionSymbolLength, Self.isOptionSymbol(dotNormalized) {
            return nil
        }

        return dotNormalized
    }

    static func quotableEquitySymbols(from symbols: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(symbols.count)
        for raw in symbols {
            guard let canonical = canonicalEquitySymbol(from: raw),
                  seen.insert(canonical).inserted else {
                continue
            }
            result.append(canonical)
        }
        return result
    }
}
