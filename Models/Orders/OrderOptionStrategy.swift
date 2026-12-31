import Foundation

private extension OptionStrategyLegInput {
    var inverted: OptionStrategyLegInput {
        OptionStrategyLegInput(
            symbol: symbol,
            underlying: underlying,
            right: right,
            strike: strike,
            expiration: expiration,
            quantity: -quantity,
            averageCost: averageCost,
            price: price,
            multiplier: multiplier
        )
    }
}

private extension OptionStrategyStockLeg {
    var inverted: OptionStrategyStockLeg {
        OptionStrategyStockLeg(
            input: OptionStrategyStockInput(
                underlying: input.underlying,
                quantity: -input.quantity,
                averageCost: input.averageCost,
                price: input.price
            ),
            shares: -shares
        )
    }
}

extension AlpacaOrder {
    var isMultiLegOptionOrder: Bool {
        orderClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "mleg"
    }
}

struct OrderOptionStrategy: Equatable, Sendable {
    struct NetPrice: Equatable, Sendable {
        let amount: Decimal
        let isCredit: Bool
    }

    struct ParsedLegs: Sendable {
        let inputs: [OptionStrategyLegInput]
        let stock: OptionStrategyStockLeg?
        let combinations: Decimal?
        let filledCombinations: Decimal?
        let legIntentCloses: Bool?
        let rawLegs: [AlpacaOrder]
        let totalBySymbol: [String: Decimal]
        let remainingBySymbol: [String: Decimal]
    }

    let underlying: String
    let tradedKind: OptionStrategyKind?
    let closedKind: OptionStrategyKind?
    let legIntentCloses: Bool?
    private(set) var closesPosition: Bool
    let legs: [OptionStrategyLeg]
    let stock: OptionStrategyStockLeg?
    let combinations: Decimal?
    let filledCombinations: Decimal?
    let filledNetPrice: NetPrice?
    let limitNetPrice: NetPrice?
    private let fallbackIsCredit: Bool

    var displayNetPrice: NetPrice? {
        filledNetPrice ?? limitNetPrice
    }

    var netPrice: Decimal? {
        displayNetPrice?.amount
    }

    var isCredit: Bool {
        displayNetPrice?.isCredit ?? fallbackIsCredit
    }

    var expirations: [Int] {
        Array(Set(legs.map(\.input.expiration))).sorted()
    }

    var hasSingleExpiration: Bool {
        expirations.count == 1
    }

    var kind: OptionStrategyKind? {
        closesPosition ? closedKind : tradedKind
    }

    func closing(_ closesPosition: Bool) -> OrderOptionStrategy {
        var copy = self
        copy.closesPosition = legIntentCloses ?? closesPosition
        return copy
    }

    var supportsPayoffChart: Bool {
        payoffSpec(underlyingPrice: nil) != nil
    }

    func isExpired(now: Date = Date()) -> Bool {
        guard let latestExpiration = expirations.max() else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.easternTimeZone
        let components = calendar.dateComponents([.year, .month, .day], from: now)
        guard let year = components.year,
              let month = components.month,
              let day = components.day else {
            return false
        }
        let today = year * 10_000 + month * 100 + day
        return latestExpiration < today
    }

    static func underlyingSymbol(of order: AlpacaOrder) -> String? {
        guard order.isMultiLegOptionOrder else {
            return nil
        }
        let symbol = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !symbol.isEmpty, OCCOptionSymbol(symbol) == nil {
            return symbol
        }
        for leg in order.legs ?? [] {
            if let contract = OCCOptionSymbol(leg.symbol) {
                return OCCOptionSymbol.baseUnderlying(from: contract.underlying)
            }
        }
        return nil
    }

