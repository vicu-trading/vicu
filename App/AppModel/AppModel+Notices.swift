import Foundation

struct NoticeScope: Codable, Hashable, Sendable {
    let userID: String?
    let isMember: Bool
    let isUnlocked: Bool

    var dismissalKey: AppConfigurationKey<[String]> {
        AppConfigurationKey(
            namespace: "notices",
            name: APIPaths.VicuServer.endpointScoped("dismissed.\(userID ?? "anonymous").\(isMember)"),
            defaultValue: []
        )
    }
}

extension AppModel {
    var noticeScope: NoticeScope? {
        guard isCredentialBootstrapComplete, credentialGateState != .disabled else { return nil }
        return NoticeScope(
            userID: vicuSession?.userID,
            isMember: vicuSession?.ready == true,
            isUnlocked: credentialGateState == .unlocked
        )
    }

    var notices: [AppNotice] {
        noticeStore.notices.filter { $0.isAddressed(to: vicuSession) }
    }

    var homeNotice: AppNotice? {
        noticeStore.notices.first {
            $0.surfaces.contains(.home) && !noticeStore.isDismissed($0) && $0.isAddressed(to: vicuSession)
        }
    }

    func notice(on surface: AppNotice.Surface) -> AppNotice? {
        noticeStore.notices.first { $0.surfaces.contains(surface) && $0.isAddressed(to: vicuSession) }
    }

    func assetNotice(for symbol: String) -> AppNotice? {
        let symbol = symbol.uppercased()
        return noticeStore.notices.first {
            $0.surfaces.contains(.asset) && $0.symbols.contains(symbol) && $0.isAddressed(to: vicuSession)
        }
    }

    func loadNotices() async throws {
        guard let noticeScope else { return }
        try await noticeStore.load(for: noticeScope)
    }

    func followNotices() async {
        guard let scope = noticeScope, !Task.isCancelled else { return }
        noticeStore.resume(scope)
        try? await noticeStore.load(for: scope)
        guard scope.isUnlocked, !Task.isCancelled, scope == noticeScope else { return }
        await LiveResource(topic: .notices, realtime: services.realtime).keepCurrent {
            try await noticeStore.load(for: scope)
        }
    }
}
