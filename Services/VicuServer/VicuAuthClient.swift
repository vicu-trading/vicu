import Foundation
#if canImport(UIKit)
import UIKit
#endif

struct VicuTokenPairDTO: Decodable, Sendable {
    let accessToken: String
    let accessExpiresAt: String?
    let refreshToken: String
    let refreshExpiresAt: String?

    enum CodingKeys: String, CodingKey {
        case accessToken
        case accessExpiresAt
        case refreshToken
        case refreshExpiresAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decodeIfPresent(String.self, forKey: .accessToken) ?? ""
        accessExpiresAt = try container.decodeIfPresent(String.self, forKey: .accessExpiresAt)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken) ?? ""
        refreshExpiresAt = try container.decodeIfPresent(String.self, forKey: .refreshExpiresAt)
    }

    func resolvedAccessExpiresAt(fallbackNow: Date = Date()) -> Date {
        VicuProtoJSON.parseTimestamp(accessExpiresAt) ?? fallbackNow.addingTimeInterval(9 * 60)
    }

    func resolvedRefreshExpiresAt(fallbackNow: Date = Date()) -> Date {
        VicuProtoJSON.parseTimestamp(refreshExpiresAt) ?? fallbackNow.addingTimeInterval(30 * 24 * 3600)
    }
}

struct VicuIdentityDTO: Decodable, Sendable {
    let id: String
    let provider: String
    let subject: String
    let env: String
    let label: String
    let createdAt: String?
    let lastLoginAt: String?
    let oauthConnected: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case provider
        case subject
        case env
        case label
        case createdAt
        case lastLoginAt
        case oauthConnected
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        provider = try container.decode(String.self, forKey: .provider)
        subject = try container.decodeIfPresent(String.self, forKey: .subject) ?? ""
        env = try container.decodeIfPresent(String.self, forKey: .env) ?? ""
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        lastLoginAt = try container.decodeIfPresent(String.self, forKey: .lastLoginAt)
        oauthConnected = try container.decodeIfPresent(Bool.self, forKey: .oauthConnected) ?? false
    }

    func toLinkedIdentity(fallbackDate: Date = Date()) -> VicuLinkedIdentity {
        let parsedCreated = VicuProtoJSON.parseTimestamp(createdAt) ?? fallbackDate
        let parsedLastLogin = VicuProtoJSON.parseTimestamp(lastLoginAt) ?? parsedCreated
        return VicuLinkedIdentity(
            id: id,
            provider: provider,
            subject: subject,
            env: env,
            label: label,
            createdAt: parsedCreated,
            lastLoginAt: parsedLastLogin,
            oauthConnected: oauthConnected
        )
    }
}

struct VicuUserDTO: Decodable, Sendable {
    let id: String
    let displayName: String
    let profile: AccountProfile
    let accountType: VicuAccountType
    let hasPasskey: Bool
    let tier: VicuMembershipTier
    let identities: [VicuIdentityDTO]

    enum CodingKeys: String, CodingKey {
        case id
        case displayName, username
        case status, email, emailVerified, tierExpiresAt, entitlements
        case accountType
        case hasPasskey
        case passkeyCount
        case tier
        case identities
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        let status = try container.decode(VicuAccountStatus.self, forKey: .status)
        accountType = try container.decode(VicuAccountType.self, forKey: .accountType)
        tier = try container.decode(VicuMembershipTier.self, forKey: .tier)
        let count = try container.decodeIfPresent(Int.self, forKey: .passkeyCount) ?? 0
        let bound = try container.decodeIfPresent(Bool.self, forKey: .hasPasskey) ?? false
        hasPasskey = bound && count > 0
        profile = AccountProfile(
            username: VicuProtoJSON.nonEmptyString(try container.decodeIfPresent(String.self, forKey: .username)),
            status: status,
            email: try container.decodeIfPresent(String.self, forKey: .email) ?? "",
            emailVerified: try container.decodeIfPresent(Bool.self, forKey: .emailVerified) ?? false,
            passkeyCount: count,
            tierExpiresAt: VicuProtoJSON.parseTimestamp(try container.decodeIfPresent(String.self, forKey: .tierExpiresAt)),
            entitlements: try container.decodeIfPresent([String].self, forKey: .entitlements) ?? []
        )
        guard !id.isEmpty, count >= 0, accountType != .guest || status != .pendingActivation else {
            throw APIClientError.invalidResponse
        }
        identities = try container.decodeIfPresent([VicuIdentityDTO].self, forKey: .identities) ?? []
    }

