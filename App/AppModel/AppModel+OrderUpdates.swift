import Foundation

extension AppModel {
    private static let orderUpdateBatchLimit = 5

    func followOrderUpdates() async {
        guard vicuSession?.ready == true, activeAccountContext != nil else { return }
        for await update in LiveUpdates(topic: .orders, realtime: services.realtime)
        where update.needsRead || !update.frames.isEmpty {
            await applyOrderUpdates(update)
            guard !Task.isCancelled else { return }
            await reloadOtherAccountHoldings(
                of: update.needsRead ? Set(otherAccountHoldings.keys) : Set(update.frames.filter(\.hasFill).map(\.identityID))
            )
        }
    }

    func applyOrderUpdates(_ update: LiveUpdate<OrderUpdate>) async {
        guard !Task.isCancelled, let context = activeAccountContext else { return }
        let changes = update.frames.filter { $0.identityID == context.identityID }
        let isLive = update.isLive && !update.needsRead
        let statuses = isLive ? Dictionary(changes.map { ($0.orderID, $0.status) }, uniquingKeysWith: OrderFeedbackPolicy.settled) : [:]
        for (orderID, status) in statuses {
            AppFeedback.shared.holdSubmission(identityID: context.identityID, id: orderID, for: status)
        }
        var known = Set<String>()
        let orderIDs = changes.map(\.orderID).filter { known.insert($0).inserted }
        guard !update.needsRead, orderIDs.count <= Self.orderUpdateBatchLimit else {
            await refresh()
            announce(orderIDs, statuses: statuses, in: context)
            return
        }
        for (index, orderID) in orderIDs.enumerated() {
            guard !Task.isCancelled, isCurrentAccountContext(context) else { return }
            do {
                let order = try await fetchOrderDetail(orderID: orderID)
                try Task.checkCancellation()
                announce([orderID], statuses: statuses, in: context)
                await liveActivities.orderDidChange(order)
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled, isCurrentAccountContext(context) else { return }
                await refresh()
                announce(Array(orderIDs[index...]), statuses: statuses, in: context)
                return
            }
        }
        if !Task.isCancelled, isCurrentAccountContext(context), changes.contains(where: \.affectsBalances) {
            try? await refreshPositions()
        }
    }

    private func announce(_ orderIDs: [String], statuses: [String: String], in context: ActiveAccountContext) {
        guard !Task.isCancelled, isCurrentAccountContext(context) else { return }
        let feedback = AppFeedback.shared
        let now = services.sessionCoordinator.signer.clock.serverNow()
        for orderID in orderIDs {
            guard let status = statuses[orderID] else { continue }
            if let order = portfolio.orders.first(where: { $0.id == orderID }), let current = order.status {
                let settled = OrderFeedbackPolicy.settled(status, current)
                feedback.order(
                    identityID: context.identityID, id: orderID, status: settled,
                    changedAt: settled == current ? order.outcomeDate : nil, now: now
                )
            } else if feedback.isTracking(identityID: context.identityID, id: orderID) {
                feedback.order(identityID: context.identityID, id: orderID, status: status)
            }
        }
    }
}
