import Foundation
import Security
import SwiftUI
import Synchronization
import UserNotifications
import XCTest
@testable import vicu

private func webullIdentity(_ id: String, connected: Bool, linkedAt: Date = .now) -> VicuLinkedIdentity {
    VicuLinkedIdentity(
        id: id, provider: "webull", subject: "acct-\(id)", env: "live", label: "Webull Margin ••\(id)",
        createdAt: linkedAt, lastLoginAt: linkedAt, oauthConnected: connected
    )
}

final class BrokerAbstractionTests: XCTestCase {
    func testLongbridgeIdentityBecomesTheActiveLiveAccount() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let longbridge = VicuLinkedIdentity(
            id: "id-lb", provider: "longbridge", subject: "H10000001", env: "live", label: "Longbridge ••0001",
            createdAt: now.addingTimeInterval(-600), lastLoginAt: now, oauthConnected: true
        )
        let alpacaLive = VicuLinkedIdentity(
            id: "id-alp-live", provider: "alpaca", subject: "alpaca-live-1", env: "live", label: "Alpaca live ••9876",
            createdAt: now.addingTimeInterval(-3600), lastLoginAt: now.addingTimeInterval(-1200), oauthConnected: true
        )
        let apple = VicuLinkedIdentity(
            id: "id-apple", provider: "apple", subject: "apple-1", env: "", label: "",
            createdAt: now, lastLoginAt: now.addingTimeInterval(60), oauthConnected: false
        )
        let session = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: [alpacaLive, longbridge, apple]
        )

        XCTAssertEqual(longbridge.brokerProvider, .longbridge)
        XCTAssertNil(apple.brokerProvider)
        XCTAssertEqual(longbridge.accountIDLabel, "••0001")
        XCTAssertEqual(session.brokerIdentities(for: .live).map(\.id), ["id-lb", "id-alp-live"])

        let chosen = AccountContextResolver.resolve(environment: .live, session: session, selectedID: longbridge.id)
        XCTAssertEqual(chosen.context?.identityID, "id-lb")
        XCTAssertEqual(chosen.context?.brokerAccountID, "H10000001")
        XCTAssertEqual(chosen.context?.brokerProvider, .longbridge)

        var alpacaSession = session
        alpacaSession.identities = [alpacaLive]
        let alpacaChosen = AccountContextResolver.resolve(environment: .live, session: alpacaSession)
        XCTAssertEqual(alpacaChosen.context?.brokerProvider, .alpaca)

        let paper = AccountContextResolver.resolve(environment: .paper, session: session)
        XCTAssertNil(paper.context)

        XCTAssertNotEqual(chosen.context?.cacheScopeID, alpacaChosen.context?.cacheScopeID)
    }

    func testLongbridgePaperIdentityDecidesTheEnvironment() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let longbridgePaper = VicuLinkedIdentity(
            id: "id-lb-paper", provider: "longbridge", subject: "LBPT10006416", env: "paper", label: "Longbridge ••6416",
            createdAt: now.addingTimeInterval(-600), lastLoginAt: now, oauthConnected: true
        )
        let alpacaLive = VicuLinkedIdentity(
            id: "id-alp-live", provider: "alpaca", subject: "alpaca-live-1", env: "live", label: "Alpaca live ••9876",
            createdAt: now.addingTimeInterval(-3600), lastLoginAt: now.addingTimeInterval(-1200), oauthConnected: true
        )
        let paperOnly = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: [longbridgePaper]
        )
        let mixed = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: [alpacaLive, longbridgePaper]
        )

        XCTAssertEqual(paperOnly.authorizedEnvironment(for: .longbridge), .paper)
        XCTAssertEqual(paperOnly.environmentHoldingBrokerAccount(preferring: .live), .paper)
        XCTAssertEqual(mixed.environmentHoldingBrokerAccount(preferring: .live), .live)
        XCTAssertEqual(mixed.authorizedEnvironment(for: .alpaca(.live)), .live)

        let disconnectedLive = VicuLinkedIdentity(
            id: "id-lb-live-expired", provider: "longbridge", subject: "H10004573", env: "live", label: "Longbridge ••4573",
            createdAt: now.addingTimeInterval(-3600), lastLoginAt: now.addingTimeInterval(600), oauthConnected: false
        )
        let mixedConnected = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-1", displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: [disconnectedLive, longbridgePaper]
        )
        XCTAssertEqual(mixedConnected.authorizedEnvironment(for: .longbridge), .paper)

        let context = AccountContextResolver.resolve(environment: .paper, session: paperOnly).context
        XCTAssertEqual(context?.brokerProvider, .longbridge)
        XCTAssertEqual(context?.environment, .paper)
        XCTAssertEqual(
            longbridgePaper.localizedDisplayLabel(locale: Locale(identifier: "zh-Hans")),
            "长桥证券 模拟账户 ••6416"
        )
    }

    func testBrokerOAuthTargetAndRequestTarget() {
        XCTAssertEqual(BrokerOAuthTarget.longbridge.environment, .live)
        XCTAssertEqual(BrokerOAuthTarget.longbridge.provider, .longbridge)
        XCTAssertEqual(BrokerOAuthTarget(provider: .longbridge, environment: .paper), .longbridge)
        XCTAssertEqual(BrokerOAuthTarget(provider: .alpaca, environment: .paper), .alpaca(.paper))
        XCTAssertEqual(BrokerProvider.longbridge.environments, [.live, .paper])
        XCTAssertEqual(BrokerProvider.longbridge.authorizableEnvironments, [.live])

        let target = VicuAccountTargetDTO(provider: .longbridge, environment: .live, identityID: "id-lb")
        XCTAssertEqual(target.provider, "BROKER_PROVIDER_LONGBRIDGE")
        XCTAssertEqual(target.env, "ACCOUNT_ENV_LIVE")
    }

    func testWebullMappingsLabelsAndFeatures() throws {
        XCTAssertEqual(BrokerOAuthTarget(provider: .webull, environment: .paper), .webull)
        XCTAssertEqual(BrokerOAuthTarget.webull.provider, .webull)
        XCTAssertEqual(
            VicuAccountTargetDTO(provider: .webull, environment: .live, identityID: "id-wb").provider,
            "BROKER_PROVIDER_WEBULL"
        )
        XCTAssertEqual(BrokerPrecision.defaultPrecision(for: .webull).shareQuantityDecimals, 5)

        let identity = webullIdentity("1234", connected: true)
        let enUS = Locale(identifier: "en_US")
        XCTAssertEqual(identity.brokerProvider, .webull)
        XCTAssertEqual(identity.accountIDLabel, "Margin ••1234")
        XCTAssertEqual(identity.localizedDisplayLabel(locale: enUS), "Webull Live Margin ••1234")
        XCTAssertEqual(identity.brokerAccountDetail(enUS), "Live Margin ••1234")

        let brokers = BrokerCatalog.app
        XCTAssertTrue(brokers.isEnabled(.extendedHoursTrading, for: .webull))
        for feature in [BrokerFeature.watchlistImport, .orderLimits, .intradayPortfolioHistory, .dollarSizing] {
            XCTAssertFalse(brokers.isEnabled(feature, for: .webull), feature.id)
        }
        for feature in [BrokerFeature.optionTradingLevels, .completeOrderHistory] {
            XCTAssertEqual(BrokerProvider.allCases.filter { brokers.isEnabled(feature, for: $0) }, [.alpaca, .longbridge], feature.id)
        }
        for feature in [BrokerFeature.stockSellIntent, .optionLimitClose, .fractionalOrderLimits, .replacementReadback] {
            XCTAssertEqual(BrokerProvider.allCases.filter { brokers.isEnabled(feature, for: $0) }, [.webull], feature.id)
        }
        XCTAssertTrue(brokers.isEnabled(.reauthorizationWhileConnected, for: .longbridge))
        XCTAssertFalse(brokers.isEnabled(.reauthorizationWhileConnected, for: .alpaca))
    }

    func testBrokerListOnlyOffersEnabledChoices() throws {
        func choices(_ json: String) throws -> [BrokerProvider] {
            let response = try JSONDecoder().decode(ListBrokersResponseDTO.self, from: Data(json.utf8))
            return BrokerProvider.connectable(from: response.connectableBrokers)
        }
        XCTAssertEqual(try choices(#"{}"#), [])
        XCTAssertEqual(try choices(#"{"brokers":[{"provider":"BROKER_PROVIDER_ALPACA","connectable":false}]}"#), [])
        XCTAssertEqual(
            try choices(#"{"brokers":[{"provider":"BROKER_PROVIDER_WEBULL","connectable":true},{"provider":"BROKER_PROVIDER_ALPACA","connectable":true},{"provider":"BROKER_PROVIDER_LONGBRIDGE","connectable":true},{"provider":"BROKER_PROVIDER_FUTURE","connectable":true}]}"#),
            [.alpaca, .longbridge, .webull]
        )
        XCTAssertEqual(
            try choices(#"{"brokers":[{"provider":"BROKER_PROVIDER_ALPACA","connectable":true},{"provider":"BROKER_PROVIDER_LONGBRIDGE","connectable":true},{"provider":"BROKER_PROVIDER_WEBULL"}]}"#),
            [.alpaca, .longbridge]
        )
    }

    func testReadOnlyOrdersOfferNoActions() throws {
        func order(_ extra: String) throws -> AlpacaOrder {
            let json = #"{"id":"o1","symbol":"AAPL","side":"ORDER_SIDE_BUY","orderType":"ORDER_TYPE_LIMIT","timeInForce":"TIME_IN_FORCE_DAY","status":"new","qty":"1","limitPrice":"100"\#(extra)}"#
            return try JSONDecoder().decode(VicuOrderDTO.self, from: Data(json.utf8)).toAlpacaOrder()
        }
        let own = try order("")
        XCTAssertTrue(own.supportsCancellation)
        XCTAssertTrue(own.supportsPriceReplacement)
        XCTAssertFalse(own.isWorkingReadOnly)

        let external = try order(#","readOnly":true,"legs":[{"id":"leg","symbol":"AAPL","status":"new"}]"#)
        XCTAssertFalse(external.supportsCancellation)
        XCTAssertFalse(external.supportsPriceReplacement)
        XCTAssertTrue(external.isWorkingReadOnly)
        XCTAssertEqual(external.legs?.first?.supportsCancellation, false)
        XCTAssertFalse(LiveActivityPresentation.orderContent(
            for: external, additionalWorkingCount: 0, locale: Locale(identifier: "en_US")
        ).allowsCancellation)

        let cached = try JSONDecoder().decode(AlpacaOrder.self, from: JSONEncoder().encode(external))
        XCTAssertTrue(cached.isReadOnly)
        let olderCache = try JSONDecoder().decode(AlpacaOrder.self, from: Data(#"{"id":"o2","symbol":"AAPL","status":"new"}"#.utf8))
        XCTAssertTrue(olderCache.supportsCancellation)
    }

    func testAccountContextResolverRequiresExplicitChoiceAndSurfacesExpiredGrant() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let identityPaperA = VicuLinkedIdentity(
            id: "id-paper-a",
            provider: "alpaca",
            subject: "alpaca-acct-uuid-111",
            env: "paper",
            label: "Alpaca paper ••1111",
            createdAt: now.addingTimeInterval(-3600),
            lastLoginAt: now.addingTimeInterval(-600),
            oauthConnected: true
        )
        let identityPaperB = VicuLinkedIdentity(
            id: "id-paper-b",
            provider: "alpaca",
            subject: "alpaca-acct-uuid-222",
            env: "paper",
            label: "Alpaca paper ••2222",
            createdAt: now.addingTimeInterval(-1800),
            lastLoginAt: now,
            oauthConnected: true
        )

        let session = VicuSession(
            accessToken: "at-1",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-1",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: [identityPaperA, identityPaperB]
        )

        XCTAssertNil(AccountContextResolver.resolve(environment: .paper, session: session).context)
        XCTAssertNil(AccountContextResolver.resolve(environment: .paper, session: session, selectedID: "missing").context)
        XCTAssertEqual(AccountContextResolver.resolve(environment: .paper, session: session, selectedID: "id-paper-a").context?.identityID, "id-paper-a")
        let latest = AccountContextResolver.resolve(environment: .paper, session: session, selectedID: "id-paper-b")
        XCTAssertEqual(latest.context?.identityID, "id-paper-b")
        XCTAssertEqual(latest.context?.brokerAccountID, "alpaca-acct-uuid-222")
        XCTAssertEqual(latest.context?.brokerProvider, .alpaca)

        XCTAssertNil(AccountContextResolver.resolve(environment: .paper, session: nil).context)

        var expiredIdentity = identityPaperA
        expiredIdentity.oauthConnected = false
        var expiredSession = session
        expiredSession.identities = [expiredIdentity]

        let expired = AccountContextResolver.resolve(environment: .paper, session: expiredSession)
        XCTAssertNil(expired.context)
        XCTAssertEqual(expired.expiredIdentity?.id, "id-paper-a")

        let latestExpiredSession = VicuSession(
            accessToken: "at-1",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-1",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: [
                identityPaperA,
                VicuLinkedIdentity(
                    id: "id-paper-b",
                    provider: "alpaca",
                    subject: "alpaca-acct-uuid-222",
                    env: "paper",
                    label: "Alpaca paper ••2222",
                    createdAt: now.addingTimeInterval(-1800),
                    lastLoginAt: now,
                    oauthConnected: false
                ),
            ]
        )
        let latestExpired = AccountContextResolver.resolve(environment: .paper, session: latestExpiredSession, selectedID: "id-paper-b")
        XCTAssertNil(latestExpired.context)
        XCTAssertEqual(latestExpired.expiredIdentity?.id, "id-paper-b")
    }

    @MainActor
    func testPlaceOrderOneOfSizeAndTradingErrorReasons() async throws {
        let target = VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-1")

        var qtyDraft = OrderDraft()
        qtyDraft.symbol = "AAPL"
        qtyDraft.side = .buy
        qtyDraft.orderType = .market
        qtyDraft.quantityText = "12.3456"

        let qtyDTO = try PlaceOrderRequestDTO(target: target, payload: try qtyDraft.requestPayload(clientOrderID: "cid-1"))
        let qtyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(qtyDTO)) as? [String: Any]
        XCTAssertEqual(qtyJSON?["qty"] as? String, "12.3456")
        XCTAssertNil(qtyJSON?["notional"], "Protobuf oneof size must never emit notional when qty is set")

        var notionalDraft = OrderDraft()
        notionalDraft.symbol = "NVDA"
        notionalDraft.side = .buy
        notionalDraft.orderType = .market
        notionalDraft.notionalText = "250.55"

        let notionalDTO = try PlaceOrderRequestDTO(target: target, payload: try notionalDraft.requestPayload(clientOrderID: nil))
        let notionalJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(notionalDTO)) as? [String: Any]
        XCTAssertEqual(notionalJSON?["notional"] as? String, "250.55")
        XCTAssertNil(notionalJSON?["qty"], "Protobuf oneof size must never emit qty when notional is set")

        let accountJSON = Data("""
        {
          "account": {
            "id": "acct-uuid-1",
            "accountNumber": "PA123456",
            "status": "ACTIVE",
            "cryptoStatus": "ACTIVE",
            "currency": "USD",
            "cash": "98765.432109",
            "buyingPower": "197530.864218",
            "equity": "100000.000001",
            "portfolioValue": "not-a-decimal",
            "shortingEnabled": true,
            "multiplier": "2",
            "nonMarginableBuyingPower": "98765.43",
            "tradeSuspendedByUser": true,
            "optionsBuyingPower": "50000.25",
            "optionsApprovedLevel": 2,
            "optionsTradingLevel": 2
          }
        }
        """.utf8)
        let decodedAccount = try JSONDecoder().decode(GetAccountResponseDTO.self, from: accountJSON).account?.toAlpacaAccount()
        XCTAssertEqual(decodedAccount?.cryptoStatus, "ACTIVE")
        XCTAssertEqual(decodedAccount?.cash, "98765.432109")
        XCTAssertEqual(decodedAccount?.buyingPower, "197530.864218")
        XCTAssertEqual(decodedAccount?.equity, "100000.000001")
        XCTAssertNil(decodedAccount?.portfolioValue, "Invalid non-decimal strings must be sanitized to nil")
        XCTAssertEqual(decodedAccount?.shortingEnabled, true)
        XCTAssertEqual(decodedAccount?.multiplier, "2")
        XCTAssertEqual(decodedAccount?.nonMarginableBuyingPower, "98765.43")
        XCTAssertEqual(decodedAccount?.tradeSuspendedByUser, true)
        XCTAssertEqual(decodedAccount?.optionsBuyingPower, "50000.25")
        XCTAssertEqual(decodedAccount?.optionsApprovedLevel, 2)
        XCTAssertEqual(decodedAccount?.optionsTradingLevel, 2)

        let emptyCryptoJSON = Data("""
        {
          "account": {
            "id": "acct-uuid-2",
            "cryptoStatus": "",
            "shortingEnabled": false,
            "multiplier": "",
            "nonMarginableBuyingPower": "not-a-decimal",
            "optionsBuyingPower": "bad-bp",
            "optionsApprovedLevel": 0,
            "optionsTradingLevel": 0
          }
        }
        """.utf8)
        let emptyCryptoAccount = try JSONDecoder().decode(GetAccountResponseDTO.self, from: emptyCryptoJSON).account?.toAlpacaAccount()
        XCTAssertNil(emptyCryptoAccount?.cryptoStatus)
        XCTAssertEqual(emptyCryptoAccount?.shortingEnabled, false)
        XCTAssertNil(emptyCryptoAccount?.multiplier)
        XCTAssertNil(emptyCryptoAccount?.nonMarginableBuyingPower)
        XCTAssertNil(emptyCryptoAccount?.optionsBuyingPower)
        XCTAssertEqual(emptyCryptoAccount?.optionsApprovedLevel, 0)
        XCTAssertEqual(emptyCryptoAccount?.optionsTradingLevel, 0)

        let omittedCryptoJSON = Data("""
        {
          "account": {
            "id": "acct-uuid-3"
          }
        }
        """.utf8)
        let omittedCryptoAccount = try JSONDecoder().decode(GetAccountResponseDTO.self, from: omittedCryptoJSON).account?.toAlpacaAccount()
        XCTAssertNil(omittedCryptoAccount?.cryptoStatus)
        XCTAssertEqual(omittedCryptoAccount?.shortingEnabled, false, "Proto JSON omits false booleans")
        XCTAssertNil(omittedCryptoAccount?.multiplier)
        XCTAssertNil(omittedCryptoAccount?.nonMarginableBuyingPower)
        XCTAssertEqual(omittedCryptoAccount?.tradeSuspendedByUser, false)
        XCTAssertNil(omittedCryptoAccount?.optionsBuyingPower)
        XCTAssertNil(omittedCryptoAccount?.optionsApprovedLevel)
        XCTAssertNil(omittedCryptoAccount?.optionsTradingLevel)

        XCTAssertEqual(AlpacaAccountSection.statusTint(nil), .secondary)
        XCTAssertEqual(AlpacaAccountSection.statusTint("   "), .secondary)
        XCTAssertEqual(AlpacaAccountSection.statusTint(" active "), .secondary)
        XCTAssertEqual(AlpacaAccountSection.statusTint("INACTIVE"), AppTheme.ColorToken.warning)
        XCTAssertEqual(AlpacaAccountSection.statusText(" active ", activeText: "OK"), "OK")

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)

        let sessionStore = InMemoryVicuSessionStore(
            initialSession: VicuSession(
                accessToken: "valid-token",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "valid-refresh",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "User",
                accountType: .registered,
                hasPasskey: true,
                identities: [
                    VicuLinkedIdentity(
                        id: "id-paper-1",
                        provider: "alpaca",
                        subject: "sub-1",
                        env: "paper",
                        label: "Paper ••0001",
                        createdAt: now,
                        lastLoginAt: now,
                        oauthConnected: true
                    )
                ]
            )
        )

        let transport = MockConnectHTTPTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)

        await transport.enqueueConnectError(
            statusCode: 400,
            code: "failed_precondition",
            message: "insufficient buying power",
            reason: "BROKER_REJECTED"
        )
        do {
            _ = try await tradingClient.getAccount(
                target: VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-paper-1")
            )
            XCTFail("Expected BrokerError.brokerRejected")
        } catch let error as BrokerError {
            XCTAssertEqual(error, .brokerRejected(message: "insufficient buying power"))
        }
        XCTAssertEqual(try sessionStore.load()?.identities.first?.oauthConnected, true)

        await transport.enqueueConnectError(
            statusCode: 400,
            code: "failed_precondition",
            message: "oauth token expired",
            reason: "BROKER_OAUTH_EXPIRED"
        )
        do {
            _ = try await tradingClient.getAccount(
                target: VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-paper-1")
            )
            XCTFail("Expected BrokerError.oauthReconnectRequired")
        } catch let error as BrokerError {
            XCTAssertEqual(
                error,
                .oauthReconnectRequired(environment: .paper, identityID: "id-paper-1", reason: .brokerOAuthExpired)
            )
        }
        XCTAssertEqual(try sessionStore.load()?.identities.first?.oauthConnected, false)
    }

    func testSingleFlightTokenRefreshAndSessionEndedCleanup() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)

        let initialSession = VicuSession(
            accessToken: "expiring-access",
            accessExpiresAt: now.addingTimeInterval(15),
            refreshToken: "initial-refresh",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-1",
            displayName: "User",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )
        let sessionStore = InMemoryVicuSessionStore(initialSession: initialSession)
        let transport = MockConnectHTTPTransport(refreshDelayNanoseconds: 60_000_000)
        await transport.enqueueJSON(
            statusCode: 200,
            json: """
            {
              "tokens": {
                "accessToken": "fresh-access-token",
                "accessExpiresAt": "2023-11-14T22:25:00Z",
                "refreshToken": "rotated-refresh-token",
                "refreshExpiresAt": "2023-12-14T22:13:20Z"
              }
            }
            """
        )

        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )

        async let t1 = coordinator.validAccessToken()
        async let t2 = coordinator.validAccessToken()
        async let t3 = coordinator.validAccessToken()
        let tokens = try await [t1, t2, t3]

        XCTAssertEqual(tokens, ["fresh-access-token", "fresh-access-token", "fresh-access-token"])
        let refreshCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.refresh)
        XCTAssertEqual(refreshCalls, 1, "Concurrent callers must share a single in-flight Refresh RPC")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rotated-refresh-token")

        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        await transport.enqueueConnectError(
            statusCode: 401,
            code: "unauthenticated",
            message: "session revoked",
            reason: "SESSION_ENDED"
        )

        struct DummyEmpty: Encodable, Decodable, Sendable {}
        do {
            let _: DummyEmpty = try await connect.post(
                path: APIPaths.VicuServer.Auth.getMe,
                body: DummyEmpty(),
                auth: .requiredAppSession
            )
            XCTFail("Expected unauthenticatedSession")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }

        XCTAssertNil(try sessionStore.load(), "SESSION_ENDED must wipe VicuSessionStore")
        XCTAssertNil(try keyStore.loadSigningKey(), "SESSION_ENDED must wipe DeviceKeyStoring")
    }

    @MainActor
    func testBootstrapActivatesLongbridgeAccount() async throws {
        let configStore = MemoryAppConfigurationStore()
        let deniedURL = URL(string: "vicu://oauth/alpaca/callback?error=access_denied&state=s1")!
        XCTAssertEqual(try AlpacaOAuthCoordinator.parseCallbackURL(deniedURL, expectedState: "s1"), .cancelled)

        let mismatchStateURL = URL(string: "vicu://oauth/alpaca/callback?code=abc&state=wrong")!
        XCTAssertThrowsError(try AlpacaOAuthCoordinator.parseCallbackURL(mismatchStateURL, expectedState: "s1")) { error in
            XCTAssertEqual(error as? AlpacaOAuthError, .stateMismatch)
        }

        let validURL = URL(string: "vicu://oauth/alpaca/callback?code=auth-code-99&state=s1")!
        XCTAssertEqual(
            try AlpacaOAuthCoordinator.parseCallbackURL(validURL, expectedState: "s1"),
            .authorized(code: "auth-code-99", state: "s1")
        )

        let now = Date()
        let longbridgeIdentity = VicuLinkedIdentity(
            id: "id-lb",
            provider: "longbridge",
            subject: "LB-MEM-1:LB-ACCT-0001",
            env: "live",
            label: "Longbridge ••0001",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let alpacaIdentity = VicuLinkedIdentity(
            id: "id-alp",
            provider: "alpaca",
            subject: "ALP-UUID-1234",
            env: "paper",
            label: "Alpaca paper ••1234",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let zhHans = Locale(identifier: "zh-Hans")
        let enUS = Locale(identifier: "en_US")
        XCTAssertEqual(longbridgeIdentity.localizedDisplayLabel(locale: zhHans), "长桥证券 真实账户 ••0001")
        XCTAssertEqual(longbridgeIdentity.localizedDisplayLabel(locale: enUS), "Long Bridge Live ••0001")
        XCTAssertEqual(alpacaIdentity.localizedDisplayLabel(locale: zhHans), "Alpaca Securities 模拟账户 ••1234")
        XCTAssertEqual(alpacaIdentity.localizedDisplayLabel(locale: enUS), "Alpaca Securities Paper ••1234")

        XCTAssertTrue("00700.HK".isNonUSMarketSymbol)
        XCTAssertTrue("D05.SG".isNonUSMarketSymbol)
        XCTAssertFalse("BRK.B".isNonUSMarketSymbol)
        let hkPosition = try JSONDecoder().decode(
            Holding.self,
            from: Data(#"{"symbol":"00700.HK","exchange":"HK"}"#.utf8)
        )
        XCTAssertFalse(hkPosition.isUSMarketTradable)
        let usPosition = try JSONDecoder().decode(
            Holding.self,
            from: Data(#"{"symbol":"AAPL","exchange":"NASDAQ"}"#.utf8)
        )
        XCTAssertTrue(usPosition.isUSMarketTradable)
        let hkOrder = try JSONDecoder().decode(
            AlpacaOrder.self,
            from: Data(#"{"id":"ord-hk","symbol":"00700.HK","status":"new","order_type":"limit","time_in_force":"day"}"#.utf8)
        )
        XCTAssertFalse(hkOrder.isUSMarketTradable)
        XCTAssertFalse(hkOrder.supportsCancellation)
        XCTAssertFalse(hkOrder.supportsPriceReplacement)

        let stubAuth = StubVicuAuthService(
            returnedSession: VicuSession(
                accessToken: "at",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "rt",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "Trader",
                accountType: .registered,
                hasPasskey: true,
                identities: [longbridgeIdentity]
            )
        )
        let services = AppServices.testing(
            vicuAuth: stubAuth,
            vicuTrading: RecordingWatchlistTradingSpy(),
            configurationStore: configStore
        )
        try services.vicuSessionStore.save(stubAuth.returnedSession)
        let app = AppModel(services: services)
        app.environment = .live
        await app.bootstrap()

        XCTAssertEqual(app.activeLinkedIdentity?.id, "id-lb")
        XCTAssertEqual(app.activeBrokerDisplayName(locale: zhHans), "长桥证券")
        XCTAssertEqual(app.activeBrokerAccountLabel(locale: zhHans), "长桥证券 真实账户 ••0001")
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)

        app.presentOAuthReconnectSheet(provider: .longbridge, targetEnvironment: .live)
        let prompt = try XCTUnwrap(app.oauthReconnectPrompt)
        XCTAssertEqual(prompt.provider, .longbridge)
    }

    func testManagedPlaceOrderRefusesBracketLegsAndMalformedPrices() {
        let target = VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-1")

        func payload(
            limitPrice: String? = "100.50",
            orderClass: String? = nil,
            takeProfit: AlpacaTakeProfitRequest? = nil
        ) -> AlpacaOrderRequest {
            AlpacaOrderRequest(
                symbol: "AAPL",
                qty: "1",
                notional: nil,
                side: "buy",
                type: "limit",
                position_intent: nil,
                time_in_force: "day",
                limit_price: limitPrice,
                stop_price: nil,
                trail_price: nil,
                trail_percent: nil,
                extended_hours: nil,
                client_order_id: nil,
                order_class: orderClass,
                take_profit: takeProfit,
                stop_loss: nil
            )
        }

        XCTAssertNoThrow(try PlaceOrderRequestDTO(target: target, payload: payload()))
        XCTAssertThrowsError(try PlaceOrderRequestDTO(
            target: target,
            payload: payload(orderClass: "bracket", takeProfit: AlpacaTakeProfitRequest(limit_price: "120"))
        ))
        XCTAssertThrowsError(try PlaceOrderRequestDTO(target: target, payload: payload(limitPrice: "1,23")))
        XCTAssertThrowsError(try PlaceOrderRequestDTO(target: target, payload: payload(limitPrice: "12abc")))
    }

    func testVicuMarketClientErrorPropagationAndPartialDetailFallback() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
        let sessionStore = InMemoryVicuSessionStore(
            initialSession: VicuSession(
                accessToken: "valid-token",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "valid-refresh",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "User",
                accountType: .registered,
                hasPasskey: true,
                identities: []
            )
        )

        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let marketClient = VicuMarketClient(connect: connect)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 400,
            json: #"{"code":"failed_precondition","message":"market data is not configured"}"#
        )
        do {
            _ = try await marketClient.fetchMarketOverviewData()
            XCTFail("Expected fetchMarketOverviewData to throw when GetQuotes fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 400)
        }

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 200,
            json: #"{"quotes":[{"symbol":"SPY","lastDone":602.5,"prevClose":598.0}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 503,
            json: #"{"code":"unavailable","message":"candlesticks unavailable"}"#
        )

        let partial = try await marketClient.fetchAssetMarketData(symbol: "SPY", range: .oneDay)
        XCTAssertEqual(partial.stockSnapshot?.latestTrade?.price, 602.5)
        XCTAssertTrue(partial.bars.isEmpty)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 503,
            json: #"{"code":"unavailable","message":"quotes unavailable"}"#
        )
        do {
            _ = try await marketClient.fetchAssetMarketData(symbol: "SPY", range: .oneDay)
            XCTFail("Expected fetchAssetMarketData to throw when both quotes and candlesticks fail")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 503)
        }

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[]}"#
        )
        let emptyBars = try await marketClient.fetchAssetMarketData(symbol: "SPY", range: .oneDay)
        XCTAssertNil(emptyBars.stockSnapshot)
        XCTAssertTrue(emptyBars.bars.isEmpty)

        let mostActive = try await marketClient.fetchMostActiveMarketSymbols(top: 5)
        XCTAssertEqual(mostActive.count, 5)
        XCTAssertTrue(mostActive.allSatisfy { $0.price == nil })
    }

    func testVicuMarketClientFetchesDepthForDetailAndSnapshotButNotLatestBar() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (marketClient, transport) = try makeVicuMarketTestClient(now: now)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 200,
            json: #"{"quotes":[{"symbol":"SOXL","lastDone":47.70,"prevClose":42.09,"timestamp":"2026-12-03T16:22:00Z"}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[{"open":45.0,"high":48.0,"low":44.5,"close":47.70,"volume":1000,"timestamp":"2026-12-03T16:20:00Z"}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getDepth,
            statusCode: 200,
            json: """
            {
              "asks": [
                {"position": 2, "price": 47.75, "volume": 300},
                {"position": 1, "price": 47.71, "volume": 120},
                {"position": 3, "price": 0, "volume": 50}
              ],
              "bids": [
                {"position": 2, "price": 47.65, "volume": 400},
                {"position": 1, "price": 47.69, "volume": 0}
              ]
            }
            """
        )

        let marketData = try await marketClient.fetchAssetMarketData(symbol: "SOXL", range: .oneDay)
        XCTAssertEqual(marketData.stockSnapshot?.latestTrade?.price, 47.70)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.askPrice, 47.71)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.askSize, 120)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.bidPrice, 47.69)
        XCTAssertNil(marketData.stockSnapshot?.latestQuote?.bidSize)
        XCTAssertEqual(marketData.stockSnapshot?.latestQuote?.spread ?? -1, 0.02, accuracy: 0.0001)

        let snapshot = try await marketClient.fetchStockSnapshot(symbol: "SOXL")
        XCTAssertEqual(snapshot?.latestQuote?.askPrice, 47.71)
        XCTAssertEqual(snapshot?.latestQuote?.bidPrice, 47.69)

        let depthReads = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Market.getDepth)
        XCTAssertEqual(depthReads, 2)
    }

    func testVicuMarketClientDegradesGracefullyWhenDepthFails() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (marketClient, transport) = try makeVicuMarketTestClient(now: now)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 200,
            json: #"{"quotes":[{"symbol":"SOXL","lastDone":47.70,"prevClose":42.09}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getCandlesticks,
            statusCode: 200,
            json: #"{"candlesticks":[{"open":45.0,"high":48.0,"low":44.5,"close":47.70,"volume":1000,"timestamp":"2026-12-03T16:20:00Z"}]}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getDepth,
            statusCode: 503,
            json: #"{"code":"unavailable","message":"depth unavailable"}"#
        )

        let marketData = try await marketClient.fetchAssetMarketData(symbol: "SOXL", range: .oneDay)
        XCTAssertEqual(marketData.stockSnapshot?.latestTrade?.price, 47.70)
        XCTAssertNil(marketData.stockSnapshot?.latestQuote)
        XCTAssertEqual(marketData.bars.count, 1)
    }

    func testTransientSigningKeyErrorPreservesSessionWhileInvalidStoredKeyClearsIt() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let session = VicuSession(
            accessToken: "valid-token",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "valid-refresh",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-1",
            displayName: "User",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )
        let sessionStore = InMemoryVicuSessionStore(initialSession: session)
        let keyStore = FailingDeviceKeyStore(errorToThrow: DeviceKeyError.keychainFailure(errSecInteractionNotAllowed))
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )

        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Auth.getMe,
                body: [String: String](),
                auth: .requiredAppSession
            )
            XCTFail("Expected transient DeviceKeyError to be thrown")
        } catch let error as DeviceKeyError {
            XCTAssertEqual(error, .keychainFailure(errSecInteractionNotAllowed))
        }
        let persistedAfterPost = try sessionStore.load()
        XCTAssertEqual(persistedAfterPost, session)
        let clearCount1 = keyStore.clearCallCount
        XCTAssertEqual(clearCount1, 0)

        do {
            _ = try await coordinator.refreshSessionSingleFlight()
            XCTFail("Expected transient DeviceKeyError during refresh")
        } catch let error as DeviceKeyError {
            XCTAssertEqual(error, .keychainFailure(errSecInteractionNotAllowed))
        }
        let persistedAfterRefresh = try sessionStore.load()
        XCTAssertEqual(persistedAfterRefresh, session)
        let clearCount2 = keyStore.clearCallCount
        XCTAssertEqual(clearCount2, 0)

        keyStore.setError(DeviceKeyError.invalidStoredKey)
        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Auth.getMe,
                body: [String: String](),
                auth: .requiredAppSession
            )
            XCTFail("Expected VicuServerError.unauthenticatedSession")
        } catch let error as VicuServerError {
            XCTAssertEqual(error, .unauthenticatedSession)
        }
        let persistedAfterPermanent = try sessionStore.load()
        XCTAssertNil(persistedAfterPermanent)
        XCTAssertEqual(keyStore.clearCallCount, 1)
    }

    func testVicuOrderAssetAndScheduleDTOsAndRPCs() async throws {
        let bracketOrderJSON = Data("""
        {
          "id": "ord-parent",
          "symbol": "AAPL",
          "side": "ORDER_SIDE_BUY",
          "orderType": "ORDER_TYPE_TRAILING_STOP",
          "timeInForce": "TIME_IN_FORCE_DAY",
          "status": "new",
          "orderClass": "bracket",
          "failedAt": "2026-12-07T15:00:00Z",
          "replacedAt": "2026-12-07T15:01:00Z",
          "highWaterMark": "245.50",
          "legs": [
            {
              "id": "ord-tp",
              "symbol": "AAPL",
              "side": "ORDER_SIDE_SELL",
              "orderType": "ORDER_TYPE_LIMIT",
              "timeInForce": "TIME_IN_FORCE_GTC",
              "status": "held",
              "limitPrice": "260.00"
            }
          ]
        }
        """.utf8)
        let bracketOrder = try JSONDecoder().decode(VicuOrderDTO.self, from: bracketOrderJSON).toAlpacaOrder()
        XCTAssertEqual(bracketOrder.orderClass, "bracket")
        XCTAssertEqual(bracketOrder.failedAt, "2026-12-07T15:00:00Z")
        XCTAssertEqual(bracketOrder.replacedAt, "2026-12-07T15:01:00Z")
        XCTAssertEqual(bracketOrder.highWaterMark, "245.50")
        XCTAssertEqual(bracketOrder.legs?.count, 1)
        XCTAssertEqual(bracketOrder.legs?.first?.id, "ord-tp")
        XCTAssertEqual(bracketOrder.legs?.first?.limitPrice, "260.00")

        let simpleOrder = try JSONDecoder().decode(VicuOrderDTO.self, from: Data(#"{"id":"ord-simple","symbol":"SPY"}"#.utf8)).toAlpacaOrder()
        XCTAssertNil(simpleOrder.orderClass)
        XCTAssertNil(simpleOrder.legs)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (_, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)
        let sessionStore = InMemoryVicuSessionStore()
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now })),
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)
        let target = VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "id-paper-1")

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getAsset,
            statusCode: 200,
            json: """
            {
              "asset": {
                "id": "asset-pltr",
                "assetClass": "us_equity",
                "exchange": "NASDAQ",
                "symbol": "PLTR",
                "name": "Palantir Technologies Inc.",
                "status": "active",
                "tradable": true,
                "maintenanceMarginRequirement": 100,
                "marginRequirementLong": "100",
                "marginRequirementShort": "100",
                "borrowStatus": "hard_to_borrow",
                "fractionable": true,
                "attributes": ["has_options"]
              }
            }
            """
        )
        let asset = try await tradingClient.getAsset(target: target, symbolOrAssetID: "PLTR")
        XCTAssertEqual(asset.symbol, "PLTR")
        XCTAssertEqual(asset.tradable, true)
        XCTAssertEqual(asset.marginable, false)
        XCTAssertEqual(asset.shortable, false)
        XCTAssertEqual(asset.easyToBorrow, false)
        XCTAssertEqual(asset.borrowStatus, "hard_to_borrow")
        XCTAssertEqual(asset.fractionable, true)
        XCTAssertEqual(asset.maintenanceMarginRequirement, 100)
        XCTAssertEqual(asset.attributes, ["has_options"])

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule,
            statusCode: 200,
            json: """
            {
              "clock": {
                "timestamp": "2026-12-25T15:00:00Z",
                "isMarketDay": false,
                "isOpen": false,
                "nextOpen": "2026-12-28T14:30:00Z",
                "nextClose": "2026-12-28T21:00:00Z",
                "phase": "closed"
              },
              "calendar": [
                {
                  "date": "2026-12-24",
                  "coreStart": "2026-12-24T14:30:00Z",
                  "coreEnd": "2026-12-24T18:00:00Z",
                  "preStart": "2026-12-24T09:00:00Z",
                  "preEnd": "2026-12-24T14:30:00Z",
                  "postStart": "2026-12-24T18:00:00Z",
                  "postEnd": "2026-12-24T22:00:00Z",
                  "settlementDate": "2026-12-28"
                }
              ],
              "overnightCalendar": [
                {
                  "date": "2026-12-24",
                  "coreStart": "2026-12-24T01:00:00Z",
                  "coreEnd": "2026-12-24T09:00:00Z"
                }
              ]
            }
            """
        )
        let schedule = try await tradingClient.getMarketSchedule(target: target, startDate: "2026-12-24", endDate: "2026-12-28")
        XCTAssertFalse(schedule.clock.isMarketDay)
        XCTAssertFalse(schedule.clock.isOpen)
        XCTAssertEqual(schedule.clock.phase, "closed")
        XCTAssertEqual(schedule.calendar.count, 1)
        XCTAssertEqual(schedule.calendar.first?.coreEnd, "2026-12-24T18:00:00Z")
        XCTAssertEqual(schedule.overnightCalendar.count, 1)
    }

    @MainActor
    func testVicuMarketClientDoesNotFabricatePermissionsAndMarketsServiceUsesAuthoritativeAssetAndSchedule() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (marketClient, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)

        let curatedAssets = try await marketClient.fetchAssets(assetClass: "us_equity")
        XCTAssertFalse(curatedAssets.isEmpty)
        XCTAssertTrue(curatedAssets.allSatisfy {
            $0.tradable == nil && $0.marginable == nil && $0.shortable == nil && $0.fractionable == nil && $0.attributes == nil
        })

        let sessionStore = InMemoryVicuSessionStore()
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now })),
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)
        let managedGateway = VicuTradingBrokerAdapter(trading: tradingClient, brokerage: FixedBrokerageService())

        let vicuMarketStub = ConfigurableVicuMarketService(
            assetMarketData: VicuAssetMarketData(
                stockSnapshot: nil,
                bars: [],
                chartBaseline: nil,
                latestBar: nil
            ),
            stockSnapshot: nil
        )
        let managedMarkets = MarketsService(
            vicuMarket: vicuMarketStub,
            broker: managedGateway
        )
        let managedContext = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-paper-1",
            brokerAccountID: "acct-1",
            displayLabel: "••0001"
        )

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getAsset,
            statusCode: 200,
            json: """
            {
              "asset": {
                "id": "gme-uuid",
                "assetClass": "us_equity",
                "exchange": "NYSE",
                "symbol": "GME",
                "name": "GameStop Corp.",
                "status": "active",
                "tradable": true,
                "marginable": false,
                "shortable": false,
                "easyToBorrow": false,
                "fractionable": true,
                "attributes": ["has_options"]
              }
            }
            """
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule,
            statusCode: 200,
            json: """
            {
              "clock": {
                "timestamp": "2026-12-25T15:00:00Z",
                "isMarketDay": false,
                "isOpen": false,
                "phase": "closed"
              },
              "calendar": [
                {
                  "date": "2026-12-24",
                  "coreStart": "2026-12-24T14:30:00Z",
                  "coreEnd": "2026-12-24T18:00:00Z"
                }
              ],
              "overnightCalendar": []
            }
            """
        )

        let managedDetail = try await managedMarkets.fetchAssetDetail(
            symbol: "GME",
            range: .oneDay,
            feed: .vicuServer,
            context: managedContext.market
        )
        XCTAssertEqual(managedDetail.asset.id, "gme-uuid")
        XCTAssertEqual(managedDetail.asset.name, "GameStop Corp.")
        XCTAssertEqual(managedDetail.asset.marginable, false)
        XCTAssertEqual(managedDetail.asset.shortable, false)
        XCTAssertEqual(managedDetail.asset.fractionable, true)
        XCTAssertEqual(managedDetail.asset.attributes, ["has_options"])
        XCTAssertNil(managedDetail.sessionProgress)

        let managedOverview = try await managedMarkets.fetchMarketOverview(context: managedContext.market)
        XCTAssertFalse(managedOverview.clock.isMarketDay)
        XCTAssertEqual(managedOverview.clock.phase, "closed")
        XCTAssertEqual(managedOverview.calendar.first?.coreEnd, "2026-12-24T18:00:00Z")

        let managedCurrentSnapshot = try await managedMarkets.fetchCurrentStockSnapshot(
            symbol: "GME",
            feed: .vicuServer,
            context: managedContext.market
        )
        XCTAssertNil(managedCurrentSnapshot.activeSession)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule,
            statusCode: 501,
            json: #"{"code":"unimplemented","message":"not implemented"}"#
        )
        do {
            _ = try await managedMarkets.fetchMarketOverview(context: managedContext.market)
            XCTFail("Expected fetchMarketOverview to throw when GetMarketSchedule fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 501)
        }
        do {
            _ = try await managedMarkets.fetchAssetDetail(
                symbol: "GME",
                range: .oneDay,
                feed: .vicuServer,
                context: managedContext.market
            )
            XCTFail("Expected fetchAssetDetail to throw when GetMarketSchedule fails")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.statusCode, 501)
        }

        func makeOptionAccount(level: Int?) -> AlpacaAccount {
            AlpacaAccount(
                id: "acct-opt",
                accountNumber: "PA1",
                createdAt: nil,
                status: "ACTIVE",
                currency: "USD",
                buyingPower: "10000.00",
                regtBuyingPower: nil,
                daytradingBuyingPower: nil,
                effectiveBuyingPower: "10000.00",
                nonMarginableBuyingPower: "10000.00",
                optionsBuyingPower: "10000.00",
                bodDtbp: nil,
                cash: "10000.00",
                accruedFees: nil,
                portfolioValue: "10000.00",
                patternDayTrader: false,
                tradingBlocked: false,
                transfersBlocked: false,
                accountBlocked: false,
                tradeSuspendedByUser: false,
                multiplier: "2",
                shortingEnabled: true,
                equity: "10000.00",
                lastEquity: "10000.00",
                longMarketValue: nil,
                shortMarketValue: nil,
                positionMarketValue: nil,
                initialMargin: nil,
                maintenanceMargin: nil,
                lastMaintenanceMargin: nil,
                sma: nil,
                daytradeCount: 0,
                balanceAsOf: nil,
                cryptoStatus: nil,
                optionsApprovedLevel: level,
                optionsTradingLevel: level,
                cryptoTier: nil,
                intradayAdjustments: nil,
                pendingRegTAFFees: nil
            )
        }

        let optionStore = OptionTradeStore(
            contractSymbol: "NVDA261218C00140000",
            initialIntent: .buyToOpen,
            initialSnapshotModel: nil
        )
        optionStore.draft.quantityText = "1"
        optionStore.draft.limitPriceText = "2.50"

        optionStore.configureForTesting(account: makeOptionAccount(level: nil))
        XCTAssertFalse(optionStore.validation.issues.isEmpty, "Nil optionsTradingLevel must be blocked")

        optionStore.configureForTesting(account: makeOptionAccount(level: 0))
        XCTAssertFalse(optionStore.validation.issues.isEmpty, "optionsTradingLevel == 0 must be blocked")

        optionStore.configureForTesting(account: makeOptionAccount(level: 2))
        XCTAssertTrue(optionStore.validation.issues.isEmpty, "optionsTradingLevel == 2 must allow buyToOpen")

        optionStore.configureForTesting(account: makeOptionAccount(level: nil), reportsTradingLevels: false)
        XCTAssertTrue(optionStore.validation.issues.isEmpty, "a broker without option levels must not block the order")
        optionStore.configureForTesting(account: makeOptionAccount(level: 0), reportsTradingLevels: false)
        XCTAssertFalse(optionStore.validation.issues.isEmpty, "a reported level of 0 still blocks")
        optionStore.configureForTesting(account: nil, reportsTradingLevels: false)
        XCTAssertFalse(optionStore.validation.issues.isEmpty, "an account that is not loaded still blocks")
    }

    func testVicuAuthClientBrokerLinkRequestsAndLongbridgeSession() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
        let sessionStore = InMemoryVicuSessionStore(
            initialSession: VicuSession(
                accessToken: "valid-token",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "valid-refresh",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-lb",
                displayName: "LB User",
                accountType: .registered,
                hasPasskey: true,
                identities: []
            )
        )
        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let client = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startLinkBrokerOAuth,
            statusCode: 200,
            json: #"{"authorizeUrl":"https://openapi.longbridge.com/oauth2/authorize?state=lb-s1","state":"lb-s1"}"#
        )
        let start = try await client.beginBrokerLink(.longbridge, theme: .dark)
        XCTAssertEqual(start.state, "lb-s1")
        _ = try await client.beginBrokerLink(.longbridge, theme: .light)

        let startRequests = await transport.requests(forPathSuffix: APIPaths.VicuServer.Auth.startLinkBrokerOAuth)
        XCTAssertEqual(startRequests.count, 2)
        let startBodies = try startRequests.map { request -> [String: Any] in
            let body = try XCTUnwrap(request.httpBody)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
        XCTAssertEqual(startBodies[0]["broker"] as? String, "BROKER_KIND_LONGBRIDGE")
        XCTAssertEqual(startBodies[0]["theme"] as? String, "CONSENT_THEME_DARK")
        XCTAssertEqual(startBodies[1]["broker"] as? String, "BROKER_KIND_LONGBRIDGE")
        XCTAssertEqual(startBodies[1]["theme"] as? String, "CONSENT_THEME_LIGHT")

        let userJSON = """
        {"id":"u-lb","displayName":"LB User","status":"active","accountType":"registered","tier":"free","hasPasskey":true,"passkeyCount":1,"identities":[{"id":"id-lb-1","provider":"longbridge","subject":"H10000001","env":"live","label":"Longbridge ••0001","oauthConnected":true}]}
        """
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.linkBrokerOAuth,
            statusCode: 200,
            json: #"{"user":\#(userJSON)}"#
        )
        let linked = try await client.finishBrokerLink(.longbridge, code: "code-1", state: "lb-s1")
        XCTAssertEqual(linked.identities.first?.brokerProvider, .longbridge)
        XCTAssertEqual(linked.identities.first?.tradeEnvironment, .live)

        let linkCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.linkBrokerOAuth)
        XCTAssertEqual(linkCount, 1)
    }

    func testGuestSessionBrowsesMarketsWithoutABrokerAccount() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let guest = VicuLinkedIdentity(
            id: "id-guest", provider: "guest", subject: "abc123", env: "", label: "",
            createdAt: now, lastLoginAt: now, oauthConnected: false
        )
        let alpaca = VicuLinkedIdentity(
            id: "id-alp", provider: "alpaca", subject: "acct-1", env: "live", label: "",
            createdAt: now, lastLoginAt: now, oauthConnected: true
        )
        var session = VicuSession(
            accessToken: "at", accessExpiresAt: now.addingTimeInterval(600), refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400), userID: "user-guest", displayName: "Guest",
            accountType: .guest,
            hasPasskey: false,
            identities: [guest]
        )

        XCTAssertTrue(guest.isGuest)
        XCTAssertNil(guest.brokerProvider)
        XCTAssertTrue(session.isGuest)
        XCTAssertNil(AccountContextResolver.resolve(environment: .live, session: session).context)

        let market = MarketContext(userID: session.userID, isGuest: true)
        XCTAssertTrue(market.isGuest)
        XCTAssertEqual(market, MarketContext(userID: "user-guest", isGuest: true))
        XCTAssertNotEqual(market.cacheScopeID, MarketContext(userID: "other", isGuest: true).cacheScopeID)
        let broker = ActiveAccountContext(
            environment: .live, brokerProvider: .alpaca, identityID: "broker-id",
            brokerAccountID: "", displayLabel: ""
        )
        XCTAssertFalse(broker.market.isGuest)
        XCTAssertNotEqual(market.cacheScopeID, broker.cacheScopeID)

        session.accountType = .registered
        session.identities.append(alpaca)
        XCTAssertFalse(session.isGuest)
    }

    func testVicuAuthClientStartsAGuestSessionWithAFreshDeviceKey() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let keyStore = InMemoryDeviceKeyStore()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let client = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g","refreshToken":"rt-g"},"user":{"id":"u-g","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-g","provider":"guest","subject":"abc","oauthConnected":false}]},"created":true}"#
        )

        let session = try await client.startGuestSession(deviceName: "iPhone")
        XCTAssertTrue(session.isGuest)
        XCTAssertEqual(session.userID, "u-g")
        XCTAssertEqual(session.accessToken, "at-g")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-g")
        let requests = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession)
        XCTAssertEqual(requests, 1)
    }

    func testClosePositionRequestCarriesTheClientOrderID() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (_, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: InMemoryVicuSessionStore(),
            signer: VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: { now })),
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let client = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)
        let path = APIPaths.VicuServer.Trading.closePosition
        await transport.setResponse(forPathSuffix: path, statusCode: 200, json: #"{"order":{"id":"o1","symbol":"MSFT"}}"#)
        let order = try await client.closePosition(
            target: VicuAccountTargetDTO(provider: .webull, environment: .live, identityID: "id-wb"),
            symbolOrAssetID: "MSFT", clientOrderID: "vicu-1",
            limits: PositionCloseLimits(expectedSide: "long", maxQty: "50", positionKey: "equity-MSFT")
        )
        XCTAssertEqual(order.id, "o1")
        let requests = await transport.requests(forPathSuffix: path)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(requests.first?.httpBody)) as? [String: Any])
        XCTAssertEqual(body["clientOrderId"] as? String, "vicu-1")
        XCTAssertEqual(body["expectedSide"] as? String, "long")
        XCTAssertEqual(body["maxQty"] as? String, "50")
        XCTAssertEqual(body["positionKey"] as? String, "equity-MSFT")
    }

    func testMarketsServiceServesGuestsFromBrokerFreeEndpoints() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (_, transport, connect) = try makeVicuMarketTestTransportAndClient(now: now)
        let coordinator = connect.sessionCoordinator
        let markets = MarketsService(
            vicuMarket: ConfigurableVicuMarketService(
                assetMarketData: VicuAssetMarketData(stockSnapshot: nil, bars: [], chartBaseline: nil, latestBar: nil),
                stockSnapshot: nil
            ),
            broker: VicuTradingBrokerAdapter(
                trading: VicuTradingClient(connect: connect, sessionCoordinator: coordinator),
                brokerage: VicuBrokerageClient(connect: connect, sessionCoordinator: coordinator)
            )
        )

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Brokerage.getInstrument,
            statusCode: 200,
            json: #"{"instrument":{"symbol":"gme","name":"GameStop Corp.","exchange":"NYSE","assetClass":"ASSET_CLASS_EQUITY","active":true}}"#
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Brokerage.getTradingCalendar,
            statusCode: 200,
            json: #"{"clock":{"timestamp":"2026-12-25T15:00:00Z","isMarketDay":false,"isOpen":false,"phase":"closed"},"calendar":[{"date":"2026-12-24","coreStart":"2026-12-24T14:30:00Z","coreEnd":"2026-12-24T18:00:00Z"}],"overnightCalendar":[]}"#
        )

        let guest = MarketContext(userID: "u-g", isGuest: true)
        let detail = try await markets.fetchAssetDetail(symbol: "GME", range: .oneDay, feed: .vicuServer, context: guest)
        XCTAssertEqual(detail.asset.symbol, "GME")
        XCTAssertEqual(detail.asset.name, "GameStop Corp.")

        let overview = try await markets.fetchMarketOverview(context: guest)
        XCTAssertEqual(overview.clock.phase, "closed")
        XCTAssertEqual(overview.calendar.first?.coreEnd, "2026-12-24T18:00:00Z")

        let asset = try await markets.fetchAsset(symbolOrAssetID: "GME", context: guest)
        XCTAssertEqual(asset.symbol, "GME")

        let tradingAssetCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Trading.getAsset)
        let tradingScheduleCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Trading.getMarketSchedule)
        XCTAssertEqual(tradingAssetCalls, 0)
        XCTAssertEqual(tradingScheduleCalls, 0)
        let calendarCalls = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Brokerage.getTradingCalendar)
        XCTAssertEqual(calendarCalls, 2)
    }

    func testLongbridgeHistoryIsDailyOnly() {
        let brokers = BrokerCatalog.app
        XCTAssertTrue(brokers.isEnabled(.intradayPortfolioHistory, for: .alpaca))
        XCTAssertEqual(PortfolioHistoryRange.supported(intraday: true), PortfolioHistoryRange.allCases)
        XCTAssertEqual(PortfolioHistoryRange.oneDay.supported(intraday: true), .oneDay)

        XCTAssertFalse(brokers.isEnabled(.intradayPortfolioHistory, for: .longbridge))
        XCTAssertFalse(PortfolioHistoryRange.supported(intraday: false).contains(.oneDay))
        XCTAssertEqual(PortfolioHistoryRange.oneDay.supported(intraday: false), .oneWeek)
        XCTAssertEqual(PortfolioHistoryRange.threeMonths.supported(intraday: false), .threeMonths)
    }

    func testBrokerFeatureNeedsModuleSupportAndFlag() {
        let allOn = BrokerCatalog.app
        XCTAssertTrue(allOn.isEnabled(.watchlistImport, for: .alpaca))
        XCTAssertTrue(allOn.isEnabled(.watchlistImport, for: .longbridge))
        XCTAssertFalse(allOn.isEnabled(.bracketOrders, for: .alpaca))

        let flagged = BrokerCatalog(
            modules: [AlpacaModule(), LongbridgeModule()],
            flags: LocalFeatureFlags(off: [.watchlistImport])
        )
        XCTAssertFalse(flagged.isEnabled(.watchlistImport, for: .alpaca))
        XCTAssertTrue(flagged.isEnabled(.intradayPortfolioHistory, for: .alpaca))

        let alpacaOnly = BrokerCatalog(modules: [AlpacaModule()], flags: LocalFeatureFlags.allOn)
        XCTAssertFalse(alpacaOnly.isEnabled(.intradayPortfolioHistory, for: .longbridge))
    }

    @MainActor
    func testBrokerRuntimeRebuildsSessionPerAccount() {
        let runtime = BrokerRuntime(catalog: .app, core: .stub())
        XCTAssertNil(runtime.session)
        XCTAssertFalse(runtime.isEnabled(.intradayPortfolioHistory))

        let alpaca = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: "id-alpaca",
            brokerAccountID: "PA1",
            displayLabel: "••PA1"
        )
        runtime.activate(alpaca)
        XCTAssertTrue(runtime.session is AlpacaBrokerSession)
        XCTAssertTrue(runtime.isEnabled(.intradayPortfolioHistory))

        let first = runtime.session
        runtime.activate(alpaca)
        XCTAssertTrue(runtime.session === first)

        let longbridge = ActiveAccountContext(
            environment: .live,
            brokerProvider: .longbridge,
            identityID: "id-longbridge",
            brokerAccountID: "LB1",
            displayLabel: "••LB1"
        )
        runtime.activate(longbridge)
        XCTAssertTrue(runtime.session is LongbridgeBrokerSession)
        XCTAssertFalse(runtime.isEnabled(.intradayPortfolioHistory))
        XCTAssertTrue(runtime.isEnabled(.extendedHoursTrading))

        let longbridgePaper = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .longbridge,
            identityID: "id-longbridge-paper",
            brokerAccountID: "LBPT1",
            displayLabel: "••LBPT1"
        )
        runtime.activate(longbridgePaper)
        XCTAssertFalse(runtime.isEnabled(.extendedHoursTrading))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .alpaca, environment: .live))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .alpaca, environment: .paper))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .longbridge, environment: .live))
        XCTAssertFalse(BrokerCatalog.app.isEnabled(.extendedHoursTrading, for: .longbridge, environment: .paper))

        runtime.activate(nil)
        XCTAssertNil(runtime.session)
        XCTAssertFalse(runtime.isEnabled(.watchlistImport))
        XCTAssertFalse(runtime.isEnabled(.extendedHoursTrading))
    }

    @MainActor
    func testAppModelAccountSwitchAndPortfolioHistoryRangeClamping() async throws {
        let now = Date()
        let alpacaLive = VicuLinkedIdentity(
            id: "id-alp-live",
            provider: "alpaca",
            subject: "alpaca-live-1",
            env: "live",
            label: "Alpaca ••9876",
            createdAt: now.addingTimeInterval(-3600),
            lastLoginAt: now,
            oauthConnected: true
        )
        let longbridgeLive = VicuLinkedIdentity(
            id: "id-lb-live",
            provider: "longbridge",
            subject: "H10000001",
            env: "live",
            label: "Longbridge ••0001",
            createdAt: now.addingTimeInterval(-1800),
            lastLoginAt: now.addingTimeInterval(-60),
            oauthConnected: true
        )
        let session = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-switch",
            displayName: "Switcher",
            accountType: .registered,
            hasPasskey: true,
            identities: [alpacaLive, longbridgeLive]
        )

        let tradingSpy = PortfolioHistoryTradingSpy()
        let services = AppServices.testing(vicuTrading: tradingSpy)
        try services.vicuSessionStore.save(session)
        let app = AppModel(services: services)
        app.environment = .live
        app.vicuSession = session
        services.configurationStore.setValue(alpacaLive.id, for: session.selectionKey)
        app.recomputeActiveAccountContext()

        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .alpaca)
        XCTAssertFalse(app.isDailyPortfolioHistory)
        XCTAssertEqual(app.portfolio.historyRange, .oneDay)

        await app.refresh()
        XCTAssertEqual(app.portfolio.history.count, 2)
        XCTAssertNotNil(app.portfolio.historyByRange[.oneDay])

        services.configurationStore.setValue(longbridgeLive.id, for: session.selectionKey)
        app.recomputeActiveAccountContext()
        await app.refresh()
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)
        XCTAssertTrue(app.isDailyPortfolioHistory)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)
        XCTAssertNil(app.portfolio.historyByRange[.oneDay], "switching accounts must clear previous account's cached 1D history")
        XCTAssertNotNil(app.portfolio.historyByRange[.oneWeek])

        app.vicuSession = session
        services.configurationStore.setValue(alpacaLive.id, for: session.selectionKey)
        app.recomputeActiveAccountContext()
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .alpaca)
        XCTAssertTrue(app.portfolio.historyByRange.isEmpty)
        services.configurationStore.setValue(longbridgeLive.id, for: session.selectionKey)
        app.recomputeActiveAccountContext()
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)

        await app.selectPortfolioHistoryRange(.oneDay)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)

        app.portfolio.applyHistory([], for: .oneWeek)
        await tradingSpy.resetRecordedRanges()
        await app.refreshPortfolioHistory(for: .oneDay, forceRefresh: true)
        XCTAssertEqual(app.portfolio.historyRange, .oneWeek)
        let recorded = await tradingSpy.recordedRanges
        XCTAssertEqual(recorded, [.oneWeek])
        XCTAssertEqual(app.portfolio.history.count, 2)

        await tradingSpy.setUnimplemented(true)
        let initialNoticeID = app.portfolio.historyServerErrorNoticeID
        await app.refreshPortfolioHistory(for: .oneMonth, forceRefresh: true, isUserInitiated: true)
        XCTAssertNil(app.portfolio.historyError(for: .oneMonth))
        XCTAssertEqual(app.portfolio.historyServerErrorNoticeID, initialNoticeID)
    }

    @MainActor
    func testLongbridgeReconnectGoesThroughBrokerLink() async throws {
        let now = Date()
        let expiredLongbridge = VicuLinkedIdentity(
            id: "id-lb-1",
            provider: "longbridge",
            subject: "H10000001",
            env: "live",
            label: "Longbridge ••0001",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: false
        )
        let initialSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-lb",
            displayName: "LB User",
            accountType: .registered,
            hasPasskey: true,
            identities: [expiredLongbridge]
        )
        let transport = PathRoutedConnectTransport()
        let store = InMemoryVicuSessionStore()
        let keys = InMemoryDeviceKeyStore()
        try keys.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keys)
        let coordinator = VicuSessionCoordinator(sessionStore: store, signer: signer, transport: transport)
        let connect = VicuConnectTransport(transport: transport, signer: signer, sessionCoordinator: coordinator)
        let api = VicuAuthClient(connect: connect, keyStore: keys, sessionCoordinator: coordinator)
        let auth = APIPaths.VicuServer.Auth.self
        let challenge = #"{"authorizeUrl":"https://openapi.longbridge.com/oauth2/authorize?state=state-1","state":"state-1"}"#
        let user = #"{"id":"user-lb","accountType":"registered","tier":"free","status":"active","hasPasskey":true,"passkeyCount":1,"identities":[{"id":"id-lb-1","provider":"longbridge","subject":"H10000001","env":"live","oauthConnected":true}]}"#
        await transport.setResponse(forPathSuffix: auth.startLinkBrokerOAuth, statusCode: 200, json: challenge)
        await transport.setResponse(forPathSuffix: auth.linkBrokerOAuth, statusCode: 200, json: #"{"user":\#(user)}"#)
        await transport.setResponse(forPathSuffix: APIPaths.VicuServer.Brokerage.listBrokerConnections, statusCode: 200,
            json: #"{"connections":[{"id":"id-lb-1","publicId":"brk_1","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_LIVE","accountId":"H10000001","oauthConnected":true}]}"#)
        let services = AppServices.testing(
            vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys, signer: signer, sessionCoordinator: coordinator,
            oauthCoordinator: StubOAuthCoordinator(result: .authorized(code: "lb-code", state: "state-1"))
        )
        let app = AppModel(services: services)
        app.environment = .live
        try services.vicuSessionStore.save(initialSession)
        app.vicuSession = initialSession
        app.recomputeActiveAccountContext()

        app.handleServerOAuthReconnectRequired(environment: .live, identityID: "id-lb-1")
        XCTAssertEqual(app.oauthReconnectPrompt?.provider, .longbridge)

        guard let prompt = app.oauthReconnectPrompt else {
            return XCTFail("Expected OAuth reconnect prompt")
        }
        let reconnectResult = await app.reconnectOAuth(prompt)
        guard case .success(.live) = reconnectResult else {
            return XCTFail("Expected Longbridge reconnect success, got \(reconnectResult)")
        }
        XCTAssertEqual(app.activeAccountContext?.brokerProvider, .longbridge)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertEqual(app.environment, .live)
        let requests = await transport.requests(forPathSuffix: auth.linkBrokerOAuth)
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer at")
        XCTAssertEqual(app.activeLinkedIdentity?.publicID, "brk_1")
        XCTAssertEqual(app.vicuSession?.accessToken, "at")

        app.handleServerOAuthReconnectRequired(environment: .live, identityID: "foreign-id")
        XCTAssertNil(app.oauthReconnectPrompt)

        let expiredLB = expiredLongbridge
        let expiredSession = VicuSession(
            accessToken: "at-expired",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-expired",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-lb",
            displayName: "LB User",
            accountType: .registered,
            hasPasskey: true,
            identities: [expiredLB]
        )
        try services.vicuSessionStore.save(expiredSession)
        app.handleServerOAuthReconnectRequired(environment: .live, identityID: "id-lb-1")
        XCTAssertEqual(app.oauthReconnectPrompt?.provider, .longbridge)
        XCTAssertEqual(app.oauthReconnectPrompt?.currentAccountLabel, "••0001", "the sheet already names the broker")
    }

    private func makeVicuMarketTestClient(now: Date) throws -> (VicuMarketClient, PathRoutedConnectTransport) {
        let (client, transport, _) = try makeVicuMarketTestTransportAndClient(now: now)
        return (client, transport)
    }

    private func makeVicuMarketTestTransportAndClient(
        now: Date
    ) throws -> (VicuMarketClient, PathRoutedConnectTransport, VicuConnectTransport) {
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let clock = VicuSigningClock(nowProvider: { now })
        let signer = VicuRequestSigner(keyStore: keyStore, clock: clock)
        let sessionStore = InMemoryVicuSessionStore(
            initialSession: VicuSession(
                accessToken: "valid-token",
                accessExpiresAt: now.addingTimeInterval(600),
                refreshToken: "valid-refresh",
                refreshExpiresAt: now.addingTimeInterval(86_400),
                userID: "u-1",
                displayName: "User",
                accountType: .registered,
                hasPasskey: true,
                identities: []
            )
        )
        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        return (VicuMarketClient(connect: connect), transport, connect)
    }
}

