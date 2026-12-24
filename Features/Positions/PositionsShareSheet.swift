import Charts
import SwiftUI

struct PositionsSharePayload: Identifiable {
    let id = UUID()
    let positions: [Holding]
    let account: AlpacaAccount?
    let capturedAt: Date

    let holdings: [PositionsShareHolding]

    init(positions: [Holding], account: AlpacaAccount?, capturedAt: Date = .now) {
        self.positions = positions
        self.account = account
        self.capturedAt = capturedAt
        self.holdings = Self.holdings(for: positions)
    }

    private static func holdings(for positions: [Holding]) -> [PositionsShareHolding] {
        let options = positions.filter { $0.assetCategory == .option }
        var result = positions
            .filter { $0.assetCategory != .option }
            .map(PositionsShareHolding.init(position:))

        for item in OptionPositionListItem.items(for: options) {
            switch item {
            case .position(let position):
                result.append(PositionsShareHolding(position: position))
            case .strategy(let group, let positionsBySymbol):
                let currencyCode = group.legs.first
                    .flatMap { positionsBySymbol[$0.input.symbol]?.currencyCode } ?? "USD"
                result.append(PositionsShareHolding(group: group, currencyCode: currencyCode))
            }
        }

        return result.sorted { lhs, rhs in
            let lhsResult = abs(lhs.unrealizedPL ?? 0)
            let rhsResult = abs(rhs.unrealizedPL ?? 0)
            if lhsResult != rhsResult {
                return lhsResult > rhsResult
            }
            let lhsValue = abs(lhs.marketValue ?? 0)
            let rhsValue = abs(rhs.marketValue ?? 0)
            if lhsValue != rhsValue {
                return lhsValue > rhsValue
            }
            return lhs.id < rhs.id
        }
    }

    var currencyCode: String {
        let preferred = account?.currency ?? "USD"
        if !positions.inCurrency(preferred).isEmpty {
            return preferred
        }
        let currencies = Set(positions.map { $0.currencyCode.uppercased() })
        if currencies.count == 1, let only = positions.first?.currencyCode {
            return only
        }
        return preferred
    }

    private var countedPositions: [Holding] {
        positions.inCurrency(currencyCode)
    }

    var totalUnrealizedPL: Decimal? {
        Self.sum(countedPositions.map(\.unrealizedPL))
    }

    var totalUnrealizedPLPercent: Decimal? {
        guard let totalUnrealizedPL,
              let totalCostBasis = Self.sumAbsolute(countedPositions.map(\.costBasis)),
              totalCostBasis != 0 else {
            return nil
        }

        return totalUnrealizedPL / totalCostBasis
    }

    var countedHoldings: [PositionsShareHolding] {
        holdings.filter { $0.currencyCode.caseInsensitiveCompare(currencyCode) == .orderedSame }
    }

    func visibleRows(limit: Int) -> [PositionsShareHolding] {
        Array(holdings.prefix(limit))
    }

    func allocationSlices(limit: Int, locale: Locale) -> [PositionsShareAllocationSlice] {
        let counted = countedHoldings
        let valued = counted.compactMap { holding -> PositionsShareAllocationEntry? in
            guard let marketValue = holding.marketValue, marketValue != 0 else {
                return nil
            }
            return PositionsShareAllocationEntry(
                id: holding.id,
                title: holding.title(locale: locale),
                value: abs(marketValue)
            )
        }
        .sorted { lhs, rhs in
            if lhs.value != rhs.value {
                return lhs.value > rhs.value
            }
            if lhs.title != rhs.title {
                return lhs.title < rhs.title
            }
            return lhs.id < rhs.id
        }

        let entries = valued.isEmpty
            ? counted.map { PositionsShareAllocationEntry(id: $0.id, title: $0.title(locale: locale), value: 1) }
            : valued
        return allocationSlices(from: entries, limit: limit, locale: locale)
    }

