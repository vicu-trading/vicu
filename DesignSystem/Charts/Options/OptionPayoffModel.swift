import CoreGraphics
import Foundation

enum OptionPayoffSide: Equatable, Sendable {
    case long
    case short
}

private func exactDecimal(from value: Double) -> Decimal {
    guard value.isFinite else {
        return .nan
    }
    return Decimal(string: String(value)) ?? Decimal(value)
}

private func doubleValue(_ value: Decimal) -> Double {
    NSDecimalNumber(decimal: value).doubleValue
}

struct OptionPayoffLeg: Equatable, Sendable {
    let right: OptionRight
    let side: OptionPayoffSide
    let strikeDecimal: Decimal
    let premiumDecimal: Decimal
    let ratio: Int

    var strike: Double {
        doubleValue(strikeDecimal)
    }

    var premium: Double {
        doubleValue(premiumDecimal)
    }

    init(
        right: OptionRight,
        side: OptionPayoffSide,
        strike: Decimal,
        premium: Decimal,
        ratio: Int = 1
    ) {
        self.right = right
        self.side = side
        self.strikeDecimal = strike
        self.premiumDecimal = premium
        self.ratio = max(1, ratio)
    }

    init(
        right: OptionRight,
        side: OptionPayoffSide,
        strike: Double,
        premium: Double,
        ratio: Int = 1
    ) {
        self.init(
            right: right,
            side: side,
            strike: exactDecimal(from: strike),
            premium: exactDecimal(from: premium),
            ratio: ratio
        )
    }

    func expirationPnLPerShareDecimal(at underlyingPrice: Decimal) -> Decimal {
        let intrinsic: Decimal = switch right {
        case .call: max(underlyingPrice - strikeDecimal, 0)
        case .put: max(strikeDecimal - underlyingPrice, 0)
        }
        let perContract = side == .long ? intrinsic - premiumDecimal : premiumDecimal - intrinsic
        return perContract * Decimal(ratio)
    }
}

struct OptionPayoffStock: Equatable, Sendable {
    let costBasisDecimal: Decimal
    let ratioDecimal: Decimal

    var costBasis: Double {
        doubleValue(costBasisDecimal)
    }

    var ratio: Double {
        doubleValue(ratioDecimal)
    }

    init(costBasis: Decimal, ratio: Decimal = 1) {
        self.costBasisDecimal = costBasis
        self.ratioDecimal = ratio
    }

    init(costBasis: Double, ratio: Double = 1) {
        self.init(costBasis: exactDecimal(from: costBasis), ratio: exactDecimal(from: ratio))
    }
}

struct OptionPayoffSpec: Equatable, Sendable {
    let legs: [OptionPayoffLeg]
    let stock: OptionPayoffStock?
    let contracts: Int
    let multiplierDecimal: Decimal
    let underlyingPriceDecimal: Decimal?
    let currencyCode: String
    let isSimulatedPreview: Bool

    var multiplier: Double {
        doubleValue(multiplierDecimal)
    }

    var underlyingPrice: Double? {
        underlyingPriceDecimal.map(doubleValue)
    }

    init(
        legs: [OptionPayoffLeg],
        stock: OptionPayoffStock? = nil,
        contracts: Int,
        multiplier: Decimal = 100,
        underlyingPrice: Decimal? = nil,
        currencyCode: String = "USD",
        isSimulatedPreview: Bool = false
    ) {
        self.legs = legs
        self.stock = stock
        self.contracts = max(1, contracts)
        self.multiplierDecimal = multiplier
        self.underlyingPriceDecimal = underlyingPrice.flatMap { (!$0.isNaN && $0 > 0) ? $0 : nil }
        self.currencyCode = currencyCode
        self.isSimulatedPreview = isSimulatedPreview
    }

    init(
        legs: [OptionPayoffLeg],
        stock: OptionPayoffStock? = nil,
        contracts: Int,
        multiplier: Double,
        underlyingPrice: Double?,
        currencyCode: String = "USD",
        isSimulatedPreview: Bool = false
    ) {
        self.init(
            legs: legs,
            stock: stock,
            contracts: contracts,
            multiplier: exactDecimal(from: multiplier),
            underlyingPrice: underlyingPrice.flatMap { ($0.isFinite && $0 > 0) ? exactDecimal(from: $0) : nil },
            currencyCode: currencyCode,
            isSimulatedPreview: isSimulatedPreview
        )
    }