    func toLinkedIdentities() -> [VicuLinkedIdentity] {
        identities.map { $0.toLinkedIdentity() }
    }
}

extension VicuSession {
    mutating func update(from user: VicuUserDTO) {
        let username = user.profile.username ?? profile.username
        profile = user.profile
        profile.username = username
        accountType = user.accountType
        hasPasskey = user.hasPasskey
        tier = user.tier
        displayName = user.displayName
        let existing = connections
        identities = user.toLinkedIdentities().map { identity in
            var updated = identity
            updated.publicID = existing.first { $0.id == identity.id }?.publicID
            return updated
        }
    }
}

struct AlpacaOAuthStartChallenge: Sendable, Equatable {
    let authorizeURL: URL
    let state: String
}

enum BrokerOAuthTarget: Sendable, Equatable, Hashable {
    case alpaca(TradeEnvironment)
    case longbridge

    var provider: BrokerProvider {
        switch self {
        case .alpaca:
            .alpaca
        case .longbridge:
            .longbridge
        }
    }

    var environment: TradeEnvironment {
        switch self {
        case .alpaca(let environment):
            environment
        case .longbridge:
            .live
        }
    }

    init(provider: BrokerProvider, environment: TradeEnvironment) {
        switch provider {
        case .alpaca:
            self = .alpaca(environment)
        case .longbridge:
            self = .longbridge
        }
    }
}

enum OAuthConsentTheme: String, Sendable {
    case light
    case dark
}

protocol VicuAuthServicing: Sendable {
    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge
    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession
    func startBrokerOAuth(provider: BrokerProvider, theme: OAuthConsentTheme?) async throws -> AlpacaOAuthStartChallenge
    func loginWithBrokerOAuth(provider: BrokerProvider, code: String, state: String, deviceName: String) async throws -> VicuSession
    func startGuestSession(deviceName: String) async throws -> VicuSession
    func fetchCurrentUser() async throws -> VicuSession
    func fetchAuthProviders() async throws -> VicuAuthProvidersConfig
    func registerPasskey(using authenticator: any VicuPasskeyAuthenticating) async throws -> VicuSession
    func loginWithPasskey(using authenticator: any VicuPasskeyAuthenticating, deviceName: String) async throws -> VicuSession
    func deleteAccount() async throws
    func logout() async
}

extension VicuAuthServicing {
    func startBrokerOAuth(provider: BrokerProvider) async throws -> AlpacaOAuthStartChallenge {
        try await startBrokerOAuth(provider: provider, theme: nil)
    }

    func fetchAuthProviders() async throws -> VicuAuthProvidersConfig {
        .unavailable
    }
}

struct VicuAuthClient: VicuAuthServicing {
    private struct StartOAuthRequest: Encodable, Sendable {
        let env: String
    }

    private struct StartOAuthResponse: Decodable, Sendable {
        let authorizeUrl: String?
        let state: String?
    }

    private struct LoginWithAlpacaOAuthRequest: Encodable, Sendable {
        let code: String
        let state: String
        let deviceName: String
        let devicePublicKey: String
    }

    private struct AuthenticatedSessionResponse: Decodable, Sendable {
        let tokens: VicuTokenPairDTO?
        let user: VicuUserDTO?
        let created: Bool?
        let upgradedFromGuest: Bool?
    }

    private struct StartBrokerOAuthRequest: Encodable, Sendable {
        let broker: String
        let theme: String?
    }

    private struct LoginWithBrokerOAuthRequest: Encodable, Sendable {
        let broker: String
        let code: String
        let state: String
        let deviceName: String
        let devicePublicKey: String
    }

