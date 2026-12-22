import Foundation

enum VicuDeepLink {
    enum Destination: Equatable, Sendable {
        case orderDetail(orderID: String, symbol: String?, armsCancellation: Bool)
        case theme(slug: String)
    }

    static let scheme = "vicu"
    static let webHost = "vicu.trading"

    static func order(orderID: String, symbol: String? = nil, armsCancellation: Bool = false) -> URL? {
        guard var components = URLComponents(string: "\(scheme)://order/\(orderID)") else {
            return nil
        }

        var queryItems: [URLQueryItem] = []
        if let symbol, !symbol.isEmpty {
            queryItems.append(URLQueryItem(name: "symbol", value: symbol))
        }
        if armsCancellation {
            queryItems.append(URLQueryItem(name: "action", value: "cancel"))
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }

        return components.url
    }

    static func theme(slug: String) -> URL? {
        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else {
            return nil
        }
        return URL(string: "\(scheme)://themes/\(normalized)")
    }

    static func webThemeURL(slug: String, locale: Locale) -> URL? {
        let normalized = normalizedThemeSlug(slug)
        guard !normalized.isEmpty else {
            return nil
        }
        let isChinese = locale.identifier.lowercased().hasPrefix("zh")
        let path = isChinese ? "/zh/themes/\(normalized)" : "/themes/\(normalized)"
        return URL(string: "https://\(webHost)\(path)")
    }

    static func webHomeURL(locale: Locale) -> URL? {
        let isChinese = locale.identifier.lowercased().hasPrefix("zh")
        return URL(string: isChinese ? "https://\(webHost)/zh/" : "https://\(webHost)/")
    }

    static func destination(for url: URL) -> Destination? {
        let urlScheme = url.scheme?.lowercased()
        if urlScheme == scheme {
            let host = url.host?.lowercased()
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let queryItems = components?.queryItems ?? []
            let path = url.pathComponents
                .dropFirst()
                .joined(separator: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

            if host == "themes" || host == "theme" {
                let normalized = normalizedThemeSlug(path)
                return normalized.isEmpty ? nil : .theme(slug: normalized)
            }

            guard host == "order", !path.isEmpty else {
                return nil
            }

            let symbol = queryItems.first { $0.name == "symbol" }?.value
            let armsCancellation = queryItems.contains { $0.name == "action" && $0.value?.lowercased() == "cancel" }

            return .orderDetail(orderID: path, symbol: symbol, armsCancellation: armsCancellation)
        }

        if urlScheme == "https" || urlScheme == "http" {
            guard let host = url.host?.lowercased(),
                  host == webHost || host == "www.\(webHost)" else {
                return nil
            }
            let segments = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
            if segments.count == 2, segments[0].lowercased() == "themes" {
                let normalized = normalizedThemeSlug(segments[1])
                return normalized.isEmpty ? nil : .theme(slug: normalized)
            }
            if segments.count == 3, segments[0].lowercased() == "zh", segments[1].lowercased() == "themes" {
                let normalized = normalizedThemeSlug(segments[2])
                return normalized.isEmpty ? nil : .theme(slug: normalized)
            }
        }

        return nil
    }

    private static func normalizedThemeSlug(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return "" }
        let valid = trimmed.allSatisfy { ch in
            ch.isASCII && (ch.isLowercase || ch.isNumber || ch == "-")
        }
        guard valid, !trimmed.hasPrefix("-"), !trimmed.hasSuffix("-"), !trimmed.contains("--") else {
            return ""
        }
        return trimmed
    }
}
