import SwiftUI

extension OptionStrategyLegInput {
    init?(position: Holding) {
        guard let quantity = position.signedQuantity, abs(quantity) > 0 else {
            return nil
        }

        self.init(
            occSymbol: position.symbol,
            quantity: quantity,
            averageCost: NumberParser.decimal(from: position.averageEntryPrice),
            price: NumberParser.decimal(from: position.currentPrice).flatMap { $0 >= 0 ? $0 : nil }
        )
    }
}

extension OptionStrategyStockInput {
    init?(position: Holding) {
        guard (position.assetCategory == .stock || position.assetCategory == .etf),
              position.isUSMarketTradable,
              let quantity = position.signedQuantity, quantity > 0 else {
            return nil
        }

        self.init(
            underlying: position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            quantity: quantity,
            averageCost: NumberParser.decimal(from: position.averageEntryPrice),
            price: NumberParser.decimal(from: position.currentPrice)
        )
    }
}

enum OptionPositionListItem: Identifiable {
    case position(Holding)
    case strategy(OptionStrategyGroup, positions: [String: Holding])

    var id: String {
        switch self {
        case .position(let position):
            "position|\(position.id)"
        case .strategy(let group, _):
            "strategy|\(group.id)"
        }
    }

    static func items(
        for positions: [Holding],
        stocks: [Holding] = [],
        precomputedGroups: [OptionStrategyGroup]? = nil
    ) -> [OptionPositionListItem] {
        var bySymbol: [String: Holding] = [:]
        var positionsBySymbol: [String: [Holding]] = [:]
        var inputs: [OptionStrategyLegInput] = []
        var unreadable: [Holding] = []

        for position in positions {
            if let input = OptionStrategyLegInput(position: position) {
                if bySymbol[input.symbol] == nil {
                    bySymbol[input.symbol] = position
                }
                positionsBySymbol[input.symbol, default: []].append(position)
                inputs.append(input)
            } else {
                unreadable.append(position)
            }
        }

        let groups = precomputedGroups ?? OptionStrategyMatcher.groups(
            for: inputs,
            stocks: stocks.compactMap { OptionStrategyStockInput(position: $0) }
        )
        let grouped = groups.map { group -> OptionPositionListItem in
            if group.kind.isSingleLeg,
               let leg = group.legs.first,
               positionsBySymbol[leg.input.symbol]?.count == 1,
               leg.quantity == leg.input.quantity,
               let position = bySymbol[leg.input.symbol] {
                return .position(position)
            }
            return .strategy(group, positions: bySymbol)
        }

        return grouped + unreadable.map { .position($0) }
    }

    static func strategies(for positions: [Holding], stocks: [Holding] = []) -> [OptionStrategyGroup] {
        let inputs = positions.compactMap { OptionStrategyLegInput(position: $0) }
        return OptionStrategyMatcher.groups(
            for: inputs,
            stocks: stocks.compactMap { OptionStrategyStockInput(position: $0) }
        )
    }

    static func strategy(id: String, in positions: [Holding]) -> OptionStrategyGroup? {
        let targetUnderlying = id.split(separator: "|", maxSplits: 1).first.map(String.init)
        let scopedPositions: [Holding] = if let targetUnderlying, !targetUnderlying.isEmpty {
            positions.filter {
                OCCOptionSymbol.underlyingSymbol(for: $0.symbol, isOption: $0.assetCategory == .option) == targetUnderlying
            }
        } else {
            positions
        }
        let options = scopedPositions.filter { $0.assetCategory == .option }
        let stocks = scopedPositions.filter { $0.assetCategory != .option }
        for item in items(for: options, stocks: stocks) {
            if case .strategy(let group, _) = item, group.id == id {
                return group
            }
        }
        return nil
    }
}

enum OptionStrategyDisplay {
    static func title(_ group: OptionStrategyGroup, locale: Locale) -> String {
        "\(group.underlying) \(L10n.OptionStrategy.kind(group.kind, locale: locale))"
    }