private actor PathRoutedConnectTransport: APITransport {
    struct Response {
        let statusCode: Int
        let data: Data
        let headers: [String: String]

        init(statusCode: Int, data: Data, headers: [String: String] = [:]) {
            self.statusCode = statusCode
            self.data = data
            self.headers = headers
        }
    }

    private var routes: [String: Response] = [:]
    private var sequences: [String: [Response]] = [:]
    private var requestedURLs: [URL] = []
    private var recordedRequests: [URLRequest] = []

    func setResponse(forPathSuffix suffix: String, statusCode: Int, headers: [String: String] = [:], json: String) {
        routes[suffix] = Response(statusCode: statusCode, data: Data(json.utf8), headers: headers)
    }

    func setResponseSequence(forPathSuffix suffix: String, responses: [Response]) {
        sequences[suffix] = responses
    }

    func requestCount(forPathSuffix suffix: String) -> Int {
        requestedURLs.filter { $0.path.hasSuffix(suffix) }.count
    }

    func requests(forPathSuffix suffix: String) -> [URLRequest] {
        recordedRequests.filter { ($0.url?.path ?? "").hasSuffix(suffix) }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url ?? URL(string: "https://api.vicu.trading")!
        requestedURLs.append(url)
        recordedRequests.append(request)
        let matched: Response
        if let seqKey = sequences.keys.first(where: { url.path.hasSuffix($0) }),
           var queue = sequences[seqKey], !queue.isEmpty {
            matched = queue.count > 1 ? queue.removeFirst() : queue[0]
            sequences[seqKey] = queue
        } else {
            matched = routes.first { url.path.hasSuffix($0.key) }?.value
                ?? Response(statusCode: 200, data: Data("{}".utf8))
        }
        var headerFields = ["Content-Type": "application/json"]
        for (key, value) in matched.headers {
            headerFields[key] = value
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: matched.statusCode,
            httpVersion: nil,
            headerFields: headerFields
        )!
        return (matched.data, response)
    }
}

