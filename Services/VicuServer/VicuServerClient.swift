import Foundation
import os
import OSLog
#if canImport(UIKit)
import UIKit
#endif

@MainActor
private final class RefreshBackgroundGuard {
    #if canImport(UIKit)
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    #endif

    static func begin() -> RefreshBackgroundGuard {
        let guardBox = RefreshBackgroundGuard()
        #if canImport(UIKit)
        guardBox.identifier = UIApplication.shared.beginBackgroundTask(withName: "com.starriv.vicu.auth-refresh") { [weak guardBox] in
            guardBox?.end()
        }
        #endif
        return guardBox
    }

    func end() {
        #if canImport(UIKit)
        guard identifier != .invalid else {
            return
        }
        let activeIdentifier = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(activeIdentifier)
        #endif
    }
}

final class SecureEnclaveFailureTracker: Sendable {
    private struct State: Sendable {
        var count = 0
        var firstFailureAt: Date?
    }

    private let threshold: Int
    private let minimumSpan: TimeInterval
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(threshold: Int = 3, minimumSpan: TimeInterval = 10) {
        self.threshold = max(1, threshold)
        self.minimumSpan = max(0, minimumSpan)
    }

    func recordFailure(at date: Date = Date()) -> Bool {
        state.withLock { current in
            let first = current.firstFailureAt ?? date
            current.firstFailureAt = first
            current.count += 1
            return current.count >= threshold && date.timeIntervalSince(first) >= minimumSpan
        }
    }

    func reset() {
        state.withLock { current in
            current = State()
        }
    }
}

enum VicuServerError: LocalizedError, Equatable, Sendable {
    case unauthenticatedSession
    case connectError(statusCode: Int, code: String?, message: String, reason: String?, metadata: [String: String])

    var statusCode: Int? {
        switch self {
        case .unauthenticatedSession:
            401
        case .connectError(let statusCode, _, _, _, _):
            statusCode
        }
    }

    var tradingReason: VicuTradingErrorReason? {
        guard case .connectError(_, _, _, let reason?, _) = self else {
            return nil
        }
        return VicuTradingErrorReason(rawValue: reason)
    }

    var isUnimplemented: Bool {
        guard case .connectError(let statusCode, let code, _, _, _) = self else {
            return false
        }
        return code == "unimplemented" || statusCode == 404 || statusCode == 501
    }

    var isRateLimited: Bool {
        guard case .connectError(let statusCode, let code, _, _, _) = self else {
            return false
        }
        return statusCode == 429 || code == "resource_exhausted"
    }

    var retryAfterInterval: TimeInterval? {
        guard case .connectError(_, _, _, _, let metadata) = self else {
            return nil
        }
        return RetryAfterParser.parse(metadata["retry_after"])
    }

    var errorDescription: String? {
        switch self {
        case .unauthenticatedSession:
            L10n.API.sessionExpired(locale: AppLocale.current)
        case .connectError(_, _, let message, _, _):
            message
        }
    }
}

