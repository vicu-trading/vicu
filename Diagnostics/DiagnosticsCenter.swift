import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

struct DiagnosticItem: Hashable, Sendable {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

struct DiagnosticSection: Identifiable, Sendable {
    let id: String
    let title: String
    let items: [DiagnosticItem]
}

struct DiagnosticErrorRecord: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let source: String
    let message: String
}

@MainActor
protocol DiagnosticsProviding: AnyObject {
    var diagnosticsID: String { get }
    var diagnosticsTitle: String { get }
    var diagnosticsOrder: Int { get }
    func diagnosticItems() -> [DiagnosticItem]
}

extension DiagnosticsProviding {
    var diagnosticsOrder: Int { DiagnosticsOrder.feature }
}

enum DiagnosticsOrder {
    static let app = 0
    static let account = 10
    static let brokerage = 20
    static let feature = 100
}

enum DiagnosticSanitizer {
    private static let maxErrorLength = 240
    private static let maxValueLength = 200

    private static let htmlTagPattern = #"<[^>]+>"#
    private static let whitespacePattern = #"\s+"#
    private static let jwtPattern = #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#
    private static let authSchemePattern = #"(?i)\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{6,}"#
    private static let secretKeyValuePattern = #"(?i)\b(access[_-]?token|refresh[_-]?token|id[_-]?token|token|secret|password|passwd|api[_-]?key|authorization|session[_-]?id|device[_-]?key|signature|client[_-]?secret|oauth[_-]?code|auth[_-]?code|authorization[_-]?code|oauth[_-]?state)\b(\s*[:=]\s*)(?:"[^"]*"|'[^']*'|[^\s,;&}\]]+)"#
    private static let urlPattern = #"(?i)\b(https?|wss?)://[^\s<>'"\)\]\}]+"#
    private static let emailPattern = #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#
    private static let uuidRegex = try? NSRegularExpression(
        pattern: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#
    )
    private static let longTokenRegex = try? NSRegularExpression(
        pattern: #"\b[A-Za-z0-9+/_=-]{32,}\b"#
    )
    private static let urlRegex = try? NSRegularExpression(pattern: urlPattern)

    static func sanitizeErrorMessage(_ raw: String) -> String {
        sanitize(raw, maxLength: maxErrorLength)
    }

    static func sanitizeDiagnosticValue(_ raw: String) -> String {
        sanitize(raw, maxLength: maxValueLength)
    }

    static func sanitizeInlineLabel(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: whitespacePattern, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sanitize(_ raw: String, maxLength: Int) -> String {
        var text = raw
            .replacingOccurrences(of: htmlTagPattern, with: " ", options: .regularExpression)
            .replacingOccurrences(of: whitespacePattern, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { return "" }

        text = text.replacingOccurrences(of: jwtPattern, with: "[REDACTED]", options: .regularExpression)
        text = text.replacingOccurrences(of: authSchemePattern, with: "$1 [REDACTED]", options: .regularExpression)
        text = text.replacingOccurrences(of: secretKeyValuePattern, with: "$1$2[REDACTED]", options: .regularExpression)
        text = redactURLs(in: text)
        text = text.replacingOccurrences(of: emailPattern, with: "[EMAIL]", options: .regularExpression)
        text = redactLongTokens(in: text)

        if text.count > maxLength {
            text = String(text.prefix(maxLength))
        }
        return text
    }

    private static func redactURLs(in text: String) -> String {
        guard let regex = urlRegex else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let matched = nsText.substring(with: match.range)
            let replacement: String
            if let components = URLComponents(string: matched),
               let scheme = components.scheme?.lowercased(),
               let host = components.host,
               !host.isEmpty {
                if let port = components.port {
                    replacement = "\(scheme)://\(host):\(port)"
                } else {
                    replacement = "\(scheme)://\(host)"
                }
            } else {
                replacement = "[URL]"
            }
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }

    private static func redactLongTokens(in text: String) -> String {
        guard let regex = longTokenRegex else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let token = nsText.substring(with: match.range)
            if isUUID(token) { continue }
            guard token.contains(where: \.isNumber), token.contains(where: \.isLetter) else { continue }
            result.replaceCharacters(in: match.range, with: "[REDACTED]")
        }
        return result as String
    }

    private static func isUUID(_ text: String) -> Bool {
        guard let regex = uuidRegex else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, range: range) != nil
    }
}