    private struct StartGuestSessionRequest: Encodable, Sendable {
        let deviceName: String
        let devicePublicKey: String
    }

    private struct UserEnvelopeResponse: Decodable, Sendable {
        let user: VicuUserDTO?
    }

    private struct DeleteAccountRequest: Encodable, Sendable {
        let confirmation: String
    }

    private struct LogoutRequest: Encodable, Sendable {
        let refreshToken: String?
    }

    private struct AuthProvidersResponse: Decodable, Sendable {
        let passkeyEnabled: Bool
        let appleEnabled: Bool
        let googleEnabled: Bool
        let githubEnabled: Bool

        enum CodingKeys: String, CodingKey {
            case passkeyEnabled
            case appleEnabled
            case googleEnabled
            case githubEnabled
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            passkeyEnabled = try container.decodeIfPresent(Bool.self, forKey: .passkeyEnabled) ?? false
            appleEnabled = try container.decodeIfPresent(Bool.self, forKey: .appleEnabled) ?? false
            googleEnabled = try container.decodeIfPresent(Bool.self, forKey: .googleEnabled) ?? false
            githubEnabled = try container.decodeIfPresent(Bool.self, forKey: .githubEnabled) ?? false
        }
    }

    private struct EmptyRequest: Encodable, Sendable {}

    let connect: VicuConnectTransport
    let keyStore: any DeviceKeyStoring
    let sessionCoordinator: VicuSessionCoordinator

    init(
        connect: VicuConnectTransport,
        keyStore: any DeviceKeyStoring,
        sessionCoordinator: VicuSessionCoordinator
    ) {
        self.connect = connect
        self.keyStore = keyStore
        self.sessionCoordinator = sessionCoordinator
    }