actor VicuSessionCoordinator {
    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "VicuSession")

    private struct RefreshPayload: Encodable {
        let refreshToken: String
    }

    private struct RefreshResponseDTO: Decodable {
        let tokens: VicuTokenPairDTO?
    }

    private let sessionStore: any VicuSessionStoring
    nonisolated let signer: VicuRequestSigner
    private let transport: any APITransport
    private let baseURL: URL
    private let staleConnectionRetryDelays: [UInt64]
    nonisolated let signingKeyFailures: SecureEnclaveFailureTracker
    private let isForegroundActive: @Sendable () async -> Bool
    private var inFlightRefreshTask: Task<VicuSession, Error>?
    private var sessionGeneration: UInt64 = 0
    struct Handlers: Sendable {
        var invalidated: (@Sendable () -> Void)?
        var restriction: (@Sendable (VicuSession, String?) -> Void)?
        var registrationRequired: (@Sendable () -> Void)?
        var refreshed: (@Sendable () -> Void)?
        var oauthReconnect: (@Sendable (TradeEnvironment, String?) -> Void)?
    }

    private nonisolated let handlerStorage = OSAllocatedUnfairLock(initialState: Handlers())
    private var handlers: Handlers { handlerStorage.withLock { $0 } }

    nonisolated func setHandlers(_ handlers: Handlers) {
        handlerStorage.withLock { $0 = handlers }
    }

    init(
        sessionStore: any VicuSessionStoring,
        signer: VicuRequestSigner,
        transport: any APITransport = URLSession(configuration: .vicuAPI),
        baseURL: URL = APIPaths.VicuServer.resolvedBaseURL,
        staleConnectionRetryDelays: [UInt64] = VicuConnectTransport.defaultStaleConnectionRetryDelays,
        signingKeyFailures: SecureEnclaveFailureTracker = SecureEnclaveFailureTracker(),
        isForegroundActive: @escaping @Sendable () async -> Bool = VicuSessionCoordinator.applicationIsActive
    ) {
        self.sessionStore = sessionStore
        self.signer = signer
        self.transport = transport
        self.baseURL = baseURL
        self.staleConnectionRetryDelays = staleConnectionRetryDelays
        self.signingKeyFailures = signingKeyFailures
        self.isForegroundActive = isForegroundActive
    }

    static let applicationIsActive: @Sendable () async -> Bool = {
        #if canImport(UIKit)
        await MainActor.run { UIApplication.shared.applicationState == .active }
        #else
        true
        #endif
    }

    func signingFailureEndsSession(_ error: Error) async -> Bool {
        if VicuConnectTransport.isPermanentSigningKeyLoss(error) {
            return true
        }
        guard case DeviceKeyError.secureEnclaveUnavailable = error else {
            return false
        }
        guard await isForegroundActive() else {
            return false
        }
        let escalates = signingKeyFailures.recordFailure()
        if escalates {
            Self.logger.error("Secure Enclave signing key stayed unavailable in the foreground; ending session")
        }
        return escalates
    }

    func currentGeneration() -> UInt64 {
        sessionGeneration
    }

    func currentSession() -> VicuSession? {
        try? sessionStore.load()
    }

    func install(_ session: VicuSession, key: PendingDeviceKey, generation: UInt64) throws -> String? {
        guard generation == sessionGeneration else { throw APIClientError.cancelled }
        let previous = currentSession()?.refreshToken
        try key.commit()
        do {
            try saveSession(session)
        } catch {
            clearSessionAndDeviceKey(notifyInvalidation: true)
            throw error
        }
        return previous
    }

    func saveSession(_ session: VicuSession) throws {
        sessionGeneration &+= 1
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
        try sessionStore.save(session)
        signingKeyFailures.reset()
    }

    func handleAccountRequirement(_ error: VicuServerError, generation: UInt64?) {
        guard case let .connectError(_, _, _, reason, metadata) = error,
              generation == sessionGeneration, var current = try? sessionStore.load() else { return }
        switch reason {
        case "ACCOUNT_REGISTRATION_REQUIRED" where current.isGuest:
            handlers.registrationRequired?()
        case "ACCOUNT_DISABLED", "ACCOUNT_ACTIVATION_REQUIRED":
            let targetStatus: VicuAccountStatus = reason == "ACCOUNT_DISABLED" ? .disabled : .pendingActivation
            guard current.profile.status != targetStatus else { return }
            current.profile.status = targetStatus
            try? saveSession(current)
            handlers.restriction?(current, nil)
        case "TIER_UPGRADE_REQUIRED":
            handlers.restriction?(current, metadata["required_tier"] ?? metadata["required_feature"] ?? "")
        default: return
        }
    }

    func rotateAccountSession(
        tokens: VicuTokenPairDTO, user: VicuUserDTO, expectedGeneration: UInt64
    ) throws -> VicuSession {
        guard expectedGeneration == sessionGeneration, var current = try sessionStore.load(),
              current.userID == user.id, user.accountType == .registered, user.profile.status != .disabled,
              !tokens.accessToken.isEmpty, !tokens.refreshToken.isEmpty else {
            throw APIClientError.invalidResponse
        }
        current.accountType = user.accountType
        current.accessToken = tokens.accessToken
        current.refreshToken = tokens.refreshToken
        let now = signer.clock.serverNow()
        current.accessExpiresAt = tokens.resolvedAccessExpiresAt(fallbackNow: now)
        current.refreshExpiresAt = tokens.resolvedRefreshExpiresAt(fallbackNow: now)
        current.update(from: user)
        try saveSession(current)
        return current
    }

    func completePasskeyRegistration(
        tokens: VicuTokenPairDTO, user: VicuUserDTO, expectedGeneration: UInt64
    ) throws -> VicuSession {
        guard user.hasPasskey, user.accountType == .registered, user.profile.status != .disabled,
              !tokens.accessToken.isEmpty, !tokens.refreshToken.isEmpty else {
            throw APIClientError.invalidResponse
        }
        guard expectedGeneration == sessionGeneration, let current = try sessionStore.load(),
              current.userID == user.id, !current.isGuest else {
            throw APIClientError.cancelled
        }
        return try rotateAccountSession(tokens: tokens, user: user, expectedGeneration: expectedGeneration)
    }

    func updatePasskeyCount(_ count: Int, userID: String) -> VicuSession? {
        guard var current = try? sessionStore.load(), current.userID == userID else {
            return nil
        }
        current.applyPasskeyCount(count)
        try? sessionStore.save(current)
        return current
    }

    func updateSessionUser(_ user: VicuUserDTO, expectedGeneration: UInt64, mutation: Bool = false) throws -> VicuSession? {
        guard expectedGeneration == sessionGeneration, var current = try sessionStore.load(), user.id == current.userID else {
            return nil
        }
        current.update(from: user)
        if mutation { try saveSession(current) }
        else { try sessionStore.save(current) }
        return current
    }

    func replaceConnections(_ connections: [VicuLinkedIdentity], generation: UInt64, mutation: Bool = true) throws -> VicuSession {
        guard generation == sessionGeneration, var current = try sessionStore.load(), current.ready else {
            throw APIClientError.cancelled
        }
        current.identities = current.loginIdentities + connections
        if mutation {
            try saveSession(current)
        } else {
            try sessionStore.save(current)
        }
        return current
    }

    func markIdentityOAuthDisconnected(environment: TradeEnvironment, identityID: String?) -> VicuSession? {
        guard var current = try? sessionStore.load() else {
            return nil
        }
        guard current.ready else { return current }
        if identityID?.isEmpty != false, current.brokerIdentities(for: environment).count != 1 { return current }
        var matchedAny = false
        var changed = false
        for index in current.identities.indices {
            let item = current.identities[index]
            guard item.brokerProvider != nil, item.tradeEnvironment == environment else { continue }
            if let identityID, !identityID.isEmpty, item.id != identityID {
                continue
            }
            matchedAny = true
            if current.identities[index].oauthConnected {
                current.identities[index].oauthConnected = false
                changed = true
            }
        }
        if let identityID, !identityID.isEmpty, !matchedAny {
            return current
        }
        if changed {
            try? sessionStore.save(current)
        }
        handlers.oauthReconnect?(environment, identityID)
        return current
    }

    func clearSessionAndDeviceKey(expectedGeneration: UInt64? = nil, notifyInvalidation: Bool = false) {
        if let expectedGeneration, expectedGeneration != sessionGeneration {
            return
        }
        sessionGeneration &+= 1
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
        try? sessionStore.clear()
        try? signer.keyStore.clear()
        signingKeyFailures.reset()
        if notifyInvalidation {
            handlers.invalidated?()
        }
    }

    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard let session = try sessionStore.load() else {
            throw VicuServerError.unauthenticatedSession
        }

        let remaining = session.accessExpiresAt.timeIntervalSince(signer.clock.serverNow())
        if !forceRefresh, remaining >= 60 {
            return session.accessToken
        }

        let refreshed = try await refreshSessionSingleFlight()
        return refreshed.accessToken
    }

    func refreshSessionSingleFlight() async throws -> VicuSession {
        if let existingTask = inFlightRefreshTask {
            return try await existingTask.value
        }

        let expectedGeneration = sessionGeneration
        let task = Task<VicuSession, Error> {
            try await self.performRefresh(expectedGeneration: expectedGeneration)
        }
        inFlightRefreshTask = task
        defer {
            if inFlightRefreshTask == task {
                inFlightRefreshTask = nil
            }
        }
        return try await task.value
    }

    private func performRefresh(expectedGeneration: UInt64) async throws -> VicuSession {
        let backgroundGuard = await RefreshBackgroundGuard.begin()
        defer {
            Task { @MainActor in
                backgroundGuard.end()
            }
        }

        var current: VicuSession
        guard let loaded = try sessionStore.load(), !loaded.refreshToken.isEmpty else {
            guard sessionGeneration == expectedGeneration else {
                throw APIClientError.cancelled
            }
            clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
            throw VicuServerError.unauthenticatedSession
        }
        current = loaded

        let coordinator = VicuSigningErrorCoordinator(signer: signer)
        var signatureRecoveryAttempts = 0
        var staleConnectionRetries = 0
        var abortedRotationRetries = 0

        while true {
            guard !Task.isCancelled, sessionGeneration == expectedGeneration else {
                throw APIClientError.cancelled
            }
            if let latest = try? sessionStore.load(),
               !latest.refreshToken.isEmpty,
               latest.refreshToken != current.refreshToken {
                let remaining = latest.accessExpiresAt.timeIntervalSince(signer.clock.serverNow())
                if remaining >= 60 {
                    return latest
                }
                current = latest
            }

            let body = try JSONEncoder().encode(RefreshPayload(refreshToken: current.refreshToken))
            var request = URLRequest(
                url: baseURL.appendingPathComponent(APIPaths.VicuServer.Auth.refresh),
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 15
            )
            request.httpMethod = HTTPMethod.post.rawValue
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            request.setValue(AppLocale.acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

            var signedRequest: URLRequest
            do {
                signedRequest = try signer.sign(request)
                signingKeyFailures.reset()
            } catch {
                if await signingFailureEndsSession(error) {
                    guard sessionGeneration == expectedGeneration else {
                        throw APIClientError.cancelled
                    }
                    clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
                    throw VicuServerError.unauthenticatedSession
                }
                throw error
            }

            let (data, response): (Data, URLResponse)
            do {
                #if DEBUG
                signedRequest = DevHeaderRules.apply(to: signedRequest)
                #endif
                (data, response) = try await transport.data(for: signedRequest)
            } catch is CancellationError {
                throw APIClientError.cancelled
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw APIClientError.cancelled
            } catch let urlError as URLError
                where VicuConnectTransport.isRetryableRefreshTransportError(urlError)
                && staleConnectionRetries < VicuConnectTransport.maxStaleConnectionRetries {
                guard !Task.isCancelled, sessionGeneration == expectedGeneration else {
                    throw APIClientError.cancelled
                }
                staleConnectionRetries += 1
                Self.logger.info("Retrying refresh after transient network error attempt=\(staleConnectionRetries, privacy: .public)")
                try await VicuConnectTransport.sleepBeforeStaleConnectionRetry(
                    attempt: staleConnectionRetries,
                    delays: staleConnectionRetryDelays
                )
                continue
            } catch let urlError as URLError {
                throw APIClientError.transport(urlError)
            }
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIClientError.invalidResponse
            }

            if (200..<300).contains(httpResponse.statusCode) {
                let decoded = try JSONDecoder().decode(RefreshResponseDTO.self, from: data)
                guard let tokens = decoded.tokens,
                      !tokens.accessToken.isEmpty
                else {
                    throw APIClientError.invalidResponse
                }

                guard sessionGeneration == expectedGeneration,
                      let latest = try? sessionStore.load()
                else {
                    throw APIClientError.cancelled
                }
                if latest.refreshToken != current.refreshToken, !latest.refreshToken.isEmpty {
                    return latest
                }

                var updated = latest
                updated.accessToken = tokens.accessToken
                updated.accessExpiresAt = tokens.resolvedAccessExpiresAt(fallbackNow: signer.clock.serverNow())
                if !tokens.refreshToken.isEmpty {
                    updated.refreshToken = tokens.refreshToken
                }
                updated.refreshExpiresAt = tokens.resolvedRefreshExpiresAt(fallbackNow: signer.clock.serverNow())
                try sessionStore.save(updated)
                handlers.refreshed?()
                return updated
            }

            if httpResponse.statusCode == 409, abortedRotationRetries < 1 {
                guard !Task.isCancelled, sessionGeneration == expectedGeneration else {
                    throw APIClientError.cancelled
                }
                abortedRotationRetries += 1
                try await VicuConnectTransport.sleepBeforeStaleConnectionRetry(
                    attempt: abortedRotationRetries,
                    delays: staleConnectionRetryDelays
                )
                continue
            }

            let recovery = coordinator.handleErrorResponse(statusCode: httpResponse.statusCode, body: data)
            switch recovery {
            case .retryWithFreshSignature where signatureRecoveryAttempts < 2:
                signatureRecoveryAttempts += 1
                continue
            case .reauthenticate:
                guard sessionGeneration == expectedGeneration else {
                    throw APIClientError.cancelled
                }
                if let latest = try? sessionStore.load(),
                   !latest.refreshToken.isEmpty,
                   latest.refreshToken != current.refreshToken {
                    let remaining = latest.accessExpiresAt.timeIntervalSince(signer.clock.serverNow())
                    if remaining >= 60 {
                        return latest
                    }
                    current = latest
                    continue
                }
                clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
                throw VicuServerError.unauthenticatedSession
            case .retryWithFreshSignature, .refreshSession, .retryLater, .fail:
                throw VicuConnectTransport.makeConnectError(
                    statusCode: httpResponse.statusCode,
                    data: data,
                    retryAfterHeader: httpResponse.value(forHTTPHeaderField: "Retry-After")
                )
            case .none:
                let envelope = VicuAuthErrorParser.parseConnectErrorEnvelope(data)
                if httpResponse.statusCode == 401,
                   envelope?.code == "unauthenticated",
                   envelope?.errorInfo == nil {
                    guard sessionGeneration == expectedGeneration else {
                        throw APIClientError.cancelled
                    }
                    if let latest = try? sessionStore.load(),
                       !latest.refreshToken.isEmpty,
                       latest.refreshToken != current.refreshToken {
                        let remaining = latest.accessExpiresAt.timeIntervalSince(signer.clock.serverNow())
                        if remaining >= 60 {
                            return latest
                        }
                        current = latest
                        continue
                    }
                    clearSessionAndDeviceKey(expectedGeneration: expectedGeneration, notifyInvalidation: true)
                    throw VicuServerError.unauthenticatedSession
                }
                throw VicuConnectTransport.makeConnectError(
                    statusCode: httpResponse.statusCode,
                    data: data,
                    retryAfterHeader: httpResponse.value(forHTTPHeaderField: "Retry-After")
                )
            }
        }
    }
}

