import Foundation

struct AppNotice: Codable, Equatable, Identifiable, Sendable {
    enum Severity: String, Codable, Sendable {
        case info
        case warning
        case critical
    }

    enum Surface: String, Codable, Sendable {
        case login
        case home
        case markets
        case asset
        case global
    }

    enum Audience: Codable, Equatable, Sendable {
        case everyone
        case members
        case guests
        case broker(BrokerProvider)
        case unsupported
    }

    struct Copy: Codable, Equatable, Sendable {
        let english: String
        let chinese: String

        func text(locale: Locale) -> String {
            let prefersChinese = locale.language.languageCode?.identifier == "zh"
            let (preferred, fallback) = prefersChinese ? (chinese, english) : (english, chinese)
            return preferred.isEmpty ? fallback : preferred
        }
    }

    enum Link: Equatable {
        case app(URL)
        case web(URL)
    }

    let id: String
    let severity: Severity
    let title: Copy
    let body: Copy
    let linkTitle: Copy
    let linkAddress: String
    let isDismissible: Bool
    let revision: Int
    let publishedAt: Date?
    let endsAt: Date?
    let surfaces: [Surface]
    let symbols: [String]
    let audience: Audience

    var dismissalID: String { "\(id):\(revision)" }

    func hasEnded(at date: Date) -> Bool {
        endsAt.map { $0 <= date } ?? false
    }

    func isAddressed(to session: VicuSession?) -> Bool {
        let isMember = session?.ready == true
        switch audience {
        case .everyone:
            return true
        case .members:
            return isMember
        case .guests:
            return !isMember
        case .broker(let provider):
            return isMember && session?.identities.contains { $0.oauthConnected && $0.brokerProvider == provider } == true
        case .unsupported:
            return false
        }
    }

    func link(locale: Locale, opensAppPages: Bool) -> Link? {
        guard !linkAddress.isEmpty, !linkTitle.text(locale: locale).isEmpty else { return nil }
        guard !linkAddress.contains("\\"),
              !linkAddress.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
              }) else { return nil }
        let isPath = linkAddress.hasPrefix("/") && !linkAddress.hasPrefix("//")
        let address = isPath ? "https://\(VicuDeepLink.webHost)\(linkAddress)" : linkAddress
        guard let url = URL(string: address), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, (0...65535).contains(url.port ?? 443) else { return nil }
        switch url.scheme?.lowercased() {
        case "https":
            if opensAppPages, url.port == nil || url.port == 443,
               case .theme = VicuDeepLink.destination(for: url) {
                return .app(url)
            }
            return .web(isPath ? Self.localizedPage(url, locale: locale) : url)
        case VicuDeepLink.scheme:
            guard opensAppPages, url.port == nil, url.fragment == nil,
                  let destination = VicuDeepLink.destination(for: url) else { return nil }
            switch destination {
            case .theme:
                guard url.query == nil else { return nil }
            case .orderDetail(let id, let symbol, let armsCancellation):
                guard !armsCancellation,
                      id.wholeMatch(of: /[A-Za-z0-9_-]{1,128}/) != nil,
                      url.query == nil || (symbol != nil && url.query?.wholeMatch(of: /symbol=[A-Za-z0-9.]{1,24}/) != nil)
                else { return nil }
            }
            return .app(url)
        default:
            return nil
        }
    }

    private static let localizedPages: Set<String> = [
        "", "brand", "changelog", "early-access", "feedback", "markets", "notices", "privacy", "support", "terms", "themes"
    ]

    private static func localizedPage(_ url: URL, locale: Locale) -> URL {
        let page = url.pathComponents.dropFirst().first ?? ""
        guard locale.language.languageCode?.identifier == "zh",
              localizedPages.contains(page),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        parts.percentEncodedPath = "/zh" + parts.percentEncodedPath
        return parts.url ?? url
    }
}

struct AppNoticeFeed: Codable, Sendable {
    let serverTime: Date?
    let notices: [AppNotice]
    let nextStartsAt: Date?
}