private actor MockConnectHTTPTransport: APITransport {
    struct QueuedResponse {
        let statusCode: Int
        let data: Data
    }

    private let refreshDelayNanoseconds: UInt64
    private var queue: [QueuedResponse] = []
    private var requestedURLs: [URL] = []

    init(refreshDelayNanoseconds: UInt64 = 0) {
        self.refreshDelayNanoseconds = refreshDelayNanoseconds
    }

    func enqueueJSON(statusCode: Int, json: String) {
        queue.append(QueuedResponse(statusCode: statusCode, data: Data(json.utf8)))
    }

    func enqueueConnectError(statusCode: Int, code: String, message: String, reason: String) {
        let payload = """
        {
          "code": "\(code)",
          "message": "\(message)",
          "details": [
            {
              "type": "google.rpc.ErrorInfo",
              "debug": {
                "reason": "\(reason)",
                "domain": "vicu.trading"
              }
            }
          ]
        }
        """
        queue.append(QueuedResponse(statusCode: statusCode, data: Data(payload.utf8)))
    }

    func requestCount(forPathSuffix suffix: String) -> Int {
        requestedURLs.filter { $0.path.hasSuffix(suffix) }.count
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if let url = request.url {
            requestedURLs.append(url)
            if refreshDelayNanoseconds > 0, url.path.hasSuffix(APIPaths.VicuServer.Auth.refresh) {
                try? await Task.sleep(nanoseconds: refreshDelayNanoseconds)
            }
        }
        let next = queue.isEmpty
            ? QueuedResponse(statusCode: 500, data: Data("{}".utf8))
            : queue.removeFirst()
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://api.vicu.trading")!,
            statusCode: next.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (next.data, response)
    }
}

private struct StubVicuMarketService: VicuMarketServicing {
    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData {
        VicuMarketOverviewData(indexQuotes: [], mostActive: [])
    }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] { [] }
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData {
        throw APIClientError.emptyResponse
    }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { nil }
    func fetchDailyBars(symbol: String, from startDate: Date, to endDate: Date) async throws -> [AlpacaMarketBar] { [] }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage {
        AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
    }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
    }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int) async throws -> [MarketActiveSymbol] { [] }
}

private struct StubVicuAuthService: VicuAuthServicing {
    let returnedSession: VicuSession

    func startGuestSession(deviceName: String) async throws -> VicuSession {
        throw APIClientError.invalidResponse
    }

    func fetchCurrentUser() async throws -> VicuSession { returnedSession }
    func deleteAccount() async throws {}
    func logout() async {}
}

@MainActor
private final class StubOAuthCoordinator: AlpacaOAuthCoordinating {
    let result: AlpacaOAuthWebResult
    init(result: AlpacaOAuthWebResult) { self.result = result }
    func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult {
        result
    }
}

private struct ConfigurableVicuMarketService: VicuMarketServicing {
    let assetMarketData: VicuAssetMarketData
    let stockSnapshot: AlpacaStockSnapshot?

    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData {
        VicuMarketOverviewData(indexQuotes: [], mostActive: [])
    }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] { [] }
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData {
        assetMarketData
    }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { stockSnapshot }
    func fetchDailyBars(symbol: String, from startDate: Date, to endDate: Date) async throws -> [AlpacaMarketBar] { [] }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage {
        AlpacaOptionChainPage(snapshots: [], nextPageToken: nil)
    }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage {
        AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil)
    }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int) async throws -> [MarketActiveSymbol] { [] }
}

private final class FailingDeviceKeyStore: DeviceKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var errorToThrow: Error
    private(set) var clearCallCount = 0

    init(errorToThrow: Error) {
        self.errorToThrow = errorToThrow
    }

    func setError(_ error: Error) {
        lock.withLock { errorToThrow = error }
    }

    func generatePendingKey() throws -> PendingDeviceKey {
        let key = SoftwareDeviceSigningKey()
        return PendingDeviceKey(key: key) {}
    }

    func loadSigningKey() throws -> (any DeviceSigningKey)? {
        throw lock.withLock { errorToThrow }
    }

    func clear() throws {
        lock.withLock { clearCallCount += 1 }
    }
}

private actor PortfolioHistoryTradingSpy: VicuTradingServicing {
    private(set) var recordedRanges: [PortfolioHistoryRange] = []
    private var returnsUnimplemented = false

    func resetRecordedRanges() {
        recordedRanges = []
    }

    func setUnimplemented(_ value: Bool) {
        returnsUnimplemented = value
    }

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount {
        AlpacaAccount(
            id: target.identityId ?? "acct",
            accountNumber: "ACCT-1",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: "10000",
            regtBuyingPower: "10000",
            daytradingBuyingPower: "10000",
            effectiveBuyingPower: "10000",
            nonMarginableBuyingPower: "10000",
            optionsBuyingPower: "10000",
            bodDtbp: nil,
            cash: "10000",
            accruedFees: nil,
            portfolioValue: "10500",
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "1",
            shortingEnabled: false,
            equity: "10500",
            lastEquity: "10400",
            longMarketValue: "500",
            shortMarketValue: "0",
            positionMarketValue: "500",
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: nil,
            optionsTradingLevel: nil,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
    }

    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] {
        recordedRanges.append(range)
        if returnsUnimplemented {
            throw VicuServerError.connectError(statusCode: 501, code: "unimplemented", message: "unsupported", reason: nil, metadata: [:])
        }
        let now = Date()
        return [
            PortfolioHistoryPoint(date: now.addingTimeInterval(-86_400), equity: 10_000, profitLoss: 0, profitLossPercent: 0),
            PortfolioHistoryPoint(date: now, equity: 10_500, profitLoss: 500, profitLossPercent: 0.05)
        ]
    }
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func listOrders(target: VicuAccountTargetDTO, status: String, limit: Int, symbols: [String]?, after: Date?, nested: Bool) async throws -> [AlpacaOrder] { [] }
    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func replaceOrder(target: VicuAccountTargetDTO, orderID: String, request: AlpacaReplaceOrderRequest) async throws -> AlpacaOrder { throw APIClientError.emptyResponse }
    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws {}
    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset { throw APIClientError.emptyResponse }
    func getMarketSchedule(target: VicuAccountTargetDTO, startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule { throw APIClientError.emptyResponse }
}

private actor RecordingWatchlistTradingSpy: VicuTradingServicing {
    private(set) var callCount = 0

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount { callCount += 1; throw APIClientError.emptyResponse }
    func getPortfolioHistory(target: VicuAccountTargetDTO, range: PortfolioHistoryRange, accountCreatedAt: String?) async throws -> [PortfolioHistoryPoint] { callCount += 1; return [] }
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func listOrders(target: VicuAccountTargetDTO, status: String, limit: Int, symbols: [String]?, after: Date?, nested: Bool) async throws -> [AlpacaOrder] { callCount += 1; return [] }
    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func replaceOrder(target: VicuAccountTargetDTO, orderID: String, request: AlpacaReplaceOrderRequest) async throws -> AlpacaOrder { callCount += 1; throw APIClientError.emptyResponse }
    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws { callCount += 1 }
    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset { callCount += 1; throw APIClientError.emptyResponse }
    func getMarketSchedule(target: VicuAccountTargetDTO, startDate: String?, endDate: String?) async throws -> BrokerMarketSchedule { callCount += 1; throw APIClientError.emptyResponse }
}

extension AppModel {
    func activateTestAccount(environment: TradeEnvironment) {
        let now = Date()
        let session = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "test-user",
            displayName: "Test",
            accountType: .registered,
            hasPasskey: true,
            identities: [
                VicuLinkedIdentity(
                    id: "test-identity",
                    provider: "alpaca",
                    subject: "test-account",
                    env: environment.rawValue,
                    label: "Alpaca \(environment.rawValue) ••0001",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: true
                )
            ]
        )
        if (try? services.deviceKeyStore.loadSigningKey()) == nil {
            if let pending = try? services.deviceKeyStore.generatePendingKey() {
                try? pending.commit()
            }
        }
        try? services.vicuSessionStore.save(session)
        vicuSession = session
        self.environment = environment
        recomputeActiveAccountContext()
    }
}

private struct OfflineTestTransport: APITransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        throw APIClientError.underlying("Offline test transport: \(request.url?.path ?? "")")
    }
}

private struct OfflineVicuAuthClient: VicuAuthServicing {
    func startGuestSession(deviceName: String) async throws -> VicuSession {
        throw APIClientError.invalidResponse
    }

    func fetchCurrentUser() async throws -> VicuSession {
        throw APIClientError.underlying("Offline test auth")
    }
    func deleteAccount() async throws {
        throw APIClientError.underlying("Offline test auth")
    }
    func logout() async {}
}

private struct OfflineVicuCompanyClient: VicuCompanyServicing {
    func searchCompanies(
        query: String,
        scope: CompanySearchScope,
        symbols: [String],
        limit: Int,
        localeIdentifier: String
    ) async throws -> [CompanySearchHit] {
        []
    }
}

extension AppServices {
    static func testing(
        broker: (any BrokerGateway)? = nil,
        brokers: BrokerCatalog = .app,
        vicuAuth: (any VicuAuthServicing)? = nil,
        vicuTrading: (any VicuTradingServicing)? = nil,
        vicuMarket: (any VicuMarketServicing)? = nil,
        vicuTheme: (any VicuThemeServicing)? = nil,
        vicuCompany: (any VicuCompanyServicing)? = nil,
        vicuMarketIntelligence: (any VicuMarketIntelligenceServicing)? = nil,
        vicuAssistant: (any VicuAssistantServicing)? = nil,
        realtime: any RealtimeServicing = NoopRealtimeClient(),
        vicuSessionStore: any VicuSessionStoring = InMemoryVicuSessionStore(),
        deviceKeyStore: any DeviceKeyStoring = InMemoryDeviceKeyStore(),
        signer: VicuRequestSigner? = nil,
        sessionCoordinator: VicuSessionCoordinator? = nil,
        oauthCoordinator: (any AlpacaOAuthCoordinating)? = nil,
        home: (any HomeServicing)? = nil,
        intelligence: (any PortfolioIntelligenceServicing)? = nil,
        marketIntelligence: (any MarketIntelligenceServicing)? = nil,
        portfolio: (any PortfolioServicing)? = nil,
        orders: (any OrdersServicing)? = nil,
        markets: (any MarketsServicing)? = nil,
        watchlists: (any WatchlistsServicing)? = nil,
        trade: (any TradeServicing)? = nil,
        appNotifier: any AppNotifying = NoopAppNotificationCenter(),
        configurationStore: (any AppConfigurationStoring)? = nil,
        pageCache: (any PageCacheStoring)? = nil,
        brokerage: (any BrokerageServicing)? = nil,
        vicuNotifications: any VicuNotificationsServicing = NoopVicuNotificationsClient(),
        pushRegistrar: any PushRegistering = NoopPushRegistrar()
    ) -> AppServices {
        let resolvedSigner = signer ?? sessionCoordinator?.signer ?? VicuRequestSigner(keyStore: deviceKeyStore)
        let resolvedCoordinator = sessionCoordinator ?? VicuSessionCoordinator(
            sessionStore: vicuSessionStore,
            signer: resolvedSigner,
            transport: OfflineTestTransport(),
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        return AppServices(
            broker: broker,
            brokers: brokers,
            brokerage: brokerage ?? FixedBrokerageService(),
            vicuAuth: vicuAuth ?? OfflineVicuAuthClient(),
            vicuTrading: vicuTrading ?? RecordingWatchlistTradingSpy(),
            vicuMarket: vicuMarket ?? StubVicuMarketService(),
            vicuTheme: vicuTheme ?? NoopVicuThemeClient(),
            vicuCompany: vicuCompany ?? OfflineVicuCompanyClient(),
            vicuMarketIntelligence: vicuMarketIntelligence ?? NoopVicuMarketIntelligenceClient(),
            vicuNotifications: vicuNotifications,
            vicuAssistant: vicuAssistant ?? NoopVicuAssistantClient(),
            realtime: realtime,
            vicuSessionStore: vicuSessionStore,
            deviceKeyStore: deviceKeyStore,
            signer: resolvedSigner,
            sessionCoordinator: resolvedCoordinator,
            oauthCoordinator: oauthCoordinator,
            home: home,
            intelligence: intelligence,
            marketIntelligence: marketIntelligence,
            portfolio: portfolio,
            orders: orders,
            markets: markets,
            watchlists: watchlists ?? StubWatchlistsService(failure: APIClientError.emptyResponse),
            trade: trade,
            appNotifier: appNotifier,
            pushRegistrar: pushRegistrar,
            configurationStore: configurationStore ?? MemoryAppConfigurationStore(),
            pageCache: pageCache ?? MemoryPageCacheStore(),
            connect: VicuConnectTransport(
                transport: OfflineTestTransport(), signer: resolvedSigner, sessionCoordinator: resolvedCoordinator
            )
        )
    }
}

final class OAuthSessionRefactorTests: XCTestCase {
    private final class NSLockBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(_ value: T) { self.value = value }
        func set(_ newValue: T) { lock.withLock { value = newValue } }
        func get() -> T { lock.withLock { value } }
    }
    private actor GatedRefreshTransport: APITransport {
        struct Response {
            let statusCode: Int
            let data: Data
        }

        private let refreshStatusCode: Int
        private let refreshJSON: String
        private var refreshStartedContinuation: CheckedContinuation<Void, Never>?
        private var refreshGateContinuation: CheckedContinuation<Void, Never>?
        private var refreshDidStart = false
        private(set) var paths: [String] = []
        private(set) var bodiesByPath: [String: [Data]] = [:]

        init(refreshStatusCode: Int, refreshJSON: String) {
            self.refreshStatusCode = refreshStatusCode
            self.refreshJSON = refreshJSON
        }

        func waitForRefreshStart() async {
            if refreshDidStart { return }
            await withCheckedContinuation { continuation in
                refreshStartedContinuation = continuation
            }
        }

        func resumeRefresh() {
            refreshGateContinuation?.resume()
            refreshGateContinuation = nil
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url ?? APIPaths.VicuServer.defaultBaseURL
            paths.append(url.path)
            if let body = request.httpBody {
                bodiesByPath[url.path, default: []].append(body)
            }
            if url.path.hasSuffix(APIPaths.VicuServer.Auth.refresh) {
                refreshDidStart = true
                refreshStartedContinuation?.resume()
                refreshStartedContinuation = nil
                await withCheckedContinuation { continuation in
                    refreshGateContinuation = continuation
                }
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: refreshStatusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                return (Data(refreshJSON.utf8), response)
            }
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data("{}".utf8), response)
        }
    }

    private final class CapturingOAuthCoordinator: AlpacaOAuthCoordinating {
        private var outcomes: [Result<AlpacaOAuthWebResult, Error>]
        private(set) var openedURLs: [URL] = []

        init(outcomes: [Result<AlpacaOAuthWebResult, Error>]) {
            self.outcomes = outcomes
        }

        func authenticate(authorizeURL: URL, expectedState: String) async throws -> AlpacaOAuthWebResult {
            openedURLs.append(authorizeURL)
            let next = outcomes.isEmpty ? .success(.cancelled) : outcomes.removeFirst()
            return try next.get()
        }
    }

    private actor SequentialAuthSpy: VicuAuthServicing {
        var nextSession: VicuSession
        var guestSession: VicuSession?
        private(set) var logoutCalls = 0
        private(set) var deleteAccountCalls = 0
        var shouldFailDeleteAccount = false

        init(nextSession: VicuSession, guestSession: VicuSession? = nil) {
            self.nextSession = nextSession
            self.guestSession = guestSession
        }

        func startGuestSession(deviceName: String) async throws -> VicuSession {
            if let guestSession {
                return guestSession
            }
            throw APIClientError.invalidResponse
        }

        func fetchCurrentUser() async throws -> VicuSession { nextSession }

        func deleteAccount() async throws {
            deleteAccountCalls += 1
            if shouldFailDeleteAccount {
                throw APIClientError.underlying("Delete failed")
            }
        }

        func logout() async {
            logoutCalls += 1
        }
    }

    private func makeSession(
        userID: String,
        identityID: String,
        provider: BrokerProvider = .alpaca,
        environment: TradeEnvironment = .paper,
        oauthConnected: Bool = true
    ) -> VicuSession {
        let now = Date()
        return VicuSession(
            accessToken: "at-\(userID)",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-\(userID)",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: userID,
            displayName: userID,
            accountType: .registered,
            hasPasskey: true,
            identities: [
                VicuLinkedIdentity(
                    id: identityID,
                    provider: provider.rawValue,
                    subject: "\(provider.rawValue)-\(identityID)",
                    env: environment.rawValue,
                    label: "\(provider.rawValue) ••0001",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: oauthConnected
                )
            ]
        )
    }

    func testRefreshBlockedFromOverwritingOrClearingNewerSavedSession() async throws {
        let now = Date()
        let oldSession = VicuSession(
            accessToken: "at-old",
            accessExpiresAt: now.addingTimeInterval(-60),
            refreshToken: "rt-old",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "user-A",
            displayName: "A",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )
        let newSession = VicuSession(
            accessToken: "at-new",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-new",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-B",
            displayName: "B",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore)

        let store200 = InMemoryVicuSessionStore(initialSession: oldSession)
        let transport200 = GatedRefreshTransport(
            refreshStatusCode: 200,
            refreshJSON: #"{"tokens":{"accessToken":"at-stale-refresh","refreshToken":"rt-stale-refresh"}}"#
        )
        let coord200 = VicuSessionCoordinator(
            sessionStore: store200,
            signer: signer,
            transport: transport200,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let refreshTask200 = Task { try await coord200.refreshSessionSingleFlight() }
        await transport200.waitForRefreshStart()
        try await coord200.saveSession(newSession)
        await transport200.resumeRefresh()
        _ = try? await refreshTask200.value
        XCTAssertEqual(try store200.load()?.userID, "user-B")
        XCTAssertEqual(try store200.load()?.accessToken, "at-new")

        let store401 = InMemoryVicuSessionStore(initialSession: oldSession)
        let transport401 = GatedRefreshTransport(
            refreshStatusCode: 401,
            refreshJSON: #"{"code":"unauthenticated","message":"revoked"}"#
        )
        let coord401 = VicuSessionCoordinator(
            sessionStore: store401,
            signer: signer,
            transport: transport401,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let invalidated = NSLockBox(false)
        coord401.setHandlers(.init(invalidated: { invalidated.set(true) }))

        let refreshTask401 = Task { try await coord401.refreshSessionSingleFlight() }
        await transport401.waitForRefreshStart()
        try await coord401.saveSession(newSession)
        await transport401.resumeRefresh()
        _ = try? await refreshTask401.value
        XCTAssertEqual(try store401.load()?.userID, "user-B")
        XCTAssertNotNil(try keyStore.loadSigningKey())
        XCTAssertFalse(invalidated.get(), "Stale 401 refresh from previous session generation must not invalidate new session")
    }

    func testVicuAuthClientLoginRevokesPreviousRefreshTokenAndSurfacesErrors() async throws {
        let now = Date()
        let previousSession = VicuSession(
            accessToken: "at-prev",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-to-revoke",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "user-1",
            displayName: "U1",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )
        let sessionStore = InMemoryVicuSessionStore(initialSession: previousSession)
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let transport = PathRoutedConnectTransport()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: """
            {
              "tokens": {"accessToken": "at-2", "refreshToken": "rt-2"},
              "user": {
                "id": "user-2",
                "displayName": "U2","status":"active","accountType":"guest","tier":"free","identities": []
              }
            }
            """
        )

        let session2 = try await authClient.startGuestSession(deviceName: "iPhone")
        XCTAssertEqual(session2.userID, "user-2")
        XCTAssertEqual(try sessionStore.load()?.refreshToken, "rt-2")

        for _ in 0..<40 {
            if await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.logout) == 1 {
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let logoutCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.logout)
        XCTAssertEqual(logoutCount, 1, "Replacing an existing Vicu session must revoke its previous refresh token")

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"user":{"id":"user-3","displayName":"U3","status":"active","accountType":"guest","tier":"free","identities":[]}}"#
        )
        do {
            _ = try await authClient.startGuestSession(deviceName: "iPhone")
            XCTFail("Expected APIClientError.invalidResponse when tokens are missing")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .invalidResponse)
        }
    }

    @MainActor
    func testReconnectWithoutMatchingConnectionCannotReplaceUserOrChangeEnvironment() async {
        let userB = makeSession(userID: "user-B", identityID: "id-B", provider: .alpaca, environment: .paper)
        let authSpy = SequentialAuthSpy(nextSession: userB)
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.authorized(code: "code-b", state: "alp-paper"))
        ])
        let services = AppServices.testing(vicuAuth: authSpy, oauthCoordinator: oauth)
        let app = AppModel(services: services)

        let userA = makeSession(userID: "user-A", identityID: "id-A", provider: .longbridge, environment: .live, oauthConnected: false)
        app.environment = .live
        app.vicuSession = userA
        app.connectionDiagnostics = ConnectionDiagnostics(
            environment: .live,
            endpoint: "https://api.vicu.trading",
            latencyMilliseconds: 12,
            httpStatusCode: 200,
            checkedAt: Date(),
            succeeded: true
        )
        app.credentialMessage = "Previous error"
        app.investmentThemesError = "Stale theme error"

        app.presentOAuthReconnectSheet(provider: .alpaca, targetEnvironment: .paper)
        let prompt = try? XCTUnwrap(app.oauthReconnectPrompt)
        XCTAssertNotNil(prompt)
        let result = await app.reconnectOAuth(prompt!)

        XCTAssertEqual(result, .cancelled)
        XCTAssertEqual(app.vicuSession?.userID, "user-A")
        XCTAssertEqual(app.environment, .live)
        XCTAssertNil(app.activeAccountContext)
        XCTAssertNotNil(app.connectionDiagnostics)
        XCTAssertEqual(app.investmentThemesError, "Stale theme error")
    }

    @MainActor
    private func linkingApp(oauth: CapturingOAuthCoordinator) throws -> (AppModel, PathRoutedConnectTransport, VicuSession) {
        let transport = PathRoutedConnectTransport()
        let store = InMemoryVicuSessionStore()
        let keys = InMemoryDeviceKeyStore()
        try keys.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keys)
        let coordinator = VicuSessionCoordinator(sessionStore: store, signer: signer, transport: transport)
        let connect = VicuConnectTransport(transport: transport, signer: signer, sessionCoordinator: coordinator)
        let api = VicuAuthClient(connect: connect, keyStore: keys, sessionCoordinator: coordinator)
        let app = AppModel(services: .testing(
            vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys, signer: signer,
            sessionCoordinator: coordinator, oauthCoordinator: oauth
        ))
        var session = makeSession(userID: "user-link", identityID: "unused")
        session.identities = []
        try store.save(session)
        return (app, transport, session)
    }

    private func stubLongbridgeLink(_ transport: PathRoutedConnectTransport, environment: TradeEnvironment) async {
        let auth = APIPaths.VicuServer.Auth.self
        let env = environment.rawValue
        await transport.setResponse(forPathSuffix: auth.startLinkBrokerOAuth, statusCode: 200,
            json: #"{"authorizeUrl":"https://openapi.longbridge.com/oauth2/authorize?state=lb-state","state":"lb-state"}"#)
        await transport.setResponse(forPathSuffix: auth.linkBrokerOAuth, statusCode: 200,
            json: #"{"user":{"id":"user-link","accountType":"registered","tier":"free","status":"active","hasPasskey":true,"passkeyCount":1,"identities":[{"id":"id-lb","provider":"longbridge","subject":"LB1","env":"\#(env)","oauthConnected":true}]}}"#)
        await transport.setResponse(forPathSuffix: APIPaths.VicuServer.Brokerage.listBrokerConnections, statusCode: 200,
            json: #"{"connections":[{"id":"id-lb","publicId":"brk_lb","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_\#(env.uppercased())","accountId":"LB1","oauthConnected":true}]}"#)
    }

    private func stubWebullLink(
        _ transport: PathRoutedConnectTransport, connected ids: [String], expired: [String] = [], linkedAt: [String: Date] = [:]
    ) async {
        let auth = APIPaths.VicuServer.Auth.self
        let accounts = ids.map { ($0, true) } + expired.map { ($0, false) }
        let identities = accounts.map { id, connected in
            #"{"id":"\#(id)","provider":"webull","subject":"acct-\#(id)","env":"live","label":"Webull Margin ••\#(id)","oauthConnected":\#(connected)}"#
        }.joined(separator: ",")
        let connections = accounts.map { id, connected in
            #"{"id":"\#(id)","publicId":"brk_\#(id)","provider":"BROKER_PROVIDER_WEBULL","env":"ACCOUNT_ENV_LIVE","accountId":"acct-\#(id)","label":"Webull Margin ••\#(id)","oauthConnected":\#(connected),"lastUsedAt":"\#((linkedAt[id] ?? .now).ISO8601Format())"}"#
        }.joined(separator: ",")
        await transport.setResponse(forPathSuffix: auth.startLinkBrokerOAuth, statusCode: 200,
            json: #"{"authorizeUrl":"https://passport.webull.com/oauth2/authenticate/login?state=wb-state","state":"wb-state"}"#)
        await transport.setResponse(forPathSuffix: auth.linkBrokerOAuth, statusCode: 200,
            json: #"{"user":{"id":"user-link","accountType":"registered","tier":"free","status":"active","hasPasskey":true,"passkeyCount":1,"identities":[\#(identities)]}}"#)
        await transport.setResponse(forPathSuffix: APIPaths.VicuServer.Brokerage.listBrokerConnections, statusCode: 200,
            json: #"{"connections":[\#(connections)]}"#)
    }

    @MainActor
    func testWebullLinkWithSeveralAccountsLetsTheUserChooseTheCurrentOne() async throws {
        let oauth = CapturingOAuthCoordinator(outcomes: [.success(.authorized(code: "wb-1", state: "wb-state"))])
        let (app, transport, session) = try linkingApp(oauth: oauth)
        await stubWebullLink(transport, connected: ["1001", "1002"])
        app.environment = .live
        app.vicuSession = session

        let connected = await app.connectBroker(.webull)
        XCTAssertEqual(connected, .success(.live))
        XCTAssertEqual(app.vicuSession?.connections.map(\.id), ["1001", "1002"])
        XCTAssertNil(app.activeAccountContext)
        XCTAssertTrue(app.pendingBrokerAccountChoice)

        app.presentPendingBrokerAccountChoice()
        XCTAssertTrue(app.showsBrokerManager)
        XCTAssertFalse(app.pendingBrokerAccountChoice)

        let requests = await transport.requests(forPathSuffix: APIPaths.VicuServer.Auth.linkBrokerOAuth)
        let request = try XCTUnwrap(requests.first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["broker"] as? String, "BROKER_KIND_WEBULL")
    }

    @MainActor
    func testWebullLinkWithOneAccountSelectsItWithoutAsking() async throws {
        let oauth = CapturingOAuthCoordinator(outcomes: [.success(.authorized(code: "wb-1", state: "wb-state"))])
        let (app, transport, session) = try linkingApp(oauth: oauth)
        await stubWebullLink(transport, connected: ["1001"])
        app.environment = .live
        app.vicuSession = session

        let connected = await app.connectBroker(.webull)
        XCTAssertEqual(connected, .success(.live))
        XCTAssertEqual(app.activeAccountContext?.identityID, "1001")
        XCTAssertFalse(app.pendingBrokerAccountChoice)
    }

    @MainActor
    func testWebullReconnectAcceptsSiblingAccountsButStillReportsAnotherLogin() async throws {
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.authorized(code: "wb-1", state: "wb-state")),
            .success(.authorized(code: "wb-2", state: "wb-state"))
        ])
        let (app, transport, session) = try linkingApp(oauth: oauth)
        let expired = webullIdentity("1001", connected: false)
        var linked = session
        linked.identities = [expired]
        app.environment = .live
        app.vicuSession = linked
        app.recomputeActiveAccountContext()

        await stubWebullLink(transport, connected: ["2001"], expired: ["1001"])
        app.presentOAuthReconnectSheet(connection: expired)
        XCTAssertEqual(app.oauthReconnectPrompt?.currentAccountLabel, "Margin ••1001")
        let wrongLogin = await app.reconnectOAuth(try XCTUnwrap(app.oauthReconnectPrompt))
        XCTAssertEqual(wrongLogin, .failure(L10n.string("acct.mismatch", locale: app.appLanguage.locale)))

        app.vicuSession = linked
        app.recomputeActiveAccountContext()
        await stubWebullLink(transport, connected: ["1001", "1002"])
        app.presentOAuthReconnectSheet(connection: expired)
        let reconnected = await app.reconnectOAuth(try XCTUnwrap(app.oauthReconnectPrompt))
        XCTAssertEqual(reconnected, .success(.live))
        XCTAssertEqual(app.activeAccountContext?.identityID, "1001")
        XCTAssertFalse(app.pendingBrokerAccountChoice)
    }

    @MainActor
    func testReconnectingAConnectedAccountRequiresThatAccountToBeAuthorizedAgain() async throws {
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.authorized(code: "wb-1", state: "wb-state")),
            .success(.authorized(code: "wb-2", state: "wb-state"))
        ])
        let (app, transport, session) = try linkingApp(oauth: oauth)
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        let connected = webullIdentity("1001", connected: true, linkedAt: earlier)
        var linked = session
        linked.identities = [connected]
        app.environment = .live
        app.vicuSession = linked
        app.recomputeActiveAccountContext()

        await stubWebullLink(transport, connected: ["1001", "2001"], linkedAt: ["1001": earlier])
        app.presentOAuthReconnectSheet(connection: connected)
        let otherLogin = await app.reconnectOAuth(try XCTUnwrap(app.oauthReconnectPrompt))
        XCTAssertEqual(otherLogin, .failure(L10n.string("acct.mismatch", locale: app.appLanguage.locale)))

        app.vicuSession = linked
        app.recomputeActiveAccountContext()
        await stubWebullLink(transport, connected: ["1001"], linkedAt: ["1001": earlier.addingTimeInterval(60)])
        app.presentOAuthReconnectSheet(connection: connected)
        let sameLogin = await app.reconnectOAuth(try XCTUnwrap(app.oauthReconnectPrompt))
        XCTAssertEqual(sameLogin, .success(.live))
    }

    @MainActor
    func testConnectionRequestsNameKnownProvidersAndSkipUnknownOnes() async throws {
        let (app, transport, session) = try linkingApp(oauth: CapturingOAuthCoordinator(outcomes: []))
        app.vicuSession = session
        let paths = APIPaths.VicuServer.Brokerage.self
        let known = #"{"id":"c1","publicId":"brk_1","provider":"BROKER_PROVIDER_ALPACA","env":"ACCOUNT_ENV_PAPER","accountId":"PA1","oauthConnected":true}"#
        let future = #"{"id":"c2","provider":"BROKER_PROVIDER_FUTURE"}"#
        for path in [paths.listBrokerConnections, paths.unlinkBrokerConnection] {
            await transport.setResponse(forPathSuffix: path, statusCode: 200, json: #"{"connections":[\#(known),\#(future)]}"#)
        }

        let listed = try await app.services.account.connections()
        XCTAssertEqual(listed.connections.map(\.id), ["c1"])
        _ = try await app.services.account.connections(removing: "c3")

        let providers = ["BROKER_PROVIDER_ALPACA", "BROKER_PROVIDER_LONGBRIDGE", "BROKER_PROVIDER_WEBULL"]
        for (path, id) in [(paths.listBrokerConnections, nil), (paths.unlinkBrokerConnection, "c3")] {
            let requests = await transport.requests(forPathSuffix: path)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(requests.first?.httpBody)) as? [String: Any])
            XCTAssertEqual(body["knownProviders"] as? [String], providers)
            XCTAssertEqual(body["connectionId"] as? String, id)
        }

        await transport.setResponse(
            forPathSuffix: paths.listBrokerConnections, statusCode: 200,
            json: #"{"connections":[{"id":"c1","provider":"BROKER_PROVIDER_ALPACA","publicId":"","env":"ACCOUNT_ENV_PAPER","accountId":"PA1"}]}"#
        )
        do {
            _ = try await app.services.account.connections()
            XCTFail("an incomplete known connection must fail")
        } catch { XCTAssertEqual(error as? APIClientError, .invalidResponse) }
    }

    @MainActor
    func testConnectBrokerRequiresRegisteredSessionAndGuardsConcurrency() async throws {
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.cancelled),
            .failure(APIClientError.underlying("Web sheet denied")),
            .success(.authorized(code: "lb-1", state: "lb-state"))
        ])
        let (app, transport, session) = try linkingApp(oauth: oauth)
        await stubLongbridgeLink(transport, environment: .live)

        let signedOut = await app.connectBroker(.longbridge)
        XCTAssertEqual(signedOut, .cancelled)
        app.presentBrokerConnectSheet()
        XCTAssertNil(app.brokerConnectPrompt)

        var guest = session
        guest.accountType = .guest
        app.vicuSession = guest
        let asGuest = await app.connectBroker(.longbridge)
        XCTAssertEqual(asGuest, .cancelled)
        app.presentBrokerConnectSheet()
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertTrue(oauth.openedURLs.isEmpty)

        app.vicuSession = session
        app.isOAuthAuthorizing = true
        let concurrent = await app.connectBroker(.longbridge)
        app.isOAuthAuthorizing = false
        XCTAssertEqual(concurrent, .cancelled)
        XCTAssertTrue(oauth.openedURLs.isEmpty)

        let cancelled = await app.connectBroker(.longbridge)
        XCTAssertEqual(cancelled, .cancelled)
        let failed = await app.connectBroker(.longbridge)
        guard case .failure = failed else { return XCTFail("Expected failure result, got \(failed)") }

        let connected = await app.connectBroker(.longbridge)
        XCTAssertEqual(connected, .success(.live))
        XCTAssertEqual(app.vicuSession?.userID, session.userID)
        XCTAssertEqual(app.vicuSession?.connections.map(\.id), ["id-lb"])
        XCTAssertNil(app.pendingPaperAccountPrompt)
    }

    @MainActor
    func testLongbridgePaperAccountPromptLifecycle() async throws {
        let oauth = CapturingOAuthCoordinator(outcomes: [.success(.authorized(code: "lb-paper", state: "lb-state"))])
        let (app, transport, session) = try linkingApp(oauth: oauth)
        await stubLongbridgeLink(transport, environment: .paper)
        app.vicuSession = session

        app.presentBrokerConnectSheet()
        XCTAssertNotNil(app.brokerConnectPrompt)
        let result = await app.connectBroker(.longbridge)
        XCTAssertEqual(result, .success(.paper))
        XCTAssertEqual(app.pendingPaperAccountPrompt?.provider, .longbridge)
        XCTAssertNil(app.paperAccountConnectedPrompt)

        app.dismissBrokerConnectSheet()
        app.flushPendingPaperAccountPrompt()
        XCTAssertNil(app.pendingPaperAccountPrompt)
        XCTAssertEqual(app.paperAccountConnectedPrompt?.provider, .longbridge)
        app.dismissPaperAccountConnectedPrompt()
        XCTAssertNil(app.paperAccountConnectedPrompt)
    }

    @MainActor
    func testConnectBrokerSelectConnectedSwitchesToLiveAndUpdatesPaperPrompt() async throws {
        let oauth = CapturingOAuthCoordinator(outcomes: [
            .success(.authorized(code: "lb-paper-2", state: "lb-state")),
            .success(.authorized(code: "lb-live", state: "lb-state"))
        ])
        let (app, transport, session) = try linkingApp(oauth: oauth)
        let auth = APIPaths.VicuServer.Auth.self
        let paperID = VicuLinkedIdentity(
            id: "id-lb-paper", provider: "longbridge", subject: "LBPT1", env: "paper",
            label: "Longbridge ••PT1", createdAt: .now, lastLoginAt: .now, oauthConnected: true
        )
        var withPaper = session
        withPaper.identities = [paperID]
        app.vicuSession = withPaper
        app.services.configurationStore.setValue(paperID.id, for: session.selectionKey)
        app.environment = .paper
        app.recomputeActiveAccountContext()
        app.paperAccountConnectedPrompt = PaperAccountConnectedPrompt(provider: .longbridge, accountLabel: "LBPT1")

        await transport.setResponse(forPathSuffix: auth.startLinkBrokerOAuth, statusCode: 200,
            json: #"{"authorizeUrl":"https://openapi.longbridge.com/oauth2/authorize?state=lb-state","state":"lb-state"}"#)
        await transport.setResponse(forPathSuffix: auth.linkBrokerOAuth, statusCode: 200,
            json: #"{"user":{"id":"user-link","accountType":"registered","tier":"free","status":"active","hasPasskey":true,"passkeyCount":1,"identities":[{"id":"id-lb-paper-2","provider":"longbridge","subject":"LBPT2","env":"paper","oauthConnected":true}]}}"#)
        await transport.setResponse(forPathSuffix: APIPaths.VicuServer.Brokerage.listBrokerConnections, statusCode: 200,
            json: #"{"connections":[{"id":"id-lb-paper","publicId":"brk_p1","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_PAPER","accountId":"LBPT1","oauthConnected":true},{"id":"id-lb-paper-2","publicId":"brk_p2","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_PAPER","accountId":"LBPT2","oauthConnected":true}]}"#)

        let stillPaper = await app.connectBroker(.longbridge, selectConnected: true)
        XCTAssertEqual(stillPaper, .success(.paper))
        XCTAssertEqual(app.paperAccountConnectedPrompt?.provider, .longbridge)
        XCTAssertEqual(app.environment, .paper)

        await transport.setResponse(forPathSuffix: auth.linkBrokerOAuth, statusCode: 200,
            json: #"{"user":{"id":"user-link","accountType":"registered","tier":"free","status":"active","hasPasskey":true,"passkeyCount":1,"identities":[{"id":"id-lb-live","provider":"longbridge","subject":"LBLIVE1","env":"live","oauthConnected":true}]}}"#)
        await transport.setResponse(forPathSuffix: APIPaths.VicuServer.Brokerage.listBrokerConnections, statusCode: 200,
            json: #"{"connections":[{"id":"id-lb-paper","publicId":"brk_p1","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_PAPER","accountId":"LBPT1","oauthConnected":true},{"id":"id-lb-paper-2","publicId":"brk_p2","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_PAPER","accountId":"LBPT2","oauthConnected":true},{"id":"id-lb-live","publicId":"brk_l1","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_LIVE","accountId":"LBLIVE1","oauthConnected":true}]}"#)

        let switched = await app.connectBroker(.longbridge, selectConnected: true)
        XCTAssertEqual(switched, .success(.live))
        XCTAssertEqual(app.environment, .live)
        XCTAssertEqual(app.activeAccountContext?.identityID, "id-lb-live")
        XCTAssertEqual(app.services.configurationStore.optionalValue(for: session.selectionKey), "id-lb-live")
    }

    @MainActor
    func testBrokerConnectSheetDefaultEnvironment() {
        let base = makeSession(userID: "u-env", identityID: "unused")
        var empty = base
        empty.identities = []
        XCTAssertEqual(BrokerConnectSheet.defaultEnvironment(for: .alpaca, session: nil), .live)
        XCTAssertEqual(BrokerConnectSheet.defaultEnvironment(for: .alpaca, session: empty), .live)

        var alpacaLive = base
        alpacaLive.identities = [
            VicuLinkedIdentity(id: "id-al", provider: "alpaca", subject: "A1", env: "live", label: "Alpaca live", createdAt: .now, lastLoginAt: .now, oauthConnected: true)
        ]
        XCTAssertEqual(BrokerConnectSheet.defaultEnvironment(for: .alpaca, session: alpacaLive), .paper)

        var alpacaPaper = base
        alpacaPaper.identities = [
            VicuLinkedIdentity(id: "id-ap", provider: "alpaca", subject: "A2", env: "paper", label: "Alpaca paper", createdAt: .now, lastLoginAt: .now, oauthConnected: true)
        ]
        XCTAssertEqual(BrokerConnectSheet.defaultEnvironment(for: .alpaca, session: alpacaPaper), .live)

        var longbridgeLive = base
        longbridgeLive.identities = [
            VicuLinkedIdentity(id: "id-ll", provider: "longbridge", subject: "L1", env: "live", label: "Longbridge live", createdAt: .now, lastLoginAt: .now, oauthConnected: true)
        ]
        XCTAssertEqual(BrokerConnectSheet.defaultEnvironment(for: .alpaca, session: longbridgeLive), .live)
    }

    @MainActor
    func testLogoutDeleteAccountAndInvalidationResetExpiredOrMissingContextState() async throws {
        let services = AppServices.testing(vicuAuth: SequentialAuthSpy(nextSession: makeSession(userID: "u", identityID: "i")))
        let app = AppModel(services: services)

        let expiredSession = makeSession(userID: "u-exp", identityID: "id-exp", provider: .alpaca, environment: .paper, oauthConnected: false)
        app.environment = .paper
        app.vicuSession = expiredSession
        app.recomputeActiveAccountContext()
        XCTAssertNil(app.activeAccountContext)
        app.connectionDiagnostics = ConnectionDiagnostics(
            environment: .paper,
            endpoint: "https://api.vicu.trading",
            latencyMilliseconds: 10,
            httpStatusCode: 200,
            checkedAt: Date(),
            succeeded: true
        )
        app.presentOAuthReconnectSheet(provider: .alpaca, targetEnvironment: .paper)

        await app.handleServerSessionInvalidated()
        XCTAssertNil(app.vicuSession)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertNil(app.connectionDiagnostics)
        XCTAssertNotNil(app.credentialMessage)

        app.activateTestAccount(environment: .paper)
        app.presentOAuthReconnectSheet(provider: .alpaca, targetEnvironment: .paper)
        await app.logoutVicuSession()
        XCTAssertNil(app.vicuSession)
        XCTAssertNil(app.activeAccountContext)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertNil(app.credentialMessage)

        app.activateTestAccount(environment: .paper)
        try await app.deleteVicuAccount()
        XCTAssertNil(app.vicuSession)
        XCTAssertNil(app.activeAccountContext)
    }

    @MainActor
    func testRemovedSelectionDoesNotSilentlySwitchTradingAccount() async {
        let services = AppServices.testing()
        let app = AppModel(services: services)
        let now = Date()
        let alpaca1 = VicuLinkedIdentity(id: "alp-1", provider: "alpaca", subject: "s1", env: "paper", label: "••0001", createdAt: now, lastLoginAt: now, oauthConnected: true)
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "u-paper",
            displayName: "Paper",
            accountType: .registered,
            hasPasskey: true,
            identities: [alpaca1]
        )
        app.environment = .paper
        app.recomputeActiveAccountContext()

        XCTAssertEqual(app.activeAccountContext?.identityID, "alp-1")

        guard var updated = app.vicuSession else { return XCTFail("No owner") }
        updated.identities = [VicuLinkedIdentity(id: "live-2", provider: "alpaca", subject: "s2", env: "live", label: "••0002",
                                                 createdAt: now, lastLoginAt: now, oauthConnected: true)]
        await app.applyRefreshedSession(updated)
        XCTAssertEqual(app.environment, .paper)
        XCTAssertEqual(app.vicuSession?.userID, "u-paper")
        XCTAssertTrue(app.canBrowseMarkets)
        XCTAssertNil(app.activeAccountContext)
        XCTAssertFalse(app.hasCredentials)
    }

    func testRetiredAPIKeyCleanupDeletesKeychainItemAndPersistsOneTimeFlag() {
        let testService = "com.starriv.vicu.alpaca.unit-test.\(UUID().uuidString)"
        let configStore = MemoryAppConfigurationStore()
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: testService,
            kSecAttrAccount as String: "paper-key",
            kSecValueData as String: Data("secret".utf8)
        ]
        SecItemDelete(addQuery as CFDictionary)
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        XCTAssertEqual(addStatus, errSecSuccess)

        let cleanupStatus = RetiredAPIKeyCleanup.removeStoredKeys(
            service: testService,
            configurationStore: configStore
        )
        XCTAssertEqual(cleanupStatus, errSecSuccess)
        XCTAssertTrue(configStore.value(for: AppConfigurationKeys.Auth.didCleanupRetiredAPIKeys))

        let copyQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: testService,
            kSecReturnAttributes as String: true
        ]
        XCTAssertEqual(SecItemCopyMatching(copyQuery as CFDictionary, nil), errSecItemNotFound)

        let repeatStatus = RetiredAPIKeyCleanup.removeStoredKeys(
            service: testService,
            configurationStore: configStore
        )
        XCTAssertEqual(repeatStatus, errSecItemNotFound)
    }
}

private actor StubBrokerageService: BrokerageServicing {
    var results: [Result<BrokerageAccount, Error>]
    init(_ results: [Result<BrokerageAccount, Error>]) { self.results = results }

    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        BrokeragePortfolio(account: try results.removeFirst().get(), holdings: [])
    }
}

