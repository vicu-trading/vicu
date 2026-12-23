import RxSwift

protocol RealtimeServicing: Sendable {
    func subscribe(
        to feeds: Set<RealtimeFeed>,
        receive: @escaping @Sendable (RealtimeEvent) -> Void
    ) -> RealtimeSubscription
    func quotes(symbols: [String], includesDepth: Bool) -> Observable<AssetRealtimeEvent>
    func setSuspended(_ suspended: Bool)
    func restart()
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

    func setSuspended(_ suspended: Bool) {
        connection.setSuspended(suspended)
        quoteChannel.depth.setSuspended(suspended)
    }

    func restart() {
        connection.restart()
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
    func setSuspended(_ suspended: Bool) {}
    func restart() {}
}