    init(
        right: OptionRight,
        side: OptionPayoffSide,
        strike: Decimal,
        premium: Decimal,
        contracts: Int,
        multiplier: Decimal = 100,
        underlyingPrice: Decimal? = nil,
        currencyCode: String = "USD",
        isSimulatedPreview: Bool = false
    ) {
        self.init(
            legs: [OptionPayoffLeg(right: right, side: side, strike: strike, premium: premium)],
            contracts: contracts,
            multiplier: multiplier,
            underlyingPrice: underlyingPrice,
            currencyCode: currencyCode,
            isSimulatedPreview: isSimulatedPreview
        )
    }

    init(
        right: OptionRight,
        side: OptionPayoffSide,
        strike: Double,
        premium: Double,
        contracts: Int,
        multiplier: Double = 100,
        underlyingPrice: Double? = nil,
        currencyCode: String = "USD",
        isSimulatedPreview: Bool = false
    ) {
        self.init(
            legs: [OptionPayoffLeg(right: right, side: side, strike: strike, premium: premium)],
            contracts: contracts,
            multiplier: multiplier,
            underlyingPrice: underlyingPrice,
            currencyCode: currencyCode,
            isSimulatedPreview: isSimulatedPreview
        )
    }

    var isSingleLeg: Bool {
        legs.count == 1 && stock == nil
    }

    var isValid: Bool {
        guard !legs.isEmpty, contracts > 0, !multiplierDecimal.isNaN, multiplierDecimal > 0 else {
            return false
        }
        let legsAreValid = legs.allSatisfy {
            !$0.strikeDecimal.isNaN && $0.strikeDecimal > 0
                && !$0.premiumDecimal.isNaN && $0.premiumDecimal >= 0
        }
        let stockIsValid = stock.map {
            !$0.costBasisDecimal.isNaN && !$0.ratioDecimal.isNaN && $0.ratioDecimal > 0
        } ?? true
        return legsAreValid && stockIsValid && (!isSingleLeg || legs[0].premiumDecimal > 0)
    }

    var strikesDecimal: [Decimal] {
        Array(Set(legs.map(\.strikeDecimal))).sorted()
    }

    var strikes: [Double] {
        strikesDecimal.map(doubleValue)
    }

    var totalMultiplierDecimal: Decimal {
        Decimal(contracts) * multiplierDecimal
    }

    var netPremiumPerShareDecimal: Decimal {
        legs.reduce(Decimal.zero) { total, leg in
            total + (leg.side == .long ? leg.premiumDecimal : -leg.premiumDecimal) * Decimal(leg.ratio)
        }
    }

    var netPremiumPerShare: Double {
        doubleValue(netPremiumPerShareDecimal)
    }

    var totalPremiumDecimal: Decimal {
        abs(netPremiumPerShareDecimal) * totalMultiplierDecimal
    }

    var totalPremium: Double {
        doubleValue(totalPremiumDecimal)
    }
}

enum OptionPayoffBound: Equatable, Sendable {
    case finite(Double)
    case unlimited
}

enum OptionPayoffBoundDecimal: Equatable, Sendable {
    case finite(Decimal)
    case unlimited

    var doubleBound: OptionPayoffBound {
        switch self {
        case .finite(let value): .finite(doubleValue(value))
        case .unlimited: .unlimited
        }
    }
}

struct OptionPayoffMetrics: Equatable, Sendable {
    let breakevensDecimal: [Decimal]
    let maxProfitDecimal: OptionPayoffBoundDecimal
    let maxLossDecimal: OptionPayoffBoundDecimal
    let spotPnLDecimal: Decimal?
    let breakevens: [Double]
    let maxProfit: OptionPayoffBound
    let maxLoss: OptionPayoffBound
    let spotPnL: Double?
    let priceMin: Double
    let priceMax: Double
    let pnlMin: Double
    let pnlMax: Double

    var breakeven: Double? {
        breakevens.first
    }
}

struct OptionPayoffScrubSample: Equatable, Sendable {
    let underlyingPrice: Double
    let expirationPnL: Double
    let returnFraction: Double?
    let normalizedX: CGFloat
    let snappedAnchor: OptionPayoffAnchor?
}

enum OptionPayoffAnchor: Equatable, Sendable {
    case strike
    case breakeven
    case spot
}

enum OptionPayoffEngine {
    static func expirationPnLDecimal(spec: OptionPayoffSpec, at underlyingPrice: Decimal) -> Decimal {
        let clampedS = max(Decimal.zero, underlyingPrice)
        var perShare = spec.legs.reduce(Decimal.zero) {
            $0 + $1.expirationPnLPerShareDecimal(at: clampedS)
        }
        if let stock = spec.stock {
            perShare += (clampedS - stock.costBasisDecimal) * stock.ratioDecimal
        }
        return perShare * spec.totalMultiplierDecimal
    }