    static func parseLegs(of order: AlpacaOrder) -> ParsedLegs? {
        guard order.isMultiLegOptionOrder, let rawLegs = order.legs, !rawLegs.isEmpty else {
            return nil
        }

        let combinations = positive(order.quantity) ?? positive(order.filledQuantity)
        let filledCombinations = positive(order.filledQuantity)
        var inputs: [OptionStrategyLegInput] = []
        var stockSharesBySymbol: [String: Decimal] = [:]
        var totalBySymbol: [String: Decimal] = [:]
        var remainingBySymbol: [String: Decimal] = [:]

        for leg in rawLegs {
            guard let size = legOrderQuantity(
                leg,
                combinations: combinations,
                filledCombinations: filledCombinations
            ),
                  let isLong = isLong(side: leg.side) else {
                return nil
            }
            let signedQuantity = isLong ? size : -size
            let filledSize = legFilledQuantityForRemaining(
                leg,
                totalLegSize: size,
                combinations: combinations,
                filledCombinations: filledCombinations
            )
            let remainingMagnitude = max(.zero, size - filledSize)
            let signedRemaining = isLong ? remainingMagnitude : -remainingMagnitude

            if let input = OptionStrategyLegInput(
                occSymbol: leg.symbol,
                quantity: signedQuantity,
                averageCost: nil,
                price: nil
            ) {
                inputs.append(input)
                totalBySymbol[input.symbol, default: .zero] += signedQuantity
                remainingBySymbol[input.symbol, default: .zero] += signedRemaining
            } else {
                let assetClass = leg.assetClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let symbol = leg.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard assetClass == "us_equity", !symbol.isEmpty else {
                    return nil
                }
                stockSharesBySymbol[symbol, default: .zero] += signedQuantity
                totalBySymbol[symbol, default: .zero] += signedQuantity
                remainingBySymbol[symbol, default: .zero] += signedRemaining
            }
        }

        guard !inputs.isEmpty else {
            return nil
        }

        let stockLeg: OptionStrategyStockLeg?
        if stockSharesBySymbol.isEmpty {
            stockLeg = nil
        } else {
            guard stockSharesBySymbol.count == 1,
                  let (stockSymbol, shares) = stockSharesBySymbol.first,
                  shares != 0 else {
                return nil
            }
            let optionBaseUnderlyings = Set(inputs.map { OCCOptionSymbol.baseUnderlying(from: $0.underlying) })
            guard optionBaseUnderlyings.count == 1, optionBaseUnderlyings.first == stockSymbol else {
                return nil
            }
            let stockInput = OptionStrategyStockInput(
                underlying: stockSymbol,
                quantity: shares,
                averageCost: nil,
                price: nil
            )
            stockLeg = OptionStrategyStockLeg(input: stockInput, shares: shares)
        }

        return ParsedLegs(
            inputs: inputs,
            stock: stockLeg,
            combinations: combinations,
            filledCombinations: filledCombinations,
            legIntentCloses: Self.closingIntent(of: rawLegs),
            rawLegs: rawLegs,
            totalBySymbol: totalBySymbol,
            remainingBySymbol: remainingBySymbol
        )
    }

    static func resolve(_ order: AlpacaOrder, closesPosition: Bool = false) -> OrderOptionStrategy? {
        guard let parsed = parseLegs(of: order) else {
            return nil
        }

        let traded = classify(parsed.inputs, stock: parsed.stock)
        let closed = classify(
            parsed.inputs.map(\.inverted),
            stock: parsed.stock.map { $0.inverted }
        )
        let legs = traded.legs ?? parsed.inputs
            .map { OptionStrategyLeg(input: $0, quantity: $0.quantity) }
            .sorted { OptionStrategyMatcher.legOrder($0.input, $1.input) }

        let filledNetPrice = resolveFilledNetPrice(
            order: order,
            rawLegs: parsed.rawLegs,
            combinations: parsed.combinations,
            filledCombinations: parsed.filledCombinations,
            optionInputs: parsed.inputs
        )
        let limitNetPrice = resolveLimitNetPrice(order: order)

        return OrderOptionStrategy(
            underlying: underlyingSymbol(order: order, inputs: parsed.inputs),
            tradedKind: traded.kind,
            closedKind: closed.kind,
            legIntentCloses: parsed.legIntentCloses,
            closesPosition: parsed.legIntentCloses ?? closesPosition,
            legs: legs,
            stock: parsed.stock,
            combinations: parsed.combinations,
            filledCombinations: parsed.filledCombinations,
            filledNetPrice: filledNetPrice,
            limitNetPrice: limitNetPrice,
            fallbackIsCredit: isSellOrder(order.side)
        )
    }

    func payoffSpec(underlyingPrice: Decimal?) -> OptionPayoffSpec? {
        guard !closesPosition,
              let netPrice,
              netPrice >= 0,
              let units = OptionStrategyMatcher.wholePositiveCount(combinations) else {
            return nil
        }

        let signedNetDebit = isCredit ? -netPrice : netPrice
        if let stock {
            guard stock.shares > 0 else {
                return nil
            }
            return OptionStrategyDisplay.payoffSpec(
                legs: legs,
                units: units,
                premium: { _, _ in .perContract(0) },
                stockShares: stock.shares,
                stockCostBasis: { signedNetDebit / $0 },
                underlyingPrice: underlyingPrice
            )
        }

        let premiumIndex: Int?
        if netPrice == 0 {
            premiumIndex = nil
        } else {
            let matching = legs.indices.filter { legs[$0].isLong != isCredit }
            guard let first = matching.first else {
                return nil
            }
            premiumIndex = matching.first { index in
                OptionStrategyMatcher.wholePositiveCount(abs(legs[index].quantity)) == units
            } ?? first
        }
        return OptionStrategyDisplay.payoffSpec(
            legs: legs,
            units: units,
            premium: { index, _ in .perUnit(index == premiumIndex ? netPrice : 0) },
            stockShares: nil,
            stockCostBasis: { _ in nil },
            underlyingPrice: underlyingPrice
        )
    }

