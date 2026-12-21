import UIKit

enum AppDiagnostics {
    @MainActor
    static func register(app: AppModel) {
        let center = DiagnosticsCenter.shared
        center.register(id: "app", title: "应用", order: DiagnosticsOrder.app, replacingExisting: true) {
            [
                DiagnosticItem("版本", AppVersionInfo.formattedVersion),
                DiagnosticItem("接入点", APIPaths.VicuServer.resolvedEndpointDisplay),
                DiagnosticItem("系统", "iOS \(UIDevice.current.systemVersion)"),
                DiagnosticItem("设备", deviceModel),
                DiagnosticItem("语言", Locale.preferredLanguages.first ?? ""),
            ]
        }
        center.register(id: "account", title: "账号", order: DiagnosticsOrder.account, replacingExisting: true) { [weak app] in
            guard let session = app?.vicuSession else {
                return [DiagnosticItem("用户 ID", "未登录")]
            }
            return [
                DiagnosticItem("用户 ID", session.userID),
                DiagnosticItem("用户名", session.profile.username ?? ""),
                DiagnosticItem("账号类型", accountType(session)),
                DiagnosticItem("会员", session.tier.rawValue),
            ]
        }
        center.register(id: "brokerage", title: "券商", order: DiagnosticsOrder.brokerage, replacingExisting: true) { [weak app] in
            guard let app, let session = app.vicuSession else { return [] }
            let connections = session.connections.map { identity in
                let provider = identity.brokerProvider?.rawValue ?? ""
                let environment = identity.tradeEnvironment?.rawValue ?? ""
                let state = identity.oauthConnected ? "已授权" : "未授权"
                return [provider, environment, state].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            return [
                DiagnosticItem("交易环境", app.environment.rawValue),
                DiagnosticItem("连接", connections.isEmpty ? "无" : connections.joined(separator: "；")),
            ]
        }
    }

    private static func accountType(_ session: VicuSession) -> String {
        if session.isGuest { return "访客" }
        switch session.profile.status {
        case .active: return "注册用户"
        case .pendingActivation: return "注册用户（待激活）"
        case .disabled: return "注册用户（已停用）"
        }
    }

    private static let deviceModel: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()
}