    private func allocationSlices(
        from entries: [PositionsShareAllocationEntry],
        limit: Int,
        locale: Locale
    ) -> [PositionsShareAllocationSlice] {
        guard !entries.isEmpty else {
            return []
        }

        let total = entries.reduce(Decimal.zero) { $0 + $1.value }
        let maximumSliceCount = max(limit, 1)
        let visibleEntryCount = entries.count > maximumSliceCount
            ? maximumSliceCount - 1
            : entries.count
        let visibleEntries = Array(entries.prefix(visibleEntryCount))
        let hiddenValue = entries.dropFirst(visibleEntryCount).reduce(Decimal.zero) { $0 + $1.value }

        let visibleSlices = visibleEntries.enumerated().map { index, entry in
            PositionsShareAllocationSlice(
                id: entry.id,
                title: entry.title,
                value: NSDecimalNumber(decimal: entry.value).doubleValue,
                percentText: Self.percentText(entry.value, total: total),
                color: Self.palette[index % Self.palette.count]
            )
        }

        guard hiddenValue > 0 else {
            return visibleSlices
        }

        return visibleSlices + [
            PositionsShareAllocationSlice(
                id: "others",
                title: L10n.PositionsShare.other(locale: locale),
                value: NSDecimalNumber(decimal: hiddenValue).doubleValue,
                percentText: Self.percentText(hiddenValue, total: total),
                color: Self.palette[visibleSlices.count % Self.palette.count]
            )
        ]
    }

    private static func sum(_ values: [String?]) -> Decimal? {
        guard !values.isEmpty else {
            return nil
        }

        var total: Decimal = 0
        for raw in values {
            guard let decimal = NumberParser.decimal(from: raw) else {
                return nil
            }
            total += decimal
        }
        return total
    }

    private static func sumAbsolute(_ values: [String?]) -> Decimal? {
        guard !values.isEmpty else {
            return nil
        }

        var total: Decimal = 0
        for raw in values {
            guard let decimal = NumberParser.decimal(from: raw) else {
                return nil
            }
            total += abs(decimal)
        }
        return total
    }

    private static func percentText(_ value: Decimal, total: Decimal) -> String {
        guard total > 0 else {
            return AppFormatter.placeholder
        }

        return AppFormatter.percent(NSDecimalNumber(decimal: value / total).doubleValue, fractionLength: 0)
    }

    private static let palette: [Color] = [
        Color(red: 0.290, green: 0.435, blue: 0.647),
        Color(red: 0.239, green: 0.569, blue: 0.549),
        Color(red: 0.831, green: 0.635, blue: 0.298),
        Color(red: 0.486, green: 0.435, blue: 0.624),
        Color(red: 0.557, green: 0.588, blue: 0.643),
        Color(red: 0.784, green: 0.478, blue: 0.420)
    ]
}

struct PositionsShareSheet: View {
    @Environment(\.locale) private var locale
    let payload: PositionsSharePayload

    var body: some View {
        SharePosterSheet(
            title: L10n.PositionsShare.title,
            previewAccessibility: L10n.PositionsShare.previewAccessibility,
            sharePreviewTitle: L10n.PositionsShare.sharePreviewTitle(count: payload.holdings.count, locale: locale),
            contentID: payload.id,
            card: { PositionsShareCard(payload: payload) }
        )
    }
}