@MainActor
@Observable
final class DiagnosticsCenter {
    static let shared = DiagnosticsCenter()
    static let errorCapacity = 30

    private struct Registration {
        let title: String
        let order: Int
        let isAlive: @MainActor () -> Bool
        let collect: @MainActor () -> [DiagnosticItem]
    }

    @ObservationIgnored private var registrations: [String: Registration] = [:]
    private(set) var registrationRevision: UInt64 = 0
    private(set) var recentErrors: [DiagnosticErrorRecord] = []

    init() {}

    func register(
        id: String,
        title: String,
        order: Int = DiagnosticsOrder.feature,
        replacingExisting: Bool = false,
        collect: @escaping @MainActor () -> [DiagnosticItem]
    ) {
        let normalizedID = DiagnosticSanitizer.sanitizeInlineLabel(id)
        let normalizedTitle = DiagnosticSanitizer.sanitizeInlineLabel(title)
        guard !normalizedID.isEmpty, !normalizedTitle.isEmpty else {
            assertionFailure("Diagnostics registration requires non-empty id and title")
            return
        }
        if let existing = registrations[normalizedID], existing.isAlive(), !replacingExisting {
            assertionFailure("Duplicate diagnostics registration id: \(normalizedID)")
        }
        registrations[normalizedID] = Registration(
            title: normalizedTitle,
            order: order,
            isAlive: { true },
            collect: collect
        )
        registrationRevision &+= 1
    }

    func register(_ provider: some DiagnosticsProviding, replacingExisting: Bool = false) {
        let normalizedID = DiagnosticSanitizer.sanitizeInlineLabel(provider.diagnosticsID)
        let normalizedTitle = DiagnosticSanitizer.sanitizeInlineLabel(provider.diagnosticsTitle)
        guard !normalizedID.isEmpty, !normalizedTitle.isEmpty else {
            assertionFailure("Diagnostics provider requires non-empty id and title")
            return
        }
        if let existing = registrations[normalizedID], existing.isAlive(), !replacingExisting {
            assertionFailure("Duplicate diagnostics registration id: \(normalizedID)")
        }
        registrations[normalizedID] = Registration(
            title: normalizedTitle,
            order: provider.diagnosticsOrder,
            isAlive: { [weak provider] in provider != nil },
            collect: { [weak provider] in provider?.diagnosticItems() ?? [] }
        )
        registrationRevision &+= 1
    }

    func unregister(id: String) {
        let normalizedID = DiagnosticSanitizer.sanitizeInlineLabel(id)
        guard registrations.removeValue(forKey: normalizedID) != nil else { return }
        registrationRevision &+= 1
    }

    func recordError(_ error: Error, source: String) {
        recordError(message: Self.describe(error), source: source)
    }

    func recordError(message: String, source: String) {
        let sanitizedMessage = DiagnosticSanitizer.sanitizeErrorMessage(message)
        guard !sanitizedMessage.isEmpty else { return }
        let sanitizedSource = DiagnosticSanitizer.sanitizeInlineLabel(source)
        let normalizedSource = sanitizedSource.isEmpty ? "app" : sanitizedSource
        recentErrors.insert(DiagnosticErrorRecord(date: Date(), source: normalizedSource, message: sanitizedMessage), at: 0)
        if recentErrors.count > Self.errorCapacity {
            recentErrors.removeLast(recentErrors.count - Self.errorCapacity)
        }
    }

    func clearErrors() {
        recentErrors.removeAll()
    }

