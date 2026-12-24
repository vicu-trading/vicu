import Foundation
import SwiftUI

extension AppModel {
    private static let newSessionReadInterval: TimeInterval = 300

    fileprivate var holdingPriceScope: [String] {
        guard let context = activeAccountContext, vicuSession?.ready == true else { return [] }
        return [context.identityID] + portfolio.positions.map(\.symbol).sorted()
    }

    func cancelHoldingPrices() {
        holdingPriceTask?.cancel()
        holdingPriceTask = nil
        holdingPriceFeedScope = []
    }

    func followHoldingPrices() async {
        guard let context = activeAccountContext, !portfolio.positions.isEmpty else { return }
        let scope = holdingPriceScope
        holdingPriceFollowerCount += 1
        if holdingPriceFeedScope != scope || holdingPriceTask == nil {
            holdingPriceTask?.cancel()
            holdingPriceFeedScope = scope
            let positions = portfolio.positions
            holdingPriceTask = Task { @MainActor [weak self] in
                guard let self else { return }
                var lastRead: Date?
                await HoldingPriceFeed(realtime: services.realtime).follow(positions) { [weak self] update in
                    guard let self, !Task.isCancelled, isCurrentAccountContext(context) else { return }
                    if update.followsInterruption { portfolio.forgetPrices() }
                    portfolio.applyPrices(update.prices)
                    guard update.startsNewSession,
                          lastRead.map({ Date().timeIntervalSince($0) >= Self.newSessionReadInterval }) ?? true else { return }
                    lastRead = Date()
                    try? await refreshPositions()
                }
            }
        }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        await withTaskCancellationHandler {
            for await _ in stream {}
        } onCancel: {
            continuation.finish()
        }
        holdingPriceFollowerCount = max(holdingPriceFollowerCount - 1, 0)
        if holdingPriceFollowerCount == 0 {
            cancelHoldingPrices()
            if isCurrentAccountContext(context) {
                portfolio.forgetPrices()
            }
        }
    }
}

extension View {
    func followsHoldingPrices(in app: AppModel) -> some View {
        task(id: app.holdingPriceScope) {
            await app.followHoldingPrices()
        }
    }
}
