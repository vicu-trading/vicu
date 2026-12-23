import Foundation
import RxSwift
import Synchronization

final class DepthPoller: Sendable {
    private let connect: VicuConnectTransport
    private let interval: Duration
    private let lifecycle = Lifecycle()

    init(connect: VicuConnectTransport, interval: Duration = .seconds(3)) {
        self.connect = connect
        self.interval = interval
    }

    @MainActor
    func setSuspended(_ suspended: Bool) {
        guard suspended != lifecycle.suspended else { return }
        lifecycle.suspended = suspended
        lifecycle.session.onNext(suspended ? nil : Session())
    }

    @MainActor
    func restart() {
        if !lifecycle.suspended { lifecycle.session.onNext(Session()) }
    }

    func quotes(symbol: String) -> Observable<AlpacaRealtimeQuote> {
        lifecycle.session.flatMapLatest { [weak self] session -> Observable<AlpacaRealtimeQuote> in
            guard let self, let session else { return .empty() }
            return session.shared(symbol: symbol) { self.poll(symbol: symbol) }
        }
    }

    private final class Lifecycle: @unchecked Sendable {
        @MainActor var suspended = false
        let session = BehaviorSubject<Session?>(value: Session())
    }

    private final class Session: Sendable {
        private let streams = Mutex<[String: SharedDepth]>([:])

        func shared(symbol: String, create: () -> Observable<AlpacaRealtimeQuote>) -> Observable<AlpacaRealtimeQuote> {
            let shared = streams.withLock { streams in
                var stream = streams[symbol] ?? SharedDepth(quotes: create().share(replay: 1, scope: .whileConnected))
                stream.count += 1
                streams[symbol] = stream
                return stream
            }
            return shared.quotes.do(onDispose: { [weak self] in
                self?.streams.withLock { streams in
                    streams[symbol]?.count -= 1
                    if streams[symbol]?.count == 0 { streams[symbol] = nil }
                }
            })
        }
    }

    private func poll(symbol: String) -> Observable<AlpacaRealtimeQuote> {
        Observable.create { [weak self] observer in
            let sink = SharedObserver(observer: observer)
            let task = Task { [weak self] in
                var last: AlpacaStockQuote?
                while !Task.isCancelled {
                    guard let self else { return }
                    var pause = self.interval
                    do {
                        if let quote = try await self.fetch(symbol: symbol), !quote.hasSameDepth(as: last), !Task.isCancelled {
                            last = quote
                            sink.observer.onNext(AlpacaRealtimeQuote(symbol: symbol, quote: quote))
                        }
                    } catch let error as VicuServerError where error.statusCode == 401 || error.statusCode == 403 {
                        pause = .seconds(60)
                    } catch let error as VicuServerError where error.isRateLimited {
                        pause = max(pause, .seconds(error.retryAfterInterval ?? 30))
                    } catch {
                        if Task.isCancelled { return }
                    }
                    try? await Task.sleep(for: pause)
                }
            }
            return Disposables.create { task.cancel() }
        }
    }

    private func fetch(symbol: String) async throws -> AlpacaStockQuote? {
        let response: VicuDepthResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Market.getDepth,
            body: VicuSingleSymbolRequestDTO(symbol: symbol),
            auth: .requiredAppSession,
            retryPolicy: .onStaleConnection
        )
        return response.toBestStockQuote(
            symbol: symbol,
            timestamp: VicuProtoJSON.formatTimestamp(connect.signer.clock.serverNow())
        )
    }
}

private struct SharedDepth: @unchecked Sendable {
    var count = 0
    let quotes: Observable<AlpacaRealtimeQuote>
}

private struct SharedObserver: @unchecked Sendable {
    let observer: AnyObserver<AlpacaRealtimeQuote>
}

private extension AlpacaStockQuote {
    func hasSameDepth(as other: AlpacaStockQuote?) -> Bool {
        guard let other else { return false }
        return askPrice == other.askPrice && askSize == other.askSize
            && bidPrice == other.bidPrice && bidSize == other.bidSize
    }
}

private extension AlpacaRealtimeQuote {
    init(symbol: String, quote: AlpacaStockQuote) {
        self.init(
            symbol: symbol,
            askExchange: quote.askExchange,
            askPrice: quote.askPrice,
            askSize: quote.askSize,
            bidExchange: quote.bidExchange,
            bidPrice: quote.bidPrice,
            bidSize: quote.bidSize,
            conditions: quote.conditions,
            timestamp: quote.timestamp,
            tape: quote.tape
        )
    }
}