final class BrokerageAccountTests: XCTestCase {
    private func decode(_ json: String) throws -> BrokerageAccount {
        let response = try JSONDecoder().decode(GetPortfolioResponseDTO.self, from: Data(json.utf8))
        return try XCTUnwrap(response.account).toModel()
    }

    func testDecodesProto3JSONWithOmittedFields() throws {
        let account = try decode("""
        {"account":{"identityId":"id-1","provider":"BROKER_PROVIDER_LONGBRIDGE","env":"ACCOUNT_ENV_LIVE",
        "accountNumber":"LB001","currency":"hkd","netAssets":"1234.50","cash":"-10","buyingPower":"0",
        "longMarketValue":"1244.5","shortMarketValue":"0","unrealizedProfitLoss":"-3.21","canTrade":true},
        "holdings":[{"symbol":"AAPL"}]}
        """)
        XCTAssertEqual(account.provider, .longbridge)
        XCTAssertEqual(account.environment, .live)
        XCTAssertEqual(account.currency, "HKD")
        XCTAssertEqual(account.netAssets, Decimal(string: "1234.50"))
        XCTAssertEqual(account.cash, -10)
        XCTAssertEqual(account.buyingPower, 0)
        XCTAssertNil(account.dayProfitLoss, "an omitted amount stays unknown, not zero")
        XCTAssertNil(account.initialMargin)
        XCTAssertFalse(account.hasMargin)
        XCTAssertTrue(account.canTrade)
    }

    func testOmittedCanTradeAndCurrencyFallBack() throws {
        let account = try decode(#"{"account":{"provider":"BROKER_PROVIDER_ALPACA","env":"ACCOUNT_ENV_PAPER","maintenanceMargin":"5"}}"#)
        XCTAssertEqual(account.provider, .alpaca)
        XCTAssertEqual(account.environment, .paper)
        XCTAssertEqual(account.currency, "USD")
        XCTAssertFalse(account.canTrade)
        XCTAssertTrue(account.hasMargin)
    }

    func testSignedMoney() {
        XCTAssertEqual(AccountMoney.signed(Decimal(string: "312.4"), currency: "USD"), "+$312.40")
        XCTAssertEqual(AccountMoney.signed(Decimal(string: "-1205.88"), currency: "USD"), "\u{2212}$1,205.88")
        XCTAssertEqual(AccountMoney.signed(0, currency: "USD"), "$0.00")
        XCTAssertEqual(AccountMoney.signed(nil, currency: "USD"), AppFormatter.placeholder)
    }

    private func account(_ identityID: String, netAssets: Decimal) -> BrokerageAccount {
        BrokerageAccount(
            identityID: identityID, provider: .alpaca, environment: .paper, accountNumber: "PA1", currency: "USD",
            netAssets: netAssets, cash: nil, buyingPower: nil, longMarketValue: nil, shortMarketValue: nil,
            dayProfitLoss: nil, unrealizedProfitLoss: nil, initialMargin: nil, maintenanceMargin: nil, canTrade: true
        )
    }

    private func context(_ identityID: String) -> ActiveAccountContext {
        ActiveAccountContext(
            environment: .paper, brokerProvider: .alpaca, identityID: identityID,
            brokerAccountID: identityID, displayLabel: "••"
        )
    }

    @MainActor
    func testStoreKeepsDataOnFailedRefreshAndReportsTheError() async {
        let store = AccountStore()
        let service = StubBrokerageService([
            .success(account("a", netAssets: 100)),
            .failure(URLError(.notConnectedToInternet)),
        ])
        let first = await store.load(context: context("a"), service: service)
        XCTAssertNil(first)
        XCTAssertEqual(store.account?.netAssets, 100)

        let second = await store.load(context: context("a"), service: service)
        XCTAssertNotNil(second)
        XCTAssertEqual(store.account?.netAssets, 100)
        XCTAssertFalse(store.loadFailed)
    }

    @MainActor
    func testStoreFirstFailureShowsRetryAndNewAccountClearsOldData() async {
        let store = AccountStore()
        let service = StubBrokerageService([
            .failure(URLError(.timedOut)),
            .success(account("a", netAssets: 100)),
            .failure(URLError(.timedOut)),
        ])
        let reported = await store.load(context: context("a"), service: service)
        XCTAssertNil(reported, "with nothing on screen the page shows the retry view instead of a toast")
        XCTAssertTrue(store.loadFailed)

        await store.load(context: context("a"), service: service)
        XCTAssertEqual(store.account?.netAssets, 100)

        await store.load(context: context("b"), service: service)
        XCTAssertNil(store.account, "another account's data is never shown")
        XCTAssertTrue(store.loadFailed)
    }
}

private struct UnusedBrokerRPC: BrokerRPCPosting {
    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String, body: Request, context: ActiveAccountContext, retryOnStaleConnection: Bool
    ) async throws -> Response {
        throw URLError(.unsupportedURL)
    }
}

extension BrokerCoreServices {
    static func stub(rpc: any BrokerRPCPosting = UnusedBrokerRPC()) -> BrokerCoreServices {
        BrokerCoreServices(rpc: rpc, trading: RecordingWatchlistTradingSpy())
    }
}

