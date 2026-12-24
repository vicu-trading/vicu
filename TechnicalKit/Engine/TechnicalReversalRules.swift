import Foundation

enum TechnicalReversalRules {
    private static let minimumRelativeHeight = 0.06

    static func windows(of size: Int, in pivots: [TechnicalPivot]) -> [[TechnicalPivot]] {
        (0...2).compactMap { skipped in
            let end = pivots.count - skipped
            guard end >= size, !pivots[end - 1].isHigh else { return nil }
            return Array(pivots[(end - size)..<end])
        }
    }

    static func isTall(_ height: Double, around price: Double, in series: TechnicalSeries) -> Bool {
        height >= series.range * 3 && height >= abs(price) * minimumRelativeHeight
    }

    static func crossing(of price: Double, from start: TechnicalPivot, to end: TechnicalPivot) -> Int {
        let delta = start.price - end.price
        guard delta != 0, delta.isFinite else { return start.index }
        let progress = (start.price - price) / delta
        return start.index + Int((Double(end.index - start.index) * min(max(progress, 0), 1)).rounded())
    }
}
