import Foundation

extension AppModel {
    private static let orderUpdateBatchLimit = 5

    func followOrderUpdates() async {
        guard vicuSession?.ready == true, activeAccountContext != nil else { return }
        for await update in LiveUpdates(topic: .orders, realtime: services.realtime)
        where update.needsRead || !update.frames.isEmpty {
            await applyOrderUpdates(update)
        }
    }

    func applyOrderUpdates(_ update: LiveUpdate<OrderUpdate>) async {
        guard let identityID = activeAccountContext?.identityID else { return }
        let changes = Dictionary(
            update.frames.filter { $0.identityID == identityID }.map { ($0.orderID, $0) },
            uniquingKeysWith: { _, latest in latest }
        ).values
        guard !update.needsRead, changes.count <= Self.orderUpdateBatchLimit else {
            await refresh()
            return
        }
        for change in changes {
            do {
                let order = try await fetchOrderDetail(orderID: change.orderID)
                await liveActivities.orderDidChange(order)
            } catch where error.isRequestCancellation {
                return
            } catch {
                await refresh()
                return
            }
        }
        if changes.contains(where: \.hasFill) {
            try? await refreshPositions()
        }
    }
}
