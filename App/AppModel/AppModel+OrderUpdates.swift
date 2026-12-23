import Foundation
import RxSwift

struct OrderUpdate: Decodable, Equatable, Sendable {
    let identityID: String
    let orderID: String
    let status: String

    var hasFill: Bool {
        ["filled", "partially_filled"].contains(status) || hasFilledQuantity
    }

    private let hasFilledQuantity: Bool

    init(identityID: String, orderID: String, status: String, filledQuantity: String? = nil) {
        self.identityID = identityID
        self.orderID = orderID
        self.status = status
        hasFilledQuantity = filledQuantity.flatMap { Decimal(string: $0) }.map { $0 > 0 } ?? false
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            identityID: try container.decode(String.self, forKey: .identityID),
            orderID: try container.decode(String.self, forKey: .orderID),
            status: try container.decodeIfPresent(String.self, forKey: .status) ?? "",
            filledQuantity: try container.decodeIfPresent(String.self, forKey: .filledQuantity)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case identityID = "identity_id"
        case orderID = "order_id"
        case status
        case filledQuantity = "filled_quantity"
    }
}

struct OrderUpdateBatch: Equatable, Sendable {
    var updates: [String: OrderUpdate] = [:]
    var needsRefresh = false
}

@MainActor
final class OrderUpdateInbox {
    static let topicName = "orders"

    let changes: AsyncStream<Void>
    private(set) var isClosed = false

    private let signal: AsyncStream<Void>.Continuation
    private var batch = OrderUpdateBatch()
    private var hasSubscribed = false

    init() {
        (changes, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func receive(_ event: VicuMarketTopicEvent) {
        switch event {
        case .subscribed:
            guard hasSubscribed else {
                hasSubscribed = true
                return
            }
            batch.needsRefresh = true
        case .frame(let data):
            if let update = try? JSONDecoder().decode(OrderUpdate.self, from: data) {
                batch.updates["\(update.identityID):\(update.orderID)"] = update
            } else {
                batch.needsRefresh = true
            }
        case .connection(.disconnected):
            isClosed = true
        case .connection:
            return
        }
        signal.yield()
    }

    func reopen() {
        isClosed = false
    }

    func take() -> OrderUpdateBatch {
        defer { batch = OrderUpdateBatch() }
        return batch
    }
}

extension AppModel {
    private static let orderUpdateBatchLimit = 5
    private static let orderUpdateReconnectDelay: Duration = .seconds(2)
    private static let orderUpdateReconnectDelayLimit: Duration = .seconds(60)

    func followOrderUpdates() async {
        guard vicuSession?.ready == true, activeAccountContext != nil else { return }
        let inbox = OrderUpdateInbox()
        var subscription = subscribeToOrderUpdates(inbox)
        defer { subscription.dispose() }
        var delay = Self.orderUpdateReconnectDelay
        for await _ in inbox.changes {
            let batch = inbox.take()
            if batch != OrderUpdateBatch() {
                delay = Self.orderUpdateReconnectDelay
                await applyOrderUpdates(batch)
            }
            guard inbox.isClosed else { continue }
            subscription.dispose()
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            delay = min(delay * 2, Self.orderUpdateReconnectDelayLimit)
            inbox.reopen()
            subscription = subscribeToOrderUpdates(inbox)
        }
    }

    func applyOrderUpdates(_ batch: OrderUpdateBatch) async {
        guard let identityID = activeAccountContext?.identityID else { return }
        let updates = batch.updates.values.filter { $0.identityID == identityID }
        guard !batch.needsRefresh, updates.count <= Self.orderUpdateBatchLimit else {
            await refresh()
            return
        }
        for update in updates {
            do {
                let order = try await fetchOrderDetail(orderID: update.orderID)
                await liveActivities.orderDidChange(order)
            } catch where error.isRequestCancellation {
                return
            } catch {
                await refresh()
                return
            }
        }
        if updates.contains(where: \.hasFill) {
            try? await refreshPositions()
        }
    }

    private func subscribeToOrderUpdates(_ inbox: OrderUpdateInbox) -> any Disposable {
        services.vicuMarketStream.topic(OrderUpdateInbox.topicName)
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { event in
                MainActor.assumeIsolated {
                    inbox.receive(event)
                }
            })
    }
}
