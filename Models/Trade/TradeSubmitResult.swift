struct UnconfirmedSubmission<Snapshot> {
    let snapshot: Snapshot
    let startedAt: ContinuousClock.Instant

    func mayRetry(at now: ContinuousClock.Instant = .now) -> Bool {
        now < startedAt.advanced(by: .seconds(540))
    }
}

enum TradeSubmitResult: Sendable {
    case success(AlpacaOrder)
    case failure(String)
    case rejected(String)
    case uncertain(String)
}