    private static func classify(
        _ inputs: [OptionStrategyLegInput],
        stock: OptionStrategyStockLeg?
    ) -> (kind: OptionStrategyKind?, legs: [OptionStrategyLeg]?) {
        let groups = OptionStrategyMatcher.groups(
            for: inputs,
            stocks: stock.flatMap { $0.shares > 0 ? [$0.input] : nil } ?? []
        )
        guard groups.count == 1, let group = groups.first else {
            return (nil, nil)
        }
        let stockMatches = stock == nil ? group.stock == nil : group.stock?.shares == stock?.shares
        return stockMatches ? (group.kind, group.legs) : (nil, nil)
    }

    private static func closingIntent(of rawLegs: [AlpacaOrder]) -> Bool? {
        let intents = rawLegs.map { $0.positionIntent?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }
        if intents.allSatisfy({ $0.hasSuffix("_to_close") }) {
            return true
        }
        if intents.allSatisfy({ $0.hasSuffix("_to_open") }) {
            return false
        }
        return nil
    }

    private static func legOrderQuantity(
        _ leg: AlpacaOrder,
        combinations: Decimal?,
        filledCombinations: Decimal?
    ) -> Decimal? {
        if let legQty = positive(leg.quantity) {
            return legQty
        }
        if let legFilled = positive(leg.filledQuantity) {
            if let combinations,
               let filledCombinations,
               filledCombinations > 0,
               filledCombinations < combinations {
                return (legFilled / filledCombinations) * combinations
            }
            return legFilled
        }
        return combinations
    }

    private static func legFilledQuantityForRemaining(
        _ leg: AlpacaOrder,
        totalLegSize: Decimal,
        combinations: Decimal?,
        filledCombinations: Decimal?
    ) -> Decimal {
        if let legFilled = positive(leg.filledQuantity) {
            return legFilled
        }
        let isBlank = leg.filledQuantity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        if isBlank, let combinations, let filledCombinations, combinations > 0 {
            return (totalLegSize * filledCombinations) / combinations
        }
        return .zero
    }

    private static func resolveFilledNetPrice(
        order: AlpacaOrder,
        rawLegs: [AlpacaOrder],
        combinations: Decimal?,
        filledCombinations: Decimal?,
        optionInputs: [OptionStrategyLegInput]
    ) -> NetPrice? {
        guard let filledCombinations else {
            return nil
        }
        if let avg = NumberParser.decimal(from: order.filledAveragePrice), !avg.isNaN {
            return NetPrice(amount: abs(avg), isCredit: avg < 0 ? true : isSellOrder(order.side))
        }
        if let legNet = netFillPriceFromLegs(
            rawLegs,
            combinations: combinations,
            filledCombinations: filledCombinations,
            optionInputs: optionInputs
        ) {
            return NetPrice(amount: abs(legNet), isCredit: legNet < 0)
        }
        return nil
    }

    private static func resolveLimitNetPrice(order: AlpacaOrder) -> NetPrice? {
        guard let limit = NumberParser.decimal(from: order.limitPrice), !limit.isNaN else {
            return nil
        }
        return NetPrice(amount: abs(limit), isCredit: limit < 0 ? true : isSellOrder(order.side))
    }

    private static func netFillPriceFromLegs(
        _ rawLegs: [AlpacaOrder],
        combinations: Decimal?,
        filledCombinations: Decimal,
        optionInputs: [OptionStrategyLegInput]
    ) -> Decimal? {
        guard filledCombinations > 0 else {
            return nil
        }
        let sharedMultiplier: Decimal? = {
            guard let first = optionInputs.first?.multiplier,
                  !first.isNaN,
                  first > 0,
                  optionInputs.allSatisfy({ $0.multiplier == first }) else {
                return nil
            }
            return first
        }()
        var netCashFlow = Decimal.zero
        for leg in rawLegs {
            guard let fillPrice = NumberParser.decimal(from: leg.filledAveragePrice),
                  !fillPrice.isNaN,
                  fillPrice >= 0,
                  let isLong = isLong(side: leg.side) else {
                return nil
            }
            let qty: Decimal
            if let legFilled = positive(leg.filledQuantity) {
                qty = legFilled
            } else if leg.filledQuantity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
                      let combinations,
                      filledCombinations == combinations,
                      let legQty = positive(leg.quantity) {
                qty = legQty
            } else {
                return nil
            }
            let effectiveQty: Decimal
            if OCCOptionSymbol(leg.symbol) != nil {
                effectiveQty = qty
            } else if let sharedMultiplier {
                effectiveQty = qty / sharedMultiplier
            } else {
                return nil
            }
            netCashFlow += (isLong ? fillPrice : -fillPrice) * effectiveQty
        }
        return netCashFlow / filledCombinations
    }