struct PositionsShareCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.shareCardStyle) private var style
    @Environment(\.sharePosterFormat) private var format
    let payload: PositionsSharePayload

    private static let allocationLimit = 4
    private static let rowLimits = [5, 4, 3]
    private static let sparseRowLimit = 3

    private var isSparse: Bool { payload.holdings.count <= Self.sparseRowLimit }
    private var pieSize: CGFloat { isSparse || format == .landscape ? 160 : 136 }

    private var totalUnrealizedTint: Color {
        guard payload.totalUnrealizedPL != nil else {
            return style.secondaryText
        }
        return PositionDisplay.tint(for: payload.totalUnrealizedPL)
    }

    private var isUnrealizedPercentPositive: Bool {
        guard let percent = payload.totalUnrealizedPLPercent else {
            return true
        }
        return AppPrecision.truncatePercentRatio(percent) >= 0
    }

    private var pills: [ShareCardPill] {
        payload.totalUnrealizedPLPercent.map {
            [.change(AppFormatter.signedPercent($0), isPositive: isUnrealizedPercentPositive)]
        } ?? []
    }

    private var title: String { L10n.PositionsShare.portfolioSnapshot(locale: locale) }
    private var badges: [String] {
        [L10n.PositionsShare.positionCount(count: payload.holdings.count, locale: locale)]
    }
    private var timestampText: String { ShareCardFooter.timestamp(payload.capturedAt, locale: locale) }

    var body: some View {
        if payload.holdings.count == 1, let holding = payload.holdings.first {
            statement(holding)
        } else {
            overview
        }
    }

    private func statement(_ holding: PositionsShareHolding) -> some View {
        ShareCardStatement(
            accentTint: totalUnrealizedTint,
            timestampText: timestampText,
            title: ShareCardTitle(
                title: title,
                badges: badges,
                subtitle: [holding.title(locale: locale), holding.subtitle(locale: locale)]
                    .compactMap { $0 }
                    .joined(separator: " · "),
                emphasis: .large
            ),
            hero: hero(emphasis: .large)
        ) {
            ShareCardMetricStrip(
                metrics: [
                    ShareCardMetric(
                        title: L10n.PositionsShare.entryPrice(locale: locale),
                        value: holding.entryPriceText
                    ),
                    ShareCardMetric(
                        title: L10n.PositionsShare.latestPrice(locale: locale),
                        value: holding.latestPriceText
                    )
                ],
                emphasis: .large
            )
        }
    }

    private var overview: some View {
        ShareCardScaffold(accentTint: totalUnrealizedTint, timestampText: timestampText) {
            VStack(alignment: .leading, spacing: 0) {
                ShareCardTitle(title: title, badges: badges)

                hero(emphasis: isSparse || format == .landscape ? .standard : .compact)
                    .padding(.top, 14)

                allocationCard
                    .padding(.top, 14)
            }
        } detail: {
            ViewThatFits(in: .vertical) {
                ForEach(Self.rowLimits, id: \.self) { limit in
                    holdingsSection(limit: limit)
                }
            }
        }
    }

    private func hero(emphasis: ShareCardEmphasis) -> ShareCardHero {
        ShareCardHero(
            caption: L10n.PositionsShare.unrealizedPL(locale: locale),
            value: AppFormatter.signedCompactMoney(payload.totalUnrealizedPL, currencyCode: payload.currencyCode),
            valueTint: totalUnrealizedTint,
            pills: pills,
            emphasis: emphasis
        )
    }

    private var allocationCard: some View {
        let slices = payload.allocationSlices(limit: Self.allocationLimit, locale: locale)

        return HStack(alignment: .center, spacing: 20) {
            PositionsSharePieChart(
                slices: slices,
                positionCount: payload.countedHoldings.count,
                style: style,
                locale: locale
            )
            .frame(width: pieSize, height: pieSize)

            PositionsShareLegend(
                slices: slices,
                locale: locale,
                style: style
            )
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: format == .landscape ? .infinity : nil, alignment: .leading)
        .shareCardSurface()
    }

    private func holdingsSection(limit: Int) -> some View {
        let rows = payload.visibleRows(limit: limit)
        let hiddenCount = max(payload.holdings.count - rows.count, 0)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.PositionsShare.holdings(locale: locale))
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .foregroundStyle(style.primaryText)

                Spacer()

                if hiddenCount > 0 {
                    Text(L10n.PositionsShare.morePositions(count: hiddenCount, locale: locale))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(style.tertiaryText)
                }
            }

            VStack(spacing: 0) {
                PositionsShareTableHeader(style: style, locale: locale)

                ShareCardDivider()

                ForEach(rows) { holding in
                    PositionsShareTableRow(
                        holding: holding,
                        locale: locale,
                        style: style,
                        scale: isSparse ? 1.2 : 1
                    )
                    .frame(maxHeight: .infinity)

                    if holding.id != rows.last?.id {
                        ShareCardDivider()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .frame(maxHeight: .infinity)
            .shareCardSurface()
        }
    }
}

private struct PositionsSharePieChart: View {
    let slices: [PositionsShareAllocationSlice]
    let positionCount: Int
    let style: ShareCardStyle
    let locale: Locale

    var body: some View {
        ZStack {
            Chart(slices) { slice in
                SectorMark(
                    angle: .value(L10n.PositionsShare.allocation(locale: locale), slice.value),
                    innerRadius: .ratio(0.65),
                    angularInset: 1.5
                )
                .cornerRadius(4)
                .foregroundStyle(slice.color)
            }
            .chartLegend(.hidden)

            VStack(spacing: 1) {
                Text("\(positionCount)")
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(style.primaryText)

                Text(L10n.PositionsShare.positionCount(count: positionCount, locale: locale))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(style.tertiaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(width: 72)
        }
    }
}

private struct PositionsShareLegend: View {
    let slices: [PositionsShareAllocationSlice]
    let locale: Locale
    let style: ShareCardStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L10n.PositionsShare.allocation(locale: locale))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)
                .lineLimit(1)

