import Foundation

struct ReconnectPolicy: Sendable {
    var firstDelay: Duration = .seconds(1)
    var longestDelay: Duration = .seconds(30)
    var defaultRateLimitDelay: Duration = .seconds(30)
    var refusedDelay: Duration = .seconds(60)
    var unsupportedDelay: Duration = .seconds(300)

    func delay(after failure: RealtimeFailure, attempt: Int, jitter: Double) -> Duration {
        let backoff = min(longestDelay, firstDelay * (1 << min(max(attempt, 0), 10)))
        return switch failure {
        case .lost, .sessionExpired:
            backoff * (0.5 + jitter / 2)
        case .rateLimited(let retryAfter):
            max(backoff, retryAfter ?? defaultRateLimitDelay) * (1 + jitter / 4)
        case .sessionMissing, .forbidden:
            refusedDelay
        case .unsupported:
            unsupportedDelay * (1 + jitter / 4)
        }
    }
}
