import Foundation

struct URLSessionRealtimeTransport: RealtimeTransport {
    let connect: VicuConnectTransport
    var urlSession = URLSession(configuration: .default)

    func open() async throws -> any RealtimeSocket {
        let task = urlSession.webSocketTask(with: try await connect.signedWebSocketUpgradeRequest())
        task.resume()
        return URLSessionRealtimeSocket(task: task)
    }

    func refreshSession() async throws {
        _ = try await connect.sessionCoordinator.refreshSessionSingleFlight()
    }
}

struct URLSessionRealtimeSocket: RealtimeSocket {
    let task: URLSessionWebSocketTask

    func send(_ text: String) {
        task.send(.string(text)) { [task] error in
            if error != nil {
                task.cancel(with: .abnormalClosure, reason: nil)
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
            let response = task.response as? HTTPURLResponse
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
        case (401, _), (_, .policyViolation): .sessionExpired
        case (403, _): .forbidden
        case (429, _): .rateLimited(retryAfter: RetryAfterParser.parse(retryAfter).map { .seconds($0) })
        default: RealtimeFailure(error)
        }
    }
}
