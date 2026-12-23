import Foundation

protocol RealtimeTransport: Sendable {
    func open() async throws -> any RealtimeSocket
    func refreshSession() async throws
}

protocol RealtimeSocket: Sendable {
    func send(_ text: String)
    func receive() async throws -> Data
    func close()
}

enum RealtimeFailure: Error, Equatable, Sendable {
    case sessionMissing
    case sessionExpired
    case forbidden
    case rateLimited(retryAfter: Duration?)
    case lost(String)

    init(_ error: any Error) {
        self = switch error {
        case let failure as RealtimeFailure: failure
        case VicuServerError.unauthenticatedSession: .sessionMissing
        default: .lost(error.localizedDescription)
        }
    }

    var message: String {
        switch self {
        case .sessionMissing, .sessionExpired: L10n.API.sessionExpired(locale: AppLocale.current)
        case .rateLimited: L10n.API.rateLimited(locale: AppLocale.current)
        case .forbidden: HTTPURLResponse.localizedString(forStatusCode: 403)
        case .lost(let message): message
        }
    }
}
