import Foundation

struct TechnicalBreakout: Sendable {
    static let maximumAge = 10

    let index: Int?
    let target: Double

    init?(
        in series: TechnicalSeries,
        after start: Int,
        trigger: TechnicalTrendLine,
        floor: Double,
        height: Double,
        minimumRecovery: Double
    ) {
        guard start < series.lastIndex else { return nil }
        let following = (start + 1)...series.lastIndex
        guard !following.contains(where: { series.closes[$0] < floor }) else { return nil }

        guard let breakout = following.first(where: { series.closes[$0] > trigger.value(at: $0) }) else {
            let current = trigger.value(at: series.lastIndex)
            guard series.lastClose >= current - height * (1 - minimumRecovery) else { return nil }
            index = nil
            target = current + height
            return
        }
        let objective = trigger.value(at: breakout) + height
        guard series.lastIndex - breakout <= Self.maximumAge,
              series.lastClose >= trigger.value(at: series.lastIndex) - height * 0.1,
              !(breakout...series.lastIndex).contains(where: { series.highs[$0] >= objective }) else { return nil }
        index = breakout
        target = objective
    }
}