    func startAlpacaOAuth(environment: TradeEnvironment) async throws -> AlpacaOAuthStartChallenge {
        let response: StartOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.startAlpacaOAuth,
            body: StartOAuthRequest(env: Self.protoAlpacaEnv(for: environment)),
            auth: .publicUnsigned
        )
        return try Self.makeChallenge(from: response)
    }

    func loginWithAlpacaOAuth(code: String, state: String, deviceName: String) async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        let pendingKey = try keyStore.generatePendingKey()
        let request = LoginWithAlpacaOAuthRequest(
            code: code,
            state: state,
            deviceName: deviceName,
            devicePublicKey: pendingKey.publicKeyX963.base64EncodedString()
        )

        let response: AuthenticatedSessionResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.loginWithAlpacaOAuth,
            body: request,
            auth: .publicUnsigned
        )

        guard let tokens = response.tokens,
              !tokens.accessToken.isEmpty,
              let user = response.user
        else {
            throw APIClientError.invalidResponse
        }

        return try await persistAuthenticatedSession(tokens: tokens, user: user, pendingKey: pendingKey, generation: generation)
    }

    func startBrokerOAuth(
        provider: BrokerProvider,
        theme: OAuthConsentTheme?
    ) async throws -> AlpacaOAuthStartChallenge {
        let response: StartOAuthResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.startBrokerOAuth,
            body: StartBrokerOAuthRequest(
                broker: try Self.protoBrokerKind(for: provider),
                theme: Self.protoConsentTheme(for: theme)
            ),
            auth: .publicUnsigned
        )
        return try Self.makeChallenge(from: response)
    }

    func loginWithBrokerOAuth(
        provider: BrokerProvider,
        code: String,
        state: String,
        deviceName: String
    ) async throws -> VicuSession {
        let broker = try Self.protoBrokerKind(for: provider)
        let generation = await sessionCoordinator.currentGeneration()
        let pendingKey = try keyStore.generatePendingKey()
        let response: AuthenticatedSessionResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.loginWithBrokerOAuth,
            body: LoginWithBrokerOAuthRequest(
                broker: broker,
                code: code,
                state: state,
                deviceName: deviceName,
                devicePublicKey: pendingKey.publicKeyX963.base64EncodedString()
            ),
            auth: .publicUnsigned
        )

        guard let tokens = response.tokens,
              !tokens.accessToken.isEmpty,
              let user = response.user
        else {
            throw APIClientError.invalidResponse
        }

        return try await persistAuthenticatedSession(tokens: tokens, user: user, pendingKey: pendingKey, generation: generation)
    }

    func startGuestSession(deviceName: String) async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        let pendingKey = try keyStore.generatePendingKey()
        let response: AuthenticatedSessionResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.startGuestSession,
            body: StartGuestSessionRequest(
                deviceName: deviceName,
                devicePublicKey: pendingKey.publicKeyX963.base64EncodedString()
            ),
            auth: .publicUnsigned
        )

        guard let tokens = response.tokens,
              !tokens.accessToken.isEmpty,
              let user = response.user, user.accountType == .guest
        else {
            throw APIClientError.invalidResponse
        }

        return try await persistAuthenticatedSession(tokens: tokens, user: user, pendingKey: pendingKey, generation: generation)
    }

    private func persistAuthenticatedSession(
        tokens: VicuTokenPairDTO,
        user: VicuUserDTO,
        pendingKey: PendingDeviceKey,
        generation: UInt64
    ) async throws -> VicuSession {
        guard !tokens.accessToken.isEmpty, !tokens.refreshToken.isEmpty else {
            throw APIClientError.invalidResponse
        }
        let now = connect.signer.clock.serverNow()
        let session = VicuSession(
            accessToken: tokens.accessToken,
            accessExpiresAt: tokens.resolvedAccessExpiresAt(fallbackNow: now),
            refreshToken: tokens.refreshToken,
            refreshExpiresAt: tokens.resolvedRefreshExpiresAt(fallbackNow: now),
            userID: user.id,
            displayName: user.displayName,
            accountType: user.accountType,
            hasPasskey: user.hasPasskey,
            tier: user.tier,
            identities: user.toLinkedIdentities(),
            profile: user.profile
        )
        let previousRefreshToken = try await sessionCoordinator.install(session, key: pendingKey, generation: generation)
        if let oldRefresh = VicuProtoJSON.nonEmptyString(previousRefreshToken),
           oldRefresh != session.refreshToken {
            revokeInBackground(oldRefresh)
        }
        return session
    }

    private func revokeInBackground(_ refreshToken: String) {
        let connect = self.connect
        Task {
            let _: EmptyAPIResponse? = try? await connect.post(
                path: APIPaths.VicuServer.Auth.logout,
                body: LogoutRequest(refreshToken: refreshToken),
                auth: .publicUnsigned
            )
        }
    }

    func registerPasskey(using authenticator: any VicuPasskeyAuthenticating) async throws -> VicuSession {
        try await registerPasskey(using: authenticator, passkeyName: nil)
    }

    func registerPasskey(
        using authenticator: any VicuPasskeyAuthenticating,
        passkeyName: String?
    ) async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        guard let current = await sessionCoordinator.currentSession(), !current.isGuest, current.profile.status == .active else {
            throw APIClientError.invalidResponse
        }
        #if canImport(UIKit)
        let deviceName = await MainActor.run { UIDevice.current.name }
        #else
        let deviceName = ""
        #endif
        let resolvedPasskeyName = String(
            (VicuProtoJSON.nonEmptyString(passkeyName) ?? VicuProtoJSON.nonEmptyString(deviceName) ?? "").prefix(128)
        )
        let begin: VicuPasskeyChallenge = try await connect.post(
            path: APIPaths.VicuServer.Auth.beginPasskeyRegistration,
            body: BeginPasskeyRegistrationRequest(passkeyName: resolvedPasskeyName),
            auth: .requiredAppSession
        )
        let credential = try await authenticator.register(begin.registrationOptions())
        guard generation == (await sessionCoordinator.currentGeneration()) else {
            throw APIClientError.cancelled
        }
        let finish: AuthenticatedSessionResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.finishPasskeyRegistration,
            body: PasskeyRegistrationRequest(
                challengeId: begin.challengeId,
                credentialJson: credential,
                passkeyName: resolvedPasskeyName
            ),
            auth: .requiredAppSession
        )
        guard let tokens = finish.tokens, let user = finish.user, user.id == current.userID else {
            throw APIClientError.invalidResponse
        }
        return try await sessionCoordinator.completePasskeyRegistration(
            tokens: tokens, user: user, expectedGeneration: generation
        )
    }

    func loginWithPasskey(using authenticator: any VicuPasskeyAuthenticating, deviceName: String) async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        let begin: VicuPasskeyChallenge = try await connect.post(
            path: APIPaths.VicuServer.Auth.beginPasskeyLogin,
            body: EmptyRequest(),
            auth: .publicUnsigned
        )
        let assertion = try await authenticator.assertion(begin.loginOptions())
        let key = try keyStore.generatePendingKey()
        let finish: AuthenticatedSessionResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.finishPasskeyLogin,
            body: PasskeyLoginRequest(challengeId: begin.challengeId, assertionJson: assertion,
                                      deviceName: deviceName, devicePublicKey: key.publicKeyX963),
            auth: .publicUnsigned
        )
        guard let tokens = finish.tokens, let user = finish.user, user.hasPasskey, user.accountType == .registered,
              generation == (await sessionCoordinator.currentGeneration()) else {
            throw APIClientError.invalidResponse
        }
        return try await persistAuthenticatedSession(tokens: tokens, user: user, pendingKey: key, generation: generation)
    }

    func fetchCurrentUser() async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        let response: UserEnvelopeResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.getMe,
            body: EmptyRequest(),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        guard let user = response.user,
              let updated = try await sessionCoordinator.updateSessionUser(user, expectedGeneration: generation)
        else {
            throw APIClientError.invalidResponse
        }
        return updated
    }

    func fetchAuthProviders() async throws -> VicuAuthProvidersConfig {
        let response: AuthProvidersResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.getAuthProviders,
            body: EmptyRequest(),
            auth: .publicUnsigned,
            retryPolicy: .onStaleConnection
        )
        return VicuAuthProvidersConfig(
            passkeyEnabled: response.passkeyEnabled,
            appleEnabled: response.appleEnabled,
            googleEnabled: response.googleEnabled,
            githubEnabled: response.githubEnabled
        )
    }

    func deleteAccount() async throws {
        let _: EmptyAPIResponse = try await connect.post(
            path: APIPaths.VicuServer.Auth.deleteAccount,
            body: DeleteAccountRequest(confirmation: "DELETE"),
            auth: .requiredAppSession
        )
        await sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
    }

    func logout() async {
        let refreshToken = await sessionCoordinator.currentSession()?.refreshToken
        await sessionCoordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
        if let refreshToken = VicuProtoJSON.nonEmptyString(refreshToken) {
            revokeInBackground(refreshToken)
        }
    }

    private static func protoAlpacaEnv(for environment: TradeEnvironment) -> String {
        switch environment {
        case .paper:
            "ALPACA_ENV_PAPER"
        case .live:
            "ALPACA_ENV_LIVE"
        }
    }

    private static func protoBrokerKind(for provider: BrokerProvider) throws -> String {
        switch provider {
        case .longbridge:
            return "BROKER_KIND_LONGBRIDGE"
        case .alpaca:
            throw APIClientError.invalidResponse
        }
    }

    private static func protoConsentTheme(for theme: OAuthConsentTheme?) -> String? {
        switch theme {
        case .light:
            "CONSENT_THEME_LIGHT"
        case .dark:
            "CONSENT_THEME_DARK"
        case nil:
            nil
        }
    }

    private static func makeChallenge(from response: StartOAuthResponse) throws -> AlpacaOAuthStartChallenge {
        guard let urlText = VicuProtoJSON.nonEmptyString(response.authorizeUrl),
              let url = URL(string: urlText),
              let state = VicuProtoJSON.nonEmptyString(response.state)
        else {
            throw APIClientError.invalidResponse
        }
        return AlpacaOAuthStartChallenge(authorizeURL: url, state: state)
    }
}

