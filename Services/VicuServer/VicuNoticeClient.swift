import Foundation

protocol VicuNoticeServicing: Sendable {
    func fetchActiveNotices(for scope: NoticeScope) async throws -> AppNoticeFeed
}

struct VicuNoticeClient: VicuNoticeServicing {
    let connect: VicuConnectTransport
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    func fetchActiveNotices(for scope: NoticeScope) async throws -> AppNoticeFeed {
        let generation = await connect.sessionCoordinator.currentGeneration()
        if scope.isUnlocked {
            guard let session = await connect.sessionCoordinator.currentSession(),
                  session.userID == scope.userID, session.ready == scope.isMember else {
                throw CancellationError()
            }
        }
        let response: ListActiveNoticesResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Notices.listActive,
            body: ListActiveNoticesRequestDTO(channel: "NOTICE_CHANNEL_APP", appVersion: Self.version, supportsAppSurfaces: true),
            auth: scope.isUnlocked ? .requiredAppSession : .publicUnsigned,
            retryPolicy: .onStaleConnection
        )
        if scope.isUnlocked, generation != (await connect.sessionCoordinator.currentGeneration()) {
            throw CancellationError()
        }
        return AppNoticeFeed(
            serverTime: VicuProtoJSON.parseTimestamp(response.serverTime),
            notices: (response.notices ?? []).compactMap { $0.toDomain() },
            nextStartsAt: VicuProtoJSON.parseTimestamp(response.nextStartsAt)
        )
    }
}

private struct ListActiveNoticesRequestDTO: Encodable, Sendable {
    let channel: String
    let appVersion: String
    let supportsAppSurfaces: Bool
}

private struct ListActiveNoticesResponseDTO: Decodable, Sendable {
    let notices: [NoticeDTO]?
    let serverTime: String?
    let nextStartsAt: String?
}

private struct NoticeDTO: Decodable, Sendable {
    struct Copy: Decodable, Sendable {
        let en: String?
        let zh: String?

        var domain: AppNotice.Copy {
            AppNotice.Copy(english: en ?? "", chinese: zh ?? "")
        }
    }

    let id: String?
    let severity: String?
    let title: Copy?
    let body: Copy?
    let ctaLabel: Copy?
    let ctaUrl: String?
    let dismissible: Bool?
    let revision: Int?
    let publishedAt: String?
    let endsAt: String?
    let appSurfaces: [String]?
    let appSymbols: [String]?
    let appAudience: String?

    func toDomain() -> AppNotice? {
        guard let id = VicuProtoJSON.nonEmptyString(id), let title else { return nil }
        let end = VicuProtoJSON.parseTimestamp(endsAt)
        guard endsAt == nil || end != nil else { return nil }
        let empty = AppNotice.Copy(english: "", chinese: "")
        return AppNotice(
            id: id,
            severity: domainSeverity,
            title: title.domain,
            body: body?.domain ?? empty,
            linkTitle: ctaLabel?.domain ?? empty,
            linkAddress: ctaUrl ?? "",
            isDismissible: dismissible ?? false,
            revision: revision ?? 0,
            publishedAt: VicuProtoJSON.parseTimestamp(publishedAt),
            endsAt: end,
            surfaces: (appSurfaces ?? []).compactMap(Self.domainSurface),
            symbols: appSymbols ?? [],
            audience: domainAudience
        )
    }

    private var domainSeverity: AppNotice.Severity {
        switch severity {
        case "NOTICE_SEVERITY_CRITICAL": .critical
        case "NOTICE_SEVERITY_WARNING": .warning
        default: .info
        }
    }

    private var domainAudience: AppNotice.Audience {
        switch appAudience {
        case nil, "NOTICE_APP_AUDIENCE_UNSPECIFIED", "NOTICE_APP_AUDIENCE_ALL": .everyone
        case "NOTICE_APP_AUDIENCE_AUTHENTICATED": .members
        case "NOTICE_APP_AUDIENCE_GUEST": .guests
        case "NOTICE_APP_AUDIENCE_BROKER_ALPACA": .broker(.alpaca)
        case "NOTICE_APP_AUDIENCE_BROKER_LONGBRIDGE": .broker(.longbridge)
        case "NOTICE_APP_AUDIENCE_BROKER_WEBULL": .broker(.webull)
        default: .unsupported
        }
    }

    private static func domainSurface(_ raw: String) -> AppNotice.Surface? {
        switch raw {
        case "NOTICE_APP_SURFACE_LOGIN": .login
        case "NOTICE_APP_SURFACE_HOME": .home
        case "NOTICE_APP_SURFACE_MARKETS": .markets
        case "NOTICE_APP_SURFACE_ASSET": .asset
        case "NOTICE_APP_SURFACE_GLOBAL": .global
        default: nil
        }
    }
}
