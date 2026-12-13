import Foundation

enum VicuSigningRecoveryAction: Equatable, Sendable {
    case retryWithFreshSignature(VicuAuthErrorInfo)

    case refreshSession(VicuAuthErrorInfo)

    case reauthenticate(VicuAuthErrorInfo)

    case retryLater(VicuAuthErrorInfo)

    case fail(VicuAuthErrorInfo)

    case none
}

struct VicuSigningErrorCoordinator: Sendable {
    let signer: VicuRequestSigner

    init(signer: VicuRequestSigner) {
        self.signer = signer
    }

    func handleErrorResponse(statusCode: Int, body: Data) -> VicuSigningRecoveryAction {
        guard statusCode == 401 || statusCode == 503,
              let info = VicuAuthErrorParser.parseHTTPResponseBody(body)
        else {
            return .none
        }
        return handle(info)
    }

    func handle(_ info: VicuAuthErrorInfo) -> VicuSigningRecoveryAction {
        switch info.reason {
        case .clockSkew:
            if let serverTime = info.serverTime {
                signer.clock.correctClock(serverUnixSeconds: serverTime)
            }
            return .retryWithFreshSignature(info)

        case .nonceReplayed:
            return .retryWithFreshSignature(info)

        case .tokenRefreshRequired:
            return .refreshSession(info)

        case .deviceBindingRequired, .sessionEnded:
            return .reauthenticate(info)

        case .signatureCheckUnavailable:
            return .retryLater(info)

        case .signatureMissing, .signatureInvalid:
            return .fail(info)
        }
    }
}