    private static func underlyingSymbol(order: AlpacaOrder, inputs: [OptionStrategyLegInput]) -> String {
        let symbol = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !symbol.isEmpty, OCCOptionSymbol(symbol) == nil {
            return symbol
        }
        return OCCOptionSymbol.baseUnderlying(from: inputs.first?.underlying ?? symbol)
    }

    private static func isLong(side: String?) -> Bool? {
        switch side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "buy": true
        case "sell": false
        default: nil
        }
    }

    private static func isSellOrder(_ side: String?) -> Bool {
        side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "sell"
    }

    private static func positive(_ text: String?) -> Decimal? {
        guard let value = NumberParser.decimal(from: text), !value.isNaN, value > 0 else {
            return nil
        }
        return value
    }

    private static let easternTimeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600) ?? .gmt
}

extension AlpacaOrder {
    var reportedPositionIntent: OrderPositionIntent? {
        positionIntent.flatMap {
            OrderPositionIntent(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
    }
}

enum OrderPositionEffect {
    static func closingCombinationIDs(
        in orders: [AlpacaOrder],
        heldContracts: [String: Decimal]
    ) -> Set<String> {
        guard orders.contains(where: \.isMultiLegOptionOrder) else {
            return []
        }

        var closingIDs = Set<String>()
        var events: [Event] = []
        var totalFillsBySymbol: [String: Decimal] = [:]
        var seenFillOrderIDs = Set<String>()

        func appendFillEvent(for order: AlpacaOrder) {
            if !order.id.isEmpty, !seenFillOrderIDs.insert(order.id).inserted {
                return
            }
            let orderFills = fills(of: order).fills
            guard !orderFills.isEmpty,
                  let rawFilledAt = AlpacaDateParser.date(order.filledAt ?? order.updatedAt ?? order.submittedAt ?? order.createdAt) else {
                return
            }
            let submittedAt = AlpacaDateParser.date(order.submittedAt ?? order.createdAt) ?? rawFilledAt
            let fillDate = max(rawFilledAt, submittedAt)
            events.append(Event(
                date: fillDate,
                orderSubmittedAt: submittedAt,
                isFill: true,
                order: order,
                parsed: nil,
                fills: orderFills
            ))
            for fill in orderFills {
                totalFillsBySymbol[fill.symbol, default: .zero] += fill.quantity
            }
        }

        for order in orders {
            if order.isMultiLegOptionOrder {
                if let parsed = OrderOptionStrategy.parseLegs(of: order) {
                    if let intentCloses = parsed.legIntentCloses {
                        if intentCloses {
                            closingIDs.insert(order.id)
                        }
                    } else if OrderStatusFilter.open.matches(order) {
                        let hasRemaining = parsed.remainingBySymbol.values.contains { $0 != 0 }
                        let targets = hasRemaining
                            ? parsed.remainingBySymbol.filter { $0.value != 0 }
                            : parsed.totalBySymbol
                        if reduces(heldContracts, with: targets) {
                            closingIDs.insert(order.id)
                        }
                    } else if let submitted = AlpacaDateParser.date(order.submittedAt ?? order.createdAt) {
                        events.append(Event(
                            date: submitted,
                            orderSubmittedAt: submitted,
                            isFill: false,
                            order: order,
                            parsed: parsed,
                            fills: []
                        ))
                    }
                }
                appendFillEvent(for: order)
            } else {
                appendFillEvent(for: order)
                if let legs = order.legs, !legs.isEmpty {
                    for leg in flattenedNonMultiLegChildren(legs) {
                        appendFillEvent(for: leg)
                    }
                }
            }
        }

        events.sort { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date < rhs.date
            }
            if lhs.orderSubmittedAt != rhs.orderSubmittedAt {
                return lhs.orderSubmittedAt < rhs.orderSubmittedAt
            }
            if lhs.isFill != rhs.isFill {
                return !lhs.isFill
            }
            return lhs.order.id < rhs.order.id
        }

        var netContracts: [String: Decimal] = [:]
        for (symbol, heldQty) in heldContracts where heldQty != 0 {
            let delta = totalFillsBySymbol[symbol] ?? .zero
            let inferredInitial = heldQty - delta
            if (heldQty > 0 && inferredInitial > 0) || (heldQty < 0 && inferredInitial < 0) {
                netContracts[symbol] = inferredInitial
            }
        }

        for event in events {
            if event.isFill {
                for fill in event.fills {
                    if fill.isExplicitClose {
                        let current = netContracts[fill.symbol] ?? .zero
                        if current != 0 && (current > 0) != (fill.quantity > 0) {
                            let updated = current + fill.quantity
                            if (updated > 0) == (current > 0) {
                                netContracts[fill.symbol] = updated
                            } else {
                                netContracts[fill.symbol] = .zero
                            }
                        }
                    } else {
                        netContracts[fill.symbol, default: .zero] += fill.quantity
                    }
                }
            } else if let parsed = event.parsed {
                if reduces(netContracts, with: parsed.totalBySymbol) {
                    closingIDs.insert(event.order.id)
                }
            }
        }
        return closingIDs
    }

    static func intents(
        in orders: [AlpacaOrder],
        held: [String: Decimal]?,
        unresolvableSymbols: Set<String> = []
    ) -> [String: OrderPositionIntent] {
        var result: [String: OrderPositionIntent] = [:]
        var unresolved: [(order: AlpacaOrder, symbol: String)] = []
        for order in orders where !order.isMultiLegOptionOrder {
            if let reported = order.reportedPositionIntent {
                result[order.id] = reported
            } else if let symbol = instrumentSymbol(of: order), !unresolvableSymbols.contains(symbol) {
                unresolved.append((order, symbol))
            }
        }
        guard let held, !unresolved.isEmpty else {
            return result
        }

        let filled = filledIntents(in: orders, symbols: Set(unresolved.map(\.symbol)), held: held)
        var openExposureBySymbol: [String: OpenExposure] = [:]
        var openContributionByOrderID: [String: (symbol: String, exposure: OpenExposure)] = [:]
        var seenOpenOrderIDs = Set<String>()

        func recordExposure(_ contribution: OpenExposure, for symbol: String, orderID: String? = nil) {
            openExposureBySymbol[symbol, default: OpenExposure()].add(contribution)
            if let orderID, !orderID.isEmpty {
                openContributionByOrderID[orderID] = (symbol, contribution)
            }
        }

        for order in orders {
            if order.isMultiLegOptionOrder {
                guard OrderStatusFilter.open.matches(order) else { continue }
                if let parsed = OrderOptionStrategy.parseLegs(of: order) {
                    for (symbol, signedRemaining) in parsed.remainingBySymbol where abs(signedRemaining) > quantityTolerance {
                        let contribution = signedRemaining > 0
                            ? OpenExposure(buyKnown: signedRemaining)
                            : OpenExposure(sellKnown: -signedRemaining)
                        recordExposure(contribution, for: symbol)
                    }
                } else {
                    for leg in order.legs ?? [] {
                        guard let symbol = instrumentSymbol(of: leg) else { continue }
                        switch leg.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                        case "buy":
                            recordExposure(OpenExposure(buyUnknownCount: 1), for: symbol)
                        case "sell":
                            recordExposure(OpenExposure(sellUnknownCount: 1), for: symbol)
                        default:
                            recordExposure(OpenExposure(buyUnknownCount: 1, sellUnknownCount: 1), for: symbol)
                        }
                    }
                }
            } else {
                for item in [order] + flattenedNonMultiLegChildren(order.legs ?? []) {
                    guard OrderStatusFilter.open.matches(item),
                          seenOpenOrderIDs.insert(item.id).inserted,
                          let symbol = instrumentSymbol(of: item) else {
                        continue
                    }
                    let side = item.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard side == "buy" || side == "sell" else { continue }
                    let contribution: OpenExposure
                    if let total = positiveDecimal(item.quantity) {
                        let remaining = max(.zero, total - (positiveDecimal(item.filledQuantity) ?? .zero))
                        guard remaining > quantityTolerance else { continue }
                        contribution = side == "buy"
                            ? OpenExposure(buyKnown: remaining)
                            : OpenExposure(sellKnown: remaining)
                    } else {
                        contribution = side == "buy"
                            ? OpenExposure(buyUnknownCount: 1)
                            : OpenExposure(sellUnknownCount: 1)
                    }
                    recordExposure(contribution, for: symbol, orderID: item.id)
                }
            }
        }

        for (order, symbol) in unresolved {
            let hasFill = positiveDecimal(order.filledQuantity) != nil
            let isOpen = OrderStatusFilter.open.matches(order)
            let ownContribution = openContributionByOrderID[order.id].flatMap {
                $0.symbol == symbol ? $0.exposure : nil
            }
            let totalExposure = openExposureBySymbol[symbol] ?? OpenExposure()
            if hasFill && isOpen {
                let filledIntent = filled[order.id]
                let remainingIntent = workingIntent(
                    of: order,
                    held: held[symbol] ?? .zero,
                    exposure: totalExposure,
                    ownContribution: ownContribution
                )
                result[order.id] = (filledIntent != nil && filledIntent == remainingIntent) ? filledIntent : nil
            } else if hasFill {
                result[order.id] = filled[order.id]
            } else if isOpen {
                result[order.id] = workingIntent(
                    of: order,
                    held: held[symbol] ?? .zero,
                    exposure: totalExposure,
                    ownContribution: ownContribution
                )
            }
        }
        return result
    }

