import Foundation
import RxSwift
import Synchronization

final class DepthPoller: Sendable {
    private struct State {
        var isSuspended = false
        var streams: [String: SharedDepth] = [:]
    }

    private let connect: VicuConnectTransport
    private let interval: Duration
    private let state = Mutex(State())

    init(connect: VicuConnectTransport, interval: Duration = .seconds(3)) {
        self.connect = connect
        self.interval = interval
    }

    func setSuspended(_ suspended: Bool) {
        state.withLock { $0.isSuspended = suspended }
    }

    func quotes(symbol: String) -> Observable<AlpacaRealtimeQuote> {
        state.withLock { state in
            if let shared = state.streams[symbol] { return shared.quotes }
            let shared = SharedDepth(quotes: poll(symbol: symbol).share(replay: 1, scope: .whileConnected))
            state.streams[symbol] = shared
            return shared.quotes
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
                    if !self.state.withLock(\.isSuspended) {
                        do {
                            if let quote = try await self.fetch(symbol: symbol), !quote.hasSameDepth(as: last), !Task.isCancelled {
                                last = quote
                                sink.observer.onNext(AlpacaRealtimeQuote(symbol: symbol, quote: quote))
                            }
                        } catch VicuServerError.unauthenticatedSession {
                            return
                        } catch let error as VicuServerError where error.statusCode == 403 {
                            return
                        } catch let error as VicuServerError where error.isRateLimited {
                            pause = .seconds(error.retryAfterInterval ?? 30)
                        } catch {
                            if error.isRequestCancellation { return }
                        }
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