enum SignInProvider: String, CaseIterable, Identifiable, Sendable {
    case apple, google, github

    var id: String { rawValue }
    var proto: String { "AUTH_PROVIDER_" + rawValue.uppercased() }
    var title: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        case .github: "GitHub"
        }
    }
}

struct ProviderChallenge: Decodable, Sendable {
    let state: String
    let nonce: String
    let authorizeUrl: String?
}

struct ProviderProof: Sendable {
    let provider: SignInProvider
    let state: String
    let credential: String
    var displayName: String? = nil

    var fields: [String: String] {
        var result = [
            "provider": provider.proto,
            "state": state,
            provider == .github ? "code" : "idToken": credential
        ]
        if let name = VicuProtoJSON.nonEmptyString(displayName) {
            result["displayName"] = name
        }
        return result
    }
}

struct AccountPasskey: Decodable, Identifiable, Sendable {
    let id: String
    let name: String?
    let createdAt: String?
    let lastUsedAt: String?
}

struct EmailSignInLink: Equatable, Sendable {
    let challengeID: String
    let token: String

    init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "vicu.trading",
              parts.port == nil, parts.user == nil, parts.password == nil, parts.query == nil,
              (parts.percentEncodedPath == "/auth/email" || parts.percentEncodedPath == "/auth/email/"),
              let fragment = parts.percentEncodedFragment,
              fragment.utf8.count == 80 else { return nil }
        let fields = fragment.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 2, UUID(uuidString: String(fields[0])) != nil, fields[1].count == 43,
              fields[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        challengeID = String(fields[0]).lowercased()
        token = String(fields[1])
    }
}

