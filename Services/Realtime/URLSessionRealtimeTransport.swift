import Foundation

struct URLSessionRealtimeTransport: RealtimeTransport {
    let connect: VicuConnectTransport
    var urlSession = URLSession(configuration: .default)

    func open() async throws -> any RealtimeSocket {
        try Task.checkCancellation()
        let coordinator = connect.sessionCoordinator
        let generation = await coordinator.currentGeneration()
        let request = try await connect.signedWebSocketUpgradeRequest()
        try Task.checkCancellation()
        let task = urlSession.webSocketTask(with: request)
        task.resume()
        return URLSessionRealtimeSocket(task: task, session: .init(coordinator: coordinator, generation: generation))
    }

    func refreshSession() async throws {
        _ = try await connect.sessionCoordinator.refreshSessionSingleFlight()
    }
}

struct PublicNoticeTransport: RealtimeTransport {
    let baseURL: URL
    private static let urlSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()

    func open() async throws -> any RealtimeSocket {
        try Task.checkCancellation()
        let url = APIPaths.VicuServer.webSocketBaseURL(from: baseURL)
            .appendingPathComponent(APIPaths.VicuServer.Notices.publicWebSocket)
        var request = URLRequest(url: url)
        #if DEBUG
        request = DevHeaderRules.apply(to: request)
        #endif
        let task = Self.urlSession.webSocketTask(with: request)
        task.resume()
        return URLSessionRealtimeSocket(task: task, session: nil)
    }

    func refreshSession() async throws {
        throw RealtimeFailure.forbidden
    }
}

struct URLSessionRealtimeSocket: RealtimeSocket {
    struct Session {
        let coordinator: VicuSessionCoordinator
        let generation: UInt64
    }

    let task: URLSessionWebSocketTask
    let session: Session?

    func send(_ text: String) {
        task.send(.string(text)) { [task] error in
            if error != nil, task.closeCode == .invalid, (task.response as? HTTPURLResponse)?.statusCode == 101 {
                task.cancel()
            }
        }
    }

    func receive() async throws -> Data {
        do {
            return switch try await task.receive() {
            case .string(let text): Data(text.utf8)
            case .data(let data): data
            @unknown default: Data()
            }
        } catch {
            try Task.checkCancellation()
            if let session, task.closeCode == .policyViolation, task.closeReason == Data("SESSION_ENDED".utf8) {
                await session.coordinator.clearSessionAndDeviceKey(expectedGeneration: session.generation, notifyInvalidation: true)
                throw RealtimeFailure.sessionMissing
            }
            let response = task.response as? HTTPURLResponse
            if session == nil, response?.statusCode == 404 {
                throw RealtimeFailure.unsupported
            }
            throw Self.failure(
                statusCode: response?.statusCode,
                closeCode: task.closeCode,
                retryAfter: response?.value(forHTTPHeaderField: "Retry-After"),
                error: error
            )
        }
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }

    static func failure(
        statusCode: Int?,
        closeCode: URLSessionWebSocketTask.CloseCode,
        retryAfter: String?,
        error: any Error
    ) -> RealtimeFailure {
        switch (statusCode, closeCode) {
        case (401, _): .sessionExpired
        case (403, _): .forbidden
        case (429, _): .rateLimited(retryAfter: RetryAfterParser.parse(retryAfter).map { .seconds($0) })
        case (_, .policyViolation): .sessionExpired
        default: RealtimeFailure(error)
        }
    }
}