struct VicuConnectTransport: Sendable {
    private static let logger = Logger(subsystem: "com.starriv.vicu", category: "VicuConnect")

    let baseURL: URL
    let transport: any APITransport
    let signer: VicuRequestSigner
    let sessionCoordinator: VicuSessionCoordinator
    let staleConnectionRetryDelays: [UInt64]

    init(
        baseURL: URL = APIPaths.VicuServer.resolvedBaseURL,
        transport: any APITransport = URLSession(configuration: .vicuAPI),
        signer: VicuRequestSigner,
        sessionCoordinator: VicuSessionCoordinator,
        staleConnectionRetryDelays: [UInt64] = VicuConnectTransport.defaultStaleConnectionRetryDelays
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.signer = signer
        self.sessionCoordinator = sessionCoordinator
        self.staleConnectionRetryDelays = staleConnectionRetryDelays
    }

    static let maxStaleConnectionRetries = 2
    static let defaultStaleConnectionRetryDelays: [UInt64] = [100_000_000, 250_000_000]

    static func isStaleConnection(_ error: URLError) -> Bool {
        error.code == .networkConnectionLost
    }

    static func isRetryableRefreshTransportError(_ error: URLError) -> Bool {
        switch error.code {
        case .networkConnectionLost, .timedOut:
            true
        default:
            false
        }
    }

