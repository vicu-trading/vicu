import AuthenticationServices
import Foundation
import SwiftUI

struct BeginPasskeyRegistrationRequest: Encodable, Sendable {
    let passkeyName: String
}

struct PasskeyRegistrationRequest: Encodable, Sendable {
    let challengeId: String
    let credentialJson: Data
    let passkeyName: String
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