            ForEach(slices) { slice in
                HStack(spacing: 8) {
                    Circle()
                        .fill(slice.color)
                        .frame(width: 8, height: 8)

                    Text(slice.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(style.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.70)

                    Spacer(minLength: 8)

                    Text(slice.percentText)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PositionsShareTableColumns {
    let asset: CGFloat
    let price: CGFloat

    init(format: SharePosterFormat) {
        switch format {
        case .portrait:
            asset = 168
            price = 88
        case .landscape:
            asset = 150
            price = 76
        }
    }
}

private struct PositionsShareTableHeader: View {
    @Environment(\.sharePosterFormat) private var format
    let style: ShareCardStyle
    let locale: Locale

    var body: some View {
        let columns = PositionsShareTableColumns(format: format)

        HStack(spacing: 8) {
            Text(L10n.PositionsShare.assetCode(locale: locale))
                .frame(width: columns.asset, alignment: .leading)

            Text(L10n.PositionsShare.entryPrice(locale: locale))
                .frame(width: columns.price, alignment: .trailing)

            Text(L10n.PositionsShare.latestPrice(locale: locale))
                .frame(width: columns.price, alignment: .trailing)

            Text(L10n.PositionsShare.unrealizedPL(locale: locale))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .bold, design: .rounded))
        .foregroundStyle(style.metricTitleText)
        .lineLimit(1)
        .minimumScaleFactor(0.68)
        .padding(.bottom, 8)
    }
}

private struct PositionsShareTableRow: View {
    @Environment(\.sharePosterFormat) private var format
    let holding: PositionsShareHolding
    let locale: Locale
    let style: ShareCardStyle
    let scale: CGFloat

    var body: some View {
        let columns = PositionsShareTableColumns(format: format)

        HStack(spacing: 8) {
            assetCell
                .frame(width: columns.asset, alignment: .leading)

            Text(holding.entryPriceText)
                .frame(width: columns.price, alignment: .trailing)

            Text(holding.latestPriceText)
                .frame(width: columns.price, alignment: .trailing)

            Text(AppFormatter.signedCompactMoney(holding.unrealizedPL, currencyCode: holding.currencyCode))
                .foregroundStyle(PositionDisplay.tint(for: holding.unrealizedPL))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 15 * scale, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(style.secondaryText)
        .lineLimit(1)
        .minimumScaleFactor(0.60)
        .padding(.vertical, 6.5)
    }

    @ViewBuilder
    private var assetCell: some View {
        if let subtitle = holding.subtitle(locale: locale) {
            VStack(alignment: .leading, spacing: 2) {
                Text(holding.title(locale: locale))
                    .font(.system(size: 15 * scale, weight: .black, design: .rounded))
                    .foregroundStyle(style.primaryText)
                    .minimumScaleFactor(0.62)

                Text(subtitle)
                    .font(.system(size: 11 * scale, weight: .semibold, design: .rounded))
                    .foregroundStyle(style.tertiaryText)
                    .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
        } else {
            Text(holding.title(locale: locale))
                .font(.system(size: 16 * scale, weight: .black, design: .rounded))
                .monospaced()
                .foregroundStyle(style.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.64)
        }
    }
}

struct PositionsShareHolding: Identifiable {
    fileprivate enum Kind {
        case position(Holding)
        case option(Holding, OptionStrategyLegInput)
        case strategy(OptionStrategyGroup)
    }

    let id: String
    let currencyCode: String
    let marketValue: Decimal?
    let unrealizedPL: Decimal?
    fileprivate let kind: Kind

    init(position: Holding) {
        id = "position|\(position.id)"
        currencyCode = position.currencyCode
        marketValue = NumberParser.decimal(from: position.marketValue)
        unrealizedPL = NumberParser.decimal(from: position.unrealizedPL)
        if position.assetCategory == .option, let input = OptionStrategyLegInput(position: position) {
            kind = .option(position, input)
        } else {
            kind = .position(position)
        }
    }

    init(group: OptionStrategyGroup, currencyCode: String) {
        id = "strategy|\(group.id)"
        self.currencyCode = currencyCode
        marketValue = group.marketValue
        unrealizedPL = group.unrealizedProfitLoss
        kind = .strategy(group)
    }

    func title(locale: Locale) -> String {
        switch kind {
        case .position(let position):
            PositionDisplay.normalizedSymbol(position.symbol)
        case .option(_, let input):
            Self.contractTitle(input)
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                Self.contractTitle(leg.input)
            } else {
                "\(OCCOptionSymbol.baseUnderlying(from: group.underlying)) \(L10n.OptionStrategy.kind(group.kind, locale: locale))"
            }
        }
    }

    func subtitle(locale: Locale) -> String? {
        switch kind {
        case .position(let position):
            position.isShort ? L10n.PositionDetail.short(locale: locale) : nil
        case .option(_, let input):
            Self.contractSubtitle(expiration: input.expiration, quantity: input.quantity, locale: locale)
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                Self.contractSubtitle(expiration: leg.input.expiration, quantity: leg.quantity, locale: locale)
            } else {
                Self.strategySubtitle(group, locale: locale)
            }
        }
    }

    var entryPriceText: String {
        switch kind {
        case .position(let position), .option(let position, _):
            AppFormatter.price(
                position.averageEntryPrice,
                category: position.assetCategory,
                currencyCode: position.currencyCode
            )
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                AppFormatter.price(leg.input.averageCost, category: .option, currencyCode: currencyCode)
            } else {
                AppFormatter.price(Self.perShare(group.netCost, group: group), category: .option, currencyCode: currencyCode)
            }
        }
    }

    var latestPriceText: String {
        switch kind {
        case .position(let position), .option(let position, _):
            AppFormatter.price(
                position.currentPrice,
                category: position.assetCategory,
                currencyCode: position.currencyCode
            )
        case .strategy(let group):
            if group.kind.isSingleLeg, let leg = group.legs.first {
                AppFormatter.price(leg.input.price, category: .option, currencyCode: currencyCode)
            } else {
                AppFormatter.price(Self.perShare(group.marketValue, group: group), category: .option, currencyCode: currencyCode)
            }
        }
    }

    private static func perShare(_ total: Decimal?, group: OptionStrategyGroup) -> Decimal? {
        guard let total,
              group.units > 0,
              let multiplier = group.legs.first?.input.multiplier,
              multiplier > 0,
              group.legs.allSatisfy({ $0.input.multiplier == multiplier }) else {
            return nil
        }
        return total / (Decimal(group.units) * multiplier)
    }

    private static func contractTitle(_ input: OptionStrategyLegInput) -> String {
        let right = input.right == .call ? "Call" : "Put"
        let strike = NSDecimalNumber(decimal: input.strike).stringValue
        return "\(OCCOptionSymbol.baseUnderlying(from: input.underlying)) \(right) \(strike)"
    }

    private static func contractSubtitle(expiration: Int, quantity: Decimal, locale: Locale) -> String {
        let magnitude = AppPrecision.truncateQuantity(abs(quantity), category: .option)
        let count = AppFormatter.quantity(magnitude, category: .option)
        let signed = quantity < 0 ? "-\(count)" : "+\(count)"
        let unit = magnitude == 1
            ? L10n.PositionDetail.quantityUnitContract(locale: locale)
            : L10n.PositionDetail.quantityUnitContracts(locale: locale)
        return "\(OptionStrategyDisplay.shortExpiration(expiration)) · \(signed) \(unit)"
    }

    private static func strategySubtitle(_ group: OptionStrategyGroup, locale: Locale) -> String {
        let expirations = group.expirations
        let dates: String = if let first = expirations.first, let last = expirations.last, first != last {
            "\(OptionStrategyDisplay.shortExpiration(first)) – \(OptionStrategyDisplay.shortExpiration(last))"
        } else {
            expirations.first.map(OptionStrategyDisplay.shortExpiration) ?? AppFormatter.placeholder
        }
        return "\(dates) · \(L10n.OptionStrategy.units(group.units, locale: locale))"
    }
}

private struct PositionsShareAllocationEntry {
    let id: String
    let title: String
    let value: Decimal
}

struct PositionsShareAllocationSlice: Identifiable {
    let id: String
    let title: String
    let value: Double
    let percentText: String
    let color: Color
}
