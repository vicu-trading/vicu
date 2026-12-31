import CryptoKit
import Foundation

enum BrokerProvider: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case alpaca
    case longbridge
    case webull

    static let defaultConnectable: [BrokerProvider] = [.alpaca, .longbridge]

    var id: String { rawValue }

    var environments: [TradeEnvironment] {
        [.live, .paper]
    }

    var authorizableEnvironments: [TradeEnvironment] {
        switch self {
        case .alpaca:
            [.live, .paper]
        case .longbridge, .webull:
            [.live]
        }
    }

    var namesAccountsByType: Bool {
        switch self {
        case .alpaca, .longbridge:
            false
        case .webull:
            true
        }
    }

    static func connectable(from brokers: [BrokerProvider]) -> [BrokerProvider] {
        allCases.filter(brokers.contains)
    }
}

struct VicuLinkedIdentity: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let provider: String
    let subject: String
    let env: String
    let label: String
    let createdAt: Date
    let lastLoginAt: Date
    var oauthConnected: Bool
    var publicID: String?

    var tradeEnvironment: TradeEnvironment? {
        TradeEnvironment(rawValue: env.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var brokerProvider: BrokerProvider? {
        BrokerProvider(rawValue: provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var isGuest: Bool {
        provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == Self.guestProvider
    }

    static let guestProvider = "guest"

    var shortAccountSuffix: String {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty {
            return trimmedLabel
        }
        let suffix = subject.suffix(4)
        return "••••\(suffix)"
    }

    func localizedDisplayLabel(locale: Locale) -> String {
        guard let broker = brokerProvider else {
            return shortAccountSuffix
        }
        let brokerName = L10n.Broker.name(broker, locale: locale)
        let idPart = accountIDLabel
        if broker.environments.count > 1, let env = tradeEnvironment {
            return "\(brokerName) \(env.titleText(locale: locale)) \(idPart)"
        }
        return "\(brokerName) \(idPart)"
    }

    private static let brokerLabelPrefix =
        "^(?:\(BrokerProvider.allCases.map(\.rawValue).joined(separator: "|")))(?:\\s+(?:paper|live))?\\s+"

    var accountIDLabel: String {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty {
            let stripped = trimmedLabel.replacingOccurrences(
                of: Self.brokerLabelPrefix,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                return stripped
            }
            return trimmedLabel
        }
        let suffix = subject.suffix(4)
        return "••••\(suffix)"
    }
}

enum VicuAccountType: String, Codable, Sendable {
    case guest
    case registered
}

enum VicuMembershipTier: String, Codable, Sendable {
    case free
    case pro
    case elite

    func displayTitle(locale: Locale) -> String {
        L10n.string("acct.tier.\(rawValue)", locale: locale)
    }
}

struct VicuAuthProvidersConfig: Codable, Sendable, Equatable {
    let passkeyEnabled: Bool
    let appleEnabled: Bool
    let googleEnabled: Bool
    let githubEnabled: Bool
    let emailEnabled: Bool

    init(
        passkeyEnabled: Bool,
        appleEnabled: Bool,
        googleEnabled: Bool,
        githubEnabled: Bool,
        emailEnabled: Bool = true
    ) {
        self.passkeyEnabled = passkeyEnabled
        self.appleEnabled = appleEnabled
        self.googleEnabled = googleEnabled
        self.githubEnabled = githubEnabled
        self.emailEnabled = emailEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        passkeyEnabled = try container.decodeIfPresent(Bool.self, forKey: .passkeyEnabled) ?? false
        appleEnabled = try container.decodeIfPresent(Bool.self, forKey: .appleEnabled) ?? false
        googleEnabled = try container.decodeIfPresent(Bool.self, forKey: .googleEnabled) ?? false
        githubEnabled = try container.decodeIfPresent(Bool.self, forKey: .githubEnabled) ?? false
        emailEnabled = try container.decodeIfPresent(Bool.self, forKey: .emailEnabled) ?? true
    }

    static let unavailable = VicuAuthProvidersConfig(
        passkeyEnabled: false, appleEnabled: false, googleEnabled: false, githubEnabled: false, emailEnabled: true
    )
}

enum VicuAccountStatus: String, Codable, Sendable {
    case pendingActivation = "pending_activation"
    case active
    case disabled
}

struct AccountProfile: Codable, Sendable, Equatable {
    var username: String?
    var status: VicuAccountStatus = .active
    var email = ""
    var emailVerified = false
    var passkeyCount = 0
    var tierExpiresAt: Date?
    var entitlements: [String] = []
}

struct VicuSession: Codable, Sendable, Equatable {
    var accessToken: String
    var accessExpiresAt: Date
    var refreshToken: String
    var refreshExpiresAt: Date
    var userID: String
    var displayName: String
    var accountType: VicuAccountType
    var hasPasskey: Bool
    var tier: VicuMembershipTier = .free
    var identities: [VicuLinkedIdentity]

    var isGuest: Bool { accountType == .guest }
    var profile = AccountProfile()
    var accountTitle: String { profile.username ?? "Vicu" }
    var requiresActivation: Bool { profile.status == .pendingActivation }
    var ready: Bool { profile.status == .active && accountType == .registered }
    var loginIdentities: [VicuLinkedIdentity] {
        identities.filter { !$0.isGuest && $0.brokerProvider == nil }
    }
    var connections: [VicuLinkedIdentity] { identities.filter { $0.brokerProvider != nil } }

    func canUnlinkLoginIdentity(_ item: VicuLinkedIdentity, availableProviders: [SignInProvider], emailEnabled: Bool = true) -> Bool {
        loginIdentities.contains {
            $0.id != item.id && canSignIn(with: $0, availableProviders: availableProviders, emailEnabled: emailEnabled)
        }
    }

    func canSignInWithoutPasskey(availableProviders: [SignInProvider], emailEnabled: Bool = true) -> Bool {
        loginIdentities.contains {
            canSignIn(with: $0, availableProviders: availableProviders, emailEnabled: emailEnabled)
        }
    }

    mutating func applyPasskeyCount(_ count: Int) {
        let clamped = max(0, count)
        profile.passkeyCount = clamped
        hasPasskey = clamped > 0
    }

    private func canSignIn(with identity: VicuLinkedIdentity, availableProviders: [SignInProvider], emailEnabled: Bool) -> Bool {
        if identity.provider == "email" { return emailEnabled && profile.emailVerified }
        guard let provider = SignInProvider(rawValue: identity.provider) else { return false }
        return availableProviders.contains(provider)
    }

    var personalSymbolsKey: AppConfigurationKey<[String]> {
        AppConfigurationKey(namespace: "account", name: "personalSymbols.\(userID)", defaultValue: [])
    }

    var selectionKey: AppConfigurationKey<String> {
        AppConfigurationKey(namespace: "account", name: "selectedConnection.\(userID)", defaultValue: "")
    }

    func brokerIdentities(for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        identities
            .filter { $0.brokerProvider != nil && $0.tradeEnvironment == environment }
            .sorted { lhs, rhs in
                if lhs.lastLoginAt != rhs.lastLoginAt {
                    return lhs.lastLoginAt > rhs.lastLoginAt
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    func connectedBrokerIdentities(for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        brokerIdentities(for: environment).filter(\.oauthConnected)
    }

    func brokerIdentities(of provider: BrokerProvider, for environment: TradeEnvironment) -> [VicuLinkedIdentity] {
        brokerIdentities(for: environment).filter { $0.brokerProvider == provider }
    }

    func environmentHoldingBrokerAccount(preferring environment: TradeEnvironment) -> TradeEnvironment {
        guard connections.count == 1 else { return environment }
        return connections.first?.tradeEnvironment ?? environment
    }

    func authorizedEnvironment(for target: BrokerOAuthTarget) -> TradeEnvironment {
        switch target {
        case .alpaca(let environment):
            environment
        case .longbridge, .webull:
            (latestBrokerIdentity(where: { $0.brokerProvider == target.provider && $0.oauthConnected })
                ?? latestBrokerIdentity(where: { $0.brokerProvider == target.provider }))?.tradeEnvironment
                ?? target.environment
        }
    }

    private func latestBrokerIdentity(where matches: (VicuLinkedIdentity) -> Bool) -> VicuLinkedIdentity? {
        identities
            .filter { $0.brokerProvider != nil && $0.tradeEnvironment != nil && matches($0) }
            .max { lhs, rhs in
                if lhs.lastLoginAt != rhs.lastLoginAt {
                    return lhs.lastLoginAt < rhs.lastLoginAt
                }
                return lhs.createdAt < rhs.createdAt
            }
    }
}

struct ActiveAccountContext: Sendable, Equatable {
    let environment: TradeEnvironment
    let brokerProvider: BrokerProvider
    let identityID: String
    let brokerAccountID: String
    let displayLabel: String
    var ownerID = ""

    var market: MarketContext { MarketContext(userID: ownerID, isGuest: false, trading: self) }

    var cacheScopeID: String {
        let raw = "\(ownerID):\(identityID):\(brokerProvider.rawValue):\(accountKey)"
        return environment.rawValue + "." + SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var accountKey: String {
        brokerAccountID.isEmpty ? identityID : brokerAccountID
    }
}

extension VicuLinkedIdentity {
    func accountContexts(ownerID: String) -> [ActiveAccountContext] {
        guard let provider = brokerProvider else { return [] }
        return [TradeEnvironment.live, .paper].map { environment in
            ActiveAccountContext(
                environment: environment,
                brokerProvider: provider,
                identityID: id,
                brokerAccountID: subject,
                displayLabel: accountIDLabel,
                ownerID: ownerID
            )
        }
    }
}

struct MarketContext: Sendable, Equatable {
    let userID: String
    let isGuest: Bool
    var trading: ActiveAccountContext?

    var cacheScopeID: String {
        if let trading { return trading.cacheScopeID }
        let hash = SHA256.hash(data: Data(userID.utf8)).map { String(format: "%02x", $0) }.joined()
        return (isGuest ? "guest." : "market.") + hash
    }
}

struct AccountContextResolution: Sendable, Equatable {
    let context: ActiveAccountContext?
    let expiredIdentity: VicuLinkedIdentity?
}

enum AccountContextResolver {
    static func resolve(
        environment: TradeEnvironment,
        session: VicuSession?,
        selectedID: String? = nil
    ) -> AccountContextResolution {
        guard let session, session.ready else {
            return AccountContextResolution(context: nil, expiredIdentity: nil)
        }
        let identities = session.brokerIdentities(for: environment)
        let chosen = selectedID.map { id in identities.first { $0.id == id } } ?? (session.connections.count == 1 ? identities.first : nil)
        guard let latest = chosen, let provider = latest.brokerProvider else {
            return AccountContextResolution(context: nil, expiredIdentity: nil)
        }

        if latest.oauthConnected {
            return AccountContextResolution(
                context: ActiveAccountContext(
                    environment: environment,
                    brokerProvider: provider,
                    identityID: latest.id,
                    brokerAccountID: latest.subject,
                    displayLabel: latest.accountIDLabel,
                    ownerID: session.userID
                ),
                expiredIdentity: nil
            )
        }

        return AccountContextResolution(
            context: nil,
            expiredIdentity: latest
        )
    }
}

struct OAuthReconnectPrompt: Identifiable, Equatable, Sendable {
    let id: UUID
    let provider: BrokerProvider
    let environment: TradeEnvironment
    let currentAccountLabel: String?
    var connectionID: String?

    init(
        id: UUID = UUID(),
        provider: BrokerProvider = .alpaca,
        environment: TradeEnvironment,
        currentAccountLabel: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.environment = environment
        self.currentAccountLabel = currentAccountLabel
    }
}

struct BrokerConnectPrompt: Identifiable, Equatable, Sendable {
    let id: UUID

    init(id: UUID = UUID()) {
        self.id = id
    }
}

struct PaperAccountConnectedPrompt: Identifiable, Equatable, Sendable {
    let id: UUID
    let provider: BrokerProvider
    let accountLabel: String?

    init(
        id: UUID = UUID(),
        provider: BrokerProvider,
        accountLabel: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.accountLabel = accountLabel
    }
}
