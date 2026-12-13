import AuthenticationServices
import CryptoKit
import SwiftUI

extension SignInProvider {
    static func available(for config: VicuAuthProvidersConfig) -> [Self] {
        allCases.filter { provider in
            switch provider {
            case .apple:
                config.appleEnabled
            case .google:
                config.googleEnabled && googlePrefix != nil
            case .github:
                config.githubEnabled
            }
        }
    }

    private static func appleFullNameStorageKey(for appleUserID: String) -> String {
        "vicu.apple.fullName." + appleUserID
    }

    private static func resolveAppleDisplayName(from result: ASAuthorizationAppleIDCredential) -> String? {
        let userKey = result.user.trimmingCharacters(in: .whitespacesAndNewlines)
        if let components = result.fullName {
            let formatted = PersonNameComponentsFormatter()
                .string(from: components)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !formatted.isEmpty {
                let truncated = String(formatted.prefix(128))
                if !userKey.isEmpty {
                    UserDefaults.standard.set(truncated, forKey: appleFullNameStorageKey(for: userKey))
                }
                return truncated
            }
        }
        guard !userKey.isEmpty,
              let cached = UserDefaults.standard.string(forKey: appleFullNameStorageKey(for: userKey))?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !cached.isEmpty else {
            return nil
        }
        return String(cached.prefix(128))
    }

    private static var googlePrefix: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "VicuGoogleClientPrefix") as? String,
              !prefix.isEmpty, prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return prefix
    }

    @MainActor
    func proof(app: AppModel, linking: Bool, controller: AuthorizationController) async throws -> ProviderProof {
        let challenge = try await app.services.account.beginProvider(self, linking: linking)
        let credential: String
        var resolvedDisplayName: String?
        switch self {
        case .apple:
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = [.fullName, .email]
            request.state = challenge.state
            request.nonce = challenge.nonce
            guard case let .appleID(result) = try await controller.performRequest(request),
                  result.state == challenge.state, let data = result.identityToken,
                  let token = String(data: data, encoding: .utf8) else { throw APIClientError.invalidResponse }
            let appleDisplayName = Self.resolveAppleDisplayName(from: result)
            if !linking {
                resolvedDisplayName = appleDisplayName
            }
            credential = token
        case .github:
            guard let raw = challenge.authorizeUrl, let url = URL(string: raw), url.scheme == "https",
                  url.host == "github.com" else { throw APIClientError.invalidResponse }
            credential = try await authorize(url, challenge: challenge, app: app)
        case .google:
            credential = try await googleToken(challenge: challenge, app: app)
        }
        guard !credential.isEmpty else { throw APIClientError.invalidResponse }
        return ProviderProof(
            provider: self,
            state: challenge.state,
            credential: credential,
            displayName: resolvedDisplayName
        )
    }

    @MainActor
    private func authorize(_ url: URL, challenge: ProviderChallenge, app: AppModel) async throws -> String {
        let result = try await app.services.oauthCoordinator.authenticate(authorizeURL: url, expectedState: challenge.state)
        guard case let .authorized(code, state) = result, state == challenge.state else { throw CancellationError() }
        return code
    }

    @MainActor
    private func googleToken(challenge: ProviderChallenge, app: AppModel) async throws -> String {
        guard let prefix = Self.googlePrefix else { throw APIClientError.invalidResponse }
        let client = "\(prefix).apps.googleusercontent.com"
        let redirect = "com.googleusercontent.apps.\(prefix):/oauthredirect"
        let verifier = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.vicuBase64URLEncodedString()
        let digest = Data(SHA256.hash(data: Data(verifier.utf8))).vicuBase64URLEncodedString()
        let base = ["client_id": client, "redirect_uri": redirect]
        var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        parts?.queryItems = base.merging([
            "response_type": "code", "scope": "openid email profile", "state": challenge.state,
            "nonce": challenge.nonce, "code_challenge": digest, "code_challenge_method": "S256"
        ], uniquingKeysWith: { $1 }).map(URLQueryItem.init)
        guard let url = parts?.url, let endpoint = URL(string: "https://oauth2.googleapis.com/token") else {
            throw APIClientError.invalidResponse
        }
        let code = try await authorize(url, challenge: challenge, app: app)
        var form = URLComponents()
        form.queryItems = base.merging(["grant_type": "authorization_code", "code": code, "code_verifier": verifier],
                                       uniquingKeysWith: { $1 }).map(URLQueryItem.init)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIClientError.invalidResponse }
        struct Token: Decodable { let id_token: String }
        return try JSONDecoder().decode(Token.self, from: data).id_token
    }
}
