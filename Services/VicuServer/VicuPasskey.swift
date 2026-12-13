import AuthenticationServices
import Foundation
import OSLog
import SwiftUI

struct PasskeyRegistrationRequest: Encodable, Sendable {
    let challengeId: String
    let credentialJson: Data
}

struct PasskeyLoginRequest: Encodable, Sendable {
    let challengeId: String
    let assertionJson: Data
    let deviceName: String
    let devicePublicKey: Data
}

struct VicuPasskeyChallenge: Decodable, Sendable {
    let challengeId: String
    let optionsJson: Data

    struct Registration: Sendable {
        let challenge: Data
        let userID: Data
        let name: String
        var excludedCredentialIDs: [Data] = []

        var excludedCredentials: [ASAuthorizationPlatformPublicKeyCredentialDescriptor] {
            excludedCredentialIDs.map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0) }
        }
    }

    private struct Envelope: Decodable {
        let publicKey: Options
    }

    private struct Options: Decodable {
        struct User: Decodable {
            let id: String
            let name: String
        }
        struct RelyingParty: Decodable {
            let id: String
        }
        struct CredentialDescriptor: Decodable {
            let type: String?
            let id: String
        }
        let challenge: String
        let user: User?
        let rp: RelyingParty?
        let rpId: String?
        let excludeCredentials: [CredentialDescriptor]?
    }

    static let relyingParty = "vicu.trading"

    private func decode() throws -> (Options, Data) {
        let options = try JSONDecoder().decode(Envelope.self, from: optionsJson).publicKey
        guard !challengeId.isEmpty,
              let challenge = Data(vicuBase64URLEncoded: options.challenge), challenge.count >= 16 else {
            throw APIClientError.invalidResponse
        }
        return (options, challenge)
    }

    func registrationOptions() throws -> Registration {
        let (options, challenge) = try decode()
        guard options.rp?.id == Self.relyingParty, let user = options.user, !user.name.isEmpty,
              let id = Data(vicuBase64URLEncoded: user.id), id.count == 16 else {
            throw APIClientError.invalidResponse
        }
        let excludedIDs: [Data] = (options.excludeCredentials ?? []).compactMap { descriptor in
            guard descriptor.type == nil || descriptor.type == "public-key",
                  let raw = Data(vicuBase64URLEncoded: descriptor.id),
                  !raw.isEmpty
            else {
                return nil
            }
            return raw
        }
        return Registration(
            challenge: challenge,
            userID: id,
            name: user.name,
            excludedCredentialIDs: excludedIDs
        )
    }

    func loginOptions() throws -> Data {
        let (options, challenge) = try decode()
        guard options.rpId == Self.relyingParty else { throw APIClientError.invalidResponse }
        return challenge
    }
}

struct VicuPasskeyCredential: Encodable, Sendable {
    let id: String
    let rawId: String
    let type = "public-key"
    let authenticatorAttachment = "platform"
    let clientExtensionResults: [String: String] = [:]
    let response: [String: String]

    init(credentialID: Data, clientData: Data, fields: [String: Data]) throws {
        guard !credentialID.isEmpty, !clientData.isEmpty, fields.values.allSatisfy({ !$0.isEmpty }) else {
            throw APIClientError.invalidResponse
        }
        id = credentialID.vicuBase64URLEncodedString()
        rawId = id
        var encoded = fields.mapValues { $0.vicuBase64URLEncodedString() }
        encoded["clientDataJSON"] = clientData.vicuBase64URLEncodedString()
        response = encoded
    }
}