    static func sleepBeforeStaleConnectionRetry(
        attempt: Int,
        delays: [UInt64]
    ) async throws {
        guard !Task.isCancelled else {
            throw APIClientError.cancelled
        }
        guard attempt > 0, !delays.isEmpty else {
            return
        }
        let delay = delays[min(attempt - 1, delays.count - 1)]
        guard delay > 0 else {
            return
        }
        do {
            try await Task.sleep(nanoseconds: delay)
        } catch {
            throw APIClientError.cancelled
        }
    }

    enum RetryPolicy: Sendable {
        case never
        case onStaleConnection
    }

    enum AuthMode: Sendable {
        case publicUnsigned
        case optionalSession
        case requiredAppSession
    }

    func post<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        auth: AuthMode,
        retryPolicy: RetryPolicy = .never
    ) async throws -> Response {
        let encoder = JSONEncoder()
        let bodyData = try encoder.encode(body)
        return try await postRaw(path: path, bodyData: bodyData, auth: auth, retryPolicy: retryPolicy)
    }

    func postRaw<Response: Decodable & Sendable>(
        path: String,
        bodyData: Data,
        auth: AuthMode,
        retryPolicy: RetryPolicy = .never
    ) async throws -> Response {
        let errorCoordinator = VicuSigningErrorCoordinator(signer: signer)
        var didAttemptTokenRefreshAfter401 = false
        var signatureRecoveryAttempts = 0
        var staleConnectionRetries = 0
        let retriesStaleConnection = retryPolicy == .onStaleConnection

        while true {
            guard !Task.isCancelled else {
                throw APIClientError.cancelled
            }
            var requestGeneration: UInt64?
            var urlRequest = URLRequest(
                url: baseURL.appendingPathComponent(path),
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 30
            )
            urlRequest.httpMethod = HTTPMethod.post.rawValue
            urlRequest.httpBody = bodyData

            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            urlRequest.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            urlRequest.setValue(AppLocale.acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

            switch auth {
            case .publicUnsigned:
                break

            case .optionalSession:
                let generation = await sessionCoordinator.currentGeneration()
                if let session = await sessionCoordinator.currentSession(),
                   session.accessExpiresAt > signer.clock.serverNow(),
                   let key = try? signer.keyStore.loadSigningKey() {
                    var authenticatedRequest = urlRequest
                    authenticatedRequest.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
                    if let signed = try? signer.sign(authenticatedRequest, using: key) {
                        urlRequest = signed
                        requestGeneration = generation
                        sessionCoordinator.signingKeyFailures.reset()
                    }
                }

            case .requiredAppSession:
                let generation = await sessionCoordinator.currentGeneration()
                requestGeneration = generation
                let token = try await sessionCoordinator.validAccessToken(forceRefresh: false)
                urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                do {
                    urlRequest = try signer.sign(urlRequest)
                    sessionCoordinator.signingKeyFailures.reset()
                } catch {
                    if await sessionCoordinator.signingFailureEndsSession(error) {
                        await sessionCoordinator.clearSessionAndDeviceKey(
                            expectedGeneration: generation,
                            notifyInvalidation: true
                        )
                        throw VicuServerError.unauthenticatedSession
                    }
                    throw error
                }
            }

            #if DEBUG
            urlRequest = DevHeaderRules.apply(to: urlRequest)
            #endif
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await transport.data(for: urlRequest)
            } catch is CancellationError {
                throw APIClientError.cancelled
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw APIClientError.cancelled
            } catch let urlError as URLError
                where retriesStaleConnection
                && Self.isStaleConnection(urlError)
                && staleConnectionRetries < Self.maxStaleConnectionRetries {
                staleConnectionRetries += 1
                Self.logger.info("Retrying after stale connection path=\(path, privacy: .public) attempt=\(staleConnectionRetries, privacy: .public)")
                try await Self.sleepBeforeStaleConnectionRetry(
                    attempt: staleConnectionRetries,
                    delays: staleConnectionRetryDelays
                )
                continue
            } catch let urlError as URLError {
                throw APIClientError.transport(urlError)
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIClientError.invalidResponse
            }

            if (200..<300).contains(httpResponse.statusCode) {
                if let empty = EmptyAPIResponse() as? Response {
                    return empty
                }
                let payloadData = data.isEmpty ? Data("{}".utf8) : data
                do {
                    return try JSONDecoder().decode(Response.self, from: payloadData)
                } catch {
                    Self.logger.error("Connect decode failed path=\(path, privacy: .public) error=\(error.localizedDescription, privacy: .public)")
                    throw APIClientError.decodingFailed(
                        type: String(describing: Response.self),
                        message: error.localizedDescription
                    )
                }
            }

            let serverError = Self.makeConnectError(
                statusCode: httpResponse.statusCode,
                data: data,
                retryAfterHeader: httpResponse.value(forHTTPHeaderField: "Retry-After")
            )
            let recovery = errorCoordinator.handleErrorResponse(statusCode: httpResponse.statusCode, body: data)
            switch recovery {
            case .retryWithFreshSignature where signatureRecoveryAttempts < 2:
                signatureRecoveryAttempts += 1
                continue

            case .refreshSession where requestGeneration != nil && !didAttemptTokenRefreshAfter401:
                didAttemptTokenRefreshAfter401 = true
                _ = try await sessionCoordinator.refreshSessionSingleFlight()
                continue

            case .reauthenticate where requestGeneration != nil:
                await sessionCoordinator.clearSessionAndDeviceKey(
                    expectedGeneration: requestGeneration,
                    notifyInvalidation: true
                )
                throw VicuServerError.unauthenticatedSession

            default:
                break
            }

            if auth == .requiredAppSession,
               httpResponse.statusCode == 401,
               !didAttemptTokenRefreshAfter401 {
                didAttemptTokenRefreshAfter401 = true
                _ = try await sessionCoordinator.refreshSessionSingleFlight()
                continue
            }

            await sessionCoordinator.handleAccountRequirement(serverError, generation: requestGeneration)
            throw serverError
        }
    }

    func serverStream<Request: Encodable & Sendable>(
        path: String,
        body: Request,
        session: URLSession = VicuConnectTransport.streamSession
    ) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let envelope = ConnectStreamCodec.envelope(try JSONEncoder().encode(body))
                    try await runServerStream(path: path, envelope: envelope, session: session) { payload in
                        continuation.yield(payload)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: APIClientError.cancelled)
                } catch let urlError as URLError where urlError.code == .cancelled {
                    continuation.finish(throwing: APIClientError.cancelled)
                } catch let urlError as URLError {
                    continuation.finish(throwing: APIClientError.transport(urlError))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static let streamSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 180
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private func runServerStream(
        path: String,
        envelope: Data,
        session: URLSession,
        onMessage: (Data) -> Void
    ) async throws {
        let errorCoordinator = VicuSigningErrorCoordinator(signer: signer)
        var didAttemptTokenRefresh = false
        var signatureRecoveryAttempts = 0

        while true {
            let requestGeneration = await sessionCoordinator.currentGeneration()
            var urlRequest = URLRequest(
                url: baseURL.appendingPathComponent(path),
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 45
            )
            urlRequest.httpMethod = HTTPMethod.post.rawValue
            urlRequest.httpBody = envelope
            urlRequest.setValue("application/connect+json", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            urlRequest.setValue(AppLocale.acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

            let token = try await sessionCoordinator.validAccessToken(forceRefresh: false)
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            do {
                urlRequest = try signer.sign(urlRequest)
                sessionCoordinator.signingKeyFailures.reset()
            } catch {
                if await sessionCoordinator.signingFailureEndsSession(error) {
                    await sessionCoordinator.clearSessionAndDeviceKey(
                        expectedGeneration: requestGeneration,
                        notifyInvalidation: true
                    )
                    throw VicuServerError.unauthenticatedSession
                }
                throw error
            }

            #if DEBUG
            urlRequest = DevHeaderRules.apply(to: urlRequest)
            #endif
            let (bytes, response) = try await session.bytes(for: urlRequest)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIClientError.invalidResponse
            }

            var failure: (statusCode: Int, body: Data)?
            var yieldedMessage = false
            var sawEndOfStream = false

            if (200..<300).contains(httpResponse.statusCode) {
                var decoder = ConnectStreamCodec.Decoder()
                frames: for try await byte in bytes {
                    guard let frame = try decoder.push(byte) else { continue }
                    if frame.isEndOfStream {
                        sawEndOfStream = true
                        if let errorBody = ConnectStreamCodec.endOfStreamError(frame.payload) {
                            failure = (ConnectStreamCodec.httpStatus(forErrorBody: errorBody), errorBody)
                        }
                        break frames
                    }
                    yieldedMessage = true
                    onMessage(frame.payload)
                }
                if failure == nil {
                    guard sawEndOfStream else {
                        throw APIClientError.transport(URLError(.networkConnectionLost))
                    }
                    return
                }
            } else {
                var body = Data()
                for try await byte in bytes {
                    body.append(byte)
                    if body.count > 64 * 1024 { break }
                }
                failure = (httpResponse.statusCode, body)
            }

            guard let failure else { return }
            if !yieldedMessage {
                switch errorCoordinator.handleErrorResponse(statusCode: failure.statusCode, body: failure.body) {
                case .retryWithFreshSignature where signatureRecoveryAttempts < 2:
                    signatureRecoveryAttempts += 1
                    continue
                case .refreshSession where !didAttemptTokenRefresh:
                    didAttemptTokenRefresh = true
                    _ = try await sessionCoordinator.refreshSessionSingleFlight()
                    continue
                case .reauthenticate:
                    await sessionCoordinator.clearSessionAndDeviceKey(
                        expectedGeneration: requestGeneration,
                        notifyInvalidation: true
                    )
                    throw VicuServerError.unauthenticatedSession
                default:
                    break
                }
                if failure.statusCode == 401, !didAttemptTokenRefresh {
                    didAttemptTokenRefresh = true
                    _ = try await sessionCoordinator.refreshSessionSingleFlight()
                    continue
                }
            }
            let retryAfter = (200..<300).contains(httpResponse.statusCode)
                ? nil
                : httpResponse.value(forHTTPHeaderField: "Retry-After")
            let serverError = Self.makeConnectError(
                statusCode: failure.statusCode,
                data: failure.body,
                retryAfterHeader: retryAfter
            )
            await sessionCoordinator.handleAccountRequirement(serverError, generation: requestGeneration)
            throw serverError
        }
    }

    func signedWebSocketUpgradeRequest() async throws -> URLRequest {
        guard let wsURL = APIPaths.VicuServer.webSocketQuotesURL(from: baseURL) else {
            throw APIClientError.invalidURL
        }
        let requestGeneration = await sessionCoordinator.currentGeneration()
        let token = try await sessionCoordinator.validAccessToken(forceRefresh: false)
        var request = URLRequest(url: wsURL)
        request.httpMethod = HTTPMethod.get.rawValue
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let signed = try signer.sign(request)
            sessionCoordinator.signingKeyFailures.reset()
            #if DEBUG
            return DevHeaderRules.apply(to: signed)
            #else
            return signed
            #endif
        } catch {
            if await sessionCoordinator.signingFailureEndsSession(error) {
                await sessionCoordinator.clearSessionAndDeviceKey(
                    expectedGeneration: requestGeneration,
                    notifyInvalidation: true
                )
                throw VicuServerError.unauthenticatedSession
            }
            throw error
        }
    }

    static func isPermanentSigningKeyLoss(_ error: Error) -> Bool {
        switch error {
        case VicuRequestSigningError.missingSigningKey,
             DeviceKeyError.missingSigningKey,
             DeviceKeyError.invalidStoredKey:
            return true
        default:
            return false
        }
    }

    static func makeConnectError(
        statusCode: Int,
        data: Data,
        retryAfterHeader: String? = nil
    ) -> VicuServerError {
        let parsedRetryAfter = RetryAfterParser.parse(retryAfterHeader)
        if let envelope = VicuAuthErrorParser.parseConnectErrorEnvelope(data) {
            let cleanMessage = APIErrorMessageSanitizer.displayMessage(envelope.message)
                ?? APIErrorMessageSanitizer.displayMessage(from: data)
            var metadata = envelope.errorInfo?.metadata ?? [:]
            if let parsedRetryAfter, metadata["retry_after"] == nil {
                metadata["retry_after"] = String(Int(parsedRetryAfter))
            }
            return .connectError(
                statusCode: statusCode,
                code: envelope.code,
                message: cleanMessage,
                reason: envelope.errorInfo?.reason,
                metadata: metadata
            )
        }
        var metadata: [String: String] = [:]
        if let parsedRetryAfter {
            metadata["retry_after"] = String(Int(parsedRetryAfter))
        }
        return .connectError(
            statusCode: statusCode,
            code: nil,
            message: APIErrorMessageSanitizer.displayMessage(from: data),
            reason: nil,
            metadata: metadata
        )
    }
}

