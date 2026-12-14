import Foundation

protocol APITransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: APITransport {}

enum APIClientError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case invalidResponse
    case emptyResponse
    case cancelled
    case transport(URLError)
    case requestFailed(statusCode: Int, message: String)
    case decodingFailed(type: String, message: String)
    case underlying(String)

    var statusCode: Int? {
        if case .requestFailed(let statusCode, _) = self {
            return statusCode
        }

        return nil
    }

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            L10n.API.invalidURL
        case .invalidResponse:
            L10n.API.invalidResponse
        case .emptyResponse:
            L10n.API.emptyResponse
        case .cancelled:
            L10n.API.cancelled
        case .transport(let error):
            L10n.API.transportFailed(error.localizedDescription)
        case .requestFailed(let statusCode, let message):
            L10n.API.requestFailed(statusCode: statusCode, message: message)
        case .decodingFailed(let type, let message):
            L10n.API.decodingFailed("\(type): \(message)")
        case .underlying(let message):
            message
        }
    }
}

enum APIErrorDisplayMessage {
    static func message(for error: Error, locale: Locale = AppLocale.current) -> String {
        if let brokerError = error as? BrokerError {
            return brokerError.errorDescription ?? L10n.API.unexpected(locale: locale)
        }

        if let serverError = error as? VicuServerError {
            if serverError.isRateLimited {
                return L10n.API.rateLimited(locale: locale)
            }
            switch serverError {
            case .unauthenticatedSession:
                return L10n.API.sessionExpired(locale: locale)
            case .connectError(_, _, let message, _, _):
                return APIErrorMessageSanitizer.displayMessage(message) ?? L10n.API.unexpected(locale: locale)
            }
        }

        if let watchlistError = error as? WatchlistServiceError {
            return watchlistError.errorDescription(locale: locale)
        }

        if let oauthError = error as? AlpacaOAuthError {
            return oauthError.errorDescription(locale: locale)
        }

        if let apiError = error as? APIClientError {
            return message(for: apiError, locale: locale)
        }

        if let urlError = error as? URLError {
            return transportMessage(urlError, locale: locale)
        }

        return APIErrorMessageSanitizer.displayMessage(error.localizedDescription)
            ?? L10n.API.unexpected(locale: locale)
    }

    static func message(for apiError: APIClientError, locale: Locale = AppLocale.current) -> String {
        switch apiError {
        case .invalidURL:
            L10n.API.invalidURLText(locale: locale)
        case .invalidResponse, .emptyResponse, .decodingFailed(_, _):
            L10n.API.invalidResponseText(locale: locale)
        case .cancelled:
            L10n.API.cancelledText(locale: locale)
        case .transport(let error):
            transportMessage(error, locale: locale)
        case .requestFailed(let statusCode, let message):
            requestMessage(statusCode: statusCode, fallback: message, locale: locale)
        case .underlying(let message):
            APIErrorMessageSanitizer.displayMessage(message) ?? L10n.API.unexpected(locale: locale)
        }
    }

    private static func requestMessage(statusCode: Int, fallback: String, locale: Locale) -> String {
        switch statusCode {
        case 401:
            L10n.API.sessionExpired(locale: locale)
        case 403:
            L10n.API.permissionDenied(locale: locale)
        case 404:
            L10n.API.resourceUnavailable(locale: locale)
        case 408:
            L10n.API.timeout(locale: locale)
        case 429:
            L10n.API.rateLimited(locale: locale)
        case 500...599:
            L10n.API.serviceUnavailable(locale: locale)
        case 400...499:
            L10n.API.requestRejected(locale: locale)
        default:
            APIErrorMessageSanitizer.displayMessage(fallback)
                ?? L10n.API.requestFailed(statusCode: statusCode, message: fallback, locale: locale)
        }
    }

    private static func transportMessage(_ error: URLError, locale: Locale) -> String {
        switch error.code {
        case .timedOut:
            L10n.API.timeout(locale: locale)
        case .notConnectedToInternet,
             .networkConnectionLost,
             .cannotFindHost,
             .cannotConnectToHost,
             .dnsLookupFailed,
             .internationalRoamingOff,
             .dataNotAllowed:
            L10n.API.networkUnavailable(locale: locale)
        default:
            L10n.API.networkRequestFailed(locale: locale)
        }
    }
}

extension URLSessionConfiguration {
    static var vicuAPI: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }
}
