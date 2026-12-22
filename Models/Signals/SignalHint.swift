import Foundation

struct SignalHint: Equatable, Sendable {
    let signalID: String
    let horizon: SignalHorizon

    private static let freshBars: [(horizon: SignalHorizon, bars: Int)] = [(.medium, 5), (.short, 2)]

    static func resolve(
        signals: SymbolSignals?,
        price: Decimal?,
        dismissedSignalIDs: [String]
    ) -> SignalHint? {
        guard let signals else { return nil }
        for (horizon, bars) in freshBars {
            guard let signal = signals.signal(for: horizon),
                  signal.isAvailable, !signal.isWeekly, signal.action == .buy,
                  !signal.signalID.isEmpty, signal.barsHeld <= bars,
                  !dismissedSignalIDs.contains(signal.signalID) else { continue }
            if let riskLine = signal.riskLine, riskLine > 0, (price ?? signal.lastClose) <= riskLine { continue }
            return SignalHint(signalID: signal.signalID, horizon: horizon)
        }
        return nil
    }
}
