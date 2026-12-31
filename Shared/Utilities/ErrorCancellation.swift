import Foundation

extension Error {
    var isRequestCancellation: Bool {
        if self is CancellationError {
            return true
        }

        if let apiError = self as? APIClientError, apiError == .cancelled {
            return true
        }

        if let urlError = self as? URLError {
            return urlError.code == .cancelled
        }

        return false
    }

    var isWriteOutcomeUnknown: Bool {
        if isRequestCancellation { return true }
        if let brokerError = self as? BrokerError {
            return brokerError == .outcomeUnknown
        }
        if let serverError = self as? VicuServerError {
            return !serverError.isUnimplemented && Self.leavesOutcomeUnknown(statusCode: serverError.statusCode)
        }
        if let urlError = self as? URLError {
            return urlError.mayHaveReachedServer
        }
        guard let apiError = self as? APIClientError else { return self is DecodingError }
        return switch apiError {
        case .invalidResponse, .emptyResponse, .decodingFailed, .cancelled: true
        case .invalidURL, .underlying: false
        case .transport(let error): error.mayHaveReachedServer
        case .requestFailed(let statusCode, _): Self.leavesOutcomeUnknown(statusCode: statusCode)
        }
    }

    private static func leavesOutcomeUnknown(statusCode: Int?) -> Bool {
        guard let statusCode else { return true }
        return statusCode == 408 || statusCode == 499 || statusCode >= 500
    }
}

private extension URLError {
    var mayHaveReachedServer: Bool {
        switch code {
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed, .callIsActive, .badURL, .unsupportedURL,
             .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .appTransportSecurityRequiresSecureConnection:
            false
        default:
            true
        }
    }
}