struct PasskeyRegistrationError: LocalizedError {
    enum Step: String, Sendable {
        case begin, options, system, finish, save
    }

    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "Passkey")
    private static let shortestUserCancellation: Duration = .milliseconds(800)

    let step: Step
    let underlying: any Error

    var code: String {
        switch underlying {
        case VicuServerError.connectError(let status, let code, _, let reason, _):
            "\(step.rawValue)-\(reason ?? code ?? String(status))"
        case let error as APIClientError:
            "\(step.rawValue)-\(String(describing: error).prefix { $0 != "(" })"
        default:
            "\(step.rawValue)-\((underlying as NSError).code)"
        }
    }

    var errorDescription: String? { message() }

    func message(locale: Locale = AppLocale.current) -> String {
        if case VicuServerError.connectError(_, "already_exists", _, _, _) = underlying {
            return L10n.string("acct.keyExists", locale: locale)
        }
        if let error = underlying as? ASAuthorizationError {
            let key = switch error.code {
            case .matchedExcludedCredential: "acct.keyExists"
            case .failed: "acct.keyUnavailable"
            default: "acct.keyFailed"
            }
            let text = L10n.string(key, locale: locale)
            return error.code == .matchedExcludedCredential ? text : "\(text) (\(code))"
        }
        if let serverError = underlying as? VicuServerError {
            if serverError == .unauthenticatedSession || serverError.isRateLimited {
                return APIErrorDisplayMessage.message(for: serverError, locale: locale)
            }
            return "\(L10n.string("acct.keyFailed", locale: locale)) (\(code))"
        }
        if let apiError = underlying as? APIClientError {
            if case .transport = apiError {
                return APIErrorDisplayMessage.message(for: apiError, locale: locale)
            }
            return "\(L10n.string("acct.keyFailed", locale: locale)) (\(code))"
        }
        if underlying is URLError {
            return APIErrorDisplayMessage.message(for: underlying, locale: locale)
        }
        return "\(L10n.string("acct.keyFailed", locale: locale)) (\(code))"
    }

    static func run<Value>(
        _ step: Step,
        isolation: isolated (any Actor)? = #isolation,
        _ action: () async throws -> Value
    ) async throws -> Value {
        let start = ContinuousClock.now
        do {
            let value = try await action()
            logger.notice("Registration step=\(step.rawValue, privacy: .public) ok")
            return value
        } catch {
            let elapsed = ContinuousClock.now - start
            let dismissed = (error as? ASAuthorizationError)?.code == .canceled && (Task.isCancelled || elapsed >= shortestUserCancellation)
            if dismissed || error.isRequestCancellation {
                logger.notice("Registration cancelled step=\(step.rawValue, privacy: .public) elapsed=\(String(describing: elapsed), privacy: .public)")
                throw error
            }
            let failure = PasskeyRegistrationError(step: step, underlying: error)
            let nsError = error as NSError
            logger.error("Registration failed code=\(failure.code, privacy: .public) elapsed=\(String(describing: elapsed), privacy: .public) domain=\(nsError.domain, privacy: .public) errorCode=\(nsError.code, privacy: .public)")
            throw failure
        }
    }
}

@MainActor
protocol VicuPasskeyAuthenticating: Sendable {
    func register(_ options: VicuPasskeyChallenge.Registration) async throws -> Data
    func assertion(_ challenge: Data) async throws -> Data
}

@MainActor
struct PlatformPasskeys: VicuPasskeyAuthenticating {
    let controller: AuthorizationController

    func register(_ options: VicuPasskeyChallenge.Registration) async throws -> Data {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: VicuPasskeyChallenge.relyingParty)
        let request = provider.createCredentialRegistrationRequest(
            challenge: options.challenge, name: options.name, userID: options.userID
        )
        request.userVerificationPreference = .required
        if !options.excludedCredentialIDs.isEmpty {
            request.excludedCredentials = options.excludedCredentials
        }
        guard case let .passkeyRegistration(credential) = try await controller.performRequest(request),
              let attestation = credential.rawAttestationObject else {
            throw APIClientError.invalidResponse
        }
        return try JSONEncoder().encode(VicuPasskeyCredential(
            credentialID: credential.credentialID,
            clientData: credential.rawClientDataJSON,
            fields: ["attestationObject": attestation]
        ))
    }

    func assertion(_ challenge: Data) async throws -> Data {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: VicuPasskeyChallenge.relyingParty)
        let request = provider.createCredentialAssertionRequest(challenge: challenge)
        request.userVerificationPreference = .required
        guard case let .passkeyAssertion(credential) = try await controller.performRequest(request) else {
            throw APIClientError.invalidResponse
        }
        return try JSONEncoder().encode(VicuPasskeyCredential(
            credentialID: credential.credentialID,
            clientData: credential.rawClientDataJSON,
            fields: [
                "authenticatorData": credential.rawAuthenticatorData,
                "signature": credential.signature,
                "userHandle": credential.userID
            ]
        ))
    }
}