    static func heldQuantities(in positions: [Holding]) -> [String: Decimal] {
        positions.reduce(into: [:]) { result, position in
            guard position.isTradableBySymbol, let symbol = heldSymbol(of: position),
                  let quantity = position.signedQuantity, !quantity.isNaN, quantity != 0 else {
                return
            }
            result[symbol, default: .zero] += quantity
        }
    }

    static func unresolvableSymbols(in positions: [Holding]) -> Set<String> {
        Set(positions.filter { !$0.isTradableBySymbol }.compactMap(heldSymbol(of:)))
    }

    static func uncommittedShares(
        of underlying: String,
        held: Decimal,
        positions: [Holding],
        openOrders: [AlpacaOrder]
    ) -> Decimal? {
        func isCall(_ symbol: String) -> Bool {
            guard let contract = OCCOptionSymbol(symbol), contract.right == .call else { return false }
            return OCCOptionSymbol.baseUnderlying(from: contract.underlying) == underlying
        }

        var longCalls: [String: Decimal] = [:]
        var callShares = Decimal.zero
        var combinationBalance = Decimal.zero
        for position in positions {
            guard let symbol = heldSymbol(of: position), symbol == underlying || isCall(symbol) else { continue }
            let quantity = position.signedQuantity
            guard let size = quantity
                ?? NumberParser.decimal(from: position.quantity)
                ?? NumberParser.decimal(from: position.quantityAvailable), !size.isNaN else { return nil }
            if symbol == underlying {
                if quantity == nil { combinationBalance += abs(size) }
                continue
            }
            let shares = abs(size) * (positiveDecimal(position.contractMultiplier) ?? sharesPerContract)
            if let quantity {
                if quantity < 0 { callShares += shares } else { longCalls[symbol, default: .zero] += quantity }
            } else {
                combinationBalance -= shares
            }
        }
        var committed = callShares + max(.zero, -combinationBalance)

        for order in openOrders {
            if order.isMultiLegOptionOrder {
                guard let parsed = OrderOptionStrategy.parseLegs(of: order) else {
                    let symbols = [order.symbol] + (order.legs ?? []).map(\.symbol)
                    if symbols.contains(where: { $0.uppercased() == underlying || isCall($0) }) { return nil }
                    continue
                }
                let change = parsed.remainingBySymbol.reduce(Decimal.zero) { total, leg in
                    if leg.key == underlying { return total + leg.value }
                    return isCall(leg.key) && parsed.legIntentCloses != true ? total + leg.value * sharesPerContract : total
                }
                committed += max(.zero, -change)
                continue
            }
            let symbol = OCCOptionSymbol(order.symbol)?.symbol
                ?? order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard symbol == underlying || isCall(symbol) else { continue }
            if order.nonstandard == true, order.reportedPositionIntent != .sellToClose { return nil }
            guard let side = order.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !side.isEmpty else {
                return nil
            }
            guard side == "sell", symbol == underlying || order.reportedPositionIntent != .sellToClose else { continue }
            guard let total = positiveDecimal(order.quantity) else { return nil }
            let remaining = max(.zero, total - (positiveDecimal(order.filledQuantity) ?? .zero))
            if symbol == underlying {
                committed += remaining
            } else if order.reportedPositionIntent == nil, remaining <= longCalls[symbol, default: .zero] {
                longCalls[symbol, default: .zero] -= remaining
            } else {
                committed += remaining * sharesPerContract
            }
        }
        return max(.zero, held - committed)
    }

