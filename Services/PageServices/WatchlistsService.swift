import Foundation

struct UserWatchlist: Codable, Identifiable, Hashable, Sendable {
    static let localID = "local"
    static let maximumNameLength = 64

    let id: String
    var name: String
    var isDefault: Bool
    var symbols: [String]

    func displayName(locale: Locale) -> String {
        name.isEmpty ? L10n.Watchlists.defaultName(locale: locale) : name
    }

    func contains(_ symbol: String) -> Bool {
        symbols.contains(WatchlistSymbolParser.listSymbol(from: symbol))
    }
}

struct WatchlistGroup: Encodable, Equatable, Sendable {
    let name: String
    let symbols: [String]
}

struct WatchlistsSnapshot: Sendable {
    let watchlists: [UserWatchlist]
    let pendingImportIdentityIDs: [String]
}

struct WatchlistsMergeResult: Sendable {
    let watchlists: [UserWatchlist]
    let createdWatchlists: Int
    let addedSymbols: Int
    let skippedSymbols: Int
}

protocol WatchlistsServicing: Sendable {
    func listWatchlists() async throws -> WatchlistsSnapshot
    func createWatchlist(name: String, symbols: [String]) async throws -> UserWatchlist
    func renameWatchlist(id: String, name: String) async throws -> UserWatchlist
    func updateWatchlist(id: String, name: String?, baseSymbols: [String], symbols: [String]) async throws -> UserWatchlist
    func deleteWatchlist(id: String) async throws
    func addSymbols(_ symbols: [String], toWatchlist id: String) async throws -> UserWatchlist
    func removeSymbols(_ symbols: [String], fromWatchlist id: String) async throws -> UserWatchlist
    func reorderSymbols(_ symbols: [String], inWatchlist id: String) async throws -> UserWatchlist
    func mergeWatchlists(_ groups: [WatchlistGroup]) async throws -> WatchlistsMergeResult
    func importBrokerWatchlists(identityID: String, automatic: Bool) async throws -> WatchlistsMergeResult
}

enum WatchlistServiceError: LocalizedError, Equatable, Sendable {
    case nameTaken
    case limitReached
    case permissionRequired(provider: String)

    func errorDescription(locale: Locale) -> String {
        switch self {
        case .nameTaken:
            L10n.Watchlists.nameTaken(locale: locale)
        case .limitReached:
            L10n.Watchlists.limitReached(locale: locale)
        case .permissionRequired(let provider):
            L10n.Watchlists.permissionRequired(provider: provider, locale: locale)
        }
    }

    var errorDescription: String? {
        errorDescription(locale: AppLocale.current)
    }
}

struct WatchlistsService: WatchlistsServicing {
    private static let limitReachedReason = "WATCHLIST_LIMIT_REACHED"

    let connect: VicuConnectTransport

    func listWatchlists() async throws -> WatchlistsSnapshot {
        let response: ListResponseDTO = try await send(
            APIPaths.VicuServer.Watchlists.list,
            EmptyRequestDTO(),
            retryPolicy: .onStaleConnection
        )
        return WatchlistsSnapshot(
            watchlists: (response.watchlists ?? []).map(\.domain),
            pendingImportIdentityIDs: (response.pendingImports ?? []).compactMap(\.identityId)
        )
    }

    func createWatchlist(name: String, symbols: [String]) async throws -> UserWatchlist {
        try await sendForWatchlist(
            APIPaths.VicuServer.Watchlists.create,
            CreateRequestDTO(name: name, symbols: symbols)
        )
    }

    func renameWatchlist(id: String, name: String) async throws -> UserWatchlist {
        try await sendForWatchlist(
            APIPaths.VicuServer.Watchlists.rename,
            RenameRequestDTO(watchlistId: id, name: name),
            retryPolicy: .onStaleConnection
        )
    }

    func updateWatchlist(id: String, name: String?, baseSymbols: [String], symbols: [String]) async throws -> UserWatchlist {
        try await sendForWatchlist(
            APIPaths.VicuServer.Watchlists.update,
            UpdateRequestDTO(watchlistId: id, name: name, baseSymbols: baseSymbols, symbols: symbols)
        )
    }

    func deleteWatchlist(id: String) async throws {
        let _: EmptyResponseDTO = try await send(
            APIPaths.VicuServer.Watchlists.delete,
            DeleteRequestDTO(watchlistId: id)
        )
    }

    func addSymbols(_ symbols: [String], toWatchlist id: String) async throws -> UserWatchlist {
        try await sendForWatchlist(
            APIPaths.VicuServer.Watchlists.addSymbols,
            SymbolsRequestDTO(watchlistId: id, symbols: symbols),
            retryPolicy: .onStaleConnection
        )
    }