final class BrokerModuleTests: XCTestCase {
    func testDecodesLongbridgeFunds() throws {
        let json = #"""
        {"funds":{"currency":"usd","cashBalances":[{"currency":"USD","available":"31420.55","frozen":"1200","settling":"2310","withdrawable":"30220.55"},{"currency":"HKD","available":"83560"},{"available":"1"}],
        "riskLevel":"LONGBRIDGE_RISK_LEVEL_WARNING","marginCall":"0","financingLimit":"50000","financingRemaining":"38000"}}
        """#
        let funds = try XCTUnwrap(JSONDecoder().decode(GetLongbridgeFundsResponseDTO.self, from: Data(json.utf8)).funds).toModel()
        XCTAssertEqual(funds.currency, "USD")
        XCTAssertEqual(funds.cashBalances.map(\.currency), ["USD", "HKD"], "a balance without a currency is dropped")
        XCTAssertEqual(funds.cashBalances.first?.frozen, 1200)
        XCTAssertNil(funds.cashBalances.last?.frozen)
        XCTAssertEqual(funds.riskLevel, .warning)
        XCTAssertEqual(funds.financingUsed, 12000)
    }

    func testUnknownRiskLevelAndMissingFinancingStayUnknown() throws {
        let funds = try XCTUnwrap(JSONDecoder().decode(GetLongbridgeFundsResponseDTO.self, from: Data(#"{"funds":{"riskLevel":"LONGBRIDGE_RISK_LEVEL_UNSPECIFIED","financingLimit":"100"}}"#.utf8)).funds).toModel()
        XCTAssertNil(funds.riskLevel)
        XCTAssertNil(funds.financingUsed)
        XCTAssertTrue(funds.cashBalances.isEmpty)
    }

    func testAlpacaAccountIDIsShortenedInTheMiddle() {
        XCTAssertEqual(AlpacaAccountSection.shortID("ee008a1e-5d3c-4f6a-9b1e-8f2c4d286c9d"), "ee008a1e…286c9d")
        XCTAssertEqual(AlpacaAccountSection.shortID("short-id"), "short-id")
    }

    @MainActor
    func testSectionStoreFailsAloneAndKeepsDataOnRefreshFailure() async {
        final class Box: @unchecked Sendable { var results: [Result<Int, Error>] = [] }
        let box = Box()
        box.results = [.failure(URLError(.timedOut)), .success(1), .failure(URLError(.timedOut))]
        let store = BrokerSectionStore<Int> { try box.results.removeFirst().get() }

        await store.load()
        XCTAssertTrue(store.failed)
        XCTAssertNil(store.value)

        await store.retry()
        XCTAssertFalse(store.failed)
        XCTAssertEqual(store.value, 1)

        await store.load()
        XCTAssertEqual(store.value, 1)
        XCTAssertFalse(store.failed)
    }

    @MainActor
    func testBrokerSectionHidesWhenItsFlagIsOff() {
        let context = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id-lb",
            brokerAccountID: "LB1", displayLabel: "••LB1"
        )
        let session = LongbridgeModule().makeSession(for: context, core: .stub())
        XCTAssertNotNil(session.content(for: .accountDetail, isEnabled: { _ in true }))
        XCTAssertNil(session.content(for: .accountDetail, isEnabled: { $0 != .longbridgeFunds }))

        let off = BrokerCatalog(modules: [LongbridgeModule()], flags: LocalFeatureFlags(off: [.longbridgeFunds]))
        XCTAssertFalse(off.isEnabled(.longbridgeFunds, for: .longbridge))
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.alpacaAccountDetails, for: .alpaca))
        XCTAssertFalse(BrokerCatalog.app.isEnabled(.alpacaAccountDetails, for: .longbridge))
    }

    @MainActor
    func testOnlyLongbridgeEstimatesOrderLimits() async {
        XCTAssertTrue(BrokerCatalog.app.isEnabled(.orderLimits, for: .longbridge))
        XCTAssertFalse(BrokerCatalog.app.isEnabled(.orderLimits, for: .alpaca))

        let context = ActiveAccountContext(
            environment: .paper, brokerProvider: .alpaca, identityID: "id-al",
            brokerAccountID: "AL1", displayLabel: "••AL1"
        )
        let session = AlpacaModule().makeSession(for: context, core: .stub())
        do {
            _ = try await session.orderLimits(symbol: "AAPL", side: .buy, price: 100)
            XCTFail("Alpaca must not estimate order limits")
        } catch {}
    }

    @MainActor
    func testLongbridgeSessionOrderLimitsRoundTripAndErrorPropagation() async throws {
        let context = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id-lb",
            brokerAccountID: "LB1", displayLabel: "••LB1"
        )
        let rpc = RecordingOrderLimitsBrokerRPC()
        let session = LongbridgeModule().makeSession(for: context, core: .stub(rpc: rpc))
        let limits = try await session.orderLimits(symbol: "TSLA", side: .buy, price: Decimal(string: "250.5")!)
        XCTAssertEqual(limits, BrokerOrderLimits(maxCashBuyQuantity: 10, maxMarginBuyQuantity: 35, maxShortQuantity: nil))
        let lastPath = await rpc.lastPath
        XCTAssertEqual(lastPath, LongbridgeAPIPaths.estimateOrderLimits)

        await rpc.setFailure(APIClientError.emptyResponse)
        do {
            _ = try await session.orderLimits(symbol: "TSLA", side: .sell, price: 250)
            XCTFail("expected error to propagate")
        } catch {}
    }

    func testDecodesBrokerageInstrumentDTO() throws {
        let json = #"""
        {"instrument":{"symbol":"AAPL","name":"Apple Inc.","exchange":"NASDAQ","assetClass":"ASSET_CLASS_EQUITY","active":true}}
        """#
        let dto = try JSONDecoder().decode(GetInstrumentResponseDTO.self, from: Data(json.utf8))
        let asset = try XCTUnwrap(dto.instrument).toAlpacaAsset()
        XCTAssertEqual(asset.symbol, "AAPL")
        XCTAssertEqual(asset.name, "Apple Inc.")
        XCTAssertEqual(asset.exchange, "NASDAQ")
        XCTAssertEqual(asset.assetClass, "us_equity")
        XCTAssertEqual(asset.status, "active")
        XCTAssertEqual(asset.tradable, true)
        XCTAssertNil(asset.marginable)
        XCTAssertNil(asset.shortable)
        XCTAssertNil(asset.fractionable)

        let delisted = try JSONDecoder().decode(
            GetInstrumentResponseDTO.self,
            from: Data(#"{"instrument":{"symbol":"OLD","name":"Old Co.","assetClass":"ASSET_CLASS_EQUITY"}}"#.utf8)
        )
        let old = try XCTUnwrap(delisted.instrument).toAlpacaAsset()
        XCTAssertEqual(old.tradable, false)
        XCTAssertEqual(old.status, "inactive")
    }
}

private actor RecordingOrderLimitsBrokerRPC: BrokerRPCPosting {
    private(set) var lastPath: String?
    private var failure: Error?

    func setFailure(_ error: Error?) {
        failure = error
    }

    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        context: ActiveAccountContext,
        retryOnStaleConnection: Bool
    ) async throws -> Response {
        lastPath = path
        if let failure {
            throw failure
        }
        let json = #"{"limits":{"maxCashBuyQty":"10","maxMarginBuyQty":"35"}}"#
        return try JSONDecoder().decode(Response.self, from: Data(json.utf8))
    }
}

struct FixedBrokerageService: BrokerageServicing {
    var holdings: [Holding] = []

    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        BrokeragePortfolio(
            account: BrokerageAccount(
                identityID: context.identityID, provider: context.brokerProvider, environment: context.environment,
                accountNumber: "", currency: "USD", netAssets: nil, cash: nil, buyingPower: nil,
                longMarketValue: nil, shortMarketValue: nil, dayProfitLoss: nil, unrealizedProfitLoss: nil,
                initialMargin: nil, maintenanceMargin: nil, canTrade: true
            ),
            holdings: holdings
        )
    }
}

final class HoldingTests: XCTestCase {
    private func decodeHoldings(_ json: String) throws -> [Holding] {
        let response = try JSONDecoder().decode(GetPortfolioResponseDTO.self, from: Data(json.utf8))
        return response.positions
    }

    func testMapsCoreHoldingToTheAppModel() throws {
        let holdings = try decodeHoldings(#"""
        {"holdings":[
          {"symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","market":"US","side":"HOLDING_SIDE_LONG","quantity":"10","availableQuantity":"8",
           "averageCost":"150","multiplier":"1","lastPrice":"200","previousClose":"190","marketValue":"2000","costBasis":"1500",
           "unrealizedProfitLoss":"500","unrealizedProfitLossRatio":"0.3333","dayProfitLoss":"100","dayChangeRatio":"0.0526"},
          {"symbol":"AAPL261218C00200000","assetClass":"ASSET_CLASS_OPTION","side":"HOLDING_SIDE_SHORT","quantity":"-2",
           "multiplier":"100","previousClose":"5","marketValue":"-1100","dayProfitLoss":"-100"},
          {"symbol":"NVDA","quantity":"10","averageCost":"210","previousClose":"200","lastPrice":"220","marketValue":"2200","dayProfitLoss":"100"},
          {"symbol":"700.HK","market":"HK","currency":"hkd","quantity":"100"},
          {"quantity":"1"}
        ]}
        """#)
        XCTAssertEqual(holdings.map(\.symbol), ["AAPL", "AAPL261218C00200000", "NVDA", "700.HK"], "a holding without a symbol is dropped")

        let stock = holdings[0]
        XCTAssertEqual(stock.assetClass, "us_equity")
        XCTAssertEqual(stock.side, "long")
        XCTAssertNil(stock.exchange)
        XCTAssertEqual(stock.quantityAvailable, "8")
        XCTAssertEqual(stock.averageEntryPrice, "150")
        XCTAssertEqual(stock.unrealizedIntradayPL, "100")
        XCTAssertEqual(stock.changeToday, "0.0526")
        XCTAssertEqual(stock.id, "AAPL")
        XCTAssertTrue(stock.isUSMarketTradable)

        let option = holdings[1]
        XCTAssertEqual(option.assetCategory, .option)
        XCTAssertEqual(option.side, "short")
        XCTAssertEqual(NumberParser.decimal(from: option.unrealizedIntradayPLPC), Decimal(string: "-0.1"),
                       "today's P&L over the value at the previous close, contracts times 100")

        XCTAssertEqual(NumberParser.decimal(from: holdings[2].unrealizedIntradayPLPC), Decimal(100) / Decimal(2100))

        XCTAssertEqual(stock.currencyCode, "USD", "no currency means the USD every older cache used")
        XCTAssertEqual(holdings[3].currency, "HKD")
        XCTAssertEqual(holdings.inCurrency("usd").map(\.symbol), ["AAPL", "AAPL261218C00200000", "NVDA"],
                       "totals leave out a holding they could only add with a made-up rate")
        XCTAssertEqual(holdings[3].exchange, "HK")
        XCTAssertFalse(holdings[3].isUSMarketTradable)

        let blankHoldings = try decodeHoldings(#"""
        {"holdings":[{"symbol":"MSFT","currency":"   ","quantity":"","availableQuantity":" ","averageCost":"","marketValue":""}]}
        """#)
        let blank = try XCTUnwrap(blankHoldings.first)
        XCTAssertNil(blank.currency)
        XCTAssertEqual(blank.currencyCode, "USD")
        XCTAssertNil(blank.quantity)
        XCTAssertNil(blank.quantityAvailable)
        XCTAssertNil(blank.averageEntryPrice)
        XCTAssertNil(blank.marketValue)
    }

    func testUnknownSidesAndNonstandardContractsAreNeverTradedOrPriced() throws {
        let holdings = try decodeHoldings(#"""
        {"holdings":[
          {"symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","quantity":"-5","availableQuantity":"5"},
          {"symbol":"AAPL261218C00200000","assetClass":"ASSET_CLASS_OPTION","side":"HOLDING_SIDE_LONG","quantity":"2",
           "marketValue":"900","lastPrice":"4.5","nonstandard":true},
          {"symbol":"MSFT","side":"HOLDING_SIDE_LONG","quantity":"1"}
        ]}
        """#)
        let unknown = holdings[0]
        XCTAssertTrue(unknown.isSideUnknown)
        XCTAssertFalse(unknown.isShort)
        XCTAssertNil(unknown.signedQuantity)
        XCTAssertNil(unknown.marketValue)
        XCTAssertEqual(holdings.map(\.isTradableBySymbol), [false, false, true])
        XCTAssertNil(OptionStrategyLegInput(position: holdings[1]))
        XCTAssertEqual(OrderPositionEffect.heldQuantities(in: holdings), ["MSFT": 1])
        XCTAssertEqual(OrderPositionEffect.unresolvableSymbols(in: holdings), ["AAPL", "AAPL261218C00200000"])

        let cached = try JSONDecoder().decode([Holding].self, from: JSONEncoder().encode(holdings))
        XCTAssertEqual(cached.map(\.isTradableBySymbol), [false, false, true])
    }

    func testRestrictedHoldingCannotReplaceTheConfirmedLot() throws {
        let holdings = try decodeHoldings(#"""
        {"holdings":[
          {"positionKey":"regular","symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","side":"HOLDING_SIDE_LONG","quantity":"50"},
          {"positionKey":"group","closeRestricted":true,"symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","side":"HOLDING_SIDE_LONG","quantity":"100"}
        ]}
        """#)
        XCTAssertTrue(holdings[0].isClosable)
        XCTAssertFalse(holdings[1].isTradableBySymbol)
        XCTAssertNil([holdings[1]].current(holdings[0]))
        XCTAssertEqual([holdings[1], holdings[0]].tradingPosition?.positionKey, "regular")
        var other = holdings[0]
        other.positionKey = "another"
        XCTAssertEqual([holdings[0], other].tradingPosition?.isTradableBySymbol, false)
    }

    func testHoldingsOfOneSymbolStaySeparateAndOnlyTheFirstCanBeClosed() throws {
        let holdings = try decodeHoldings(#"""
        {"holdings":[
          {"symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","side":"HOLDING_SIDE_LONG","quantity":"50","lastPrice":"10","marketValue":"500"},
          {"symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","side":"HOLDING_SIDE_LONG","quantity":"100","lastPrice":"10","marketValue":"1000"},
          {"symbol":"AAPL","assetClass":"ASSET_CLASS_EQUITY","quantity":"7"},
          {"symbol":"AAPL261218C00200000","assetClass":"ASSET_CLASS_OPTION","side":"HOLDING_SIDE_LONG","quantity":"1"},
          {"symbol":"AAPL261218C00200000","assetClass":"ASSET_CLASS_OPTION","side":"HOLDING_SIDE_LONG","quantity":"2","nonstandard":true}
        ]}
        """#)
        XCTAssertEqual(holdings.map(\.id), [
            "AAPL", "AAPL|2", "AAPL|unknown-side", "AAPL261218C00200000", "AAPL261218C00200000|nonstandard"
        ])
        XCTAssertEqual(holdings.map(\.isClosable), [true, false, false, true, false])
        XCTAssertEqual(holdings.map { holdings.current($0)?.quantity }, ["50", "100", "7", "1", "2"])
        let cached = try JSONDecoder().decode([Holding].self, from: JSONEncoder().encode(holdings))
        XCTAssertEqual(cached.map(\.id), holdings.map(\.id))

        XCTAssertEqual([holdings[0]].current(holdings[1])?.quantity, "50", "the only holding left of the symbol stands in")
        XCTAssertNil(Array(holdings.prefix(2)).current(holdings[2]), "several others must not stand in")

        var state = PortfolioState()
        XCTAssertNil(state.heldQuantity(of: "AAPL"))
        state.applyPositions(Array(holdings.prefix(2)))
        XCTAssertEqual(state.heldQuantity(of: "aapl"), 150)
        XCTAssertEqual(state.heldQuantity(of: "MSFT"), 0)
        state.applyPositions(holdings)
        XCTAssertNil(state.heldQuantity(of: "AAPL"))
    }

    @MainActor
    func testOptionCloseScreenStartsWithTheClosingSideAndHeldContracts() throws {
        let holdings = try decodeHoldings(#"""
        {"holdings":[
          {"positionKey":"contract","symbol":"AAPL261218C00200000","assetClass":"ASSET_CLASS_OPTION","side":"HOLDING_SIDE_SHORT","quantity":"-3","availableQuantity":"-2"},
          {"symbol":"AAPL261218P00200000","assetClass":"ASSET_CLASS_OPTION","side":"HOLDING_SIDE_LONG","quantity":"4"}
        ]}
        """#)
        let stores = holdings.map(OptionTradeStore.init(closing:))
        XCTAssertEqual(stores.map(\.intent), [.buyToClose, .sellToClose])
        XCTAssertEqual(stores.map(\.draft.quantityText), ["2", "4"])
        XCTAssertEqual(stores[0].draft.positionKey, "contract")
        stores[0].intent = .buyToOpen
        XCTAssertNil(stores[0].draft.positionKey)
    }

    @MainActor
    func testCloseConfirmationKeepsOneClientOrderID() throws {
        let holding = try XCTUnwrap(decodeHoldings(#"{"holdings":[{"symbol":"MSFT","side":"HOLDING_SIDE_LONG","quantity":"1.5"}]}"#).first)
        func snapshot(limited: Bool) -> PositionCloseConfirmationSnapshot {
            PositionCloseConfirmationSnapshot(position: holding, environment: .live, limitsFractionalOrders: limited)
        }
        let first = snapshot(limited: true)
        XCTAssertEqual(first.clientOrderID, first.clientOrderID)
        XCTAssertNotEqual(first.clientOrderID, snapshot(limited: true).clientOrderID)
        XCTAssertLessThanOrEqual(first.clientOrderID.count, 48)
        XCTAssertTrue(first.mayExceedFractionalLimit)
        XCTAssertFalse(snapshot(limited: false).mayExceedFractionalLimit)
    }

    @MainActor
    func testCloseConfirmationNoticesAnOrderForLessThanThePosition() throws {
        let holding = try XCTUnwrap(decodeHoldings(#"{"holdings":[{"symbol":"TSLA","side":"HOLDING_SIDE_SHORT","quantity":"-10"}]}"#).first)
        let snapshot = PositionCloseConfirmationSnapshot(position: holding, environment: .live, limitsFractionalOrders: true)
        func order(_ quantity: String) throws -> AlpacaOrder {
            try JSONDecoder().decode(AlpacaOrder.self, from: Data(#"{"id":"o1","symbol":"TSLA","side":"buy"\#(quantity)}"#.utf8))
        }
        XCTAssertEqual(snapshot.reducedQuantity(in: try order(#","qty":"6""#)), 6)
        XCTAssertNil(snapshot.reducedQuantity(in: try order(#","qty":"10.0""#)))
        XCTAssertNil(snapshot.reducedQuantity(in: try order("")))
    }

    func testOpenPositionComesFromCoreHoldings() async throws {
        let holdings = try decodeHoldings(#"{"holdings":[{"symbol":"MSFT","quantity":"3"},{"symbol":"NVDA","quantity":"1"}]}"#)
        let gateway = VicuTradingBrokerAdapter(
            trading: RecordingWatchlistTradingSpy(),
            brokerage: FixedBrokerageService(holdings: holdings)
        )
        let context = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id", brokerAccountID: "LB", displayLabel: "••"
        )
        let positions = try await gateway.fetchPositions(context: context)
        XCTAssertEqual(positions.count, 2)
        let found = try await gateway.fetchOpenPosition(symbolOrAssetID: " nvda ", context: context)
        XCTAssertEqual(found?.symbol, "NVDA")
        let missing = try await gateway.fetchOpenPosition(symbolOrAssetID: "TSLA", context: context)
        XCTAssertNil(missing)
    }
}

private actor ScriptedBrokerageService: BrokerageServicing {
    private var replies: [(delay: UInt64, result: Result<BrokerageAccount, Error>)]
    private(set) var calls = 0

    init(_ replies: [(delay: UInt64, result: Result<BrokerageAccount, Error>)]) {
        self.replies = replies
    }

    func getPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        calls += 1
        let reply = replies.removeFirst()
        try await Task.sleep(nanoseconds: reply.delay)
        return BrokeragePortfolio(account: try reply.result.get(), holdings: [])
    }
}

@MainActor
final class AccountStoreTests: XCTestCase {
    private let context = ActiveAccountContext(
        environment: .live, brokerProvider: .alpaca, identityID: "id", brokerAccountID: "A", displayLabel: "••"
    )

    private func account(cash: Decimal) -> BrokerageAccount {
        BrokerageAccount(
            identityID: "id", provider: .alpaca, environment: .live, accountNumber: "A", currency: "USD",
            netAssets: nil, cash: cash, buyingPower: nil, longMarketValue: nil, shortMarketValue: nil,
            dayProfitLoss: nil, unrealizedProfitLoss: nil, initialMargin: nil, maintenanceMargin: nil, canTrade: true
        )
    }

    func testAnOlderSlowerLoadDoesNotReplaceANewerOne() async {
        let service = ScriptedBrokerageService([
            (delay: 200_000_000, result: .success(account(cash: 1))),
            (delay: 0, result: .success(account(cash: 2))),
        ])
        let store = AccountStore()
        async let first = store.load(context: context, service: service)
        try? await Task.sleep(nanoseconds: 20_000_000)
        await store.load(context: context, service: service)
        _ = await first
        XCTAssertEqual(store.account?.cash, 2)
    }

    func testRetryGoesBackToLoadingAndAppliedAccountShowsAtOnce() async {
        let service = ScriptedBrokerageService([
            (delay: 0, result: .failure(URLError(.notConnectedToInternet))),
            (delay: 0, result: .success(account(cash: 3))),
        ])
        let store = AccountStore()
        await store.load(context: context, service: service)
        XCTAssertTrue(store.loadFailed)
        await store.load(context: context, service: service)
        XCTAssertFalse(store.loadFailed)
        XCTAssertEqual(store.account?.cash, 3)

        store.apply(account(cash: 4), identityID: "id")
        XCTAssertEqual(store.account?.cash, 4)
    }

    func testRefreshFailureWithDataOnScreenIsReturned() async {
        let service = ScriptedBrokerageService([
            (delay: 0, result: .success(account(cash: 5))),
            (delay: 0, result: .failure(URLError(.timedOut))),
        ])
        let store = AccountStore()
        await store.load(context: context, service: service)
        let error = await store.load(context: context, service: service)
        XCTAssertNotNil(error)
        XCTAssertEqual(store.account?.cash, 5)
    }

    func testActiveLoadIgnoresLatePassiveApplyAndHandlesCancellation() async {
        let service = ScriptedBrokerageService([
            (delay: 120_000_000, result: .success(account(cash: 10))),
            (delay: 50_000_000, result: .failure(CancellationError())),
        ])
        let store = AccountStore()
        let staleStartedAt = Date().addingTimeInterval(-5)

        async let activeLoad = store.load(context: context, service: service)
        try? await Task.sleep(nanoseconds: 20_000_000)
        store.apply(account(cash: 99), identityID: context.identityID, requestedAt: staleStartedAt)
        _ = await activeLoad
        XCTAssertEqual(store.account?.cash, 10)

        store.apply(account(cash: 1), identityID: context.identityID, requestedAt: staleStartedAt)
        XCTAssertEqual(store.account?.cash, 10)

        let other = ActiveAccountContext(
            environment: .live, brokerProvider: .alpaca, identityID: "id-2", brokerAccountID: "B", displayLabel: "••"
        )
        await store.load(context: other, service: service)
        XCTAssertTrue(store.loadFailed)
    }
}

extension AccountStoreTests {
    func testLeavingThePageMidLoadShowsNoErrorAndResetKeepsLoadsCounted() async {
        let service = ScriptedBrokerageService([
            (delay: 5_000_000_000, result: .success(account(cash: 1))),
            (delay: 300_000_000, result: .success(account(cash: 2))),
        ])
        let store = AccountStore()
        let page = Task { await store.load(context: context, service: service) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        page.cancel()
        _ = await page.value
        XCTAssertFalse(store.loadFailed, "a load cancelled with its page is not a failure")

        let running = Task { await store.load(context: context, service: service) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        store.reset()
        _ = await running.value
        let fresh = Task { await store.load(context: context, service: ScriptedBrokerageService([
            (delay: 200_000_000, result: .success(account(cash: 3))),
        ])) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        store.apply(account(cash: 9), identityID: "id")
        _ = await fresh.value
        XCTAssertEqual(store.account?.cash, 3)
    }
}

@MainActor
final class BrokerSectionStoreTests: XCTestCase {
    func testConcurrentLoadsShareOneRequestAndRefreshErrorsAreReturned() async {
        let counter = CallCounter()
        let store = BrokerSectionStore<Int> {
            let call = await counter.next()
            try await Task.sleep(nanoseconds: 50_000_000)
            if call > 1 { throw URLError(.timedOut) }
            return 7
        }
        async let a = store.load()
        async let b = store.load()
        _ = await (a, b)
        let calls = await counter.count
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.value, 7)

        let error = await store.load()
        XCTAssertNotNil(error, "a failed refresh with a value on screen reports its error")
        XCTAssertEqual(store.value, 7)
        XCTAssertFalse(store.failed)
    }

    func testCancellationMarksFailedOnInitialLoadButSessionCancelStaysClean() async {
        let store = BrokerSectionStore<Int> {
            throw CancellationError()
        }
        await store.load()
        XCTAssertTrue(store.failed)

        let runtime = BrokerRuntime(catalog: .app, core: .stub())
        let ctx1 = ActiveAccountContext(
            environment: .live, brokerProvider: .longbridge, identityID: "id-lb-1",
            brokerAccountID: "LB1", displayLabel: "••"
        )
        runtime.activate(ctx1)
        let lbSession = runtime.session as? LongbridgeBrokerSession
        XCTAssertNotNil(lbSession)

        let loadTask = Task { await runtime.session?.loadIfNeeded(.accountDetail) }
        await Task.yield()
        runtime.activate(nil)
        await loadTask.value
        XCTAssertNil(lbSession?.funds.value)
        XCTAssertFalse(lbSession?.funds.failed ?? true)
    }
}

final class GuestModeTests: XCTestCase {
    private func makeGuestSession(userID: String = "u-guest", refreshToken: String = "rt-guest") -> VicuSession {
        let now = Date()
        return VicuSession(
            accessToken: "at-\(userID)",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: refreshToken,
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: userID,
            displayName: "Guest",
            accountType: .guest,
            hasPasskey: false,
            identities: [
                VicuLinkedIdentity(
                    id: "id-\(userID)",
                    provider: "guest",
                    subject: "sub-\(userID)",
                    env: "",
                    label: "",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: false
                )
            ]
        )
    }

    @MainActor
    func testGuestCredentialGateStateBootstrapLogoutAndDeleteAccount() async throws {
        let guestSession = makeGuestSession()
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let sessionStore = InMemoryVicuSessionStore(initialSession: guestSession)
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)

        XCTAssertEqual(app.credentialGateState, .loading)
        await app.bootstrap()

        XCTAssertEqual(app.credentialGateState, .unlocked)
        XCTAssertTrue(app.isGuestSession)
        XCTAssertTrue(app.canBrowseMarkets)
        XCTAssertFalse(app.hasCredentials)
        XCTAssertNil(app.activeAccountContext)
        XCTAssertEqual(app.selectedTab, .markets)

        await app.logoutVicuSession()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertFalse(app.canBrowseMarkets)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g2","refreshToken":"rt-g2"},"user":{"id":"u-g2","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-g2","provider":"guest","subject":"sub2","oauthConnected":false}]}}"#
        )
        try await app.startGuestSession()
        XCTAssertEqual(app.credentialGateState, .unlocked)
        XCTAssertNotNil(try keyStore.loadSigningKey())

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.deleteAccount,
            statusCode: 200,
            json: #"{}"#
        )
        try await app.deleteVicuAccount()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())
    }

    @MainActor
    func testRequireBrokerAccountSeparatesUpgradeAndTradingSelection() {
        let now = Date()
        let app = AppModel(services: .testing())

        app.vicuSession = makeGuestSession()
        app.recomputeActiveAccountContext()
        XCTAssertTrue(app.isGuestSession)

        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertEqual(app.accessSheet, .signIn)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertNil(app.brokerConnectPrompt)
        app.accessSheet = nil
        app.environment = .paper
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "User",
            accountType: .registered,
            hasPasskey: true,
            identities: [
                VicuLinkedIdentity(
                    id: "id-exp",
                    provider: "alpaca",
                    subject: "acct-1",
                    env: "paper",
                    label: "••1111",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: false
                )
            ]
        )
        app.recomputeActiveAccountContext()
        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertTrue(app.showsBrokerManager)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertNil(app.brokerConnectPrompt)

        app.dismissOAuthReconnectSheet()
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "user-1",
            displayName: "User",
            accountType: .registered,
            hasPasskey: true,
            identities: [
                VicuLinkedIdentity(
                    id: "id-ok",
                    provider: "alpaca",
                    subject: "acct-1",
                    env: "paper",
                    label: "••1111",
                    createdAt: now,
                    lastLoginAt: now,
                    oauthConnected: true
                )
            ]
        )
        app.recomputeActiveAccountContext()
        XCTAssertNil(app.activeAccountContext)
        if let session = app.vicuSession {
            app.services.configurationStore.setValue("id-ok", for: session.selectionKey)
        }
        app.recomputeActiveAccountContext()
        XCTAssertTrue(app.requireBrokerAccount())
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertNil(app.oauthReconnectPrompt)
    }

    @MainActor
    func testGuestToExistingAccountTransitionRotatesKeyLogsOutGuestWithoutAuthHeaderAndPreservesTab() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-guest","refreshToken":"rt-guest"},"user":{"id":"u-guest","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-guest","provider":"guest","subject":"sub-g","oauthConnected":false}]}}"#
        )
        try await app.startGuestSession()

        let guest = try XCTUnwrap(app.vicuSession)
        let searches = AppConfigurationKeys.Search.recentSymbols(context: MarketContext(userID: guest.userID, isGuest: true))
        try await app.toggleFavoriteMarketSymbol("NVDA")
        app.recordRecentSearchSymbol("TSLA")
        XCTAssertEqual(services.configurationStore.value(for: guest.personalSymbolsKey), ["NVDA"])
        XCTAssertEqual(services.configurationStore.value(for: searches), ["TSLA"])
        let guestKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        let guestScopeID = try XCTUnwrap(app.pageCacheScopeID)
        XCTAssertTrue(guestScopeID.hasPrefix("guest."))
        app.cachedMarketOverview = MarketOverview(
            clock: AlpacaMarketClock(
                timestamp: "2026-12-10T15:00:00Z",
                isMarketDay: true,
                isOpen: true,
                nextOpen: nil,
                nextClose: nil,
                phase: "open",
                phaseUntil: nil
            ),
            calendar: [],
            overnightCalendar: [],
            indexQuotes: [],
            gainers: [],
            losers: [],
            mostActive: []
        )
        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertEqual(app.accessSheet, .signIn)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.verifyEmailCode,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-broker","refreshToken":"rt-broker"},"user":{"id":"u-broker","displayName":"Trader","status":"active","accountType":"registered","tier":"free","hasPasskey":true,"passkeyCount":1,"identities":[{"id":"id-alp","provider":"alpaca","subject":"acct-9","env":"paper","label":"••9999","oauthConnected":true}]}}"#
        )

        let challenge = EmailChallenge(
            id: "4892908d-de9d-4ed2-b8bc-44ab8694ad6d", address: "a@example.com", owner: guest.userID,
            resendAfter: Date(), expiresAt: Date().addingTimeInterval(600)
        )
        let signedIn = try await authClient.signIn(.email(challenge, code: "123456"), deviceName: "phone", continuing: guest.userID)
        await app.applyAuthenticatedSession(signedIn, environment: .paper, previousSession: guest)

        let newKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        XCTAssertNotEqual(newKeyID, guestKeyID)

        for _ in 0..<40 {
            if await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.logout) == 1 {
                break
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let logoutRequests = await transport.requests(forPathSuffix: APIPaths.VicuServer.Auth.logout)
        XCTAssertEqual(logoutRequests.count, 1)
        let logoutReq = try XCTUnwrap(logoutRequests.first)
        XCTAssertNil(logoutReq.value(forHTTPHeaderField: "Authorization"))
        let bodyJSON = try XCTUnwrap(
            logoutReq.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        )
        XCTAssertEqual(bodyJSON["refreshToken"] as? String, "rt-guest")

        XCTAssertFalse(app.isGuestSession)
        XCTAssertTrue(app.hasCredentials)
        XCTAssertNotNil(app.activeAccountContext)
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertEqual(app.selectedTab, .markets)
        XCTAssertNotEqual(app.pageCacheScopeID, guestScopeID)
        XCTAssertFalse(app.pageCacheScopeID?.hasPrefix("guest.") ?? true)
        XCTAssertNil(app.cachedMarketOverview)
        XCTAssertEqual(services.configurationStore.value(for: guest.personalSymbolsKey), [])
        XCTAssertEqual(services.configurationStore.value(for: searches), [])
    }

    func testGuestCacheScopeIsolation() {
        let g1 = MarketContext(userID: "u1", isGuest: true)
        let g2 = MarketContext(userID: "u2", isGuest: true)
        let liveBroker = ActiveAccountContext(
            environment: .live,
            brokerProvider: .alpaca,
            identityID: g1.userID,
            brokerAccountID: "",
            displayLabel: ""
        )
        let paperBroker = ActiveAccountContext(
            environment: .paper,
            brokerProvider: .alpaca,
            identityID: g1.userID,
            brokerAccountID: "",
            displayLabel: ""
        )

        XCTAssertTrue(g1.cacheScopeID.hasPrefix("guest."))
        XCTAssertTrue(g2.cacheScopeID.hasPrefix("guest."))
        XCTAssertNotEqual(g1.cacheScopeID, g2.cacheScopeID)
        XCTAssertNotEqual(g1.cacheScopeID, liveBroker.cacheScopeID)
        XCTAssertNotEqual(g1.cacheScopeID, paperBroker.cacheScopeID)
    }

    @MainActor
    func testGuestHandleServerOAuthReconnectRequiredAndCoordinatorDispatch() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let sessionStore = InMemoryVicuSessionStore(initialSession: makeGuestSession(userID: "u-g1"))
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )

        let services = AppServices.testing(
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)
        await app.bootstrap()
        try? await Task.sleep(for: .milliseconds(50))

        let returned = await coordinator.markIdentityOAuthDisconnected(environment: .live, identityID: "guest.u-g1")
        XCTAssertEqual(returned?.userID, "u-g1")

        app.handleServerOAuthReconnectRequired(environment: .live, identityID: nil)
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertNil(app.oauthReconnectPrompt)
        XCTAssertNil(app.accessSheet)

        let payload = """
        {"code":"failed_precondition","message":"connect a brokerage account to use this","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"BROKER_OAUTH_REQUIRED","domain":"vicu.trading"}}]}
        """
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Assistant.getAssistantConfig,
            statusCode: 400,
            json: payload
        )
        struct EmptyPayload: Encodable {}
        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Assistant.getAssistantConfig,
                body: EmptyPayload(),
                auth: .requiredAppSession
            )
            XCTFail("Expected VicuServerError")
        } catch let error as VicuServerError {
            XCTAssertEqual(error.tradingReason, .brokerOAuthRequired)
        }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(app.brokerConnectPrompt)
        XCTAssertNil(app.oauthReconnectPrompt)
    }

    @MainActor
    func testGuestNavigationGuardsOrdersAndDeepLinks() async throws {
        let app = AppModel(services: .testing())
        app.vicuSession = makeGuestSession()
        app.recomputeActiveAccountContext()
        app.isCredentialBootstrapComplete = true
        app.selectedTab = .markets

        app.openOrdersList(symbol: "AAPL", reason: .assetDetail)
        XCTAssertEqual(app.accessSheet, .signIn)
        XCTAssertNil(app.pendingOrdersListRequest)
        XCTAssertEqual(app.selectedTab, .markets)

        app.accessSheet = nil
        app.openOrderDetail(orderID: "ord-1", symbol: "AAPL")
        XCTAssertEqual(app.accessSheet, .signIn)
        XCTAssertNil(app.pendingOrderDetailRequest)
        XCTAssertEqual(app.selectedTab, .markets)

        app.accessSheet = nil
        let deepLink = try XCTUnwrap(VicuDeepLink.order(orderID: "ord-1", symbol: "AAPL", armsCancellation: true))
        XCTAssertTrue(app.handleDeepLink(deepLink))
        XCTAssertEqual(app.accessSheet, .signIn)
        XCTAssertNil(app.pendingCancellationOrderID)
        XCTAssertEqual(app.selectedTab, .markets)

        app.accessSheet = nil
        app.handleNotificationRoute(.orderDetail(orderID: "ord-2", symbol: "MSFT"))
        XCTAssertEqual(app.accessSheet, .signIn)
        XCTAssertNil(app.pendingOrderDetailRequest)
        XCTAssertEqual(app.selectedTab, .markets)
    }

    func testRateLimitRetryAfterParsingAndLocalizedDisplay() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(RetryAfterParser.parse("42", now: now), 42)
        XCTAssertEqual(RetryAfterParser.parse("0.2", now: now), 1)
        XCTAssertEqual(RetryAfterParser.parse("9999", now: now), 300)
        XCTAssertNil(RetryAfterParser.parse("invalid", now: now))
        XCTAssertNil(RetryAfterParser.parse("0", now: now))

        let future = now.addingTimeInterval(25)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        XCTAssertEqual(RetryAfterParser.parse(formatter.string(from: future), now: now), 25)

        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let sessionStore = InMemoryVicuSessionStore(initialSession: makeGuestSession())
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Market.getQuotes,
            statusCode: 429,
            headers: ["Retry-After": "42"],
            json: #"{"code":"resource_exhausted","message":"too many requests, retry in 42s"}"#
        )
        struct EmptyPayload: Encodable {}
        do {
            let _: EmptyAPIResponse = try await connect.post(
                path: APIPaths.VicuServer.Market.getQuotes,
                body: EmptyPayload(),
                auth: .requiredAppSession
            )
            XCTFail("Expected rate limit VicuServerError")
        } catch let error as VicuServerError {
            XCTAssertTrue(error.isRateLimited)
            XCTAssertEqual(error.retryAfterInterval, 42)
            XCTAssertEqual(
                APIErrorDisplayMessage.message(for: error, locale: Locale(identifier: "en")),
                L10n.API.rateLimited(locale: Locale(identifier: "en"))
            )
        }
    }

    @MainActor
    func testGuestSessionInvalidationSilentlyDeletesOldKeyAndRenewsFreshGuest() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g1","refreshToken":"rt-g1"},"user":{"id":"u-g1","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-g1","provider":"guest","subject":"sub1","oauthConnected":false}]}}"#
        )
        try await app.startGuestSession()
        let oldKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        let oldScopeID = try XCTUnwrap(app.pageCacheScopeID)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g2","refreshToken":"rt-g2"},"user":{"id":"u-g2","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-g2","provider":"guest","subject":"sub2","oauthConnected":false}]}}"#
        )

        app.emailChallenge = EmailChallenge(id: UUID().uuidString, address: "demo@example.com", owner: "u-g1",
                                            resendAfter: .now.addingTimeInterval(45), expiresAt: .now.addingTimeInterval(600))
        XCTAssertNotNil(app.currentEmailChallenge)
        await app.handleServerSessionInvalidated()

        XCTAssertNil(app.emailChallenge)
        XCTAssertNil(services.configurationStore.value(for: AppConfigurationKeys.Auth.emailChallenge))

        XCTAssertEqual(app.credentialGateState, .unlocked)
        XCTAssertTrue(app.isGuestSession)
        XCTAssertEqual(app.vicuSession?.userID, "u-g2")
        XCTAssertEqual(app.selectedTab, .markets)
        XCTAssertNil(app.credentialMessage)
        let newKeyID = try XCTUnwrap(try keyStore.loadSigningKey()?.keyID)
        XCTAssertNotEqual(newKeyID, oldKeyID)
        let newScopeID = try XCTUnwrap(app.pageCacheScopeID)
        XCTAssertNotEqual(newScopeID, oldScopeID)
        XCTAssertTrue(newScopeID.hasPrefix("guest."))
        let startCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession)
        XCTAssertEqual(startCount, 2)
    }

    @MainActor
    func testGuestSessionInvalidationCooldownAndFailureFallsBackToOnboarding() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g1","refreshToken":"rt-g1"},"user":{"id":"u-g1","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-g1","provider":"guest","subject":"sub1","oauthConnected":false}]}}"#
        )
        try await app.startGuestSession()

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g2","refreshToken":"rt-g2"},"user":{"id":"u-g2","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-g2","provider":"guest","subject":"sub2","oauthConnected":false}]}}"#
        )
        await app.handleServerSessionInvalidated()
        XCTAssertTrue(app.isGuestSession)

        await app.handleServerSessionInvalidated()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertNotNil(app.credentialMessage)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())
        let countAfterCooldown = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession)
        XCTAssertEqual(countAfterCooldown, 2)

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-g3","refreshToken":"rt-g3"},"user":{"id":"u-g3","displayName":"Guest","status":"active","accountType":"guest","tier":"free","identities":[{"id":"id-g3","provider":"guest","subject":"sub3","oauthConnected":false}]}}"#
        )
        try await app.startGuestSession()

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.startGuestSession,
            statusCode: 500,
            json: #"{"code":"internal","message":"server error"}"#
        )
        await app.handleServerSessionInvalidated()
        XCTAssertEqual(app.credentialGateState, .requiresCredentials)
        XCTAssertFalse(app.isGuestSession)
        XCTAssertNotNil(app.credentialMessage)
        XCTAssertNil(try sessionStore.load())
        XCTAssertNil(try keyStore.loadSigningKey())
    }

    @MainActor
    func testVerifyManagedAccountContextAutoSwitchesOnMigratedLongbridgePaperIdentity() async throws {
        let now = Date()
        let keyStore = InMemoryDeviceKeyStore()
        let sessionStore = InMemoryVicuSessionStore()
        let transport = PathRoutedConnectTransport()
        let signer = VicuRequestSigner(keyStore: keyStore)
        try keyStore.generatePendingKey().commit()
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let connect = VicuConnectTransport(
            baseURL: APIPaths.VicuServer.defaultBaseURL,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let authClient = VicuAuthClient(connect: connect, keyStore: keyStore, sessionCoordinator: coordinator)
        let tradingClient = VicuTradingClient(connect: connect, sessionCoordinator: coordinator)

        let staleLive = VicuLinkedIdentity(
            id: "id-lb-1",
            provider: "longbridge",
            subject: "LBPT10006416",
            env: "live",
            label: "Longbridge ••6416",
            createdAt: now.addingTimeInterval(-3600),
            lastLoginAt: now,
            oauthConnected: true
        )
        let initialSession = VicuSession(
            accessToken: "at-1",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-1",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "u-lb",
            displayName: "LB Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: [staleLive]
        )
        try sessionStore.save(initialSession)

        await transport.setResponseSequence(
            forPathSuffix: APIPaths.VicuServer.Trading.getAccount,
            responses: [
                PathRoutedConnectTransport.Response(
                    statusCode: 400,
                    data: Data(#"{"code":"failed_precondition","message":"account is not connected via OAuth","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"BROKER_OAUTH_REQUIRED","domain":"vicu.trading","metadata":{"provider":"longbridge","env":"live"}}}]}"#.utf8)
                ),
                PathRoutedConnectTransport.Response(
                    statusCode: 200,
                    data: Data(#"{"account":{"id":"LBPT10006416","accountNumber":"LBPT10006416","status":"ACTIVE","currency":"USD","cash":"100000","buyingPower":"100000","equity":"100000","portfolioValue":"100000"}}"#.utf8)
                ),
            ]
        )
        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.getMe,
            statusCode: 200,
            json: #"{"user":{"id":"u-lb","displayName":"LB Trader","status":"active","accountType":"registered","tier":"free","hasPasskey":true,"passkeyCount":1,"identities":[{"id":"id-lb-1","provider":"longbridge","subject":"LBPT10006416","env":"paper","label":"Longbridge ••6416","oauthConnected":true}]}}"#
        )

        let services = AppServices.testing(
            vicuAuth: authClient,
            vicuTrading: tradingClient,
            vicuSessionStore: sessionStore,
            deviceKeyStore: keyStore,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)
        app.environment = TradeEnvironment.live
        app.vicuSession = initialSession
        app.recomputeActiveAccountContext()
        let context = try XCTUnwrap(app.activeAccountContext)

        await app.verifyManagedAccountContext(context, generation: app.credentialOperationGeneration)
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(app.environment, TradeEnvironment.paper)
        XCTAssertEqual(app.activeAccountContext?.environment, TradeEnvironment.paper)
        XCTAssertNil(app.oauthReconnectPrompt)
    }
}

private actor CallCounter {
    private(set) var count = 0
    func next() -> Int { count += 1; return count }
}

extension VicuAuthServicing {
    func registerPasskey(using authenticator: any VicuPasskeyAuthenticating) async throws -> VicuSession {
        throw APIClientError.invalidResponse
    }

    func loginWithPasskey(using authenticator: any VicuPasskeyAuthenticating, deviceName: String) async throws -> VicuSession {
        throw APIClientError.invalidResponse
    }
}

@MainActor
final class BrokerPasskeyTests: XCTestCase {
    private struct Authenticator: VicuPasskeyAuthenticating {
        var cancelled = false

        func register(_ options: VicuPasskeyChallenge.Registration) async throws -> Data {
            if cancelled { throw CancellationError() }
            XCTAssertEqual(options.challenge.count, 32)
            XCTAssertEqual(options.userID.count, 16)
            return try JSONEncoder().encode(VicuPasskeyCredential(
                credentialID: Data([251, 255]), clientData: Data([1, 2]), fields: ["attestationObject": Data([3, 4])]
            ))
        }

        func assertion(_ challenge: Data) async throws -> Data {
            XCTAssertEqual(challenge.count, 32)
            return Data("assertion".utf8)
        }
    }

    private struct SessionRotatingAuthenticator: VicuPasskeyAuthenticating {
        let coordinator: VicuSessionCoordinator

        func register(_ options: VicuPasskeyChallenge.Registration) async throws -> Data {
            await coordinator.clearSessionAndDeviceKey(notifyInvalidation: false)
            return Data("{}".utf8)
        }

        func assertion(_ challenge: Data) async throws -> Data {
            Data()
        }
    }

    private let transport = PathRoutedConnectTransport()
    private let keys = InMemoryDeviceKeyStore()
    private let store = InMemoryVicuSessionStore()
    private let user = #"{"id":"usr_broker","accountType":"registered","status":"active","tier":"elite","identities":[{"id":"broker","provider":"alpaca","subject":"paper","env":"paper","oauthConnected":true}]}"#

    private func client() -> VicuAuthClient {
        let signer = VicuRequestSigner(keyStore: keys)
        let coordinator = VicuSessionCoordinator(sessionStore: store, signer: signer, transport: transport)
        let connect = VicuConnectTransport(transport: transport, signer: signer, sessionCoordinator: coordinator)
        return VicuAuthClient(connect: connect, keyStore: keys, sessionCoordinator: coordinator)
    }

    private func configure(rp: String = "vicu.trading") async {
        let challenge = Data(repeating: 253, count: 32).vicuBase64URLEncodedString()
        let handle = Data(repeating: 254, count: 16).vicuBase64URLEncodedString()
        let options = #"{"publicKey":{"challenge":"\#(challenge)","rp":{"id":"\#(rp)"},"user":{"id":"\#(handle)","name":"user"}}}"#
        let login = #"{"publicKey":{"challenge":"\#(challenge)","rpId":"\#(rp)"}}"#
        let auth = APIPaths.VicuServer.Auth.self
        for (path, json) in [(auth.beginPasskeyRegistration, options), (auth.beginPasskeyLogin, login)] {
            await transport.setResponse(forPathSuffix: path, statusCode: 200,
                                        json: #"{"challengeId":"once","optionsJson":"\#(Data(json.utf8).base64EncodedString())"}"#)
        }
        let bound = user.replacingOccurrences(of: "\"tier\"", with: "\"hasPasskey\":true,\"passkeyCount\":1,\"tier\"")
        for path in [auth.finishPasskeyRegistration, auth.finishPasskeyLogin] {
            await transport.setResponse(forPathSuffix: path, statusCode: 200,
                                        json: #"{"tokens":{"accessToken":"bound","refreshToken":"next"},"user":\#(bound)}"#)
        }
        await transport.setResponse(forPathSuffix: auth.verifyEmailCode, statusCode: 200,
                                    json: #"{"tokens":{"accessToken":"initial","refreshToken":"original"},"user":\#(user)}"#)
    }

    private func signIn(_ api: VicuAuthClient) async throws -> VicuSession {
        let challenge = try await requestCode(api, owner: nil)
        return try await api.signIn(.email(challenge, code: "123456"), deviceName: "phone", continuing: nil)
    }

    private func requestCode(_ api: VicuAuthClient, owner: String?) async throws -> EmailChallenge {
        await transport.setResponse(forPathSuffix: APIPaths.VicuServer.Auth.requestEmailCode, statusCode: 200,
            json: #"{"challengeId":"4892908d-de9d-4ed2-b8bc-44ab8694ad6d","cooldownSeconds":60}"#)
        return try await api.requestEmailCode(address: "a@example.com", language: "en", continuing: owner)
    }

    func testGuestKeepsSessionUntilEmailVerificationAndUnlocksWithoutPasskey() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(forPathSuffix: auth.startGuestSession, statusCode: 200,
            json: #"{"tokens":{"accessToken":"guest","refreshToken":"guest-r"},"user":{"id":"usr_owner","accountType":"guest","tier":"free","status":"active"}}"#)
        let guest = try await api.startGuestSession(deviceName: "phone")
        let key = try XCTUnwrap(keys.loadSigningKey()).keyID
        let model = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys, sessionCoordinator: api.sessionCoordinator))
        await model.bootstrap()
        try await model.toggleFavoriteMarketSymbol(" aapl ")
        let challenge = try await requestCode(api, owner: guest.userID)
        XCTAssertEqual(try store.load(), guest)
        XCTAssertGreaterThan(challenge.resendAfter.timeIntervalSinceNow, 55)
        XCTAssertEqual(model.watchlistsStore.defaultWatchlist?.symbols, ["AAPL"])
        await transport.setResponse(forPathSuffix: auth.verifyEmailCode, statusCode: 200,
            json: #"{"upgradedFromGuest":true,"tokens":{"accessToken":"active","refreshToken":"active-r"},"user":{"id":"usr_owner","accountType":"registered","tier":"pro","status":"active","email":"a@example.com","emailVerified":true,"entitlements":["beta"]}}"#)
        let active = try await api.signIn(.email(challenge, code: "012345"), deviceName: "phone", continuing: guest.userID)
        await model.applyAuthenticatedSession(active, environment: .paper, previousSession: guest)
        XCTAssertEqual(model.credentialGateState, .unlocked)
        XCTAssertEqual(active.tier, .pro)
        XCTAssertEqual(active.profile.entitlements, ["beta"])
        XCTAssertTrue(active.profile.emailVerified)
        XCTAssertEqual(try keys.loadSigningKey()?.keyID, key)
        XCTAssertEqual(try store.load()?.refreshToken, "active-r")
        XCTAssertEqual(model.watchlistsStore.defaultWatchlist?.symbols, ["AAPL"])
        for path in [auth.requestEmailCode, auth.verifyEmailCode] {
            let requests = await transport.requests(forPathSuffix: path)
            let request = try XCTUnwrap(requests.first)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer guest")
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            if path == auth.requestEmailCode {
                XCTAssertEqual(fields, ["email": "a@example.com", "language": "en"])
            } else {
                XCTAssertEqual(fields["challengeId"], challenge.id)
                XCTAssertEqual(fields["code"], "012345")
                XCTAssertNotNil(fields["devicePublicKey"])
            }
        }
        let count = await transport.requestCount(forPathSuffix: auth.logout)
        XCTAssertEqual(count, 0)
    }

    func testEmailLinkReturnsToOriginalAppAndExchangesOnce() async throws {
        let api = client()
        let services = AppServices.testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys, sessionCoordinator: api.sessionCoordinator)
        let challenge = try await requestCode(api, owner: nil)
        let original = AppModel(services: services)
        original.emailChallenge = challenge
        let app = AppModel(services: services)
        let token = String(repeating: "a", count: 41) + "_-"
        let base = "https://vicu.trading/auth/email"
        let fragment = "#\(challenge.id).\(token)"
        let url = try XCTUnwrap(URL(string: base + fragment))
        for invalid in ["http://vicu.trading/auth/email", "https://vicu.trading.example/auth/email",
                        "https://other@vicu.trading/auth/email", base + "/other", base + "?a=1"] {
            XCTAssertNil(EmailSignInLink(try XCTUnwrap(URL(string: invalid + fragment))))
        }
        XCTAssertNil(EmailSignInLink(url.deletingLastPathComponent()))
        XCTAssertNil(EmailSignInLink(try XCTUnwrap(URL(string: base + fragment + "x"))))
        let stale = try XCTUnwrap(URL(string: base + "#\(UUID().uuidString).\(token)"))
        XCTAssertTrue(app.handleDeepLink(stale))
        XCTAssertTrue(app.showInvalidEmailLink)
        XCTAssertNil(app.pendingEmailLink)
        XCTAssertTrue(app.handleDeepLink(url))
        XCTAssertEqual(app.accessSheet, .email)
        XCTAssertFalse(app.showInvalidEmailLink)
        let path = APIPaths.VicuServer.Auth.verifyEmailCode
        await transport.setResponse(forPathSuffix: path, statusCode: 200,
            json: #"{"created":true,"tokens":{"accessToken":"new","refreshToken":"new-r"},"user":{"id":"usr_new","accountType":"registered","status":"active","tier":"free","email":"a@example.com","emailVerified":true}}"#)
        await app.bootstrap()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: AccountAccess(route: .email).environment(app))
        window.isHidden = false
        defer { window.isHidden = true }
        for _ in 0..<50 where app.vicuSession == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(app.vicuSession?.ready == true)
        XCTAssertEqual(app.vicuSession?.hasPasskey, false)
        XCTAssertNil(app.emailChallenge)
        XCTAssertNil(app.pendingEmailLink)
        XCTAssertNil(AppModel(services: services).emailChallenge)
        let requests = await transport.requests(forPathSuffix: path)
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertEqual(fields["linkToken"], token)
        XCTAssertEqual(fields["challengeId"], challenge.id)
        XCTAssertNil(fields["code"])
    }

    func testFirstEmailSignInCreatesSessionOnlyAfterCodeVerification() async throws {
        let api = client()
        let challenge = try await requestCode(api, owner: nil)
        XCTAssertNil(try store.load())
        let path = APIPaths.VicuServer.Auth.verifyEmailCode
        await transport.setResponse(forPathSuffix: path, statusCode: 200,
            json: #"{"created":true,"tokens":{"accessToken":"new","refreshToken":"new-r"},"user":{"id":"usr_new","accountType":"registered","status":"active","tier":"free","email":"a@example.com","emailVerified":true}}"#)
        let session = try await api.signIn(.email(challenge, code: "123456"), deviceName: "phone", continuing: nil)
        XCTAssertFalse(session.hasPasskey)
        XCTAssertTrue(session.ready)
        let requests = await transport.requests(forPathSuffix: path)
        XCTAssertEqual(requests.count, 1)
        let first = try XCTUnwrap(requests.first)
        XCTAssertNil(first.value(forHTTPHeaderField: "Authorization"))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(first.httpBody)) as? [String: String])
        XCTAssertNotNil(fields["devicePublicKey"])
    }

    func testWrongCodeDoesNotReplaceGuestOrResend() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(forPathSuffix: auth.startGuestSession, statusCode: 200,
            json: #"{"tokens":{"accessToken":"guest","refreshToken":"guest-r"},"user":{"id":"usr_guest","accountType":"guest","tier":"free","status":"active"}}"#)
        let guest = try await api.startGuestSession(deviceName: "phone")
        let challenge = try await requestCode(api, owner: guest.userID)
        let key = try XCTUnwrap(keys.loadSigningKey()).keyID
        await transport.setResponse(forPathSuffix: auth.verifyEmailCode, statusCode: 400,
            json: #"{"code":"invalid_argument","message":"invalid verification code","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"VERIFICATION_CODE_INVALID","domain":"vicu.trading"}}]}"#)
        for _ in 0..<3 {
            do {
                _ = try await api.signIn(.email(challenge, code: "123456"), deviceName: "phone", continuing: guest.userID)
                XCTFail("Wrong code accepted")
            } catch VicuServerError.connectError(400, _, _, "VERIFICATION_CODE_INVALID", _) {}
        }
        let count = await transport.requestCount(forPathSuffix: auth.verifyEmailCode)
        let sends = await transport.requestCount(forPathSuffix: auth.requestEmailCode)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(sends, 1)
        XCTAssertEqual(try store.load(), guest)
        XCTAssertEqual(try keys.loadSigningKey()?.keyID, key)
    }

    func testNoBrokerIsUnlockedAndForeignUpgradeIsRejected() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(forPathSuffix: auth.startGuestSession, statusCode: 200,
            json: #"{"tokens":{"accessToken":"guest","refreshToken":"guest-r"},"user":{"id":"usr_guest","accountType":"guest","tier":"free","status":"active"}}"#)
        let guest = try await api.startGuestSession(deviceName: "phone")
        let challenge = try await requestCode(api, owner: guest.userID)
        let response = #"{"upgradedFromGuest":true,"tokens":{"accessToken":"other","refreshToken":"other-r"},"user":{"id":"usr_other","accountType":"registered","tier":"elite","status":"active","hasPasskey":true,"passkeyCount":2}}"#
        await transport.setResponse(forPathSuffix: auth.verifyEmailCode, statusCode: 200, json: response)
        do {
            _ = try await api.signIn(.email(challenge, code: "123456"), deviceName: "phone", continuing: guest.userID)
            XCTFail("Accepted a different user")
        } catch APIClientError.invalidResponse {}
        XCTAssertEqual(try store.load(), guest)
        let oldKey = try XCTUnwrap(keys.loadSigningKey()).keyID
        await transport.setResponse(forPathSuffix: auth.verifyEmailCode, statusCode: 200,
                                    json: response.replacingOccurrences(of: #""upgradedFromGuest":true"#, with: #""upgradedFromGuest":false"#))
        let registered = try await api.signIn(.email(challenge, code: "123456"), deviceName: "phone", continuing: guest.userID)
        XCTAssertNotEqual(try keys.loadSigningKey()?.keyID, oldKey)
        let model = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys, sessionCoordinator: api.sessionCoordinator))
        await model.bootstrap()
        XCTAssertEqual(model.credentialGateState, .unlocked)
        XCTAssertNil(model.activeAccountContext)
        XCTAssertEqual(model.marketContext?.userID, registered.userID)
        XCTAssertEqual(model.selectedTab, .markets)
        XCTAssertFalse(model.requireBrokerAccount())
        XCTAssertTrue(model.showsBrokerManager)
        XCTAssertNil(model.marketContext?.trading)
    }

    private let passkeyProviders = VicuAuthProvidersConfig(
        passkeyEnabled: true, appleEnabled: false, googleEnabled: false, githubEnabled: false
    )

    func testGuestLogoutClearsPreviousPasskeyLoginAcrossRelaunch() async throws {
        let api = client()
        let config = MemoryAppConfigurationStore()
        config.setValue(passkeyProviders, for: AppConfigurationKeys.Auth.authProviders)
        config.setValue(true, for: AppConfigurationKeys.Auth.lastSessionHadPasskey)
        let services = AppServices.testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
                                           sessionCoordinator: api.sessionCoordinator, configurationStore: config)
        let model = AppModel(services: services)
        XCTAssertTrue(model.canOfferPasskeyLogin)
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(forPathSuffix: auth.startGuestSession, statusCode: 200,
            json: #"{"tokens":{"accessToken":"guest","refreshToken":"guest-r"},"user":{"id":"usr_guest","accountType":"guest","tier":"free","status":"active"}}"#)
        await transport.setResponse(forPathSuffix: auth.logout, statusCode: 200, json: "{}")
        try await model.startGuestSession()
        XCTAssertFalse(config.value(for: AppConfigurationKeys.Auth.lastSessionHadPasskey))
        await model.logoutVicuSession()
        XCTAssertNil(model.vicuSession)
        XCTAssertFalse(model.canOfferPasskeyLogin)
        let relaunched = AppModel(services: services)
        XCTAssertTrue(relaunched.authProviders.passkeyEnabled)
        XCTAssertFalse(relaunched.canOfferPasskeyLogin)
        do {
            try await relaunched.authenticateWithPasskey(using: Authenticator())
            XCTFail("Passkey login was offered after guest logout")
        } catch APIClientError.cancelled {}
        let attempts = await transport.requestCount(forPathSuffix: auth.beginPasskeyLogin)
        XCTAssertEqual(attempts, 0)
    }

    func testGuestCannotUsePasskeySignIn() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(forPathSuffix: auth.startGuestSession, statusCode: 200,
            json: #"{"tokens":{"accessToken":"guest","refreshToken":"guest-r"},"user":{"id":"usr_guest","accountType":"guest","tier":"free","status":"active"}}"#)
        let guest = try await api.startGuestSession(deviceName: "phone")
        let model = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys, sessionCoordinator: api.sessionCoordinator))
        await model.bootstrap()
        do {
            try await model.authenticateWithPasskey(using: Authenticator())
            XCTFail("Guest started a passkey login")
        } catch APIClientError.cancelled {}
        let attempts = await transport.requestCount(forPathSuffix: auth.beginPasskeyLogin)
        XCTAssertEqual(attempts, 0)
        XCTAssertEqual(try store.load(), guest)
    }

    func testSignInUnlocksBeforeOptionalPasskeyEnrollment() async throws {
        await configure()
        let api = client()
        let pending = try await signIn(api)
        XCTAssertFalse(pending.hasPasskey)
        XCTAssertTrue(pending.ready)
        XCTAssertEqual(pending.tier, .elite)
        let model = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
                                                sessionCoordinator: api.sessionCoordinator))
        await model.bootstrap()
        XCTAssertEqual(model.credentialGateState, .unlocked)
        XCTAssertEqual(model.activeAccountContext?.identityID, "broker")
        XCTAssertTrue(model.requireBrokerAccount())
        let key = try XCTUnwrap(keys.loadSigningKey()).keyID
        do {
            _ = try await model.services.account.registerPasskey(using: Authenticator(cancelled: true))
            XCTFail("cancelled")
        } catch is CancellationError {}
        XCTAssertEqual(try store.load(), pending)
        XCTAssertEqual(model.credentialGateState, .unlocked)
        let enrolled = try await model.services.account.registerPasskey(using: Authenticator())
        await model.applyRefreshedSession(enrolled)
        XCTAssertTrue(model.vicuSession?.hasPasskey == true)
        XCTAssertEqual(model.credentialGateState, .unlocked)
        XCTAssertEqual(model.activeAccountContext?.identityID, "broker")
        XCTAssertEqual(try keys.loadSigningKey()?.keyID, key)
        XCTAssertEqual(try store.load()?.refreshToken, "next")
        let requests = await transport.requests(forPathSuffix: APIPaths.VicuServer.Auth.finishPasskeyRegistration)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer initial")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertNil(payload["devicePublicKey"])
        XCTAssertNil(payload["passkeyName"])
        let encoded = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(payload["credentialJson"])))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["rawId"] as? String, "-_8")
        XCTAssertEqual((object["response"] as? [String: String])?["clientDataJSON"], "AQI")
        let logoutCount = await transport.requestCount(forPathSuffix: APIPaths.VicuServer.Auth.logout)
        XCTAssertEqual(logoutCount, 0)
    }

    func testPasskeyLoginValidatesDomainAndBindsNewDeviceKey() async throws {
        let api = client()
        await configure(rp: "invalid.example")
        do {
            _ = try await api.loginWithPasskey(using: Authenticator(), deviceName: "phone")
            XCTFail("wrong relying party")
        } catch {}
        XCTAssertNil(try keys.loadSigningKey())
        await configure()
        let signedIn = try await api.loginWithPasskey(using: Authenticator(), deviceName: "phone")
        XCTAssertTrue(signedIn.hasPasskey)
        let requests = await transport.requests(forPathSuffix: APIPaths.VicuServer.Auth.finishPasskeyLogin)
        let request = try XCTUnwrap(requests.first)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertEqual(payload["devicePublicKey"], try keys.loadSigningKey()?.publicKeyX963.base64EncodedString())
        XCTAssertEqual(payload["assertionJson"], Data("assertion".utf8).base64EncodedString())
        XCTAssertEqual(try store.load(), signedIn)
    }

    func testRepeatedLoginFailuresPreserveTheOnboardingMessageAndGate() async {
        let api = client()
        let config = MemoryAppConfigurationStore()
        config.setValue(true, for: AppConfigurationKeys.Auth.lastSessionHadPasskey)
        let app = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
                                              sessionCoordinator: api.sessionCoordinator, configurationStore: config))
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(forPathSuffix: auth.getAuthProviders, statusCode: 200, json: #"{"passkeyEnabled":true}"#)
        await app.refreshAuthProviders()
        await app.bootstrap()
        XCTAssertTrue(app.canOfferPasskeyLogin)
        for path in [auth.startGuestSession, auth.beginPasskeyLogin] {
            await transport.setResponse(forPathSuffix: path, statusCode: 404, json: "")
        }
        for message in [nil, "Session expired"] {
            app.credentialMessage = message
            for _ in 0..<3 {
                do {
                    try await app.startGuestSession()
                    XCTFail("Guest endpoint should fail")
                } catch {
                    XCTAssertFalse(error.isRequestCancellation)
                }
                XCTAssertFalse(app.isStartingGuestSession)
                XCTAssertEqual(app.credentialMessage, message)
                do {
                    try await app.authenticateWithPasskey(using: Authenticator())
                    XCTFail("Passkey endpoint should fail")
                } catch {
                    XCTAssertFalse(error.isRequestCancellation)
                }
                XCTAssertFalse(app.isOAuthAuthorizing)
                XCTAssertEqual(app.credentialMessage, message)
                XCTAssertEqual(app.credentialGateState, .requiresCredentials)
            }
        }
    }

    func testUsernameReplacesBrokerLabelAndSurvivesPartialRefresh() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        let named = user.replacingOccurrences(of: #""tier""#, with: #""displayName":"Alpaca live ••8806","username":"V-00123456","tier""#)
        await transport.setResponse(forPathSuffix: auth.verifyEmailCode, statusCode: 200,
            json: #"{"tokens":{"accessToken":"initial","refreshToken":"original"},"user":\#(named)}"#)
        let session = try await signIn(api)
        XCTAssertEqual(session.userID, "usr_broker")
        XCTAssertEqual(session.accountTitle, "V-00123456")
        XCTAssertEqual(session.accountSummary, session.accountTitle)
        await transport.setResponse(forPathSuffix: auth.getMe, statusCode: 200, json: #"{"user":\#(user)}"#)
        let refreshed = try await api.fetchCurrentUser()
        XCTAssertEqual(refreshed.accountTitle, session.accountTitle)
        XCTAssertEqual(try store.load()?.profile.username, session.accountTitle)
    }

    func testLegacySessionGetsUsernameFromProfileRefresh() async throws {
        let api = client()
        await configure()
        let session = try await signIn(api)
        let saved = try JSONEncoder().encode(session)
        let restored = try JSONDecoder().decode(VicuSession.self, from: saved)
        XCTAssertEqual(restored.accountTitle, "Vicu")
        XCTAssertEqual(restored.accountSummary, "Vicu")
        let named = user.replacingOccurrences(of: #""tier""#, with: #""username":"V-98765432","tier""#)
        await transport.setResponse(forPathSuffix: APIPaths.VicuServer.Auth.getMe, statusCode: 200, json: #"{"user":\#(named)}"#)
        let refreshed = try await api.fetchCurrentUser()
        XCTAssertEqual(refreshed.accountTitle, "V-98765432")
        XCTAssertEqual(refreshed.userID, restored.userID)
    }

    func testLegacyFlagAloneDoesNotUnlockBroker() throws {
        let legacy = user.replacingOccurrences(of: "\"tier\"", with: "\"hasPasskey\":true,\"tier\"")
        let decoded = try JSONDecoder().decode(VicuUserDTO.self, from: Data(legacy.utf8))
        XCTAssertFalse(decoded.hasPasskey)
    }

    func testZeroBrokerRegisteredGatesAndFirstBrokerAutoSelection() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        let config = MemoryAppConfigurationStore()
        await transport.setResponse(forPathSuffix: auth.startGuestSession, statusCode: 200,
            json: #"{"tokens":{"accessToken":"guest","refreshToken":"guest-r"},"user":{"id":"usr_guest","accountType":"guest","tier":"free","status":"active"}}"#)
        _ = try await api.startGuestSession(deviceName: "phone")
        let app = AppModel(services: .testing(
            vicuAuth: api,
            vicuTrading: PortfolioHistoryTradingSpy(),
            vicuSessionStore: store,
            deviceKeyStore: keys,
            sessionCoordinator: api.sessionCoordinator,
            configurationStore: config
        ))
        await app.bootstrap()
        XCTAssertFalse(app.requireRegisteredAccount())
        XCTAssertEqual(app.accessSheet, .signIn)
        app.accessSheet = nil

        let zeroBroker = VicuSession(
            accessToken: "reg-at",
            accessExpiresAt: .now.addingTimeInterval(600),
            refreshToken: "reg-rt",
            refreshExpiresAt: .now.addingTimeInterval(86_400),
            userID: "usr_reg_zero",
            displayName: "Zero Broker",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )
        try store.save(zeroBroker)
        await app.applyAuthenticatedSession(zeroBroker, environment: .paper, previousSession: app.vicuSession)
        XCTAssertTrue(app.requireRegisteredAccount())
        XCTAssertNil(app.accessSheet)
        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertTrue(app.showsBrokerManager)

        config.setValue("", for: zeroBroker.selectionKey)
        XCTAssertNil(AccountContextResolver.resolve(
            environment: .paper,
            session: zeroBroker,
            selectedID: config.optionalValue(for: zeroBroker.selectionKey)
        ).context)

        config.removeValue(for: zeroBroker.selectionKey)
        let firstBroker = VicuLinkedIdentity(
            id: "brk_first_paper",
            provider: "alpaca",
            subject: "PA1234",
            env: "paper",
            label: "Alpaca paper ••1234",
            createdAt: .now,
            lastLoginAt: .now,
            oauthConnected: true
        )
        let emailOnly = VicuLinkedIdentity(
            id: "id_email_1",
            provider: "email",
            subject: "zero@example.com",
            env: "",
            label: "zero@example.com",
            createdAt: .now,
            lastLoginAt: .now,
            oauthConnected: false
        )
        var linkedSession = zeroBroker
        linkedSession.profile.email = "zero@example.com"
        linkedSession.profile.emailVerified = true
        linkedSession.identities = [firstBroker, emailOnly]
        XCTAssertFalse(linkedSession.canUnlinkLoginIdentity(emailOnly, availableProviders: []))
        XCTAssertTrue(linkedSession.canSignInWithoutPasskey(availableProviders: []))
        linkedSession.identities = [firstBroker]
        XCTAssertFalse(linkedSession.canSignInWithoutPasskey(availableProviders: [.apple]))
        linkedSession.identities = [emailOnly]
        linkedSession.hasPasskey = true
        XCTAssertFalse(linkedSession.canUnlinkLoginIdentity(emailOnly, availableProviders: [.apple]))
        let appleIdentity = VicuLinkedIdentity(
            id: "id_apple_1",
            provider: "apple",
            subject: "apple_sub_1",
            env: "",
            label: "Apple",
            createdAt: .now,
            lastLoginAt: .now,
            oauthConnected: false
        )
        linkedSession.identities.append(appleIdentity)
        XCTAssertFalse(linkedSession.canUnlinkLoginIdentity(emailOnly, availableProviders: [.google]))
        XCTAssertTrue(linkedSession.canUnlinkLoginIdentity(emailOnly, availableProviders: [.apple]))
        XCTAssertTrue(linkedSession.canUnlinkLoginIdentity(appleIdentity, availableProviders: []))
        XCTAssertFalse(linkedSession.canUnlinkLoginIdentity(appleIdentity, availableProviders: [], emailEnabled: false))
        XCTAssertTrue(linkedSession.canSignInWithoutPasskey(availableProviders: []))
        XCTAssertFalse(linkedSession.canSignInWithoutPasskey(availableProviders: [], emailEnabled: false))
        linkedSession.hasPasskey = zeroBroker.hasPasskey
        linkedSession.identities.insert(firstBroker, at: 0)

        try store.save(linkedSession)
        await app.applyRefreshedSession(linkedSession)
        for _ in 0..<40 where !app.canUseAlpacaAPI {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(app.activeAccountContext?.identityID, "brk_first_paper")
        XCTAssertEqual(app.environment, .paper)
        XCTAssertTrue(app.canUseAlpacaAPI)
    }

    func testLoginProvidersRequireConfirmedConfigurationAndRefreshAfterFailure() async throws {
        let api = client()
        let services = AppServices.testing(
            vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
            sessionCoordinator: api.sessionCoordinator, configurationStore: MemoryAppConfigurationStore()
        )
        let app = AppModel(services: services)
        let path = APIPaths.VicuServer.Auth.getAuthProviders
        XCTAssertTrue(SignInProvider.available(for: app.authProviders).isEmpty)
        await transport.setResponse(forPathSuffix: path, statusCode: 404, json: "{}")
        await app.refreshAuthProviders()
        XCTAssertEqual(app.authProviders, .unavailable)
        await transport.setResponse(forPathSuffix: path, statusCode: 200, json: #"{"googleEnabled":true,"emailEnabled":false}"#)
        await app.refreshAuthProviders()
        XCTAssertEqual(SignInProvider.available(for: app.authProviders), [.google])
        XCTAssertFalse(app.authProviders.emailEnabled)
        let resumed = AppModel(services: services)
        XCTAssertEqual(resumed.authProviders, app.authProviders)
        await transport.setResponse(forPathSuffix: path, statusCode: 200, json: "{}")
        await resumed.refreshAuthProviders()
        XCTAssertEqual(AppModel(services: services).authProviders, .unavailable)
        XCTAssertTrue(AppModel(services: services).authProviders.emailEnabled)
    }

    func testPasskeyRegistrationCancellationOnSessionRotationAndLocalizedErrors() async throws {
        await configure()
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(
            forPathSuffix: auth.verifyEmailCode,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"initial","refreshToken":"original"},"user":\#(user)}"#
        )
        _ = try await signIn(api)

        let rotatingAuthenticator = SessionRotatingAuthenticator(coordinator: api.sessionCoordinator)
        do {
            _ = try await api.registerPasskey(using: rotatingAuthenticator)
            XCTFail("Expected cancellation when session rotated mid-registration")
        } catch let error as APIClientError {
            XCTAssertEqual(error, .cancelled)
            XCTAssertTrue(error.isRequestCancellation)
        }

        let zhLocale = Locale(identifier: "zh-Hans")
        let duplicate = PasskeyRegistrationError(
            step: .finish,
            underlying: VicuServerError.connectError(statusCode: 409, code: "already_exists", message: "passkey is already registered", reason: nil, metadata: [:])
        )
        XCTAssertEqual(duplicate.message(locale: zhLocale), L10n.string("acct.keyExists", locale: zhLocale))

        let expired = PasskeyRegistrationError(
            step: .finish,
            underlying: VicuServerError.connectError(statusCode: 400, code: "failed_precondition", message: "passkey challenge expired or already used", reason: nil, metadata: [:])
        )
        XCTAssertEqual(expired.message(locale: zhLocale), "\(L10n.string("acct.keyFailed", locale: zhLocale)) (finish-failed_precondition)")
    }

    func testEmailChallengeRecoveryAndCooldownUseServerClock() async throws {
        let api = client()
        let services = AppServices.testing(
            vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
            sessionCoordinator: api.sessionCoordinator, configurationStore: MemoryAppConfigurationStore()
        )
        let clock = api.sessionCoordinator.signer.clock
        clock.correctClock(serverUnixSeconds: Int64(Date().timeIntervalSince1970) - 3600)
        let challenge = try await requestCode(api, owner: nil)
        let app = AppModel(services: services)
        app.emailChallenge = challenge
        let restored = AppModel(services: services)
        XCTAssertEqual(restored.currentEmailChallenge?.id, challenge.id)
        XCTAssertGreaterThan(challenge.resendSeconds(at: clock.serverNow()), 50)
        XCTAssertEqual(challenge.resendSeconds(at: challenge.resendAfter), 0)
        XCTAssertFalse(challenge.isValid(for: "other", at: clock.serverNow()))
        XCTAssertFalse(challenge.isValid(for: nil, at: challenge.expiresAt))
        clock.reset()
        XCTAssertNil(restored.currentEmailChallenge)
    }

    func testEmailUniversalLinkTrailingSlashNonceAndTamperedRecovery() async throws {
        let api = client()
        let services = AppServices.testing(
            vicuAuth: api,
            vicuSessionStore: store,
            deviceKeyStore: keys,
            sessionCoordinator: api.sessionCoordinator
        )
        let challenge = try await requestCode(api, owner: nil)
        let app = AppModel(services: services)
        app.emailChallenge = challenge
        let token = String(repeating: "b", count: 43)
        let trailingSlashURL = try XCTUnwrap(URL(string: "https://VICU.TRADING/auth/email/#\(challenge.id).\(token)"))
        let parsed = try XCTUnwrap(EmailSignInLink(trailingSlashURL))
        XCTAssertEqual(parsed.challengeID, challenge.id)
        XCTAssertEqual(parsed.token, token)

        XCTAssertTrue(app.handleDeepLink(trailingSlashURL))
        let firstNonce = app.pendingEmailLinkNonce
        XCTAssertEqual(app.pendingEmailLink, parsed)
        XCTAssertFalse(app.showInvalidEmailLink)

        XCTAssertTrue(app.handleDeepLink(trailingSlashURL))
        XCTAssertNotEqual(app.pendingEmailLinkNonce, firstNonce)

        app.showsBrokerManager = true
        let tampered = try XCTUnwrap(URL(string: "https://vicu.trading/auth/email?trk=1#\(challenge.id).\(token)"))
        XCTAssertTrue(app.handleDeepLink(tampered))
        XCTAssertFalse(app.showsBrokerManager)
        XCTAssertTrue(app.showInvalidEmailLink)
        XCTAssertNil(app.pendingEmailLink)
        XCTAssertEqual(app.currentEmailChallenge?.id, challenge.id)
    }

    func testLogoutAndDeleteAccountPurgeScopedCachesAndPasskeyFlag() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(forPathSuffix: auth.logout, statusCode: 200, json: "{}")
        await transport.setResponse(forPathSuffix: auth.deleteAccount, statusCode: 200, json: "{}")

        let config = MemoryAppConfigurationStore()
        let cache = MemoryPageCacheStore()
        let app = AppModel(services: .testing(
            vicuAuth: api,
            vicuSessionStore: store,
            deviceKeyStore: keys,
            sessionCoordinator: api.sessionCoordinator,
            configurationStore: config,
            pageCache: cache
        ))

        let broker = VicuLinkedIdentity(
            id: "brk_cache_1",
            provider: "alpaca",
            subject: "PA9999",
            env: "paper",
            label: "Alpaca paper ••9999",
            createdAt: .now,
            lastLoginAt: .now,
            oauthConnected: true
        )
        let session = VicuSession(
            accessToken: "at-1",
            accessExpiresAt: .now.addingTimeInterval(600),
            refreshToken: "rt-1",
            refreshExpiresAt: .now.addingTimeInterval(86_400),
            userID: "usr_cache_owner",
            displayName: "Cache Owner",
            accountType: .registered,
            hasPasskey: true,
            identities: [broker]
        )
        let pendingKey = try keys.generatePendingKey()
        try pendingKey.commit()
        try store.save(session)
        await app.applyAuthenticatedSession(session, environment: .paper, previousSession: nil)
        XCTAssertTrue(config.value(for: AppConfigurationKeys.Auth.lastSessionHadPasskey))

        let marketScope = MarketContext(userID: session.userID, isGuest: false).cacheScopeID
        let guestUpgradedScope = MarketContext(userID: session.userID, isGuest: true).cacheScopeID
        let brokerScope = try XCTUnwrap(app.activeAccountContext?.cacheScopeID)
        let policy = PageCachePolicy(
            freshTimeToLive: 60,
            maximumAge: 60,
            schemaVersion: PageCachePolicy.expectedSchemaVersion(for: .watchlists)
        )
        let marketKey = PageCacheKey(scope: marketScope, namespace: .watchlists, key: "fav")
        let guestUpgradedKey = PageCacheKey(scope: guestUpgradedScope, namespace: .watchlists, key: "guest_fav")
        let brokerKey = PageCacheKey(scope: brokerScope, namespace: .watchlists, key: "pos")
        cache.setValue("m", for: marketKey, policy: policy)
        cache.setValue("g", for: guestUpgradedKey, policy: policy)
        cache.setValue("b", for: brokerKey, policy: policy)
        try await app.toggleFavoriteMarketSymbol("NVDA")

        await app.logoutVicuSession()
        XCTAssertNil(cache.value(String.self, for: marketKey, allowStale: true))
        XCTAssertNil(cache.value(String.self, for: guestUpgradedKey, allowStale: true))
        XCTAssertNil(cache.value(String.self, for: brokerKey, allowStale: true))
        XCTAssertTrue(config.value(for: AppConfigurationKeys.Auth.lastSessionHadPasskey))
        app.authProviders = .unavailable
        XCTAssertFalse(app.canOfferPasskeyLogin)
        app.authProviders = passkeyProviders
        XCTAssertTrue(app.canOfferPasskeyLogin)
        XCTAssertEqual(config.value(for: session.personalSymbolsKey), ["NVDA"])

        let pendingKey2 = try keys.generatePendingKey()
        try pendingKey2.commit()
        try store.save(session)
        await app.applyAuthenticatedSession(session, environment: .paper, previousSession: nil)
        cache.setValue("m2", for: marketKey, policy: policy)
        cache.setValue("g2", for: guestUpgradedKey, policy: policy)
        cache.setValue("b2", for: brokerKey, policy: policy)
        app.purgeBrokerConnectionCaches(ownerID: session.userID, identity: broker, removeLocalWatchlists: true)
        XCTAssertNil(cache.value(String.self, for: brokerKey, allowStale: true))

        var unlinkedSession = session
        unlinkedSession.identities = []
        try store.save(unlinkedSession)
        await app.applyRefreshedSession(unlinkedSession)

        try await app.deleteVicuAccount()
        XCTAssertNil(cache.value(String.self, for: marketKey, allowStale: true))
        XCTAssertNil(cache.value(String.self, for: guestUpgradedKey, allowStale: true))
        XCTAssertEqual(config.value(for: session.personalSymbolsKey), [])
        XCTAssertFalse(config.value(for: AppConfigurationKeys.Auth.lastSessionHadPasskey))
        XCTAssertFalse(app.canOfferPasskeyLogin)
    }

    func testNotificationRouteIsolationAndTierUpgradeRestrictionNotice() async throws {
        let coordinator = VicuSessionCoordinator(
            sessionStore: store,
            signer: VicuRequestSigner(keyStore: keys),
            transport: OfflineTestTransport(),
            baseURL: APIPaths.VicuServer.defaultBaseURL
        )
        let config = MemoryAppConfigurationStore()
        let app = AppModel(services: .testing(
            vicuSessionStore: store,
            deviceKeyStore: keys,
            sessionCoordinator: coordinator,
            configurationStore: config
        ))
        let pendingKey = try keys.generatePendingKey()
        try pendingKey.commit()
        let now = Date()
        let brokerA = VicuLinkedIdentity(
            id: "brk_a",
            provider: "alpaca",
            subject: "PA0001",
            env: "paper",
            label: "Alpaca paper ••0001",
            createdAt: now,
            lastLoginAt: now,
            oauthConnected: true
        )
        let brokerB = VicuLinkedIdentity(
            id: "brk_b",
            provider: "longbridge",
            subject: "LB0002",
            env: "live",
            label: "Longbridge ••0002",
            createdAt: now.addingTimeInterval(-60),
            lastLoginAt: now.addingTimeInterval(-60),
            oauthConnected: true
        )
        let session = VicuSession(
            accessToken: "at-multi",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt-multi",
            refreshExpiresAt: now.addingTimeInterval(86_400),
            userID: "usr_multi",
            displayName: "Multi Broker",
            accountType: .registered,
            hasPasskey: true,
            identities: [brokerA, brokerB]
        )
        config.setValue("brk_a", for: session.selectionKey)
        try await coordinator.saveSession(session)
        await app.applyAuthenticatedSession(session, environment: .paper, previousSession: nil)
        XCTAssertEqual(app.activeAccountContext?.identityID, "brk_a")

        app.handleNotificationRoute(.orderDetail(orderID: "ord_foreign", symbol: "AAPL", identityID: "brk_foreign"))
        XCTAssertNil(app.pendingOrderDetailRequest)
        XCTAssertFalse(app.showsBrokerManager)

        app.handleNotificationRoute(.orderDetail(orderID: "ord_secondary", symbol: "AAPL", identityID: "brk_b"))
        XCTAssertNil(app.pendingOrderDetailRequest)
        XCTAssertTrue(app.showsBrokerManager)
        app.showsBrokerManager = false

        app.handleNotificationRoute(.orderDetail(orderID: "ord_active", symbol: "AAPL", identityID: "brk_a"))
        XCTAssertEqual(app.pendingOrderDetailRequest?.orderID, "ord_active")

        let detailStore = AssetDetailStore(symbol: "AAPL")
        detailStore.handleAccountContextChanged(service: app)
        XCTAssertNil(detailStore.position)
        XCTAssertEqual(detailStore.chartTradeMarkers, .empty)

        let gen = await coordinator.currentGeneration()
        await coordinator.handleAccountRequirement(
            .connectError(
                statusCode: 403,
                code: "permission_denied",
                message: "pro required",
                reason: "TIER_UPGRADE_REQUIRED",
                metadata: ["required_tier": "pro"]
            ),
            generation: gen
        )
        for _ in 0..<20 where app.accountNotice == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let expectedTier = VicuMembershipTier.pro.displayTitle(locale: app.appLanguage.locale)
        XCTAssertEqual(app.accountNotice?.contains(expectedTier), true)
    }

    func testLogoutEndsLocallyWhileTheServerIsUnreachableAndStillRevokesTheSession() async throws {
        let gate = GatedLogoutTransport(base: transport)
        let signer = VicuRequestSigner(keyStore: keys)
        let coordinator = VicuSessionCoordinator(sessionStore: store, signer: signer, transport: gate)
        let api = VicuAuthClient(
            connect: VicuConnectTransport(transport: gate, signer: signer, sessionCoordinator: coordinator),
            keyStore: keys, sessionCoordinator: coordinator
        )
        try keys.generatePendingKey().commit()
        try store.save(registeredSession(hasPasskey: true))
        let app = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
                                              sessionCoordinator: coordinator))
        let finished = expectation(description: "signed out")
        Task {
            await app.logoutVicuSession()
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertNil(app.vicuSession)
        XCTAssertFalse(app.isSigningOut)
        XCTAssertNil(try store.load())
        XCTAssertNil(try keys.loadSigningKey())
        await gate.open()
        let path = APIPaths.VicuServer.Auth.logout
        for _ in 0..<100 {
            if await transport.requestCount(forPathSuffix: path) > 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let requests = await transport.requests(forPathSuffix: path)
        let body = try XCTUnwrap(requests.first?.httpBody)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: body), ["refreshToken": "refresh"])
    }

    func testGuestSessionLostDuringSignInIsReplacedWhenTheAttemptEnds() async throws {
        let api = client()
        let auth = APIPaths.VicuServer.Auth.self
        let app = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
                                              sessionCoordinator: api.sessionCoordinator))
        func guest(_ id: String) async {
            await transport.setResponse(forPathSuffix: auth.startGuestSession, statusCode: 200,
                json: #"{"tokens":{"accessToken":"at-\#(id)","refreshToken":"rt-\#(id)"},"user":{"id":"\#(id)","accountType":"guest","tier":"free","status":"active"}}"#)
        }
        await guest("usr_first")
        try await app.startGuestSession()
        await guest("usr_second")
        await transport.setResponse(forPathSuffix: auth.requestEmailCode, statusCode: 401, json: sessionEnded)
        app.isOAuthAuthorizing = true
        do {
            _ = try await api.requestEmailCode(address: "a@example.com", language: "en", continuing: "usr_first")
            XCTFail("the guest session has ended")
        } catch {}
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(app.vicuSession?.userID, "usr_first")
        app.isOAuthAuthorizing = false
        for _ in 0..<100 where app.vicuSession?.userID != "usr_second" {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(app.vicuSession?.userID, "usr_second")
        XCTAssertEqual(try store.load()?.userID, "usr_second")
        let challenge = try await requestCode(api, owner: "usr_second")
        XCTAssertEqual(challenge.owner, "usr_second")
    }

    func testGuestCallingARegisteredMethodIsSentToSignIn() async throws {
        let api = client()
        var guest = registeredSession(hasPasskey: false)
        guest.accountType = .guest
        try keys.generatePendingKey().commit()
        try store.save(guest)
        let coordinator = api.sessionCoordinator
        let app = AppModel(services: .testing(vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys,
                                              sessionCoordinator: coordinator))
        let connect = VicuConnectTransport(transport: transport, signer: coordinator.signer, sessionCoordinator: coordinator)
        let path = APIPaths.VicuServer.Auth.listPasskeys
        await transport.setResponse(forPathSuffix: path, statusCode: 400,
            json: #"{"code":"failed_precondition","message":"sign in","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"ACCOUNT_REGISTRATION_REQUIRED","domain":"vicu.trading"}}]}"#)
        func callRegisteredMethod() async {
            do {
                let _: EmptyAPIResponse = try await connect.postRaw(path: path, bodyData: Data("{}".utf8), auth: .requiredAppSession)
                XCTFail("guests cannot call a registered method")
            } catch {}
        }
        app.isOAuthAuthorizing = true
        await callRegisteredMethod()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(app.accessSheet)
        app.isOAuthAuthorizing = false
        await callRegisteredMethod()
        for _ in 0..<100 where app.accessSheet == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(app.accessSheet, .signIn)
        XCTAssertEqual(app.vicuSession?.userID, guest.userID)
    }

    func testPasskeyLoginOfferFollowsTheLastSession() async throws {
        let config = MemoryAppConfigurationStore()
        config.setValue(passkeyProviders, for: AppConfigurationKeys.Auth.authProviders)
        let services = AppServices.testing(vicuSessionStore: store, deviceKeyStore: keys, configurationStore: config)
        try store.save(registeredSession(hasPasskey: true))
        let app = AppModel(services: services)
        XCTAssertFalse(app.canOfferPasskeyLogin, "already signed in")
        try store.clear()
        await app.handleServerSessionInvalidated()
        XCTAssertNil(app.vicuSession)
        XCTAssertTrue(app.canOfferPasskeyLogin, "a revoked account can sign in again with its passkey")
        XCTAssertTrue(AppModel(services: services).canOfferPasskeyLogin)

        app.vicuSession = registeredSession(hasPasskey: false)
        XCTAssertFalse(app.canOfferPasskeyLogin)
        await app.logoutVicuSession()
        XCTAssertFalse(app.canOfferPasskeyLogin, "the last account never enrolled")

        var upgraded = registeredSession(hasPasskey: false)
        upgraded.accountType = .guest
        app.vicuSession = upgraded
        upgraded.accountType = .registered
        upgraded.hasPasskey = true
        await app.applyRefreshedSession(upgraded)
        await app.logoutVicuSession()
        XCTAssertTrue(app.canOfferPasskeyLogin)
        XCTAssertTrue(AppModel(services: services).canOfferPasskeyLogin)
    }

    func testStoredIdentityIsSeparatedByServer() {
        let scoped = APIPaths.VicuServer.endpointScoped
        XCTAssertEqual(scoped("session", "api.vicu.trading"), "session.api.vicu.trading")
        XCTAssertEqual(scoped("session", "localhost:8090"), "session.localhost:8090")
        XCTAssertNotEqual(scoped("session", "localhost:8090"), scoped("session", "staging.example.com"))
    }

    func testUnreadableStoredSessionIsReportedOnce() async {
        let unreadable = UnreadableSessionStore()
        let first = AppModel(services: .testing(vicuSessionStore: unreadable))
        await first.bootstrap()
        XCTAssertEqual(first.credentialGateState, .requiresCredentials)
        XCTAssertNotNil(first.credentialMessage)
        let relaunched = AppModel(services: .testing(vicuSessionStore: unreadable))
        await relaunched.bootstrap()
        XCTAssertEqual(relaunched.credentialGateState, .requiresCredentials)
        XCTAssertNil(relaunched.credentialMessage)
    }

    func testOrderResultsStayWithTheAccountThatRequestedThem() async throws {
        let order = try JSONDecoder().decode(AlpacaOrder.self, from: Data(#"{"id":"ord_a","symbol":"AAPL"}"#.utf8))
        let notifier = RecordingNotifier()
        let portfolio = ClosingPortfolioService(order: order)
        let app = AppModel(services: .testing(vicuSessionStore: store, deviceKeyStore: keys, portfolio: portfolio,
                                              trade: FixedTradeService(order: order), appNotifier: notifier))
        var session = registeredSession(hasPasskey: true)
        session.identities = [VicuLinkedIdentity(id: "brk_a", provider: "alpaca", subject: "PA1", env: "paper", label: "",
                                                 createdAt: .now, lastLoginAt: .now, oauthConnected: true)]
        app.environment = .paper
        app.vicuSession = session
        app.recomputeActiveAccountContext()
        XCTAssertNotNil(app.activeAccountContext)
        let result = await app.submit(OrderDraft(), clientOrderID: nil, confirmedEnvironment: .paper)
        guard case .success = result else { return XCTFail("order was not submitted") }
        for _ in 0..<100 where notifier.identityIDs.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(notifier.identityIDs, ["brk_a"])

        func holding(side: String = "long", nonstandard: Bool? = nil, repeatIndex: Int? = nil) -> Holding {
            Holding(
                assetID: nil, symbol: "AAPL", exchange: nil, assetClass: "us_equity", assetMarginable: nil,
                quantity: "1", quantityAvailable: "1", averageEntryPrice: "100", side: side, marketValue: "100",
                costBasis: "100", unrealizedPL: "0", unrealizedPLPC: "0", unrealizedIntradayPL: "0",
                unrealizedIntradayPLPC: "0", currentPrice: "100", lastDayPrice: "100", changeToday: "0", currency: "USD",
                nonstandard: nonstandard, repeatIndex: repeatIndex
            )
        }
        for untradable in [holding(side: Holding.unknownSide), holding(nonstandard: true), holding(repeatIndex: 2)] {
            do {
                _ = try await app.closePosition(untradable, clientOrderID: "vicu-refused")
                XCTFail("a position that cannot be closed by its symbol was closed")
            } catch {}
        }
        XCTAssertTrue(portfolio.closeIDs.isEmpty)
        portfolio.onClose = { await app.logoutVicuSession() }
        _ = try await app.closePosition(holding(), clientOrderID: "vicu-close")
        XCTAssertEqual(portfolio.closeIDs, ["vicu-close"])
        XCTAssertNil(app.vicuSession)
        XCTAssertTrue(app.portfolio.orders.isEmpty)
    }

    func testResponsesFromThePreviousAccountAreDiscardedAfterSwitching() async throws {
        let order = try JSONDecoder().decode(AlpacaOrder.self, from: Data(#"{"id":"ord_a","symbol":"AAPL"}"#.utf8))
        let portfolio = ClosingPortfolioService(order: order)
        let switching = SwitchingAccountServices(order: order)
        let app = AppModel(services: .testing(vicuSessionStore: store, deviceKeyStore: keys, home: switching,
                                              portfolio: portfolio, orders: switching))
        let session = twoAccountSession()
        func select(_ id: String) {
            app.services.configurationStore.setValue(id, for: session.selectionKey)
            app.recomputeActiveAccountContext()
        }
        app.environment = .paper
        app.vicuSession = session
        select("brk_a")
        XCTAssertEqual(app.activeAccountContext?.identityID, "brk_a")

        switching.onFetch = { select("brk_b") }
        do {
            _ = try await app.fetchAccountDetails()
            XCTFail("the account changed")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(app.portfolio.account)

        select("brk_a")
        do {
            _ = try await app.fetchOrderDetail(orderID: "ord_a")
            XCTFail("the account changed")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(app.portfolio.orders.isEmpty)

        switching.onFetch = {}
        portfolio.onFetchPortfolio = {
            guard app.activeAccountContext?.identityID == "brk_a" else { return }
            select("brk_b")
            app.portfolio.prepareForRefresh()
        }
        select("brk_a")
        await app.refresh()
        XCTAssertEqual(app.activeAccountContext?.identityID, "brk_b")
        XCTAssertTrue(app.portfolio.isRefreshing, "the new account is still loading")
        select("brk_a")
        try? await app.refreshPositions()
        XCTAssertTrue(app.portfolio.isRefreshing, "the new account is still loading")
        await app.refresh()
        XCTAssertFalse(app.portfolio.isRefreshing)
        await app.logoutVicuSession()
    }

    func testFailedAccountCheckEndsTheLoadingState() async throws {
        let order = try JSONDecoder().decode(AlpacaOrder.self, from: Data(#"{"id":"ord_a","symbol":"AAPL"}"#.utf8))
        let app = AppModel(services: .testing(vicuSessionStore: store, deviceKeyStore: keys,
                                              portfolio: ClosingPortfolioService(order: order)))
        let session = twoAccountSession()
        try store.save(session)
        app.services.configurationStore.setValue("brk_a", for: session.selectionKey)
        await app.applyAuthenticatedSession(session, environment: .paper, previousSession: nil)
        XCTAssertEqual(app.activeAccountContext?.identityID, "brk_a")
        for _ in 0..<100 where app.credentialsStatus.isTesting {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(app.portfolio.isRefreshing)
        XCTAssertFalse(app.portfolio.isLoadingHistory)
        await app.logoutVicuSession()
    }

    func testOrderLinksOpenedDuringLaunchWaitForTheAccount() async throws {
        let session = twoAccountSession()
        try store.save(session)
        func launch() -> AppModel {
            let config = MemoryAppConfigurationStore()
            config.setValue(TradeEnvironment.paper, for: AppConfigurationKeys.App.tradeEnvironment)
            config.setValue("brk_a", for: session.selectionKey)
            return AppModel(services: .testing(vicuSessionStore: store, deviceKeyStore: keys, configurationStore: config))
        }
        func finishLaunch(_ app: AppModel) {
            app.recomputeActiveAccountContext()
            app.isCredentialBootstrapComplete = true
        }
        let notified = launch()
        notified.handleNotificationRoute(.orderDetail(orderID: "ord_1", symbol: "AAPL", identityID: "brk_a"))
        XCTAssertFalse(notified.showsBrokerManager)
        XCTAssertNil(notified.pendingOrderDetailRequest)
        finishLaunch(notified)
        XCTAssertEqual(notified.pendingOrderDetailRequest?.orderID, "ord_1")
        XCTAssertFalse(notified.showsBrokerManager)

        let foreign = launch()
        foreign.handleNotificationRoute(.orderDetail(orderID: "ord_1", symbol: "AAPL", identityID: "brk_foreign"))
        finishLaunch(foreign)
        XCTAssertNil(foreign.pendingOrderDetailRequest)

        let linked = launch()
        let url = try XCTUnwrap(VicuDeepLink.order(orderID: "ord_2", symbol: "AAPL", armsCancellation: false))
        XCTAssertTrue(linked.handleDeepLink(url))
        XCTAssertFalse(linked.showsBrokerManager)
        finishLaunch(linked)
        XCTAssertEqual(linked.pendingOrderDetailRequest?.orderID, "ord_2")

        let signedOut = launch()
        signedOut.handleNotificationRoute(.orderDetail(orderID: "ord_1", symbol: "AAPL", identityID: "brk_a"))
        await signedOut.logoutVicuSession()
        XCTAssertNil(signedOut.pendingLaunchRoute)
    }

    func testGuestLogoutRemovesLocalDataThatCanNoLongerBeReached() async throws {
        let config = MemoryAppConfigurationStore()
        let app = AppModel(services: .testing(vicuSessionStore: store, deviceKeyStore: keys, configurationStore: config))
        var guest = registeredSession(hasPasskey: false)
        guest.accountType = .guest
        app.vicuSession = guest
        app.recomputeActiveAccountContext()
        try await app.toggleFavoriteMarketSymbol("NVDA")
        app.recordRecentSearchSymbol("TSLA")
        let searches = AppConfigurationKeys.Search.recentSymbols(context: MarketContext(userID: guest.userID, isGuest: true))
        XCTAssertEqual(config.value(for: guest.personalSymbolsKey), ["NVDA"])
        XCTAssertEqual(config.value(for: searches), ["TSLA"])
        await app.logoutVicuSession()
        XCTAssertEqual(config.value(for: guest.personalSymbolsKey), [])
        XCTAssertEqual(config.value(for: searches), [])
    }

    func testLiveActivitiesStopWhenTheBrokerAuthorizationExpires() async throws {
        let config = MemoryAppConfigurationStore()
        let scope = AppConfigurationKey<String>(namespace: "liveActivities", name: "activeScopeID", defaultValue: "")
        let app = AppModel(services: .testing(vicuSessionStore: store, deviceKeyStore: keys, configurationStore: config))
        var session = twoAccountSession()
        session.identities.removeLast()
        app.environment = .paper
        app.vicuSession = session
        app.recomputeActiveAccountContext()
        XCTAssertNotNil(app.activeAccountContext)
        config.setValue("scope", for: scope)
        session.identities[0].oauthConnected = false
        app.vicuSession = session
        app.recomputeActiveAccountContext()
        XCTAssertNil(app.activeAccountContext)
        for _ in 0..<100 where !config.value(for: scope).isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(config.value(for: scope), "")
    }

    func testBrokerAccessPromptsAndExpiredSelection() {
        let app = AppModel(services: .testing())
        var session = registeredSession(hasPasskey: false)
        session.accountType = .guest
        app.vicuSession = session
        XCTAssertEqual(app.brokerAccessPrompt.title, "acct.enter")
        XCTAssertEqual(app.brokerAccessPrompt.detail(guestMessage: "guest"), "guest")

        app.vicuSession = registeredSession(hasPasskey: true)
        XCTAssertEqual(app.brokerAccessPrompt.title, "acct.addBroker")
        XCTAssertEqual(app.brokerAccessPrompt.detail(guestMessage: "guest"), "acct.connectHint")

        session = twoAccountSession()
        app.environment = .paper
        app.vicuSession = session
        app.recomputeActiveAccountContext()
        XCTAssertNil(app.currentBrokerConnection)
        XCTAssertEqual(app.brokerAccessPrompt.title, "acct.chooseAccount")
        XCTAssertEqual(app.brokerAccessPrompt.compactTitle, "acct.chooseAccountShort")
        XCTAssertEqual(app.brokerAccessPrompt.detail(guestMessage: "guest"), "acct.chooseHint")

        app.services.configurationStore.setValue("brk_b", for: session.selectionKey)
        app.recomputeActiveAccountContext()
        XCTAssertEqual(app.activeAccountContext?.identityID, "brk_b")
        session.identities[1].oauthConnected = false
        app.vicuSession = session
        app.recomputeActiveAccountContext()
        XCTAssertNil(app.activeAccountContext)
        XCTAssertEqual(app.currentBrokerConnection?.id, "brk_b")
        XCTAssertEqual(app.brokerAccessPrompt.title, "acct.chooseAccount")
        XCTAssertEqual(app.brokerAccessPrompt.detail(guestMessage: "guest"), "acct.expired")
    }

    func testDisconnectWithoutSelectionDoesNotActivateRemainingLiveAccount() async throws {
        let api = client()
        try keys.generatePendingKey().commit()
        var session = twoAccountSession()
        session.identities[1] = VicuLinkedIdentity(
            id: "brk_b", provider: "alpaca", subject: "LIVE-2", env: "live", label: "",
            createdAt: .now, lastLoginAt: .now, oauthConnected: true
        )
        try store.save(session)
        let app = AppModel(services: .testing(
            vicuAuth: api, vicuSessionStore: store, deviceKeyStore: keys, sessionCoordinator: api.sessionCoordinator
        ))
        app.environment = .paper
        app.vicuSession = session
        app.recomputeActiveAccountContext()
        XCTAssertNil(app.currentBrokerConnection)
        let scope = app.pageCacheScopeID
        let path = APIPaths.VicuServer.Brokerage.unlinkBrokerConnection
        await transport.setResponse(forPathSuffix: path, statusCode: 200, json: #"""
        {"connections":[{"id":"brk_b","publicId":"brk_2","provider":"BROKER_PROVIDER_ALPACA",
        "env":"ACCOUNT_ENV_LIVE","accountId":"LIVE-2","oauthConnected":true}]}
        """#)
        let removed = try await app.disconnectBroker(session.identities[0])
        XCTAssertTrue(removed)
        XCTAssertEqual(app.vicuSession?.connections.map(\.id), ["brk_b"])
        XCTAssertNil(app.activeAccountContext)
        XCTAssertNil(app.currentBrokerConnection)
        XCTAssertEqual(app.pageCacheScopeID, scope)
        XCTAssertEqual(app.environment, .paper)
        XCTAssertEqual(app.services.configurationStore.optionalValue(for: session.selectionKey), "")
        let remaining = try XCTUnwrap(app.vicuSession?.connections.first)
        await transport.setResponse(forPathSuffix: path, statusCode: 200, json: "{}")
        let removedLast = try await app.disconnectBroker(remaining)
        XCTAssertTrue(removedLast)
        XCTAssertNil(app.services.configurationStore.optionalValue(for: session.selectionKey))
    }

    private func twoAccountSession() -> VicuSession {
        var session = registeredSession(hasPasskey: true)
        session.identities = ["brk_a", "brk_b"].map {
            VicuLinkedIdentity(id: $0, provider: "alpaca", subject: "PA-\($0)", env: "paper", label: "",
                               createdAt: .now, lastLoginAt: .now, oauthConnected: true)
        }
        return session
    }

    private let sessionEnded = #"{"code":"unauthenticated","message":"session ended","details":[{"type":"google.rpc.ErrorInfo","debug":{"reason":"SESSION_ENDED","domain":"vicu.trading"}}]}"#

    private func registeredSession(hasPasskey: Bool) -> VicuSession {
        VicuSession(
            accessToken: "access", accessExpiresAt: .now.addingTimeInterval(600), refreshToken: "refresh",
            refreshExpiresAt: .now.addingTimeInterval(86_400), userID: "usr_registered", displayName: "",
            accountType: .registered, hasPasskey: hasPasskey, identities: []
        )
    }
}

private actor GatedLogoutTransport: APITransport {
    private let base: PathRoutedConnectTransport
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(base: PathRoutedConnectTransport) {
        self.base = base
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if !isOpen, request.url?.path.hasSuffix(APIPaths.VicuServer.Auth.logout) == true {
            await withCheckedContinuation { waiters.append($0) }
        }
        return try await base.data(for: request)
    }
}

private final class UnreadableSessionStore: VicuSessionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var isPresent = true

    func load() throws -> VicuSession? {
        if lock.withLock({ isPresent }) { throw KeychainError.invalidData }
        return nil
    }

    func save(_ session: VicuSession) throws {}

    func clear() throws {
        lock.withLock { isPresent = false }
    }
}

private final class RecordingNotifier: AppNotifying, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String?] = []
    var identityIDs: [String?] { lock.withLock { recorded } }

    func prepare(locale: Locale) async {}
    func authorizationStatus() async -> UNAuthorizationStatus { .denied }
    func requestAuthorization() async -> Bool { false }
    func notify(orderSubmitted order: AlpacaOrder, locale: Locale, preferences: AppNotificationPreferences, identityID: String?) async {
        lock.withLock { recorded.append(identityID) }
    }
    func deliver(_ payload: NotificationPayload, locale: Locale) async {}
}

private struct FixedTradeService: TradeServicing {
    let order: AlpacaOrder

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount { throw APIClientError.emptyResponse }
    func fetchOpenPosition(symbolOrAssetID: String, context: ActiveAccountContext) async throws -> Holding? { nil }
    func submitOrder(_ draft: OrderDraft, clientOrderID: String?, context: ActiveAccountContext) async throws -> AlpacaOrder { order }
}

private final class SwitchingAccountServices: HomeServicing, OrdersServicing, @unchecked Sendable {
    let order: AlpacaOrder
    var onFetch: @MainActor () -> Void = {}

    init(order: AlpacaOrder) {
        self.order = order
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount {
        await onFetch()
        return try JSONDecoder().decode(AlpacaAccount.self, from: Data(#"{"id":"acct_a","account_number":"PA-A","status":"ACTIVE"}"#.utf8))
    }
    func fetchAccountActivities(
        pageSize: Int, pageToken: String?, context: ActiveAccountContext
    ) async throws -> AlpacaAccountActivitiesPage { throw APIClientError.emptyResponse }
    func fetchRecentOrders(context: ActiveAccountContext) async throws -> [AlpacaOrder] { throw APIClientError.emptyResponse }
    func fetchSymbolOrders(
        symbol: String, after: Date?, limit: Int, context: ActiveAccountContext
    ) async throws -> [AlpacaOrder] { [] }
    func fetchOrder(id: String, nested: Bool, context: ActiveAccountContext) async throws -> AlpacaOrder {
        await onFetch()
        return order
    }
    func cancelOrder(id: String, context: ActiveAccountContext) async throws {}
    func replaceOrder(
        id: String, request: AlpacaReplaceOrderRequest, context: ActiveAccountContext
    ) async throws -> AlpacaOrder { order }
}

private final class ClosingPortfolioService: PortfolioServicing, @unchecked Sendable {
    let order: AlpacaOrder
    var closeIDs: [String] = []
    var onClose: @MainActor () async -> Void = {}
    var onFetchPortfolio: @MainActor () -> Void = {}

    init(order: AlpacaOrder) {
        self.order = order
    }

    func fetchAccount(context: ActiveAccountContext) async throws -> AlpacaAccount { throw APIClientError.emptyResponse }
    func fetchPortfolio(context: ActiveAccountContext) async throws -> BrokeragePortfolio {
        await onFetchPortfolio()
        throw APIClientError.emptyResponse
    }
    func fetchPositions(context: ActiveAccountContext) async throws -> [Holding] { [] }
    func closeOpenPosition(symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?, context: ActiveAccountContext) async throws -> AlpacaOrder {
        closeIDs.append(clientOrderID)
        await onClose()
        return order
    }
    func fetchPortfolioHistory(
        range: PortfolioHistoryRange, accountCreatedAt: String?, context: ActiveAccountContext
    ) async throws -> [PortfolioHistoryPoint] { [] }
}

@MainActor
final class SignInLayoutTests: XCTestCase {
    func testExpiredAccountAndTradingButtonAtNarrowWidths() throws {
        let app = AppModel(services: .testing())
        let identity = VicuLinkedIdentity(
            id: "expired", provider: "longbridge", subject: "LB1234", env: "live", label: "",
            createdAt: .now, lastLoginAt: .now, oauthConnected: false
        )
        app.vicuSession = VicuSession(
            accessToken: "access", accessExpiresAt: .now, refreshToken: "refresh", refreshExpiresAt: .now,
            userID: "usr_preview", displayName: "", accountType: .registered, hasPasskey: true, identities: [identity]
        )
        app.environment = .live
        app.recomputeActiveAccountContext()
        for language in ["en", "zh-Hans"] {
            for type in [DynamicTypeSize.large, .accessibility5] {
                let button = AssetConnectBrokerButton(usesGlass: false, connectBroker: {})
                    .environment(app)
                    .environment(\.locale, Locale(identifier: language))
                    .dynamicTypeSize(type)
                let renderer = ImageRenderer(content: button)
                renderer.proposedSize = ProposedViewSize(width: 222, height: nil)
                let size = try XCTUnwrap(renderer.uiImage).size
                XCTAssertLessThanOrEqual(size.width, 222)
                if type.isAccessibilitySize {
                    XCTAssertGreaterThan(size.height, 54)
                } else {
                    XCTAssertEqual(size.height, 54)
                }
                let sample = VStack(spacing: 16) {
                    BrokerConnectionRow(identity: identity, isCurrent: true, offersReconnect: true)
                        .environment(app.brokerRuntime)
                    button
                }
                .frame(width: 222)
                .padding()
                .background(Color(.systemBackground))
                .environment(\.locale, Locale(identifier: language))
                .dynamicTypeSize(type)
                let image = try XCTUnwrap(ImageRenderer(content: sample).uiImage)
                let attachment = XCTAttachment(image: image)
                attachment.name = "Broker-\(language)-\(type)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    func testSignOutConfirmationUsesAlertAndPreservesSessionOnDismissal() async throws {
        let scene = try await activeScene()
        let app = AppModel(services: .testing())
        let window = UIWindow(windowScene: scene)
        defer { tearDown(window) }
        for guest in [true, false] {
            let session = VicuSession(
                accessToken: "access", accessExpiresAt: .now, refreshToken: "refresh", refreshExpiresAt: .now,
                userID: guest ? "usr_guest" : "usr_registered", displayName: guest ? "Guest" : "Vicu",
                accountType: guest ? .guest : .registered, hasPasskey: !guest, identities: []
            )
            app.vicuSession = session
            let content = NavigationStack {
                if guest { MoreView(path: .constant([])) } else { AccountProfileView() }
            }
            .modifier(AccountSignOutConfirmation())
            .environment(app)
            .environment(AppToastCenter())
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            let host = UIHostingController(rootView: content)
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await settle(host.view)
            app.isConfirmingSignOut = true
            try await waitUntil("alert") { isPresented(host.presentedViewController) }
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = guest ? "GuestSignOut" : "AccountSignOut"
            attachment.lifetime = .keepAlways
            add(attachment)
            let alert = try XCTUnwrap(host.presentedViewController as? UIAlertController)
            XCTAssertEqual(alert.preferredStyle, .alert)
            XCTAssertEqual(alert.actions.filter { $0.style == .destructive }.count, 1)
            XCTAssertEqual(alert.actions.filter { $0.style == .cancel }.count, 1)
            XCTAssertEqual(alert.message?.contains("游客"), guest)
            app.isConfirmingSignOut = false
            try await waitUntil("alert dismissal") { host.presentedViewController == nil }
            XCTAssertEqual(app.vicuSession, session)
        }
    }

    func testGuestBrokerPreviewOnPortfolioAndOrders() async throws {
        let scene = try await activeScene()
        let app = AppModel(services: .testing())
        app.isCredentialBootstrapComplete = true
        app.vicuSession = VicuSession(
            accessToken: "access", accessExpiresAt: .now, refreshToken: "refresh", refreshExpiresAt: .now,
            userID: "usr_preview", displayName: "Guest", accountType: .guest, hasPasskey: false, identities: []
        )
        let window = UIWindow(windowScene: scene)
        defer { tearDown(window) }
        for orders in [false, true] {
            for dark in [false, true] {
                let view = NavigationStack {
                    if orders { OrdersView() } else { HomeView() }
                }
                .tint(.primary)
                .environment(app)
                .environment(AppToastCenter())
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                let host = UIHostingController(rootView: view)
                window.overrideUserInterfaceStyle = dark ? .dark : .light
                window.rootViewController = host
                window.makeKeyAndVisible()
                try await settle(host.view)
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(image: image)
                attachment.lifetime = .keepAlways
                attachment.name = (orders ? "Orders" : "Portfolio") + (dark ? "Dark" : "Light")
                add(attachment)
                XCTAssertNil(app.activeAccountContext)
                XCTAssertTrue(app.isGuestSession)
            }
        }
        XCTAssertFalse(app.requireBrokerAccount())
        XCTAssertEqual(app.accessSheet, .signIn)
    }

    func testVerificationCooldownShowsReadableWait() {
        XCTAssertEqual(AccountAction.cooldownTitle(nil), "acct.wait")
        XCTAssertEqual(AccountAction.cooldownTitle("45"), "acct.waitSeconds \(45)")
        XCTAssertEqual(AccountAction.cooldownTitle("61"), "acct.waitMinutes \(2)")
        XCTAssertEqual(AccountAction.cooldownTitle("3600"), "acct.waitMinutes \(60)")
    }

    func testSignInAndEmailCodePresentation() async throws {
        XCTAssertEqual(EmailCodeField.digits(" 01 2-34a56"), "012345")
        XCTAssertEqual(EmailCodeField.digits("9０９🟢"), "9")
        let scene = try await activeScene()
        let app = AppModel(services: .testing())
        app.isCredentialBootstrapComplete = true
        var initialHeight: CGFloat?
        for route in [AccountRoute.signIn, .email] {
            if route == .email {
                app.emailChallenge = EmailChallenge(id: UUID().uuidString, address: "demo@example.com", owner: nil,
                                                    resendAfter: .now.addingTimeInterval(45), expiresAt: .now.addingTimeInterval(600))
            }
            let host = UIHostingController(rootView: NavigationStack { HomeView() }
                .environment(app)
                .environment(AppToastCenter())
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                .sheet(isPresented: .constant(true)) {
                    AccountAccess(route: route).environment(app).environment(AppToastCenter())
                        .environment(\.locale, Locale(identifier: "zh-Hans"))
                })
            let window = UIWindow(windowScene: scene)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { tearDown(window) }
            try await waitUntil("\(route.rawValue) sheet") { isPresented(host.presentedViewController) }
            let sheet = try XCTUnwrap(host.presentedViewController)
            try await settle(sheet.view)
            func capture(_ name: String) {
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(image: image)
                attachment.lifetime = .keepAlways
                attachment.name = name
                add(attachment)
            }
            if let initialHeight {
                sheet.view.endEditing(true)
                try await waitUntil("\(route.rawValue) resting height") { abs(sheet.view.bounds.height - initialHeight) <= 1 }
            } else {
                initialHeight = sheet.view.bounds.height
            }
            if route == .signIn {
                capture("GuestChoices")
            } else {
                capture("EmailCode")
                func input(in view: UIView) -> UITextField? {
                    if let field = view as? UITextField, field.textContentType == .oneTimeCode { return field }
                    return view.subviews.lazy.compactMap { input(in: $0) }.first
                }
                let field = try XCTUnwrap(input(in: sheet.view))
                XCTAssertTrue(field.becomeFirstResponder())
                try await settle(sheet.view)
                field.insertText("028")
                try await waitUntil("typed digits") { field.text == "028" }
                try await settle(sheet.view)
                let restingHeight = try XCTUnwrap(initialHeight)
                XCTAssertGreaterThanOrEqual(sheet.view.bounds.height, restingHeight - 1)
                capture("EmailTyping")
                field.insertText("99999")
                try await waitUntil("extra digits dropped") { field.text == "028999" }
                field.insertText("7")
                XCTAssertEqual(field.text, "028999")
                for _ in 0..<4 { field.deleteBackward() }
                try await waitUntil("deleted digits") { field.text == "02" }
                field.insertText(" 16-04")
                try await waitUntil("full code") { field.text == "021604" }
                try await settle(sheet.view)
                XCTAssertEqual(field.text, "021604")
                capture("EmailComplete")
                app.emailChallenge = EmailChallenge(id: UUID().uuidString, address: "demo@example.com", owner: nil,
                                                    resendAfter: .now.addingTimeInterval(45), expiresAt: .now.addingTimeInterval(600))
                try await settle(sheet.view)
                XCTAssertTrue(input(in: sheet.view) === field)
                XCTAssertTrue(field.isFirstResponder)
                app.emailChallenge = nil
                try await settle(sheet.view)
                XCTAssertTrue(input(in: sheet.view) === field)
                XCTAssertTrue(field.resignFirstResponder())
                try await waitUntil("resting height") { abs(sheet.view.bounds.height - restingHeight) <= 1 }
            }
        }
    }

    func testWelcomeFitsWithoutScrolling() async throws {
        let scene = try await activeScene()
        let config = MemoryAppConfigurationStore()
        config.setValue(true, for: AppConfigurationKeys.Auth.lastSessionHadPasskey)
        config.setValue(VicuAuthProvidersConfig(passkeyEnabled: true, appleEnabled: false, googleEnabled: false, githubEnabled: false),
                        for: AppConfigurationKeys.Auth.authProviders)
        let guest = VicuSession(
            accessToken: "guest", accessExpiresAt: .now, refreshToken: "guest-r", refreshExpiresAt: .now,
            userID: "usr_guest", displayName: "Guest", accountType: .guest, hasPasskey: false, identities: []
        )
        let app = AppModel(services: .testing(vicuSessionStore: InMemoryVicuSessionStore(initialSession: guest), configurationStore: config))
        await app.logoutVicuSession()
        XCTAssertFalse(app.canOfferPasskeyLogin)
        let host = UIHostingController(rootView: BrokerOnboardingView().environment(app).environment(\.locale, Locale(identifier: "zh-Hans")))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { tearDown(window) }
        try await settle(host.view)
        XCTAssertFalse(hasScroll(host.view))
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let capture = XCTAttachment(image: image)
        capture.lifetime = .keepAlways
        capture.name = "Welcome"
        add(capture)
    }

    func testLoginFitsAvailableSpace() {
        let app = AppModel(services: .testing())
        check(BrokerOnboardingView().environment(app), name: "phone", width: 440, height: 860, language: "zh-Hans")
        check(BrokerOnboardingView().environment(app), name: "small", width: 320, height: 520)
        check(BrokerOnboardingView().environment(app), name: "pad", width: 1024, height: 706)
        check(BrokerOnboardingView().environment(app), name: "zoom", width: 375, height: 620, type: .accessibility5)
        app.credentialMessage = "Please sign in again."
        check(BrokerOnboardingView().environment(app), name: "message", width: 375, height: 620, language: "zh-Hans")
        app.expiredOAuthIdentity = VicuLinkedIdentity(
            id: "id-alp-live", provider: "alpaca", subject: "alpaca-live-1", env: "live", label: "Alpaca live ••9876",
            createdAt: .now, lastLoginAt: .now, oauthConnected: false
        )
        check(BrokerOnboardingView().environment(app), name: "expired", width: 320, height: 520, type: .accessibility5)
    }

    func testEmailDisabledHidesEmailLoginButtonAndFitsWithoutScrolling() async throws {
        let scene = try await activeScene()
        func hasEmailLoginButton(in view: UIView) -> Bool {
            if view.accessibilityIdentifier == "acct.emailLogin" { return true }
            return view.subviews.contains { hasEmailLoginButton(in: $0) }
        }
        for providers in [
            VicuAuthProvidersConfig(passkeyEnabled: false, appleEnabled: true, googleEnabled: true, githubEnabled: false, emailEnabled: false),
            VicuAuthProvidersConfig(passkeyEnabled: false, appleEnabled: false, googleEnabled: false, githubEnabled: false, emailEnabled: false)
        ] {
            let config = MemoryAppConfigurationStore()
            config.setValue(providers, for: AppConfigurationKeys.Auth.authProviders)
            let app = AppModel(services: .testing(configurationStore: config))
            app.isCredentialBootstrapComplete = true

            check(BrokerOnboardingView().environment(app), name: "email-disabled-onboarding", width: 375, height: 667)
            let onboardingHost = UIHostingController(rootView: BrokerOnboardingView().environment(app))
            let onboardingWindow = UIWindow(windowScene: scene)
            onboardingWindow.rootViewController = onboardingHost
            onboardingWindow.makeKeyAndVisible()
            try await settle(onboardingHost.view)
            XCTAssertFalse(hasEmailLoginButton(in: onboardingHost.view))
            tearDown(onboardingWindow)

            let sheetHost = UIHostingController(rootView: NavigationStack { HomeView() }
                .environment(app)
                .environment(AppToastCenter())
                .sheet(isPresented: .constant(true)) {
                    AccountAccess(route: .signIn).environment(app).environment(AppToastCenter())
                })
            let sheetWindow = UIWindow(windowScene: scene)
            sheetWindow.rootViewController = sheetHost
            sheetWindow.makeKeyAndVisible()
            try await waitUntil("email disabled sign-in sheet") { isPresented(sheetHost.presentedViewController) }
            let sheet = try XCTUnwrap(sheetHost.presentedViewController)
            try await settle(sheet.view)
            XCTAssertFalse(hasEmailLoginButton(in: sheet.view))
            tearDown(sheetWindow)
        }
    }

    private func check(_ view: some View, name: String, width: CGFloat, height: CGFloat,
                       language: String = "en", type: DynamicTypeSize = .large) {
        let size = CGSize(width: width, height: height)
        let host = UIHostingController(rootView: view.environment(\.locale, Locale(identifier: language)).dynamicTypeSize(type))
        host.safeAreaRegions = []
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.layoutIfNeeded()
        let measured = host.sizeThatFits(in: size)
        XCTAssertLessThanOrEqual(measured.height, height + 1, name)
        XCTAssertLessThanOrEqual(measured.width, width + 1, name)
        XCTAssertFalse(hasScroll(host.view), name)
    }

    private struct WaitTimeout: Error, CustomStringConvertible {
        let what: String
        var description: String { "Timed out waiting for \(what)" }
    }

    private func waitUntil(_ what: String, timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else {
                throw WaitTimeout(what: what)
            }
            try await Task.sleep(for: .milliseconds(16))
        }
    }

    private func activeScene() async throws -> UIWindowScene {
        func active() -> UIWindowScene? {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        }
        try await waitUntil("active scene") { active() != nil }
        return try XCTUnwrap(active())
    }

    private func isPresented(_ controller: UIViewController?) -> Bool {
        guard let controller, !controller.isBeingPresented, controller.transitionCoordinator == nil else { return false }
        return controller.viewIfLoaded?.window != nil
    }

    private func settle(_ view: UIView) async throws {
        var last = CGRect.null
        var stableFrames = 0
        try await waitUntil("stable layout") {
            view.layoutIfNeeded()
            let frame = view.convert(view.bounds, to: nil)
            let presentation = view.layer.presentation()?.bounds.size
            let isStill = frame == last && presentation == view.bounds.size
            stableFrames = isStill ? stableFrames + 1 : 0
            last = frame
            return stableFrames >= 12
        }
    }

    private func tearDown(_ window: UIWindow) {
        window.endEditing(true)
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    private actor GatedEmailTransport: APITransport {
        private var blockedEmails: Set<String>
        private var startedEmails: [String] = []
        private var cancelledEmails: [String] = []
        private var continuations: [String: CheckedContinuation<Void, Error>] = [:]
        private var responses: [String: (Int, String)] = [:]

        init(blockedEmails: Set<String>) {
            self.blockedEmails = blockedEmails
        }

        func setResponse(forPathSuffix suffix: String, statusCode: Int, json: String) {
            responses[suffix] = (statusCode, json)
        }

        func didStart(_ email: String) -> Bool {
            startedEmails.contains(email)
        }

        func didCancel(_ email: String) -> Bool {
            cancelledEmails.contains(email)
        }

        func resume(_ email: String) {
            blockedEmails.remove(email)
            continuations.removeValue(forKey: email)?.resume()
        }

        private func cancelWaiting(email: String) {
            cancelledEmails.append(email)
            continuations.removeValue(forKey: email)?.resume(throwing: CancellationError())
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let path = request.url?.path ?? ""
            if path.hasSuffix(APIPaths.VicuServer.Auth.requestEmailCode),
               let body = request.httpBody,
               let fields = try? JSONSerialization.jsonObject(with: body) as? [String: String],
               let email = fields["email"] {
                startedEmails.append(email)
                if blockedEmails.contains(email) {
                    try await withTaskCancellationHandler {
                        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                            if Task.isCancelled {
                                cancelledEmails.append(email)
                                continuation.resume(throwing: CancellationError())
                            } else {
                                continuations[email] = continuation
                            }
                        }
                    } onCancel: {
                        Task { await self.cancelWaiting(email: email) }
                    }
                }
            }
            let matched = responses.first { path.hasSuffix($0.key) }?.value ?? (404, "{}")
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://vicu.trading")!,
                statusCode: matched.0,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data(matched.1.utf8), response)
        }
    }

    func testEmailSuggestionsProvidersCompletionAndTypoCorrection() {
        let zhBeforeAt = EmailSuggestions("alice", prefersChineseProviders: true)
        XCTAssertEqual(zhBeforeAt.shortcuts.map(\.name), ["QQ", "163", "Gmail", "iCloud"])
        XCTAssertTrue(zhBeforeAt.matches.isEmpty)
        XCTAssertEqual(zhBeforeAt.completion, "")
        XCTAssertNil(zhBeforeAt.correction)

        let enBeforeAt = EmailSuggestions("alice", prefersChineseProviders: false)
        XCTAssertEqual(enBeforeAt.shortcuts.map(\.name), ["Gmail", "iCloud", "Outlook", "Yahoo"])

        let afterAt = EmailSuggestions("alice@", prefersChineseProviders: false)
        XCTAssertEqual(afterAt.matches, ["gmail.com", "icloud.com", "outlook.com"])
        XCTAssertEqual(afterAt.completion, "")

        let filtered = EmailSuggestions("alice@Gm", prefersChineseProviders: true)
        XCTAssertEqual(filtered.matches, ["gmail.com"])
        XCTAssertEqual(filtered.completion, "ail.com")

        let trailingSpace = EmailSuggestions("alice@g ", prefersChineseProviders: true)
        XCTAssertEqual(trailingSpace.matches, ["gmail.com"])
        XCTAssertEqual(trailingSpace.completion, "")

        for invalid in ["", "a b@gmail.com", "a@b@c.com", "@gmail.com"] {
            let result = EmailSuggestions(invalid, prefersChineseProviders: true)
            XCTAssertTrue(result.shortcuts.isEmpty, invalid)
            XCTAssertTrue(result.matches.isEmpty, invalid)
            XCTAssertEqual(result.completion, "", invalid)
            XCTAssertNil(result.correction, invalid)
        }

        let expectedCorrections: [(String, String)] = [
            ("alice@gmial.com", "gmail.com"),
            ("alice@gamil.com", "gmail.com"),
            ("alice@gmail.con", "gmail.com"),
            ("alice@gmailcom", "gmail.com"),
            ("alice@icoud.com", "icloud.com"),
            ("alice@icloudcom", "icloud.com"),
            ("alice@qq.con", "qq.com"),
            ("alice@qq.cm", "qq.com"),
            ("alice@qqcom", "qq.com"),
            ("alice@qqq.com", "qq.com"),
            ("alice@163.con", "163.com"),
            ("alice@163com", "163.com"),
            ("alice@126.cmo", "126.com"),
            ("  alice@gmial.com  ", "gmail.com")
        ]
        for (input, expected) in expectedCorrections {
            let suggestion = EmailSuggestions(input, prefersChineseProviders: true)
            XCTAssertEqual(suggestion.correction, expected, input)
        }
        XCTAssertEqual(EmailSuggestions.replacingDomain(of: "  alice@gmial.com ", with: "gmail.com"), "alice@gmail.com")

        for validNonTypo in [
            "alice@mail.com", "alice@ymail.com", "alice@email.com",
            "alice@qa.com", "alice@qt.com", "alice@aq.com", "alice@q.com", "alice@qq.cn",
            "alice@123.com", "alice@168.com", "alice@128.com", "alice@263.com", "alice@136.com",
            "alice@live.com", "alice@icloud.cn", "alice@gmail.com"
        ] {
            XCTAssertNil(EmailSuggestions(validNonTypo, prefersChineseProviders: true).correction, validNonTypo)
        }

        XCTAssertTrue(EmailSuggestions.isValidAddress("lin..chen@example.invalid"))
        XCTAssertTrue(EmailSuggestions.isValidAddress("  user@example.com  "))
        XCTAssertFalse(EmailSuggestions.isValidAddress("a@."))
        XCTAssertFalse(EmailSuggestions.isValidAddress("a@.com"))
        XCTAssertFalse(EmailSuggestions.isValidAddress("a@gmail."))
        XCTAssertFalse(EmailSuggestions.isValidAddress("a@b@c.com"))
    }

    func testEmailSendFailureMessagesAreLocalizedWithoutRawEnglish() {
        let zh = Locale(identifier: "zh-Hans")
        let en = Locale(identifier: "en")

        let cooldown45 = VicuServerError.connectError(
            statusCode: 429, code: "resource_exhausted", message: "wait before requesting another code",
            reason: "VERIFICATION_COOLDOWN", metadata: ["retry_after": "45"]
        )
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: cooldown45, locale: zh), "请在 45 秒后重试")
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: cooldown45, locale: en), "Try again in 45 s")

        let cooldown90 = VicuServerError.connectError(
            statusCode: 429, code: "resource_exhausted", message: "wait before requesting another code",
            reason: "VERIFICATION_COOLDOWN", metadata: ["retry_after": "90"]
        )
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: cooldown90, locale: zh), "请在 2 分钟后重试")
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: cooldown90, locale: en), "Try again in 2 min")

        let locked = VicuServerError.connectError(
            statusCode: 400, code: "failed_precondition", message: "request another verification code",
            reason: "VERIFICATION_LOCKED", metadata: [:]
        )
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: locked, locale: zh), "请稍后再试")
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: locked, locale: en), "Please wait before resending")

        let rateLimited = VicuServerError.connectError(
            statusCode: 429, code: "resource_exhausted", message: "too many requests, retry in 30s",
            reason: nil, metadata: [:]
        )
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: rateLimited, locale: zh), L10n.API.rateLimited(locale: zh))
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: rateLimited, locale: en), L10n.API.rateLimited(locale: en))

        let invalidEmail = VicuServerError.connectError(
            statusCode: 400, code: "invalid_argument", message: "valid email address is required",
            reason: nil, metadata: [:]
        )
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: invalidEmail, locale: zh), "请输入有效的邮箱地址")
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: invalidEmail, locale: en), "Enter a valid email address")

        let unavailable = VicuServerError.connectError(
            statusCode: 503, code: "unavailable", message: "could not send verification email; try again",
            reason: nil, metadata: [:]
        )
        let disabled = VicuServerError.connectError(
            statusCode: 400, code: "failed_precondition", message: "email delivery is not configured",
            reason: nil, metadata: [:]
        )
        let unknown = APIClientError.underlying("raw upstream english failure")
        for err in [unavailable as Error, disabled, unknown] {
            let zhMessage = AccountAccess.sendFailureMessage(for: err, locale: zh)
            XCTAssertEqual(zhMessage, "暂时无法发送邮件，请稍后重试")
            XCTAssertFalse(zhMessage.contains("email"))
            XCTAssertFalse(zhMessage.contains("raw"))
            XCTAssertEqual(AccountAccess.sendFailureMessage(for: err, locale: en), "Couldn’t send the email. Try again later.")
        }

        let offline = APIClientError.transport(URLError(.notConnectedToInternet))
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: offline, locale: zh), L10n.API.networkUnavailable(locale: zh))
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: URLError(.timedOut), locale: zh), L10n.API.timeout(locale: zh))
        XCTAssertEqual(AccountAccess.sendFailureMessage(for: VicuServerError.unauthenticatedSession, locale: zh), L10n.API.sessionExpired(locale: zh))
    }

    func testEmailSignInEndToEndFlowAndErrorRecovery() async throws {
        let scene = try await activeScene()
        let transport = PathRoutedConnectTransport()
        let keys = InMemoryDeviceKeyStore()
        let store = InMemoryVicuSessionStore()
        let config = MemoryAppConfigurationStore()
        let signer = VicuRequestSigner(keyStore: keys)
        let coordinator = VicuSessionCoordinator(sessionStore: store, signer: signer, transport: transport)
        let connect = VicuConnectTransport(transport: transport, signer: signer, sessionCoordinator: coordinator)
        let api = VicuAuthClient(connect: connect, keyStore: keys, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: api,
            vicuSessionStore: store,
            deviceKeyStore: keys,
            sessionCoordinator: coordinator,
            configurationStore: config
        )
        let app = AppModel(services: services)
        app.isCredentialBootstrapComplete = true

        let auth = APIPaths.VicuServer.Auth.self
        await transport.setResponse(
            forPathSuffix: auth.requestEmailCode,
            statusCode: 400,
            json: #"{"code":"invalid_argument","message":"valid email address is required"}"#
        )
        await transport.setResponse(
            forPathSuffix: auth.verifyEmailCode,
            statusCode: 200,
            json: #"{"tokens":{"accessToken":"at-email","refreshToken":"rt-email"},"user":{"id":"usr_email","displayName":"Trader","status":"active","accountType":"registered","tier":"free","email":"trader@gmail.com","emailVerified":true,"identities":[{"id":"id-email","provider":"email","subject":"trader@gmail.com"}]}}"#
        )
        await transport.setResponse(forPathSuffix: auth.deleteAccount, statusCode: 200, json: "{}")

        let host = UIHostingController(rootView: NavigationStack { HomeView() }
            .environment(app)
            .environment(AppToastCenter())
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            .sheet(isPresented: .constant(true)) {
                AccountAccess(route: .email).environment(app).environment(AppToastCenter())
                    .environment(\.locale, Locale(identifier: "zh-Hans"))
            })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { tearDown(window) }

        try await waitUntil("email sheet") { isPresented(host.presentedViewController) }
        let sheet = try XCTUnwrap(host.presentedViewController)
        let sheetView = try XCTUnwrap(sheet.view)
        try await settle(sheetView)

        let emailField = try XCTUnwrap(findTextField(in: sheetView, contentType: .emailAddress))
        try await waitUntil("email field focused") { emailField.isFirstResponder }
        XCTAssertLessThan(sheetView.bounds.height, window.bounds.height * 0.8)

        emailField.text = "lin..chen@example.invalid"
        emailField.sendActions(for: .editingChanged)
        try await settle(sheetView)
        XCTAssertEqual(emailField.delegate?.textFieldShouldReturn?(emailField), false)
        try await waitUntil("invalid email error") {
            self.containsAccessibleText("请输入有效的邮箱地址", in: sheetView)
        }
        XCTAssertTrue(emailField.isFirstResponder)

        await transport.setResponse(
            forPathSuffix: auth.requestEmailCode,
            statusCode: 200,
            json: #"{"challengeId":"4892908d-de9d-4ed2-b8bc-44ab8694ad6d","cooldownSeconds":60}"#
        )

        emailField.text = "trader@g"
        emailField.sendActions(for: .editingChanged)
        try await waitUntil("error cleared") {
            !self.containsAccessibleText("请输入有效的邮箱地址", in: sheetView)
        }
        XCTAssertEqual(emailField.delegate?.textFieldShouldReturn?(emailField), false)
        try await waitUntil("completion accepted") { emailField.text == "trader@gmail.com" }
        XCTAssertTrue(emailField.isFirstResponder)

        XCTAssertEqual(emailField.delegate?.textFieldShouldReturn?(emailField), false)
        try await waitUntil("verify screen") {
            self.findTextField(in: sheetView, contentType: .oneTimeCode) != nil
        }
        XCTAssertEqual(app.emailChallenge?.address, "trader@gmail.com")

        let codeField = try XCTUnwrap(findTextField(in: sheetView, contentType: .oneTimeCode))
        try await waitUntil("code field focused") { codeField.isFirstResponder }
        codeField.insertText("123456")
        try await waitUntil("code filled") { codeField.text == "123456" }
        try await settle(sheetView)

        var verifyButton: NSObject?
        try await waitUntil("verify button") {
            verifyButton = self.findAccessibilityElement(in: sheetView, identifier: "acct.verifyCode")
            return verifyButton != nil
        }
        XCTAssertTrue(try XCTUnwrap(verifyButton).accessibilityActivate())
        try await waitUntil("signed in") { app.vicuSession?.userID == "usr_email" }
        XCTAssertNil(app.emailChallenge)
        XCTAssertEqual(config.value(for: AppConfigurationKeys.Auth.lastSignInEmail), "trader@gmail.com")

        try await app.deleteVicuAccount()
        XCTAssertEqual(config.value(for: AppConfigurationKeys.Auth.lastSignInEmail), "")
    }

    func testEditingEmailDuringInFlightRequestCancelsAndRecovers() async throws {
        let scene = try await activeScene()
        let transport = GatedEmailTransport(blockedEmails: ["first@gmail.com"])
        let keys = InMemoryDeviceKeyStore()
        let store = InMemoryVicuSessionStore()
        let signer = VicuRequestSigner(keyStore: keys)
        let coordinator = VicuSessionCoordinator(sessionStore: store, signer: signer, transport: transport)
        let connect = VicuConnectTransport(transport: transport, signer: signer, sessionCoordinator: coordinator)
        let api = VicuAuthClient(connect: connect, keyStore: keys, sessionCoordinator: coordinator)
        let services = AppServices.testing(
            vicuAuth: api,
            vicuSessionStore: store,
            deviceKeyStore: keys,
            sessionCoordinator: coordinator
        )
        let app = AppModel(services: services)
        app.isCredentialBootstrapComplete = true

        await transport.setResponse(
            forPathSuffix: APIPaths.VicuServer.Auth.requestEmailCode,
            statusCode: 200,
            json: #"{"challengeId":"11111111-2222-3333-4444-555555555555","cooldownSeconds":60}"#
        )

        let host = UIHostingController(rootView: NavigationStack { HomeView() }
            .environment(app)
            .environment(AppToastCenter())
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            .sheet(isPresented: .constant(true)) {
                AccountAccess(route: .email).environment(app).environment(AppToastCenter())
                    .environment(\.locale, Locale(identifier: "zh-Hans"))
            })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { tearDown(window) }

        try await waitUntil("gated email sheet") { isPresented(host.presentedViewController) }
        let sheet = try XCTUnwrap(host.presentedViewController)
        let emailField = try XCTUnwrap(findTextField(in: sheet.view, contentType: .emailAddress))
        try await waitUntil("gated email focused") { emailField.isFirstResponder }

        emailField.text = "first@gmail.com"
        emailField.sendActions(for: .editingChanged)
        try await settle(sheet.view)
        XCTAssertEqual(emailField.delegate?.textFieldShouldReturn?(emailField), false)

        try await waitUntilAsync("first request started") {
            await transport.didStart("first@gmail.com")
        }
        XCTAssertTrue(app.isOAuthAuthorizing)
        XCTAssertTrue(emailField.isFirstResponder)

        emailField.text = "second@gmail.com"
        emailField.sendActions(for: .editingChanged)
        try await waitUntilAsync("first request cancelled") {
            await transport.didCancel("first@gmail.com")
        }
        try await waitUntil("auth flag released") { !app.isOAuthAuthorizing }
        XCTAssertNil(app.emailChallenge)
        XCTAssertNil(findTextField(in: sheet.view, contentType: .oneTimeCode))
        XCTAssertTrue(emailField.isFirstResponder)

        XCTAssertEqual(emailField.delegate?.textFieldShouldReturn?(emailField), false)
        try await waitUntil("second request moved to verify") {
            self.findTextField(in: sheet.view, contentType: .oneTimeCode) != nil
        }
        XCTAssertEqual(app.emailChallenge?.address, "second@gmail.com")
    }

    func testEmailEntryLayoutsAndMandatoryActivation() async throws {
        let app = AppModel(services: .testing())
        app.isCredentialBootstrapComplete = true
        for (name, route, mandatory, width, height, language, type) in [
            ("email-zh-375", AccountRoute.email, false, CGFloat(375), CGFloat(320), "zh-Hans", DynamicTypeSize.large),
            ("email-en-320-xl", AccountRoute.email, false, CGFloat(320), CGFloat(360), "en", DynamicTypeSize.xxxLarge),
            ("link-email", AccountRoute.linkEmail, false, CGFloat(375), CGFloat(320), "zh-Hans", DynamicTypeSize.large),
            ("activation-mandatory", AccountRoute.activation, true, CGFloat(390), CGFloat(844), "zh-Hans", DynamicTypeSize.xxxLarge)
        ] {
            let size = CGSize(width: width, height: height)
            let host = UIHostingController(
                rootView: AccountAccess(route: route, mandatory: mandatory)
                    .environment(app)
                    .environment(AppToastCenter())
                    .environment(\.locale, Locale(identifier: language))
                    .dynamicTypeSize(type)
            )
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.view.bounds.height, 0, name)
        }
    }

    private func waitUntilAsync(_ what: String, timeout: Duration = .seconds(10), _ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            guard ContinuousClock.now < deadline else {
                throw WaitTimeout(what: what)
            }
            try await Task.sleep(for: .milliseconds(16))
        }
    }

    private func findTextField(in view: UIView, contentType: UITextContentType) -> UITextField? {
        if let field = view as? UITextField, field.textContentType == contentType { return field }
        return view.subviews.lazy.compactMap { self.findTextField(in: $0, contentType: contentType) }.first
    }

    private func findAccessibilityElement(in object: AnyObject, identifier: String) -> NSObject? {
        if let identifiable = object as? UIAccessibilityIdentification,
           identifiable.accessibilityIdentifier == identifier,
           let element = object as? NSObject {
            return element
        }
        if let container = object as? NSObject {
            if container.responds(to: Selector(("accessibilityIdentifier"))),
               (container.value(forKey: "accessibilityIdentifier") as? String) == identifier {
                return container
            }
            if let elements = container.accessibilityElements {
                for child in elements {
                    if let found = findAccessibilityElement(in: child as AnyObject, identifier: identifier) {
                        return found
                    }
                }
            }
            let count = container.accessibilityElementCount()
            if count > 0, count != NSNotFound {
                for index in 0..<count {
                    if let child = container.accessibilityElement(at: index),
                       let found = findAccessibilityElement(in: child as AnyObject, identifier: identifier) {
                        return found
                    }
                }
            }
        }
        if let view = object as? UIView {
            for subview in view.subviews {
                if let found = findAccessibilityElement(in: subview, identifier: identifier) {
                    return found
                }
            }
        }
        return nil
    }

    private func containsAccessibleText(_ expected: String, in object: AnyObject) -> Bool {
        if let label = object as? UILabel, label.text?.contains(expected) == true { return true }
        if let element = object as? NSObject {
            if element.accessibilityLabel?.contains(expected) == true { return true }
            if element.accessibilityValue?.contains(expected) == true { return true }
            if let elements = element.accessibilityElements {
                if elements.contains(where: { self.containsAccessibleText(expected, in: $0 as AnyObject) }) { return true }
            }
            let count = element.accessibilityElementCount()
            if count > 0, count != NSNotFound {
                for index in 0..<count {
                    if let child = element.accessibilityElement(at: index),
                       self.containsAccessibleText(expected, in: child as AnyObject) {
                        return true
                    }
                }
            }
        }
        if let view = object as? UIView {
            return view.subviews.contains { self.containsAccessibleText(expected, in: $0) }
        }
        return false
    }

    private func hasScroll(_ view: UIView) -> Bool {
        view is UIScrollView || view.subviews.contains(where: hasScroll)
    }
}
