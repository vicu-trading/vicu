import Foundation
import SwiftUI

extension AppModel {
    private static let newSessionReadInterval: TimeInterval = 300

    fileprivate var holdingPriceScope: [String] {
        guard let context = activeAccountContext, vicuSession?.ready == true else { return [] }
        return [context.identityID] + portfolio.positions.map(\.symbol).sorted()
    }

    func followHoldingPrices() async {
        guard let context = activeAccountContext, !portfolio.positions.isEmpty else { return }
        var lastRead: Date?
        await HoldingPriceFeed(realtime: services.realtime).follow(portfolio.positions) { update in
            guard !Task.isCancelled, isCurrentAccountContext(context) else { return }
            if update.followsInterruption { portfolio.forgetPrices() }
            portfolio.applyPrices(update.prices)
            guard update.startsNewSession,
                  lastRead.map({ Date().timeIntervalSince($0) >= Self.newSessionReadInterval }) ?? true else { return }
            lastRead = Date()
            try? await refreshPositions()
        }
        if isCurrentAccountContext(context) { portfolio.forgetPrices() }
    }
}

extension View {
    func followsHoldingPrices(in app: AppModel) -> some View {
        task(id: app.holdingPriceScope) {
            await app.followHoldingPrices()
        }
    }
}
