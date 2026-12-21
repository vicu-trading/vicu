import Foundation

struct EmailSuggestions {
    struct Provider {
        let name: String
        let domain: String
    }

    let shortcuts: [Provider]
    let matches: [String]
    let completion: String
    let correction: String?

    private static let providers = [
        Provider(name: "QQ", domain: "qq.com"),
        Provider(name: "163", domain: "163.com"),
        Provider(name: "Gmail", domain: "gmail.com"),
        Provider(name: "iCloud", domain: "icloud.com"),
        Provider(name: "Outlook", domain: "outlook.com"),
        Provider(name: "126", domain: "126.com"),
        Provider(name: "Foxmail", domain: "foxmail.com"),
        Provider(name: "Hotmail", domain: "hotmail.com"),
        Provider(name: "Yahoo", domain: "yahoo.com")
    ]
    private static let internationalOrder = [2, 3, 4, 8, 7, 0, 1, 5, 6]
    private static let legitimateLookalikes: Set<String> = ["mail.com", "ymail.com", "email.com"]

    init(_ rawAddress: String, prefersChineseProviders: Bool) {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTrailingWhitespace = rawAddress.last?.isWhitespace == true
        let providers = prefersChineseProviders ? Self.providers : Self.internationalOrder.map { Self.providers[$0] }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        let hasLocalPart = parts.first?.isEmpty == false && !trimmed.contains(where: \.isWhitespace)

        guard hasLocalPart, parts.count == 2 else {
            shortcuts = hasLocalPart && parts.count == 1 ? Array(providers.prefix(4)) : []
            matches = []
            completion = ""
            correction = nil
            return
        }

        shortcuts = []
        let domain = parts[1].lowercased()
        let domains = providers.map(\.domain)
        let candidates = domains.contains(domain) ? [] : domains.filter { $0.hasPrefix(domain) }
        matches = Array(candidates.prefix(3))
        if domain.isEmpty || hasTrailingWhitespace {
            completion = ""
        } else {
            completion = String(candidates.first?.dropFirst(domain.count) ?? "")
        }
        if candidates.isEmpty, !domains.contains(domain), !Self.legitimateLookalikes.contains(domain) {
            correction = domains.first { Self.isLikelyTypo(domain, for: $0) }
        } else {
            correction = nil
        }
    }

    static func replacingDomain(of address: String, with domain: String) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(trimmed.prefix { $0 != "@" })@\(domain)"
    }

    static func isValidAddress(_ rawAddress: String) -> Bool {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2,
              !parts[0].isEmpty,
              !trimmed.contains(where: \.isWhitespace) else {
            return false
        }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    private static func isLikelyTypo(_ typed: String, for expected: String) -> Bool {
        guard typed != expected,
              let dotIndex = expected.firstIndex(of: ".") else {
            return false
        }
        let expectedHost = expected[..<dotIndex]
        let expectedTLD = expected[expected.index(after: dotIndex)...]
        if typed == "\(expectedHost)\(expectedTLD)" {
            return true
        }
        guard typed.contains(".") else { return false }
        if expectedHost.count < 4 {
            guard let typedDot = typed.firstIndex(of: ".") else { return false }
            let typedHost = typed[..<typedDot]
            let typedTLD = typed[typed.index(after: typedDot)...]
            if typedHost == expectedHost {
                return isOneTypoAway(Array(typedTLD), Array(expectedTLD))
            }
            if typedTLD == expectedTLD,
               expectedHost.count == 2,
               let repeated = expectedHost.first,
               expectedHost.allSatisfy({ $0 == repeated }),
               typedHost.count == 3,
               typedHost.allSatisfy({ $0 == repeated }) {
                return true
            }
            return false
        }
        return isOneTypoAway(Array(typed), Array(expected))
    }

    private static func isOneTypoAway(_ typed: [Character], _ expected: [Character]) -> Bool {
        guard typed != expected, abs(typed.count - expected.count) <= 1 else { return false }
        let start = zip(typed, expected).prefix { $0 == $1 }.count
        let typedRest = typed.dropFirst(start)
        let expectedRest = expected.dropFirst(start)
        if typedRest.dropFirst() == expectedRest.dropFirst()
            || typedRest.dropFirst() == expectedRest
            || typedRest == expectedRest.dropFirst() {
            return true
        }
        return typedRest.count >= 2 && expectedRest.count >= 2
            && typedRest.prefix(2).reversed() == Array(expectedRest.prefix(2))
            && typedRest.dropFirst(2) == expectedRest.dropFirst(2)
    }
}