    static func expirationPnL(spec: OptionPayoffSpec, at underlyingPrice: Double) -> Double {
        doubleValue(expirationPnLDecimal(spec: spec, at: exactDecimal(from: underlyingPrice)))
    }

    static func computeMetrics(for spec: OptionPayoffSpec) -> OptionPayoffMetrics {
        let strikesDecimal = spec.strikesDecimal
        let kinks = [Decimal.zero] + strikesDecimal
        let kinkPnLs = kinks.map { expirationPnLDecimal(spec: spec, at: $0) }

        var callContracts = spec.stock?.ratioDecimal ?? Decimal.zero
        for leg in spec.legs where leg.right == .call {
            callContracts += Decimal(leg.side == .long ? leg.ratio : -leg.ratio)
        }
        let upsideSlope = callContracts * spec.totalMultiplierDecimal

        let maxProfitDecimal: OptionPayoffBoundDecimal = upsideSlope > 0
            ? .unlimited
            : .finite(kinkPnLs.max() ?? .zero)
        let maxLossDecimal: OptionPayoffBoundDecimal = upsideSlope < 0
            ? .unlimited
            : .finite(kinkPnLs.min() ?? .zero)

        let breakevensDecimal = computeBreakevens(
            kinks: kinks,
            kinkPnLs: kinkPnLs,
            upsideSlope: upsideSlope
        )
        let breakevens = breakevensDecimal.map(doubleValue)
        let strikes = strikesDecimal.map(doubleValue)
        let (priceMin, priceMax) = computePriceDomain(spec: spec, strikes: strikes, breakevens: breakevens)

        var cornerCandidates: [Double] = [priceMin, priceMax]
        cornerCandidates.append(contentsOf: strikes)
        cornerCandidates.append(contentsOf: breakevens)
        if let spot = spec.underlyingPrice {
            cornerCandidates.append(spot)
        }
        let cornerPrices = cornerCandidates.filter { $0 >= priceMin && $0 <= priceMax }
        let cornerPnLs = cornerPrices.map { expirationPnL(spec: spec, at: $0) }

        let rawMinPnL = min(0, cornerPnLs.min() ?? -spec.totalPremium)
        let rawMaxPnL = max(0, cornerPnLs.max() ?? spec.totalPremium)
        let span = max(rawMaxPnL - rawMinPnL, max(spec.totalPremium * 0.5, 10))
        let verticalPadding = span * 0.16

        let spotPnLDecimal = spec.underlyingPriceDecimal.map {
            expirationPnLDecimal(spec: spec, at: $0)
        }

        return OptionPayoffMetrics(
            breakevensDecimal: breakevensDecimal,
            maxProfitDecimal: maxProfitDecimal,
            maxLossDecimal: maxLossDecimal,
            spotPnLDecimal: spotPnLDecimal,
            breakevens: breakevens,
            maxProfit: maxProfitDecimal.doubleBound,
            maxLoss: maxLossDecimal.doubleBound,
            spotPnL: spotPnLDecimal.map(doubleValue),
            priceMin: priceMin,
            priceMax: priceMax,
            pnlMin: rawMinPnL - verticalPadding,
            pnlMax: rawMaxPnL + verticalPadding
        )
    }

    static func scrubSample(
        spec: OptionPayoffSpec,
        metrics: OptionPayoffMetrics,
        normalizedX: CGFloat
    ) -> OptionPayoffScrubSample {
        let clampedNorm = min(max(normalizedX, 0), 1)
        let priceSpan = max(metrics.priceMax - metrics.priceMin, 0.01)
        var resolvedPrice = metrics.priceMin + Double(clampedNorm) * priceSpan
        var snappedAnchor: OptionPayoffAnchor?

        let snapThreshold = priceSpan * 0.022
        var candidates: [(OptionPayoffAnchor, Double)] = []
        for breakeven in metrics.breakevens {
            candidates.append((.breakeven, breakeven))
        }
        for strike in spec.strikes {
            candidates.append((.strike, strike))
        }
        if let spot = spec.underlyingPrice {
            candidates.append((.spot, spot))
        }

        var bestDistance = snapThreshold
        for (anchor, target) in candidates {
            guard target >= metrics.priceMin, target <= metrics.priceMax else { continue }
            let distance = abs(resolvedPrice - target)
            if distance < bestDistance {
                bestDistance = distance
                resolvedPrice = target
                snappedAnchor = anchor
            }
        }

        let snappedNorm = CGFloat((resolvedPrice - metrics.priceMin) / priceSpan)
        let pnl = snappedAnchor == .breakeven ? 0 : expirationPnL(spec: spec, at: resolvedPrice)

        let basis: Double? = {
            if case .finite(let loss) = metrics.maxLossDecimal, loss < 0 {
                return abs(doubleValue(loss))
            }
            if let stock = spec.stock {
                let deployed = abs(doubleValue(
                    (stock.costBasisDecimal * stock.ratioDecimal + spec.netPremiumPerShareDecimal) * spec.totalMultiplierDecimal
                ))
                if deployed > 0 {
                    return deployed
                }
            }
            return spec.totalPremium > 0 ? spec.totalPremium : nil
        }()
        let returnFraction = basis.map { pnl / $0 }

        return OptionPayoffScrubSample(
            underlyingPrice: resolvedPrice,
            expirationPnL: pnl,
            returnFraction: returnFraction,
            normalizedX: min(max(snappedNorm, 0), 1),
            snappedAnchor: snappedAnchor
        )
    }