    func sections() -> [DiagnosticSection] {
        _ = registrationRevision
        let deadIDs = registrations.compactMap { $0.value.isAlive() ? nil : $0.key }
        for id in deadIDs {
            registrations.removeValue(forKey: id)
        }
        return registrations
            .sorted { ($0.value.order, $0.key) < ($1.value.order, $1.key) }
            .compactMap { id, registration in
                let items = registration.collect().compactMap { item -> DiagnosticItem? in
                    let label = DiagnosticSanitizer.sanitizeInlineLabel(item.label)
                    let value = DiagnosticSanitizer.sanitizeDiagnosticValue(item.value)
                    guard !label.isEmpty, !value.isEmpty else { return nil }
                    return DiagnosticItem(label, value)
                }
                return items.isEmpty ? nil : DiagnosticSection(id: id, title: registration.title, items: items)
            }
    }

    func report(now: Date = Date()) -> String {
        var lines = ["Vicu diagnostics \(Self.timestamp(now))"]
        for section in sections() {
            lines.append("")
            lines.append("[\(section.title)]")
            lines.append(contentsOf: section.items.map { "\($0.label): \($0.value)" })
        }
        if !recentErrors.isEmpty {
            lines.append("")
            lines.append("[最近错误]")
            lines.append(contentsOf: recentErrors.map { "\(Self.timestamp($0.date)) \($0.source): \($0.message)" })
        }
        return lines.joined(separator: "\n")
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted))
    }

    private static func describe(_ error: Error) -> String {
        let locale = Locale(identifier: "en")
        if let serverError = error as? VicuServerError {
            switch serverError {
            case .unauthenticatedSession:
                return "VicuServerError: session expired"
            case .connectError(let statusCode, let code, let message, let reason, _):
                let detail = [code, reason, DiagnosticSanitizer.sanitizeErrorMessage(message)]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: " / ")
                return detail.isEmpty
                    ? "VicuServerError(\(statusCode))"
                    : "VicuServerError(\(statusCode)): \(detail)"
            }
        }
        if let urlError = error as? URLError {
            let message = APIErrorDisplayMessage.message(for: urlError, locale: locale)
            return "URLError(\(urlError.code.rawValue)): \(message)"
        }
        if let apiError = error as? APIClientError {
            switch apiError {
            case .decodingFailed(let type, _):
                return "APIClientError.decodingFailed(\(DiagnosticSanitizer.sanitizeInlineLabel(type)))"
            case .requestFailed(let statusCode, _):
                let message = APIErrorDisplayMessage.message(for: apiError, locale: locale)
                return "APIClientError(\(statusCode)): \(message)"
            default:
                let message = APIErrorDisplayMessage.message(for: apiError, locale: locale)
                return "APIClientError: \(message)"
            }
        }
        if let brokerError = error as? BrokerError {
            switch brokerError {
            case .oauthReconnectRequired(let environment, _, let reason):
                return "BrokerError.oauthReconnectRequired(\(environment.rawValue), \(reason.rawValue))"
            case .outcomeUnknown:
                return "BrokerError.outcomeUnknown"
            case .brokerRejected(let message):
                return "BrokerError.brokerRejected: \(DiagnosticSanitizer.sanitizeErrorMessage(message))"
            case .unsupportedCapability(let message):
                return "BrokerError.unsupportedCapability: \(DiagnosticSanitizer.sanitizeErrorMessage(message))"
            }
        }
        let typeName: String
        let nsError = error as NSError
        if Swift.type(of: error) == NSError.self || String(describing: Swift.type(of: error)).hasPrefix("__NS") {
            typeName = "\(nsError.domain)(\(nsError.code))"
        } else {
            typeName = String(describing: Swift.type(of: error))
        }
        let message = APIErrorDisplayMessage.message(for: error, locale: locale)
        return "\(typeName): \(message)"
    }
}

struct DiagnosticsReportTransferable: Transferable, Sendable {
    let center: DiagnosticsCenter

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { item in
            await MainActor.run {
                Data(item.center.report().utf8)
            }
        }
    }
}
