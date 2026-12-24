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
        let orderIDs = Set(changes.map(\.orderID))
        guard !update.needsRead, orderIDs.count <= Self.orderUpdateBatchLimit else {
            await refresh()
            return
        }
        for orderID in orderIDs {
            guard !Task.isCancelled, isCurrentAccountContext(context) else { return }
            do {
                let order = try await fetchOrderDetail(orderID: orderID)
                try Task.checkCancellation()
                await liveActivities.orderDidChange(order)
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled, isCurrentAccountContext(context) else { return }
                await refresh()
                return
            }
        }
        if !Task.isCancelled, isCurrentAccountContext(context), changes.contains(where: \.affectsBalances) {
            try? await refreshPositions()
        }
    }
}