    private static let sharesPerContract = Decimal(100)

    private static func heldSymbol(of position: Holding) -> String? {
        let normalized = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return nil }
        return OCCOptionSymbol(normalized)?.symbol ?? normalized
    }

    private static func filledIntents(
        in orders: [AlpacaOrder],
        symbols: Set<String>,
        held: [String: Decimal]
    ) -> [String: OrderPositionIntent] {
        var entries: [String: [(orderID: String, date: Date, quantity: Decimal, reportedIntent: OrderPositionIntent?)]] = [:]
        var seenOrderIDs = Set<String>()
        var taintedSymbols = Set<String>()
        for order in orders {
            for item in [order] + flattenedNonMultiLegChildren(order.isMultiLegOptionOrder ? [] : order.legs ?? []) {
                guard seenOrderIDs.insert(item.id).inserted else { continue }
                let extraction = fills(of: item)
                taintedSymbols.formUnion(extraction.taintedSymbols.intersection(symbols))
                let itemFills = extraction.fills.filter { symbols.contains($0.symbol) }
                guard !itemFills.isEmpty else { continue }
                guard let filledAt = AlpacaDateParser.date(
                    item.filledAt ?? item.updatedAt ?? item.submittedAt ?? item.createdAt
                ) else {
                    taintedSymbols.formUnion(itemFills.map(\.symbol))
                    continue
                }
                let submittedAt = AlpacaDateParser.date(item.submittedAt ?? item.createdAt) ?? filledAt
                let eventDate = max(filledAt, submittedAt)
                for fill in itemFills {
                    entries[fill.symbol, default: []].append(
                        (item.id, eventDate, fill.quantity, fill.reportedIntent)
                    )
                }
            }
        }

        var result: [String: OrderPositionIntent] = [:]
        for (symbol, symbolEntries) in entries where !taintedSymbols.contains(symbol) {
            let current = held[symbol] ?? .zero
            var running = current - symbolEntries.reduce(Decimal.zero) { $0 + $1.quantity }
            guard running >= -quantityTolerance || current < -quantityTolerance else {
                continue
            }
            let groupedByDate = Dictionary(grouping: symbolEntries, by: \.date)
            var symbolResult: [String: OrderPositionIntent] = [:]
            var symbolInconsistent = false

            for date in groupedByDate.keys.sorted() {
                let group = groupedByDate[date] ?? []
                let totalBuy = group.reduce(Decimal.zero) { $1.quantity > 0 ? $0 + $1.quantity : $0 }
                let totalSell = group.reduce(Decimal.zero) { $1.quantity < 0 ? $0 - $1.quantity : $0 }

                for entry in group {
                    let otherBuy = totalBuy - (entry.quantity > 0 ? entry.quantity : .zero)
                    let otherSell = totalSell - (entry.quantity < 0 ? -entry.quantity : .zero)
                    let minBefore = running - otherSell
                    let maxBefore = running + otherBuy

                    if let reported = entry.reportedIntent {
                        let isConsistent: Bool = switch reported {
                        case .buyToOpen:
                            maxBefore >= -quantityTolerance
                        case .buyToClose:
                            minBefore + entry.quantity <= quantityTolerance
                        case .sellToOpen:
                            minBefore <= quantityTolerance
                        case .sellToClose:
                            maxBefore + entry.quantity >= -quantityTolerance
                        }
                        if !isConsistent {
                            symbolInconsistent = true
                            break
                        }
                    } else if entry.quantity > 0 {
                        if minBefore >= -quantityTolerance {
                            symbolResult[entry.orderID] = .buyToOpen
                        } else if maxBefore + entry.quantity <= quantityTolerance {
                            symbolResult[entry.orderID] = .buyToClose
                        }
                    } else if entry.quantity < 0 {
                        if maxBefore <= quantityTolerance {
                            symbolResult[entry.orderID] = .sellToOpen
                        } else if minBefore + entry.quantity >= -quantityTolerance {
                            symbolResult[entry.orderID] = .sellToClose
                        }
                    }
                }

                if symbolInconsistent {
                    break
                }
                running += totalBuy - totalSell
            }

            if !symbolInconsistent {
                result.merge(symbolResult) { _, new in new }
            }
        }
        return result
    }

    private static func workingIntent(
        of order: AlpacaOrder,
        held: Decimal,
        exposure: OpenExposure,
        ownContribution: OpenExposure?
    ) -> OrderPositionIntent? {
        let orderRemaining: Decimal?
        if let total = positiveDecimal(order.quantity) {
            let remaining = max(.zero, total - (positiveDecimal(order.filledQuantity) ?? .zero))
            guard remaining > quantityTolerance else {
                return nil
            }
            orderRemaining = remaining
        } else {
            orderRemaining = nil
        }

        let other = exposure.subtracting(ownContribution)
        let minBefore: Decimal? = other.sellUnknownCount > 0 ? nil : (held - other.sellKnown)
        let maxBefore: Decimal? = other.buyUnknownCount > 0 ? nil : (held + other.buyKnown)

        switch order.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "buy":
            if let minBefore, minBefore >= -quantityTolerance {
                return .buyToOpen
            }
            if let maxBefore, let rem = orderRemaining, maxBefore + rem <= quantityTolerance {
                return .buyToClose
            }
            return nil
        case "sell":
            if let maxBefore, maxBefore <= quantityTolerance {
                return .sellToOpen
            }
            if let minBefore, let rem = orderRemaining, minBefore - rem >= -quantityTolerance {
                return .sellToClose
            }
            return nil
        default:
            return nil
        }
    }

    private struct OpenExposure {
        var buyKnown: Decimal = .zero
        var sellKnown: Decimal = .zero
        var buyUnknownCount = 0
        var sellUnknownCount = 0

        mutating func add(_ other: OpenExposure) {
            buyKnown += other.buyKnown
            sellKnown += other.sellKnown
            buyUnknownCount += other.buyUnknownCount
            sellUnknownCount += other.sellUnknownCount
        }

        func subtracting(_ other: OpenExposure?) -> OpenExposure {
            guard let other else { return self }
            return OpenExposure(
                buyKnown: max(.zero, buyKnown - other.buyKnown),
                sellKnown: max(.zero, sellKnown - other.sellKnown),
                buyUnknownCount: max(0, buyUnknownCount - other.buyUnknownCount),
                sellUnknownCount: max(0, sellUnknownCount - other.sellUnknownCount)
            )
        }
    }

    private static let quantityTolerance = Decimal(string: "0.0000001") ?? .zero

    private static func flattenedNonMultiLegChildren(_ legs: [AlpacaOrder]) -> [AlpacaOrder] {
        var result: [AlpacaOrder] = []
        for leg in legs where !leg.isMultiLegOptionOrder {
            result.append(leg)
            if let nested = leg.legs, !nested.isEmpty {
                result.append(contentsOf: flattenedNonMultiLegChildren(nested))
            }
        }
        return result
    }

    private static func reduces(_ held: [String: Decimal], with required: [String: Decimal]) -> Bool {
        guard !required.isEmpty else {
            return false
        }
        return required.allSatisfy { symbol, signedQty in
            guard signedQty != 0 else {
                return true
            }
            let heldQty = held[symbol] ?? .zero
            return heldQty != 0
                && (heldQty > 0) != (signedQty > 0)
                && abs(heldQty) >= abs(signedQty)
        }
    }

    private struct Fill {
        let symbol: String
        let quantity: Decimal
        let isExplicitClose: Bool
        let reportedIntent: OrderPositionIntent?
    }

    private struct FillExtraction {
        let fills: [Fill]
        let taintedSymbols: Set<String>
    }

    private struct Event {
        let date: Date
        let orderSubmittedAt: Date
        let isFill: Bool
        let order: AlpacaOrder
        let parsed: OrderOptionStrategy.ParsedLegs?
        let fills: [Fill]
    }

    private static func instrumentSymbol(of order: AlpacaOrder) -> String? {
        guard order.nonstandard != true else { return nil }
        if let contract = OCCOptionSymbol(order.symbol) {
            return contract.symbol
        }
        guard order.assetClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "us_equity" else {
            return nil
        }
        let normalized = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized.isEmpty ? nil : normalized
    }

    private static func fills(of order: AlpacaOrder) -> FillExtraction {
        let parts: [AlpacaOrder]
        let combinations: Decimal?
        let filledCombinations: Decimal?
        let isFullyFilledCombination: Bool
        if order.isMultiLegOptionOrder {
            parts = order.legs ?? []
            combinations = positiveDecimal(order.quantity) ?? positiveDecimal(order.filledQuantity)
            filledCombinations = positiveDecimal(order.filledQuantity)
            isFullyFilledCombination = combinations != nil && filledCombinations == combinations
        } else {
            parts = [order]
            combinations = nil
            filledCombinations = nil
            isFullyFilledCombination = false
        }

        var extracted: [Fill] = []
        var taintedSymbols = Set<String>()

        for part in parts {
            guard let symbol = instrumentSymbol(of: part) else {
                continue
            }
            let filled: Decimal
            let isPartFilledBlank = part.filledQuantity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
            if let explicit = positiveDecimal(part.filledQuantity) {
                filled = explicit
            } else if order.isMultiLegOptionOrder,
                      isPartFilledBlank,
                      let qty = positiveDecimal(part.quantity) {
                if isFullyFilledCombination {
                    filled = qty
                } else if let combinations, let filledCombinations, combinations > 0 {
                    filled = (qty * filledCombinations) / combinations
                } else {
                    if filledCombinations != nil {
                        taintedSymbols.insert(symbol)
                    }
                    continue
                }
            } else {
                if order.isMultiLegOptionOrder, filledCombinations != nil {
                    taintedSymbols.insert(symbol)
                }
                continue
            }

            let reportedIntent = part.reportedPositionIntent
            let isExplicitClose = part.positionIntent?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .hasSuffix("_to_close") ?? false

            switch part.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "buy":
                extracted.append(Fill(symbol: symbol, quantity: filled, isExplicitClose: isExplicitClose, reportedIntent: reportedIntent))
            case "sell":
                extracted.append(Fill(symbol: symbol, quantity: -filled, isExplicitClose: isExplicitClose, reportedIntent: reportedIntent))
            default:
                if order.isMultiLegOptionOrder, filledCombinations != nil {
                    taintedSymbols.insert(symbol)
                }
            }
        }
        return FillExtraction(fills: extracted, taintedSymbols: taintedSymbols)
    }

    private static func positiveDecimal(_ text: String?) -> Decimal? {
        guard let value = NumberParser.decimal(from: text), !value.isNaN, value > 0 else {
            return nil
        }
        return value
    }
}