enum RetryAfterParser {
    private static let maxSeconds: TimeInterval = 300

    static func parse(_ headerValue: String?, now: Date = Date()) -> TimeInterval? {
        guard let trimmed = headerValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        if let seconds = Double(trimmed), seconds.isFinite, seconds > 0 {
            return min(max(ceil(seconds), 1), maxSeconds)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: trimmed) {
            let delta = date.timeIntervalSince(now)
            if delta > 0 {
                return min(max(ceil(delta), 1), maxSeconds)
            }
        }

        return nil
    }
}

enum ConnectStreamCodec {
    private static let endOfStreamFlag: UInt8 = 0b0000_0010
    private static let compressedFlag: UInt8 = 0b0000_0001
    private static let maxFrameLength = 4 * 1024 * 1024

    struct Frame: Equatable, Sendable {
        let flags: UInt8
        let payload: Data

        var isEndOfStream: Bool { flags & ConnectStreamCodec.endOfStreamFlag != 0 }
    }

    enum CodecError: Error, Equatable {
        case frameTooLarge
        case compressedFrame
    }

    static func envelope(_ payload: Data) -> Data {
        var data = Data(capacity: payload.count + 5)
        data.append(0)
        let length = UInt32(payload.count)
        data.append(UInt8(truncatingIfNeeded: length >> 24))
        data.append(UInt8(truncatingIfNeeded: length >> 16))
        data.append(UInt8(truncatingIfNeeded: length >> 8))
        data.append(UInt8(truncatingIfNeeded: length))
        data.append(payload)
        return data
    }

