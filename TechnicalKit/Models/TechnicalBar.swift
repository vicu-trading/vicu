import Foundation

struct TechnicalBar: Equatable, Hashable, Sendable {
    let date: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double

    var isValid: Bool {
        open.isFinite && high.isFinite && low.isFinite && close.isFinite && volume.isFinite
            && open > 0 && high > 0 && low > 0 && close > 0 && volume >= 0
    }
}
