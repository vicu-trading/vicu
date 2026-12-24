import Foundation

enum TechnicalPatternKind: String, CaseIterable, Hashable, Sendable {
    case doubleBottom = "double_bottom"
    case doubleTop = "double_top"
    case inverseHeadShoulders = "inverse_head_shoulders"
    case headShoulders = "head_shoulders"
    case ascendingTriangle = "ascending_triangle"
    case descendingTriangle = "descending_triangle"
    case symmetricalTriangle = "symmetrical_triangle"
    case risingWedge = "rising_wedge"
    case fallingWedge = "falling_wedge"
    case risingChannel = "rising_channel"
    case fallingChannel = "falling_channel"
    case rectangle
    case bullFlag = "bull_flag"
    case bearFlag = "bear_flag"
    case cupHandle = "cup_handle"
    case goldenCross = "golden_cross"
    case deathCross = "death_cross"
    case bollingerSqueeze = "bollinger_squeeze"

    var isIndicator: Bool {
        switch self {
        case .goldenCross, .deathCross, .bollingerSqueeze: true
        default: false
        }
    }

    var isChannel: Bool {
        self == .risingChannel || self == .fallingChannel
    }
}

enum TechnicalPatternStage: Hashable, Sendable {
    case forming
    case brokeUp(index: Int)
    case brokeDown(index: Int)
    case crossed(index: Int)

    var eventIndex: Int? {
        switch self {
        case .forming: nil
        case .brokeUp(let index), .brokeDown(let index), .crossed(let index): index
        }
    }
}

struct TechnicalPoint: Hashable, Sendable {
    let index: Double
    let price: Double

    init(index: Double, price: Double) {
        self.index = index
        self.price = price
    }

    init(index: Int, price: Double) {
        self.init(index: Double(index), price: price)
    }
}

struct TechnicalPatternLine: Hashable, Sendable {
    enum Role: Hashable, Sendable {
        case outline
        case trigger
        case fastAverage
        case slowAverage
    }

    let role: Role
    let points: [TechnicalPoint]
}

struct TechnicalPatternLevel: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case resistance
        case support
        case target
        case invalidation
        case fastAverage = "fast_average"
        case slowAverage = "slow_average"
    }

    let kind: Kind
    let price: Double
}

struct TechnicalPattern: Identifiable, Hashable, Sendable {
    let kind: TechnicalPatternKind
    let stage: TechnicalPatternStage
    let span: ClosedRange<Int>
    let lines: [TechnicalPatternLine]
    let area: [TechnicalPoint]
    let anchors: [TechnicalPoint]
    let levels: [TechnicalPatternLevel]
    let quality: Double

    var id: TechnicalPatternKind { kind }

    func level(_ kind: TechnicalPatternLevel.Kind) -> Double? {
        levels.first { $0.kind == kind }?.price
    }
}