    static func strikeText(_ strike: Decimal) -> String {
        NSDecimalNumber(decimal: strike).stringValue
    }

    static func contractText(_ leg: OptionStrategyLeg, showsExpiration: Bool) -> String {
        let right = leg.input.right == .call ? "Call" : "Put"
        let strike = strikeText(leg.input.strike)
        guard showsExpiration else {
            return "\(right) \(strike)"
        }
        return "\(right) \(strike) · \(shortExpiration(leg.input.expiration))"
    }

    static func optionPrice(
        _ value: Decimal?,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        guard let value, !value.isNaN, value >= 0 else {
            return AppFormatter.placeholder
        }
        return AppFormatter.price(value, category: .option, precision: precision)
    }

    static func sideText(_ leg: OptionStrategyLeg, locale: Locale) -> String {
        leg.isLong ? L10n.OptionStrategy.buyShort(locale: locale) : L10n.OptionStrategy.sellShort(locale: locale)
    }

    static func sideTint(_ leg: OptionStrategyLeg) -> Color {
        leg.isLong ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    static func signedShares(
        _ stock: OptionStrategyStockLeg,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        "+\(AppFormatter.quantity(stock.shares, category: .stock, precision: precision))"
    }

    static func signedQuantity(
        _ leg: OptionStrategyLeg,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        let text = AppFormatter.quantity(abs(leg.quantity), category: .option, precision: precision)
        return leg.isLong ? "+\(text)" : "-\(text)"
    }

    static func summaryText(
        _ group: OptionStrategyGroup,
        locale: Locale,
        compact: Bool = false,
        now: Date = Date()
    ) -> String {
        var parts: [String] = []
        let expirations = group.expirations

        if expirations.count == 1, let expiration = expirations.first {
            let date = compact ? monthDayExpiration(expiration, locale: locale) : longExpiration(expiration, locale: locale)
            parts.append(L10n.OptionStrategy.expires(date, locale: locale))
            if let days = daysToExpiration(expiration, now: now) {
                parts.append(L10n.OptionStrategy.days(days, locale: locale))
            }
        } else if let first = expirations.first, let last = expirations.last {
            parts.append("\(shortExpiration(first)) – \(shortExpiration(last))")
        }

        if !group.kind.isSingleLeg {
            parts.append(L10n.OptionStrategy.units(group.units, locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    static func netPremiumTitle(_ group: OptionStrategyGroup, locale: Locale) -> String {
        if group.stock != nil || group.netCost == nil {
            return L10n.OptionStrategy.netCost(locale: locale)
        }
        return (group.netCost ?? 0) < 0
            ? L10n.OptionStrategy.netCredit(locale: locale)
            : L10n.OptionStrategy.netDebit(locale: locale)
    }

    static func netPremiumText(_ group: OptionStrategyGroup) -> String {
        guard let netCost = group.netCost else {
            return AppFormatter.placeholder
        }
        return AppFormatter.money(abs(netCost))
    }

    static func breakevenText(_ metrics: OptionPayoffMetrics) -> String {
        guard !metrics.breakevensDecimal.isEmpty else {
            return AppFormatter.placeholder
        }
        return metrics.breakevensDecimal.map(breakevenPrice).joined(separator: " / ")
    }

    private static func breakevenPrice(_ value: Decimal) -> String {
        let precision = AppPrecision.current
        let initialScale = precision.priceDecimals(for: value, category: .stock)
        let truncated = AppPrecision.truncate(value, scale: initialScale)
        let resolvedScale = precision.priceDecimals(for: truncated, category: .stock)
        return truncated.formatted(
            .number
                .precision(.fractionLength(resolvedScale))
                .grouping(.never)
                .locale(Locale(identifier: "en_US_POSIX"))
        )
    }

    static func signedMoney(_ value: Decimal?) -> String {
        guard let value, !value.isNaN else {
            return AppFormatter.placeholder
        }
        let truncated = AppPrecision.truncateMoney(value)
        if truncated == 0 {
            return AppFormatter.money(Decimal.zero)
        }
        return truncated > 0 ? "+\(AppFormatter.money(truncated))" : AppFormatter.money(truncated)
    }

    static func tint(for value: Decimal?) -> Color {
        guard let value, !value.isNaN else {
            return .secondary
        }
        return AppPrecision.truncateMoney(value) >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    static func payoffSpec(_ group: OptionStrategyGroup, underlyingPrice: Double?) -> OptionPayoffSpec? {
        var premiums: [Decimal] = []
        for leg in group.legs {
            guard let averageCost = leg.input.averageCost, !averageCost.isNaN else {
                return nil
            }
            premiums.append(averageCost)
        }

        let stockCostBasis: Decimal?
        if let stockLeg = group.stock {
            guard let averageCost = stockLeg.input.averageCost, !averageCost.isNaN else {
                return nil
            }
            stockCostBasis = averageCost
        } else {
            stockCostBasis = nil
        }

        let underlyingDecimal = underlyingPrice.flatMap { value -> Decimal? in
            guard value.isFinite, value > 0 else { return nil }
            return Decimal(string: String(value), locale: NumberParser.apiLocale) ?? Decimal(value)
        }
        return payoffSpec(
            legs: group.legs,
            units: group.units,
            premium: { index, _ in .perContract(premiums[index]) },
            stockShares: group.stock?.shares,
            stockCostBasis: { _ in stockCostBasis },
            underlyingPrice: underlyingDecimal
        )
    }

    enum LegPremium {
        case perContract(Decimal)
        case perUnit(Decimal)
    }

    static func payoffSpec(
        legs: [OptionStrategyLeg],
        units: Int,
        premium: (_ index: Int, _ ratio: Int) -> LegPremium,
        stockShares: Decimal?,
        stockCostBasis: (_ stockRatio: Decimal) -> Decimal?,
        underlyingPrice: Decimal?
    ) -> OptionPayoffSpec? {
        guard units > 0,
              let multiplier = legs.first?.input.multiplier,
              !multiplier.isNaN,
              multiplier > 0,
              legs.allSatisfy({ $0.input.multiplier == multiplier }),
              Set(legs.map(\.input.expiration)).count == 1 else {
            return nil
        }

        var payoffLegs: [OptionPayoffLeg] = []
        payoffLegs.reserveCapacity(legs.count + 1)
        for (index, leg) in legs.enumerated() {
            guard let contracts = OptionStrategyMatcher.wholePositiveCount(abs(leg.quantity)),
                  contracts % units == 0 else {
                return nil
            }
            let ratio = contracts / units
            let side: OptionPayoffSide = leg.isLong ? .long : .short
            func line(_ premium: Decimal, _ ratio: Int) -> OptionPayoffLeg {
                OptionPayoffLeg(right: leg.input.right, side: side, strike: leg.input.strike, premium: premium, ratio: ratio)
            }
            switch premium(index, ratio) {
            case .perContract(let value):
                payoffLegs.append(line(value, ratio))
            case .perUnit(let value) where value == 0 || ratio == 1:
                payoffLegs.append(line(value, ratio))
            case .perUnit(let value):
                payoffLegs.append(line(value, 1))
                payoffLegs.append(line(0, ratio - 1))
            }
        }

        var stock: OptionPayoffStock?
        if let stockShares {
            let stockRatio = stockShares / (Decimal(units) * multiplier)
            guard !stockRatio.isNaN, stockRatio > 0, let costBasis = stockCostBasis(stockRatio), !costBasis.isNaN else {
                return nil
            }
            stock = OptionPayoffStock(costBasis: costBasis, ratio: stockRatio)
        }

        let spec = OptionPayoffSpec(
            legs: payoffLegs,
            stock: stock,
            contracts: units,
            multiplier: multiplier,
            underlyingPrice: underlyingPrice
        )
        return spec.isValid ? spec : nil
    }

    static func boundText(_ bound: OptionPayoffBoundDecimal?, locale: Locale) -> String {
        switch bound {
        case .none:
            AppFormatter.placeholder
        case .unlimited:
            L10n.Trade.optionPayoffUnlimited(locale: locale)
        case .finite(let value):
            if abs(value) < Decimal(string: "0.005")! {
                AppFormatter.money(Decimal.zero)
            } else {
                (value > 0 ? "+" : "") + AppFormatter.compactMoney(value, threshold: 100_000)
            }
        }
    }

    static func boundTint(_ bound: OptionPayoffBoundDecimal?, isMaxProfit: Bool) -> Color {
        guard case .finite(let value) = bound else {
            return .primary
        }
        if isMaxProfit && value < 0 {
            return AppTheme.ColorToken.negative
        }
        if !isMaxProfit && value > 0 {
            return AppTheme.ColorToken.positive
        }
        return .primary
    }

    private static func components(_ expiration: Int) -> (year: Int, month: Int, day: Int) {
        (expiration / 10_000, (expiration % 10_000) / 100, expiration % 100)
    }

    static func longExpiration(_ expiration: Int, locale: Locale = AppLocale.current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = components(expiration)
        guard let date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) else {
            return shortExpiration(expiration)
        }
        var style = Date.FormatStyle.dateTime.year().month(.abbreviated).day().locale(locale)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func monthDayExpiration(_ expiration: Int, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = components(expiration)
        guard let date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) else {
            return shortExpiration(expiration)
        }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(locale)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func shortExpiration(_ expiration: Int) -> String {
        let parts = components(expiration)
        return String(format: "%02d/%02d", parts.month, parts.day)
    }

    static func daysToExpiration(_ expiration: Int, now: Date = Date()) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let parts = components(expiration)
        guard let date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)),
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day else {
            return nil
        }
        return max(0, days)
    }
}

struct OptionStrategyCard: View {
    let group: OptionStrategyGroup
    let locale: Locale

    private var showsLegExpiration: Bool {
        !group.hasSingleExpiration
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider()
                .opacity(0.36)

            VStack(spacing: 0) {
                if let stock = group.stock {
                    stockRow(stock)
                }
                ForEach(group.legs) { leg in
                    legRow(leg)
                }
            }

            if !group.kind.isSingleLeg {
                Divider()
                    .opacity(0.36)

                footer
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    private var sideMinWidth: CGFloat {
        locale.language.languageCode?.identifier == "zh" ? 22 : 34
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            SymbolLogoView(symbol: OCCOptionSymbol.baseUnderlying(from: group.underlying), size: 38, assetCategory: .stock)

            VStack(spacing: 7) {
                HStack(alignment: .center, spacing: 8) {
                    Text(group.underlying)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()

                    Text(L10n.OptionStrategy.kind(group.kind, locale: locale))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill), in: Capsule())

                    Spacer(minLength: 4)

                    Text(OptionStrategyDisplay.signedMoney(group.unrealizedProfitLoss))
                        .font(.headline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(OptionStrategyDisplay.tint(for: group.unrealizedProfitLoss))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(OptionStrategyDisplay.summaryText(group, locale: locale, compact: true))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 4)

                    Text(AppFormatter.signedPercent(group.unrealizedProfitLossRatio.map(OptionStrategyDisplay.double)))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(OptionStrategyDisplay.tint(for: group.unrealizedProfitLoss))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    private func legRow(_ leg: OptionStrategyLeg) -> some View {
        row(
            side: OptionStrategyDisplay.sideText(leg, locale: locale),
            sideTint: OptionStrategyDisplay.sideTint(leg),
            name: OptionStrategyDisplay.contractText(leg, showsExpiration: false),
            expiration: showsLegExpiration ? OptionStrategyDisplay.shortExpiration(leg.input.expiration) : nil,
            quantity: OptionStrategyDisplay.signedQuantity(leg),
            price: OptionStrategyDisplay.optionPrice(leg.input.price),
            profitLoss: leg.unrealizedProfitLoss
        )
    }

    private func stockRow(_ stock: OptionStrategyStockLeg) -> some View {
        row(
            side: L10n.OptionStrategy.holdShort(locale: locale),
            sideTint: .secondary,
            name: L10n.OptionStrategy.shares(locale: locale),
            expiration: nil,
            quantity: OptionStrategyDisplay.signedShares(stock),
            price: AppFormatter.price(stock.input.price, category: .stock),
            profitLoss: stock.unrealizedProfitLoss
        )
    }

    private func row(
        side: String,
        sideTint: Color,
        name: String,
        expiration: String?,
        quantity: String,
        price: String,
        profitLoss: Decimal?
    ) -> some View {
        HStack(spacing: 6) {
            Text(side)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(sideTint)
                .lineLimit(1)
                .frame(minWidth: sideMinWidth, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let expiration {
                    Text(expiration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(quantity)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 28, alignment: .trailing)

            Text(price)
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minWidth: 52, alignment: .trailing)

            Text(OptionStrategyDisplay.signedMoney(profitLoss))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(OptionStrategyDisplay.tint(for: profitLoss))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(minWidth: 68, alignment: .trailing)
        }
        .padding(.vertical, expiration == nil ? 0 : 5)
        .frame(minHeight: 36)
    }

    private var footer: some View {
        let metrics = OptionStrategyDisplay.payoffSpec(group, underlyingPrice: nil)
            .map(OptionPayoffEngine.computeMetrics(for:))

        return HStack(alignment: .top, spacing: 12) {
            if let metrics {
                metric(
                    title: L10n.Trade.optionPayoffMaxProfit(locale: locale),
                    value: OptionStrategyDisplay.boundText(metrics.maxProfitDecimal, locale: locale),
                    valueTint: OptionStrategyDisplay.boundTint(metrics.maxProfitDecimal, isMaxProfit: true)
                )
                metric(
                    title: L10n.Trade.optionPayoffBreakeven(locale: locale),
                    value: OptionStrategyDisplay.breakevenText(metrics)
                )
                metric(
                    title: L10n.Trade.optionPayoffMaxLoss(locale: locale),
                    value: OptionStrategyDisplay.boundText(metrics.maxLossDecimal, locale: locale),
                    valueTint: OptionStrategyDisplay.boundTint(metrics.maxLossDecimal, isMaxProfit: false)
                )
            } else {
                metric(
                    title: OptionStrategyDisplay.netPremiumTitle(group, locale: locale),
                    value: OptionStrategyDisplay.netPremiumText(group)
                )
                metric(
                    title: L10n.string("position_detail.market_value", locale: locale),
                    value: AppFormatter.money(group.marketValue)
                )
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }

    private func metric(title: String, value: String, valueTint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(value)
                .font(.footnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(valueTint)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct OptionStrategyPositionList: View {
    let positions: [Holding]
    var stocks: [Holding] = []
    var precomputedGroups: [OptionStrategyGroup]? = nil
    let locale: Locale

    var body: some View {
        LazyVStack(spacing: 12) {
            ForEach(OptionPositionListItem.items(for: positions, stocks: stocks, precomputedGroups: precomputedGroups)) { item in
                switch item {
                case .position(let position):
                    NavigationLink {
                        PositionDetailView(position: position)
                    } label: {
                        PositionListCard(position: position, locale: locale)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(position.listAccessibilityTitle(locale: locale))

                case .strategy(let group, let positions):
                    NavigationLink {
                        if group.kind.isSingleLeg, let position = group.legs.first.flatMap({ positions[$0.input.symbol] }) {
                            PositionDetailView(position: position)
                        } else {
                            OptionStrategyDetailView(group: group)
                        }
                    } label: {
                        OptionStrategyCard(group: group, locale: locale)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