    static func exactVertices(
        spec: OptionPayoffSpec,
        metrics: OptionPayoffMetrics
    ) -> [(price: Double, pnl: Double)] {
        var xs: [Double] = [metrics.priceMin, metrics.priceMax]
        for x in spec.strikes + metrics.breakevens where x > metrics.priceMin && x < metrics.priceMax {
            xs.append(x)
        }
        xs.sort()

        var deduplicated: [Double] = []
        for x in xs {
            if let last = deduplicated.last, abs(last - x) < 1e-6 {
                continue
            }
            deduplicated.append(x)
        }

        return deduplicated.map { x in
            let isBreakeven = metrics.breakevens.contains { abs($0 - x) < 1e-6 }
            return (price: x, pnl: isBreakeven ? 0 : expirationPnL(spec: spec, at: x))
        }
    }

    private static func computeBreakevens(
        kinks: [Decimal],
        kinkPnLs: [Decimal],
        upsideSlope: Decimal
    ) -> [Decimal] {
        var result: [Decimal] = []

        for index in kinks.indices {
            let pnl = kinkPnLs[index]
            if pnl == 0 {
                let previous = index > 0 ? kinkPnLs[index - 1] : pnl
                let next = index + 1 < kinks.count ? kinkPnLs[index + 1] : pnl + upsideSlope
                if kinks[index] > 0, !(previous == 0 && next == 0) {
                    result.append(kinks[index])
                }
                continue
            }

            guard index + 1 < kinks.count else {
                continue
            }
            let nextPnL = kinkPnLs[index + 1]
            if nextPnL != 0, (pnl < 0) != (nextPnL < 0) {
                let fraction = pnl / (pnl - nextPnL)
                result.append(kinks[index] + fraction * (kinks[index + 1] - kinks[index]))
            }
        }

        if let lastPnL = kinkPnLs.last, let lastKink = kinks.last, lastPnL != 0, upsideSlope != 0,
           (lastPnL < 0) == (upsideSlope > 0) {
            result.append(lastKink - lastPnL / upsideSlope)
        }

        return result.filter { $0 > 0 }.sorted()
    }

    private static func computePriceDomain(
        spec: OptionPayoffSpec,
        strikes: [Double],
        breakevens: [Double]
    ) -> (Double, Double) {
        var anchors = strikes + breakevens
        if let spot = spec.underlyingPrice, spot > 0 {
            anchors.append(spot)
        }
        if strikes.isEmpty, let stock = spec.stock, stock.costBasis > 0 {
            anchors.append(stock.costBasis)
        }

        guard let anchorMin = anchors.min(), let anchorMax = anchors.max() else {
            return (0, 1)
        }

        let anchorSpan = anchorMax - anchorMin
        let referencePrice: Double = if let lowStrike = strikes.first, let highStrike = strikes.last {
            (lowStrike + highStrike) / 2
        } else {
            (anchorMin + anchorMax) / 2
        }
        let premium = abs(spec.netPremiumPerShare)
        let strikeShare = (spec.isSingleLeg || strikes.isEmpty) ? 0.18 : 0.04
        let baseScale = max(referencePrice * strikeShare, premium * 2.2, 1.0)
        let padding = max(anchorSpan * 0.35, baseScale)

        let rawMin = max(0, anchorMin - padding)
        var rawMax = anchorMax + padding

        if spec.isSingleLeg, let breakeven = breakevens.first {
            let minMarginRight = max(premium * 1.4, referencePrice * 0.08)
            rawMax = max(rawMax, breakeven + minMarginRight)
        }

        if rawMax <= rawMin + 0.01 {
            rawMax = rawMin + max(referencePrice * 0.25, 1.0)
        }

        return (rawMin, rawMax)
    }
}
