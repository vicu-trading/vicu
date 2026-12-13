import Foundation
import Observation

@MainActor
@Observable
final class WatchlistsStore {
    var watchlists: [AlpacaWatchlist] = []
    var selectedWatchlistID: String?
    var isLoading = false
    var hasLoadedOnce = false
    var loadError: String?
    var loadErrorNoticeID = 0
    private var mutatingWatchlistCounts: [String: Int] = [:]
    var mutatingSymbolIDs = Set<String>()
    var quotes: [String: MarketActiveSymbol] = [:]
    var companyNames: [String: String] = [:]
    var isLoadingQuotes = false
    var quotesFailed = false
    private var contextGeneration = 0
    private var loadGeneration = 0
    private var quotesRequestID = 0
    private var companyNamesRequestID = 0

    var selectedWatchlist: AlpacaWatchlist? {
        guard let selectedWatchlistID,
              let selectedWatchlist = watchlist(id: selectedWatchlistID) else {
            return watchlists.first
        }

        return selectedWatchlist
    }

    func reset() {
        contextGeneration += 1
        loadGeneration += 1
        quotesRequestID += 1
        companyNamesRequestID += 1
        watchlists = []
        selectedWatchlistID = nil
        isLoading = false
        hasLoadedOnce = false
        loadError = nil
        mutatingWatchlistCounts = [:]
        mutatingSymbolIDs = []
        quotes = [:]
        companyNames = [:]
        isLoadingQuotes = false
        quotesFailed = false
    }

    func resetQuotes() {
        quotesRequestID += 1
        quotes = [:]
        isLoadingQuotes = false
        quotesFailed = false
    }