    func removeSymbols(_ symbols: [String], fromWatchlist id: String) async throws -> UserWatchlist {
        try await sendForWatchlist(
            APIPaths.VicuServer.Watchlists.removeSymbols,
            SymbolsRequestDTO(watchlistId: id, symbols: symbols),
            retryPolicy: .onStaleConnection
        )
    }

    func reorderSymbols(_ symbols: [String], inWatchlist id: String) async throws -> UserWatchlist {
        try await sendForWatchlist(
            APIPaths.VicuServer.Watchlists.reorderSymbols,
            SymbolsRequestDTO(watchlistId: id, symbols: symbols),
            retryPolicy: .onStaleConnection
        )
    }

    func mergeWatchlists(_ groups: [WatchlistGroup]) async throws -> WatchlistsMergeResult {
        let response: MergeResponseDTO = try await send(
            APIPaths.VicuServer.Watchlists.merge,
            MergeRequestDTO(groups: groups),
            retryPolicy: .onStaleConnection
        )
        return response.domain
    }

    func importBrokerWatchlists(identityID: String, automatic: Bool) async throws -> WatchlistsMergeResult {
        let response: MergeResponseDTO = try await send(
            APIPaths.VicuServer.Watchlists.importBroker,
            ImportRequestDTO(identityId: identityID, automatic: automatic)
        )
        return response.domain
    }

    private func sendForWatchlist<Request: Encodable & Sendable>(
        _ path: String,
        _ body: Request,
        retryPolicy: VicuConnectTransport.RetryPolicy = .never
    ) async throws -> UserWatchlist {
        let response: WatchlistResponseDTO = try await send(path, body, retryPolicy: retryPolicy)
        guard let watchlist = response.watchlist else {
            throw APIClientError.invalidResponse
        }
        return watchlist.domain
    }

    private func send<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        _ path: String,
        _ body: Request,
        retryPolicy: VicuConnectTransport.RetryPolicy = .never
    ) async throws -> Response {
        do {
            return try await connect.post(
                path: path,
                body: body,
                auth: .requiredAppSession,
                retryPolicy: retryPolicy
            )
        } catch VicuServerError.connectError(_, "already_exists", _, _, _) {
            throw WatchlistServiceError.nameTaken
        } catch VicuServerError.connectError(_, _, _, Self.limitReachedReason, _) {
            throw WatchlistServiceError.limitReached
        } catch let error as VicuServerError {
            if case .connectError(_, _, _, "BROKER_REJECTED", let metadata) = error,
               metadata["missing_scope"] == "watchlist" {
                throw WatchlistServiceError.permissionRequired(provider: metadata["provider"] ?? "")
            }
            throw error
        }
    }
}

private struct EmptyRequestDTO: Encodable, Sendable {}

private struct EmptyResponseDTO: Decodable, Sendable {}

private struct CreateRequestDTO: Encodable, Sendable {
    let name: String
    let symbols: [String]
}

private struct RenameRequestDTO: Encodable, Sendable {
    let watchlistId: String
    let name: String
}

private struct UpdateRequestDTO: Encodable, Sendable {
    let watchlistId: String
    let name: String?
    let baseSymbols: [String]
    let symbols: [String]
}

private struct DeleteRequestDTO: Encodable, Sendable {
    let watchlistId: String
}

private struct SymbolsRequestDTO: Encodable, Sendable {
    let watchlistId: String
    let symbols: [String]
}

private struct MergeRequestDTO: Encodable, Sendable {
    let groups: [WatchlistGroup]
}

private struct ImportRequestDTO: Encodable, Sendable {
    let identityId: String
    let automatic: Bool
}

private struct UserWatchlistDTO: Decodable, Sendable {
    let id: String
    let name: String?
    let isDefault: Bool?
    let symbols: [String]?

    var domain: UserWatchlist {
        UserWatchlist(id: id, name: name ?? "", isDefault: isDefault ?? false, symbols: symbols ?? [])
    }
}

private struct ListResponseDTO: Decodable, Sendable {
    struct PendingImport: Decodable, Sendable {
        let identityId: String?
    }

    let watchlists: [UserWatchlistDTO]?
    let pendingImports: [PendingImport]?
}

private struct WatchlistResponseDTO: Decodable, Sendable {
    let watchlist: UserWatchlistDTO?
}

private struct MergeResponseDTO: Decodable, Sendable {
    struct Summary: Decodable, Sendable {
        let createdWatchlists: Int?
        let addedSymbols: Int?
        let skippedSymbols: Int?
    }

    let watchlists: [UserWatchlistDTO]?
    let summary: Summary?

    var domain: WatchlistsMergeResult {
        WatchlistsMergeResult(
            watchlists: (watchlists ?? []).map(\.domain),
            createdWatchlists: summary?.createdWatchlists ?? 0,
            addedSymbols: summary?.addedSymbols ?? 0,
            skippedSymbols: summary?.skippedSymbols ?? 0
        )
    }
}