struct EmailChallenge: Codable, Sendable {
    let id: String
    let address: String
    let owner: String?
    let resendAfter: Date
    let expiresAt: Date

    func isValid(for userID: String?, at now: Date) -> Bool {
        owner == userID && expiresAt > now
    }

    func resendSeconds(at now: Date) -> Int {
        max(0, Int(ceil(resendAfter.timeIntervalSince(now))))
    }
}

enum AccountSignIn: Sendable {
    case email(EmailChallenge, code: String)
    case emailLink(EmailChallenge, EmailSignInLink)
    case provider(ProviderProof)
}

extension VicuAuthClient {
    private typealias Auth = APIPaths.VicuServer.Auth

    private static let verificationExpiredError = VicuServerError.connectError(
        statusCode: 400,
        code: "failed_precondition",
        message: "verification expired",
        reason: "VERIFICATION_EXPIRED",
        metadata: [:]
    )

    func requestEmailCode(address: String, language: String, continuing owner: String?) async throws -> EmailChallenge {
        struct Response: Decodable {
            let challengeId: String
            let cooldownSeconds: Int?
        }
        let generation = await sessionCoordinator.currentGeneration()
        guard await sessionCoordinator.currentSession()?.userID == owner else { throw APIClientError.cancelled }
        let response: Response = try await connect.post(
            path: Auth.requestEmailCode, body: ["email": address, "language": language],
            auth: owner == nil ? .publicUnsigned : .requiredAppSession
        )
        guard generation == (await sessionCoordinator.currentGeneration()) else { throw APIClientError.cancelled }
        guard UUID(uuidString: response.challengeId) != nil else { throw APIClientError.invalidResponse }
        let now = connect.signer.clock.serverNow()
        let cooldown = max(0, response.cooldownSeconds ?? 0)
        return EmailChallenge(
            id: response.challengeId.lowercased(),
            address: address,
            owner: owner,
            resendAfter: now.addingTimeInterval(Double(cooldown)),
            expiresAt: now.addingTimeInterval(600)
        )
    }