    struct Decoder {
        private var header: [UInt8] = []
        private var payload = Data()
        private var expectedLength = 0

        mutating func push(_ byte: UInt8) throws -> Frame? {
            if header.count < 5 {
                header.append(byte)
                guard header.count == 5 else { return nil }
                if header[0] & ConnectStreamCodec.compressedFlag != 0 {
                    throw CodecError.compressedFrame
                }
                expectedLength = Int(header[1]) << 24 | Int(header[2]) << 16 | Int(header[3]) << 8 | Int(header[4])
                guard expectedLength <= ConnectStreamCodec.maxFrameLength else {
                    throw CodecError.frameTooLarge
                }
                payload.removeAll(keepingCapacity: true)
                payload.reserveCapacity(expectedLength)
                return expectedLength == 0 ? finishFrame() : nil
            }
            payload.append(byte)
            return payload.count == expectedLength ? finishFrame() : nil
        }

        private mutating func finishFrame() -> Frame {
            let frame = Frame(flags: header[0], payload: payload)
            header.removeAll(keepingCapacity: true)
            payload = Data()
            expectedLength = 0
            return frame
        }
    }

    static func endOfStreamError(_ payload: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let error = object["error"] as? [String: Any],
              !error.isEmpty
        else {
            return nil
        }
        return try? JSONSerialization.data(withJSONObject: error)
    }

