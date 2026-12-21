#if DEBUG
import Foundation
import os

struct DevEndpoint: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var apiURL: URL
    var loginURL: URL?
    var isBuiltIn: Bool = false

    var effectiveLoginURL: URL { loginURL ?? apiURL }
    var isProduction: Bool {
        apiURL.host()?.lowercased() == APIPaths.VicuServer.defaultBaseURL.host()?.lowercased()
    }
    var hostDisplay: String { Self.display(apiURL) }
    var loginHostDisplay: String { Self.display(effectiveLoginURL) }

    static func display(_ url: URL) -> String {
        guard let host = url.host(), !host.isEmpty else { return url.absoluteString }
        let scheme = url.scheme?.lowercased()
        var result = scheme == "http" ? "http://\(host)" : host
        if let port = url.port { result += ":\(port)" }
        let path = url.path()
        if !path.isEmpty, path != "/" {
            result += path.hasSuffix("/") ? String(path.dropLast()) : path
        }
        return result
    }

    static func parse(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: withScheme),
              let rawScheme = components.scheme?.lowercased(),
              ["http", "https"].contains(rawScheme),
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil
        else { return nil }
        components.scheme = rawScheme
        components.host = rawHost
        if components.path == "/" {
            components.path = ""
        } else if components.path.hasSuffix("/") {
            components.path = String(components.path.dropLast())
        }
        return components.url
    }
}

struct DevHeaderRule: Codable, Identifiable, Hashable, Sendable {
    enum Action: String, Codable, CaseIterable, Sendable {
        case set
        case remove
    }

    var id = UUID()
    var isEnabled = true
    var action: Action = .set
    var name: String = ""
    var value: String = ""
    var pathContains: String = ""

    static func isLocked(_ name: String) -> Bool {
        let lowered = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered == "authorization" || lowered.hasPrefix("vicu-")
    }

    static func isValidHeaderName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            guard scalar.isASCII else { return false }
            let v = scalar.value
            if (0x30...0x39).contains(v) || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) {
                return true
            }
            switch scalar {
            case "!", "#", "$", "%", "&", "'", "*", "+", "-", ".", "^", "_", "`", "|", "~":
                return true
            default:
                return false
            }
        }
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedPath: String { pathContains.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isValidName: Bool { Self.isValidHeaderName(trimmedName) }
    var isEffective: Bool { isEnabled && isValidName && !Self.isLocked(trimmedName) }

    func matches(_ url: URL?) -> Bool {
        guard isEffective else { return false }
        guard !trimmedPath.isEmpty else { return true }
        return url?.path().contains(trimmedPath) ?? false
    }
}

enum DevToolkitRuntime {
    static var isRunningUnitTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCInjectBundleInto"] != nil
    }
}

enum DevToolkitDefaults {
    static let customEndpoints = "devToolkit.customEndpoints"
    static let activeEndpoint = "devToolkit.activeEndpoint"
    static let headerRules = "devToolkit.headerRules"
    static let lastLoginEmail = "devToolkit.lastLoginEmail"

    static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}

enum DevEndpointRegistry {
    static let defaultID = "default"
    static let productionID = "production"
    static let envID = "env"

    static var envOverrideURL: URL? {
        guard let raw = ProcessInfo.processInfo.environment["VICU_SERVER_URL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else { return nil }
        return URL(string: raw)
    }

    static var bundledAPIURL: URL {
        plistURL("VicuServerBaseURL") ?? APIPaths.VicuServer.defaultBaseURL
    }

    static var builtIns: [DevEndpoint] {
        let bundled = DevEndpoint(
            id: defaultID,
            name: "默认",
            apiURL: bundledAPIURL,
            loginURL: plistURL("VicuDevLoginBaseURL"),
            isBuiltIn: true
        )
        guard !bundled.isProduction else { return [bundled] }
        let production = DevEndpoint(
            id: productionID,
            name: "生产",
            apiURL: APIPaths.VicuServer.defaultBaseURL,
            isBuiltIn: true
        )
        return [bundled, production]
    }

    static var customs: [DevEndpoint] {
        DevToolkitDefaults.load([DevEndpoint].self, DevToolkitDefaults.customEndpoints) ?? []
    }

    static var all: [DevEndpoint] { builtIns + customs }

    static var active: DevEndpoint {
        if DevToolkitRuntime.isRunningUnitTests {
            return builtIns[0]
        }
        if let envURL = envOverrideURL {
            return DevEndpoint(
                id: envID,
                name: "环境变量",
                apiURL: envURL,
                loginURL: plistURL("VicuDevLoginBaseURL"),
                isBuiltIn: true
            )
        }
        let id = UserDefaults.standard.string(forKey: DevToolkitDefaults.activeEndpoint) ?? defaultID
        return all.first { $0.id == id } ?? builtIns[0]
    }

    static let launchEndpoint: DevEndpoint = active

    static var launchOverrideURL: URL? {
        let endpoint = launchEndpoint
        guard endpoint.id != defaultID, endpoint.id != envID else { return nil }
        return endpoint.apiURL
    }

    private static func plistURL(_ key: String) -> URL? {
        guard let raw = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else { return nil }
        return URL(string: raw)
    }
}

enum DevHeaderRules {
    private struct State: Sendable {
        var isEnabled: Bool
        var rules: [DevHeaderRule]
    }

    private static let state = OSAllocatedUnfairLock<State>(
        initialState: {
            guard !DevToolkitRuntime.isRunningUnitTests else {
                return State(isEnabled: false, rules: [])
            }
            return State(
                isEnabled: UserDefaults.standard.bool(forKey: DevToolkitKeys.enabled),
                rules: DevToolkitDefaults.load([DevHeaderRule].self, DevToolkitDefaults.headerRules) ?? []
            )
        }()
    )

    static func update(isEnabled: Bool, rules: [DevHeaderRule]) {
        state.withLock {
            $0.isEnabled = isEnabled
            $0.rules = rules
        }
    }

    static func apply(to request: URLRequest) -> URLRequest {
        let snapshot = state.withLock { $0 }
        guard snapshot.isEnabled, !snapshot.rules.isEmpty else { return request }
        var request = request
        for rule in snapshot.rules where rule.matches(request.url) {
            switch rule.action {
            case .set:
                request.setValue(rule.value, forHTTPHeaderField: rule.trimmedName)
            case .remove:
                request.setValue(nil, forHTTPHeaderField: rule.trimmedName)
            }
        }
        return request
    }
}
#endif