    func load(app: AppModel, forceReload: Bool = false, isUserInitiated: Bool = false) async {
        guard forceReload || !isLoading else {
            return
        }

        guard app.hasCredentials else {
            reset()
            return
        }

        loadGeneration += 1
        let generation = loadGeneration
        let scope = app.pageCacheScopeID
        isLoading = true
        defer {
            if generation == loadGeneration {
                isLoading = false
            }
        }

        do {
            let fetched = try await app.fetchWatchlists()
            guard generation == loadGeneration, scope == app.pageCacheScopeID else {
                return
            }
            watchlists = fetched
            hasLoadedOnce = true
            reconcileSelection()
            loadError = nil
        } catch where error.isRequestCancellation || error is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, scope == app.pageCacheScopeID else {
                return
            }
            let message = APIErrorDisplayMessage.message(for: error, locale: app.appLanguage.locale)
            if watchlists.isEmpty {
                loadError = message
            } else if isUserInitiated {
                loadError = message
                loadErrorNoticeID &+= 1
            }
        }
    }

    func loadQuotes(for symbols: [String], app: AppModel) async {
        guard !symbols.isEmpty else {
            quotesFailed = false
            return
        }

        quotesRequestID += 1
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

            quotes.merge(fetched) { _, new in new }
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

        companyNamesRequestID += 1
        let requestID = companyNamesRequestID
        let fetched = await app.fetchWatchlistCompanyNames(symbols: equitySymbols)
        guard requestID == companyNamesRequestID, !fetched.isEmpty else {
            return
        }

        companyNames.merge(fetched) { _, new in new }
    }

    func quote(for symbol: String) -> MarketActiveSymbol? {
        let normalized = WatchlistSymbolParser.symbol(from: symbol)
        if let exact = quotes[normalized] {
            return exact
        }
        if let canonical = WatchlistSymbolParser.canonicalEquitySymbol(from: normalized) {
            return quotes[canonical]
        }
        return nil
    }

    func companyName(for symbol: String, assetName: String?, app: AppModel) -> String? {
        let normalized = WatchlistSymbolParser.symbol(from: symbol)
        if let localized = cleanName(companyNames[normalized]) {
            return localized
        }
        if let canonical = WatchlistSymbolParser.canonicalEquitySymbol(from: normalized),
           let localized = cleanName(companyNames[canonical]) {
            return localized
        }
        if let cached = cleanName(app.cachedCompanyName(for: normalized)) {
            return cached
        }
        return cleanName(assetName)
    }

    private func cleanName(_ candidate: String?) -> String? {
        guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != AppFormatter.placeholder else {
            return nil
        }
        return trimmed
    }

    func sortedAssets(_ assets: [AlpacaAsset], by order: WatchlistSortOrder) -> [AlpacaAsset] {
        switch order {
        case .custom:
            return assets
        case .symbol:
            return assets.sorted { $0.symbol.localizedStandardCompare($1.symbol) == .orderedAscending }
        case .gainers, .losers:
            let indexed = assets.enumerated().map { ($0.offset, $0.element, quote(for: $0.element.symbol)?.percentChange) }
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

    func moveSymbolToTop(_ symbol: String, in watchlist: AlpacaWatchlist, app: AppModel) async throws {
        let current = self.watchlist(id: watchlist.id) ?? watchlist
        let normalizedSymbol = WatchlistSymbolParser.symbol(from: symbol)
        guard let index = (current.assets ?? []).firstIndex(where: {
            WatchlistSymbolParser.symbol(from: $0.symbol) == normalizedSymbol
        }), index > 0 else {
            return
        }

        guard let reorder = reorderAssetsLocally(in: current, from: IndexSet(integer: index), to: 0) else {
            return
        }

        _ = try await persistReorderedAssets(reorder, app: app)
    }

    func removeSymbols(_ symbols: Set<String>, from watchlist: AlpacaWatchlist, app: AppModel) async throws {
        let current = self.watchlist(id: watchlist.id) ?? watchlist
        let removing = Set(symbols.map(WatchlistSymbolParser.symbol(from:)))
        let remaining = current.symbols.filter { !removing.contains(WatchlistSymbolParser.symbol(from: $0)) }
        _ = try await update(id: current.id, name: current.name, symbols: remaining, app: app)
    }

    @discardableResult
    func addSymbols(_ symbols: [String], to watchlist: AlpacaWatchlist, app: AppModel) async throws -> Bool {
        let current = self.watchlist(id: watchlist.id) ?? watchlist
        let existingSet = Set(current.symbols.map(WatchlistSymbolParser.symbol(from:)))
        let additions = WatchlistSymbolParser.symbols(from: symbols).filter { !existingSet.contains($0) }
        guard !additions.isEmpty else {
            return false
        }

        if additions.count == 1, let single = additions.first {
            _ = try await addSymbol(single, to: current, app: app)
            return true
        }

        let merged = WatchlistSymbolParser.symbols(from: current.symbols + additions)
        _ = try await update(id: current.id, name: current.name, symbols: merged, app: app)
        return true
    }

    func applyExternalUpsert(_ watchlist: AlpacaWatchlist) {
        upsert(watchlist)
        hasLoadedOnce = true
    }

    func watchlist(id: String) -> AlpacaWatchlist? {
        watchlists.first { $0.id == id }
    }

    func select(_ watchlistID: String) {
        guard watchlists.contains(where: { $0.id == watchlistID }) else {
            return
        }

        selectedWatchlistID = watchlistID
    }

    func create(name: String, symbols: [String], app: AppModel) async throws -> AlpacaWatchlist {
        let context = contextGeneration
        let watchlist = try await app.createWatchlist(
            name: name,
            symbols: WatchlistSymbolParser.symbols(from: symbols)
        )
        guard context == contextGeneration else { return watchlist }
        upsert(watchlist)
        selectedWatchlistID = watchlist.id
        return watchlist
    }

    func update(id: String, name: String, symbols: [String], app: AppModel) async throws -> AlpacaWatchlist {
        let context = contextGeneration
        beginMutating(watchlistID: id)
        defer { endMutating(watchlistID: id, context: context) }

        let watchlist = try await app.updateWatchlist(
            id: id,
            name: name,
            symbols: WatchlistSymbolParser.symbols(from: symbols),
            previousName: self.watchlist(id: id)?.name
        )
        guard context == contextGeneration else { return watchlist }
        upsert(watchlist)
        return watchlist
    }

    func delete(_ watchlist: AlpacaWatchlist, app: AppModel) async throws {
        let context = contextGeneration
        beginMutating(watchlistID: watchlist.id)
        defer { endMutating(watchlistID: watchlist.id, context: context) }

        try await app.deleteWatchlist(watchlist)
        guard context == contextGeneration else { return }
        watchlists.removeAll { $0.id == watchlist.id }
        reconcileSelection()
    }

    func addSymbol(_ symbol: String, to watchlist: AlpacaWatchlist, app: AppModel) async throws -> AlpacaWatchlist {
        let normalizedSymbol = WatchlistSymbolParser.symbol(from: symbol)
        let mutationID = symbolMutationID(watchlistID: watchlist.id, symbol: normalizedSymbol)
        let context = contextGeneration
        mutatingSymbolIDs.insert(mutationID)
        beginMutating(watchlistID: watchlist.id)
        defer {
            if context == contextGeneration {
                mutatingSymbolIDs.remove(mutationID)
            }
            endMutating(watchlistID: watchlist.id, context: context)
        }

        let updatedWatchlist = try await app.addSymbol(normalizedSymbol, to: watchlist)
        guard context == contextGeneration else { return updatedWatchlist }
        upsert(updatedWatchlist)
        return updatedWatchlist
    }

    func removeSymbol(_ symbol: String, from watchlist: AlpacaWatchlist, app: AppModel) async throws -> AlpacaWatchlist {
        let normalizedSymbol = WatchlistSymbolParser.symbol(from: symbol)
        let mutationID = symbolMutationID(watchlistID: watchlist.id, symbol: normalizedSymbol)
        let context = contextGeneration
        mutatingSymbolIDs.insert(mutationID)
        beginMutating(watchlistID: watchlist.id)
        defer {
            if context == contextGeneration {
                mutatingSymbolIDs.remove(mutationID)
            }
            endMutating(watchlistID: watchlist.id, context: context)
        }

        let updatedWatchlist = try await app.removeSymbol(normalizedSymbol, from: watchlist)
        guard context == contextGeneration else { return updatedWatchlist }
        upsert(updatedWatchlist)
        return updatedWatchlist
    }

    func reorderAssetsLocally(
        in watchlist: AlpacaWatchlist,
        from source: IndexSet,
        to destination: Int
    ) -> WatchlistAssetsReorder? {
        guard !source.isEmpty else {
            return nil
        }

        let currentWatchlist = self.watchlist(id: watchlist.id) ?? watchlist
        let currentAssets = currentWatchlist.assets ?? []
        guard !currentAssets.isEmpty else {
            return nil
        }

        let reorderedAssets = Self.reordered(currentAssets, from: source, to: destination)
        let reorderedSymbols = reorderedAssets.map(\.symbol)
        guard reorderedSymbols != currentWatchlist.symbols else {
            return nil
        }

        let optimisticWatchlist = currentWatchlist.replacingAssets(reorderedAssets)

        beginMutating(watchlistID: watchlist.id)
        upsert(optimisticWatchlist)
        return WatchlistAssetsReorder(
            originalWatchlist: currentWatchlist,
            optimisticWatchlist: optimisticWatchlist,
            symbols: reorderedSymbols,
            contextGeneration: contextGeneration
        )
    }

    func persistReorderedAssets(_ reorder: WatchlistAssetsReorder, app: AppModel) async throws -> AlpacaWatchlist {
        guard reorder.contextGeneration == contextGeneration else { throw CancellationError() }
        defer { endMutating(watchlistID: reorder.watchlistID, context: reorder.contextGeneration) }

        do {
            let updatedWatchlist = try await app.updateWatchlist(
                id: reorder.watchlistID,
                name: reorder.name,
                symbols: reorder.symbols
            )
            guard reorder.contextGeneration == contextGeneration else { return updatedWatchlist }
            upsert(updatedWatchlist)
            return updatedWatchlist
        } catch {
            if reorder.contextGeneration == contextGeneration {
                rollback(reorder)
            }
            throw error
        }
    }

    func isMutating(_ watchlist: AlpacaWatchlist) -> Bool {
        (mutatingWatchlistCounts[watchlist.id] ?? 0) > 0
    }

    func isMutatingSymbol(_ symbol: String, in watchlist: AlpacaWatchlist) -> Bool {
        mutatingSymbolIDs.contains(symbolMutationID(watchlistID: watchlist.id, symbol: symbol))
    }

    private func beginMutating(watchlistID: String) {
        mutatingWatchlistCounts[watchlistID, default: 0] += 1
    }

    private func endMutating(watchlistID: String, context: Int) {
        guard context == contextGeneration, let count = mutatingWatchlistCounts[watchlistID] else {
            return
        }
        if count <= 1 {
            mutatingWatchlistCounts.removeValue(forKey: watchlistID)
        } else {
            mutatingWatchlistCounts[watchlistID] = count - 1
        }
    }

    private func upsert(_ watchlist: AlpacaWatchlist) {
        if let index = watchlists.firstIndex(where: { $0.id == watchlist.id }) {
            watchlists[index] = watchlist
        } else {
            watchlists.append(watchlist)
        }

        reconcileSelection()
    }

    private func symbolMutationID(watchlistID: String, symbol: String) -> String {
        "\(watchlistID):\(WatchlistSymbolParser.symbol(from: symbol))"
    }

    private func rollback(_ reorder: WatchlistAssetsReorder) {
        guard let currentWatchlist = watchlist(id: reorder.watchlistID) else {
            upsert(reorder.originalWatchlist)
            return
        }

        guard currentWatchlist.symbols == reorder.symbols else {
            return
        }

        upsert(reorder.originalWatchlist)
    }

    private func reconcileSelection() {
        guard !watchlists.isEmpty else {
            selectedWatchlistID = nil
            return
        }

        if let selectedWatchlistID,
           watchlists.contains(where: { $0.id == selectedWatchlistID }) {
            return
        }

        selectedWatchlistID = watchlists.first?.id
    }

    private static func reordered(_ assets: [AlpacaAsset], from source: IndexSet, to destination: Int) -> [AlpacaAsset] {
        let movingAssets = source.sorted().compactMap { index in
            assets.indices.contains(index) ? assets[index] : nil
        }
        guard !movingAssets.isEmpty else {
            return assets
        }

        let sourceSet = Set(source)
        var remainingAssets = assets.enumerated()
            .filter { !sourceSet.contains($0.offset) }
            .map(\.element)
        let removedBeforeDestination = source.filter { $0 < destination }.count
        let insertionIndex = min(max(destination - removedBeforeDestination, 0), remainingAssets.count)
        remainingAssets.insert(contentsOf: movingAssets, at: insertionIndex)
        return remainingAssets
    }
}

enum WatchlistSortOrder: String, CaseIterable, Identifiable {
    case custom
    case gainers
    case losers
    case symbol

    var id: String { rawValue }
}

enum WatchlistChangeDisplay: String {
    case percent
    case amount

    var toggled: WatchlistChangeDisplay {
        self == .percent ? .amount : .percent
    }
}

struct WatchlistAssetsReorder {
    let originalWatchlist: AlpacaWatchlist
    let optimisticWatchlist: AlpacaWatchlist
    let symbols: [String]
    let contextGeneration: Int

    var watchlistID: String {
        optimisticWatchlist.id
    }

    var name: String {
        optimisticWatchlist.name
    }
}

private extension AlpacaWatchlist {
    func replacingAssets(_ assets: [AlpacaAsset]) -> AlpacaWatchlist {
        AlpacaWatchlist(
            id: id,
            accountID: accountID,
            name: name,
            assets: assets,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

enum WatchlistSymbolParser {
    private static let occOptionRegex = try? NSRegularExpression(pattern: "^[A-Z]{1,6}[0-9]{6}[CP][0-9]{8}$")

    static func symbol(from text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func canonicalEquitySymbol(from raw: String) -> String? {
        let trimmed = symbol(from: raw)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            return nil
        }

        let dotNormalized = trimmed.replacingOccurrences(of: "-", with: ".")
        guard (1...32).contains(dotNormalized.count),
              let first = dotNormalized.first,
              first.isASCII && (first.isLetter || first.isNumber),
              let last = dotNormalized.last,
              last != ".",
              !dotNormalized.contains(".."),
              dotNormalized.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }) else {
            return nil
        }

        if let occOptionRegex {
            let range = NSRange(dotNormalized.startIndex..<dotNormalized.endIndex, in: dotNormalized)
            if occOptionRegex.firstMatch(in: dotNormalized, range: range) != nil {
                return nil
            }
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

    static func symbols(from symbols: [String]) -> [String] {
        normalized(symbols)
    }

    static func symbols(from text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",;\n\t ")
        let rawSymbols = text.components(separatedBy: separators)
        return normalized(rawSymbols)
    }

    private static func normalized(_ symbols: [String]) -> [String] {
        var seenSymbols = Set<String>()
        return symbols.compactMap { rawSymbol in
            let symbol = symbol(from: rawSymbol)
            guard !symbol.isEmpty, !seenSymbols.contains(symbol) else {
                return nil
            }

            seenSymbols.insert(symbol)
            return symbol
        }
    }
}
