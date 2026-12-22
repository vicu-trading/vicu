import Foundation
import UIKit

enum PushEnvironment: Sendable {
    case sandbox
    case production

    static let current = resolve(
        provisioningProfile: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }
    )

    static func resolve(provisioningProfile: Data?) -> PushEnvironment {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        return environment(inProvisioningProfile: provisioningProfile)
        #endif
    }

    static func environment(inProvisioningProfile profile: Data?) -> PushEnvironment {
        guard let profile,
              let text = String(data: profile, encoding: .isoLatin1),
              let key = text.range(of: "<key>aps-environment</key>"),
              let open = text.range(of: "<string>", range: key.upperBound..<text.endIndex),
              let close = text.range(of: "</string>", range: open.upperBound..<text.endIndex) else {
            return .production
        }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines) == "development" ? .sandbox : .production
    }
}

struct PushDevice: Equatable, Sendable {
    let token: String
    let environment: PushEnvironment
    let locale: String
    let timeZone: String
    let appVersion: String
}

@MainActor
protocol PushRegistering: AnyObject, Sendable {
    var tokenHandler: ((String) -> Void)? { get set }
    func register()
    func unregister()
}

@MainActor
final class ApplicationPushRegistrar: PushRegistering {
    static let shared = ApplicationPushRegistrar()

    var tokenHandler: ((String) -> Void)? {
        didSet {
            if let tokenHandler, let lastToken {
                tokenHandler(lastToken)
            }
        }
    }
    private var lastToken: String?

    func register() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func unregister() {
        lastToken = nil
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    func didReceive(deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        lastToken = token
        tokenHandler?(token)
    }
}

@MainActor
final class NoopPushRegistrar: PushRegistering {
    var tokenHandler: ((String) -> Void)?

    nonisolated init() {}

    func register() {}
    func unregister() {}
}