    func signIn(_ request: AccountSignIn, deviceName: String, continuing userID: String?) async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        let current = await sessionCoordinator.currentSession()
        guard current?.userID == userID else { throw APIClientError.cancelled }
        let linking = current?.accountType == .registered
        let now = connect.signer.clock.serverNow()
        let path: String
        var fields: [String: String]
        switch request {
        case .email(let challenge, let code):
            guard challenge.isValid(for: userID, at: now) else {
                throw Self.verificationExpiredError
            }
            path = Auth.verifyEmailCode
            fields = ["challengeId": challenge.id, "code": code]
        case .emailLink(let challenge, let link):
            guard challenge.isValid(for: userID, at: now),
                  challenge.id.lowercased() == link.challengeID
            else {
                throw Self.verificationExpiredError
            }
            path = Auth.verifyEmailCode
            fields = ["challengeId": challenge.id, "linkToken": link.token]
        case .provider(let proof):
            guard !linking else { throw APIClientError.cancelled }
            path = Auth.loginWithOAuthProvider
            fields = proof.fields
        }
        fields["deviceName"] = deviceName
        let key = linking ? nil : try keyStore.generatePendingKey()
        fields["devicePublicKey"] = key?.publicKeyX963.base64EncodedString()
        let result: AuthenticatedSessionResponse = try await connect.post(
            path: path, body: fields, auth: current == nil ? .publicUnsigned : .requiredAppSession
        )
        guard let user = result.user, let tokens = result.tokens, user.accountType == .registered, !user.id.isEmpty else {
            throw APIClientError.invalidResponse
        }
        if linking || result.upgradedFromGuest == true {
            guard user.id == userID, result.created != true, !linking || result.upgradedFromGuest != true else {
                throw APIClientError.invalidResponse
            }
            return try await sessionCoordinator.rotateAccountSession(tokens: tokens, user: user, expectedGeneration: generation)
        }
        guard let key, user.id != userID, current == nil || result.created != true else {
            throw APIClientError.invalidResponse
        }
        return try await persistAuthenticatedSession(tokens: tokens, user: user, pendingKey: key, generation: generation)
    }

    func beginProvider(_ provider: SignInProvider, linking: Bool) async throws -> ProviderChallenge {
        let result: ProviderChallenge = try await connect.post(
            path: linking ? Auth.startLinkAuthProvider : Auth.startOAuthProvider,
            body: ["provider": provider.proto], auth: linking ? .requiredAppSession : .publicUnsigned
        )
        guard !result.state.isEmpty, !result.nonce.isEmpty else { throw APIClientError.invalidResponse }
        return result
    }

    func link(_ proof: ProviderProof) async throws -> VicuSession {
        try await changeIdentity(path: Auth.linkAuthProvider, fields: proof.fields)
    }

    func unlinkLogin(_ id: String) async throws -> VicuSession {
        try await changeIdentity(path: Auth.unlinkAuthIdentity, fields: ["identityId": id])
    }

    private func changeIdentity(path: String, fields: [String: String]) async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        let response: UserEnvelopeResponse = try await connect.post(path: path, body: fields, auth: .requiredAppSession)
        guard let user = response.user,
              let session = try await sessionCoordinator.updateSessionUser(user, expectedGeneration: generation, mutation: true) else {
            throw APIClientError.invalidResponse
        }
        return session
    }

    func passkeys() async throws -> [AccountPasskey] {
        struct Response: Decodable { let passkeys: [AccountPasskey]? }
        let response: Response = try await connect.post(path: Auth.listPasskeys, body: EmptyRequest(), auth: .requiredAppSession)
        return response.passkeys ?? []
    }

    func renamePasskey(_ id: String, name: String) async throws {
        let _: EmptyAPIResponse = try await connect.post(
            path: Auth.renamePasskey, body: ["passkeyId": id, "name": name], auth: .requiredAppSession
        )
    }

    func deletePasskey(_ id: String) async throws {
        let _: EmptyAPIResponse = try await connect.post(path: Auth.deletePasskey, body: ["passkeyId": id], auth: .requiredAppSession)
    }

    func beginBrokerLink(_ target: BrokerOAuthTarget, theme: OAuthConsentTheme) async throws -> AlpacaOAuthStartChallenge {
        let response: StartOAuthResponse
        switch target {
        case .alpaca(let env):
            response = try await connect.post(
                path: Auth.startLinkAlpacaOAuth, body: StartOAuthRequest(env: Self.protoAlpacaEnv(for: env)), auth: .requiredAppSession
            )
        case .longbridge:
            let request = StartBrokerOAuthRequest(broker: try Self.protoBrokerKind(for: target.provider), theme: Self.protoConsentTheme(for: theme))
            response = try await connect.post(path: Auth.startLinkBrokerOAuth, body: request, auth: .requiredAppSession)
        }
        return try Self.makeChallenge(from: response)
    }

    func finishBrokerLink(_ target: BrokerOAuthTarget, code: String, state: String) async throws -> VicuSession {
        var fields = ["code": code, "state": state]
        if target.provider == .longbridge { fields["broker"] = try Self.protoBrokerKind(for: .longbridge) }
        let path = target.provider == .alpaca ? Auth.linkAlpacaOAuth : Auth.linkBrokerOAuth
        let generation = await sessionCoordinator.currentGeneration()
        let response: UserEnvelopeResponse = try await connect.post(path: path, body: fields, auth: .requiredAppSession)
        guard let user = response.user,
              let current = await sessionCoordinator.currentSession(),
              user.id == current.userID
        else {
            throw APIClientError.invalidResponse
        }
        let incomingIdentities = user.toLinkedIdentities()
        let incomingHasLoginIdentities = incomingIdentities.contains { !$0.isGuest && $0.brokerProvider == nil }
        let lostEmail = !current.profile.email.isEmpty && user.profile.email.isEmpty
        let lostLogins = !current.loginIdentities.isEmpty && !incomingHasLoginIdentities
        let lostPasskey = current.hasPasskey && !user.hasPasskey
        if lostEmail || lostLogins || lostPasskey {
            let existing = current.connections
            let brokerConnections = incomingIdentities
                .filter { $0.brokerProvider != nil }
                .map { identity -> VicuLinkedIdentity in
                    var updated = identity
                    updated.publicID = existing.first { $0.id == identity.id }?.publicID
                    return updated
                }
            return try await sessionCoordinator.replaceConnections(
                brokerConnections,
                generation: generation,
                mutation: true
            )
        }
        guard let session = try await sessionCoordinator.updateSessionUser(user, expectedGeneration: generation, mutation: true) else {
            throw APIClientError.invalidResponse
        }
        return session
    }

    private struct ConnectionList: Decodable {
        struct Connection: Decodable {
            let id: String
            let publicId: String
            let provider: String
            let env: String
            let accountId: String
            let label: String?
            let oauthConnected: Bool?
            let createdAt: String?
            let lastUsedAt: String?

            func identity() throws -> VicuLinkedIdentity {
                guard !id.isEmpty, !publicId.isEmpty, !accountId.isEmpty,
                      let broker = BrokerProvider(rawValue: provider.replacingOccurrences(of: "BROKER_PROVIDER_", with: "").lowercased()),
                      let environment = TradeEnvironment(rawValue: env.replacingOccurrences(of: "ACCOUNT_ENV_", with: "").lowercased()) else {
                    throw APIClientError.invalidResponse
                }
                let created = VicuProtoJSON.parseTimestamp(createdAt) ?? .distantPast
                return VicuLinkedIdentity(
                    id: id, provider: broker.rawValue, subject: accountId, env: environment.rawValue,
                    label: label ?? "", createdAt: created, lastLoginAt: VicuProtoJSON.parseTimestamp(lastUsedAt) ?? created,
                    oauthConnected: oauthConnected ?? false, publicID: publicId
                )
            }
        }

        let connections: [Connection]?
    }

    func connections(removing id: String? = nil) async throws -> VicuSession {
        let generation = await sessionCoordinator.currentGeneration()
        let path = id == nil ? APIPaths.VicuServer.Brokerage.listBrokerConnections : APIPaths.VicuServer.Brokerage.unlinkBrokerConnection
        let fields = id.map { ["connectionId": $0] } ?? [:]
        let result: ConnectionList = try await connect.post(path: path, body: fields, auth: .requiredAppSession)
        let accounts = try (result.connections ?? []).map { try $0.identity() }
        guard Set(accounts.map(\.id)).count == accounts.count else { throw APIClientError.invalidResponse }
        return try await sessionCoordinator.replaceConnections(accounts, generation: generation, mutation: id != nil)
    }
}