    static func httpStatus(forErrorBody body: Data) -> Int {
        let code = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["code"] as? String
        switch code {
        case "unauthenticated": return 401
        case "permission_denied": return 403
        case "not_found": return 404
        case "resource_exhausted": return 429
        case "invalid_argument", "failed_precondition", "out_of_range": return 400
        case "unimplemented": return 501
        case "unavailable": return 503
        case "deadline_exceeded": return 504
        default: return 500
        }
    }
}

enum VicuProtoJSON {
    static func parseTimestamp(_ text: String?) -> Date? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return AlpacaDateParser.date(trimmed)
    }

    static func formatTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    static func canonicalDecimalString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        guard Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")) != nil else {
            return nil
        }
        return trimmed
    }

    static func requestDecimalString(_ raw: String?) throws -> String? {
        guard let trimmed = nonEmptyString(raw) else {
            return nil
        }
        guard trimmed.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?/) != nil else {
            throw APIClientError.underlying(L10n.API.unexpected(locale: AppLocale.current))
        }
        return trimmed
    }

    static func nonEmptyString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}

extension KeyedDecodingContainer {
    func decodeProtoInt64IfPresent(forKey key: Key) -> Int64? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else {
            return nil
        }
        if let intValue = try? decode(Int64.self, forKey: key) {
            return intValue
        }
        if let text = try? decode(String.self, forKey: key) {
            return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func decodeProtoDoubleIfPresent(forKey key: Key) -> Double? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else {
            return nil
        }
        if let value = try? decode(Double.self, forKey: key), value.isFinite {
            return value
        }
        if let text = try? decode(String.self, forKey: key),
           let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
           value.isFinite {
            return value
        }
        return nil
    }
}
