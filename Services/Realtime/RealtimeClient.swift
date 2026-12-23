import RxSwift

protocol RealtimeServicing: Sendable {
    func subscribe(
        to feeds: Set<RealtimeFeed>,
        receive: @escaping @Sendable (RealtimeEvent) -> Void
    ) -> RealtimeSubscription
    func quotes(symbols: [String], includesDepth: Bool) -> Observable<AssetRealtimeEvent>
    @MainActor func setSuspended(_ suspended: Bool)
    @MainActor func restart()
}

struct RealtimeClient: RealtimeServicing {
    private let connection: RealtimeConnection
    private let quoteChannel: QuoteChannel

    init(connect: VicuConnectTransport) {
        let connection = RealtimeConnection(transport: URLSessionRealtimeTransport(connect: connect))
        self.connection = connection
        quoteChannel = QuoteChannel(connection: connection, depth: DepthPoller(connect: connect))
    }

    func subscribe(
        to feeds: Set<RealtimeFeed>,
        receive: @escaping @Sendable (RealtimeEvent) -> Void
    ) -> RealtimeSubscription {
        connection.subscribe(to: feeds, receive: receive)
    }

    func quotes(symbols: [String], includesDepth: Bool) -> Observable<AssetRealtimeEvent> {
        quoteChannel.stream(symbols: symbols, includesDepth: includesDepth)
    }

    @MainActor func setSuspended(_ suspended: Bool) {
        connection.setSuspended(suspended)
        quoteChannel.depth.setSuspended(suspended)
    }

    @MainActor func restart() {
        connection.restart()
        quoteChannel.depth.restart()
    }
}

struct NoopRealtimeClient: RealtimeServicing {
    func subscribe(
        to feeds: Set<RealtimeFeed>,
        receive: @escaping @Sendable (RealtimeEvent) -> Void
    ) -> RealtimeSubscription {
        RealtimeSubscription {}
    }

    func quotes(symbols: [String], includesDepth: Bool) -> Observable<AssetRealtimeEvent> { .empty() }
    @MainActor func setSuspended(_ suspended: Bool) {}
    @MainActor func restart() {}
}
