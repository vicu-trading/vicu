import Charts
import SwiftUI

enum HomeHoldingsGrouping: String, CaseIterable, Identifiable {
    case holding
    case category

    var id: String { rawValue }
}

struct HomeUnderlyingHolding: Equatable {
    let symbol: String
    let positions: [Holding]
    let stock: Holding?
    let strategies: [OptionStrategyGroup]

    var soleStrategy: OptionStrategyGroup? {
        guard stock == nil,
              strategies.count == 1,
              let strategy = strategies.first,
              !strategy.kind.isSingleLeg else {
            return nil
        }
        let coveredSymbols = Set(strategy.legs.map(\.input.symbol))
        let allPositionsCovered = positions.allSatisfy { position in
            position.isTradableBySymbol && coveredSymbols.contains(OCCOptionSymbol(position.symbol)?.symbol ?? position.symbol.uppercased())
        }
        return allPositionsCovered ? strategy : nil
    }
}

struct HomeHoldingsSegment: Identifiable, Equatable {
    enum Kind: Equatable {
        case position(Holding)
        case underlying(HomeUnderlyingHolding)
        case category(PortfolioAllocationCategory)
        case others(count: Int)
        case cash
    }

    let id: String
    let kind: Kind
    let value: Double
    let weight: Double
    let unrealizedPL: Double?
    var unpricedCount = 0
    var displayWeight: Double = 0

    var isUnpriced: Bool { unpricedCount > 0 && weight == 0 }
}

enum HomeHoldingsSegments {
    static let maximumPositionSegments = 7
    static let minimumDisplayWeight = 0.025

    static func displayWeights(for weights: [Double], minimum: Double = minimumDisplayWeight) -> [Double] {
        let clamped = weights.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let total = clamped.reduce(0, +)
        guard total > 0 else { return clamped }

        let shares = clamped.map { $0 / total }
        let floor = min(max(minimum, 0), 1 / Double(shares.count))
        var lifted = Set<Int>()

        while lifted.count < shares.count {
            let freeSum = shares.indices.reduce(0) { lifted.contains($1) ? $0 : $0 + shares[$1] }
            guard freeSum > 0 else { break }
            let scale = (1 - Double(lifted.count) * floor) / freeSum
            let below = shares.indices.filter { !lifted.contains($0) && shares[$0] * scale < floor - 1e-12 }
            if below.isEmpty {
                return shares.indices.map { lifted.contains($0) ? floor : shares[$0] * scale }
            }
            lifted.formUnion(below)
        }
        return shares.map { _ in 1 / Double(shares.count) }
    }

    private static func applyingDisplayWeights(_ segments: [HomeHoldingsSegment]) -> [HomeHoldingsSegment] {
        let display = displayWeights(for: segments.map(\.weight))
        return zip(segments, display).map { segment, displayWeight in
            var segment = segment
            segment.displayWeight = displayWeight
            return segment
        }
    }

    static func underlyingSymbol(for position: Holding) -> String {
        OCCOptionSymbol.underlyingSymbol(for: position.symbol, isOption: position.assetCategory == .option)
    }

    private static func signedMarketValue(of position: Holding) -> Decimal? {
        guard let marketValue = NumberParser.decimal(from: position.marketValue) else {
            return nil
        }
        return position.isShort ? -abs(marketValue) : abs(marketValue)
    }

    static func byHolding(
        positions: [Holding],
        cashBalance: Double,
        precomputedStrategiesByUnderlying: [String: [OptionStrategyGroup]]? = nil
    ) -> [HomeHoldingsSegment] {
        struct ParsedItem {
            let kind: HomeHoldingsSegment.Kind
            let id: String
            let symbol: String
            let value: Decimal
            let unrealizedPL: Decimal?
            let unpricedCount: Int
            let isValued: Bool
        }

        let byUnderlying = Dictionary(grouping: positions, by: underlyingSymbol(for:))

        let items = byUnderlying
            .compactMap { symbol, members -> ParsedItem? in
                let unpricedCount = members.count { signedMarketValue(of: $0) == nil }
                let isFullyPriced = unpricedCount == 0
                let counted = isFullyPriced
                    ? members
                    : members.filter { $0.assetCategory != .option && signedMarketValue(of: $0) != nil }
                let values = counted.compactMap(signedMarketValue(of:))

                let profitLosses = members.compactMap { NumberParser.decimal(from: $0.unrealizedPL) }
                let completePL = isFullyPriced && profitLosses.count == members.count
                    ? profitLosses.reduce(Decimal.zero, +)
                    : nil
                let hasNonZeroValue = values.contains(where: { $0 != 0 })
                let hasNonZeroPL = (completePL ?? 0) != 0
                let netValue = abs(values.reduce(Decimal.zero, +))
                let isValued = isFullyPriced ? (hasNonZeroValue || hasNonZeroPL) : netValue > 0
                guard isValued || unpricedCount > 0 else {
                    return nil
                }

                let options = members.filter { $0.assetCategory == .option }
                let usStocks = members.filter {
                    ($0.assetCategory == .stock || $0.assetCategory == .etf) && $0.isUSMarketTradable
                }

                let kind: HomeHoldingsSegment.Kind
                let id: String
                if options.isEmpty, members.count == 1, let position = members.first {
                    kind = .position(position)
                    id = "position-\(position.id)"
                } else {
                    let strategies = precomputedStrategiesByUnderlying?[symbol]
                        ?? OptionPositionListItem.strategies(for: options, stocks: usStocks)
                    kind = .underlying(
                        HomeUnderlyingHolding(
                            symbol: symbol,
                            positions: members.sorted { $0.symbol < $1.symbol },
                            stock: members.first { $0.assetCategory != .option },
                            strategies: strategies
                        )
                    )
                    id = "underlying-\(symbol)"
                }

                return ParsedItem(
                    kind: kind,
                    id: id,
                    symbol: symbol,
                    value: abs(values.reduce(Decimal.zero, +)),
                    unrealizedPL: completePL,
                    unpricedCount: unpricedCount,
                    isValued: isValued
                )
            }
            .sorted {
                if $0.value != $1.value {
                    return $0.value > $1.value
                }
                return $0.symbol < $1.symbol
            }

        let parsed = items.filter(\.isValued)
        let unpriced = items.filter { !$0.isValued }.map { item in
            HomeHoldingsSegment(
                id: item.id,
                kind: item.kind,
                value: 0,
                weight: 0,
                unrealizedPL: nil,
                unpricedCount: item.unpricedCount
            )
        }

        let cash: Decimal = (cashBalance.isFinite && cashBalance > 0)
            ? (Decimal(string: String(cashBalance)) ?? Decimal(cashBalance))
            : 0
        let total = parsed.reduce(Decimal.zero) { $0 + $1.value } + cash
        guard total > 0 else { return unpriced }

        let individualCount = parsed.count > maximumPositionSegments ? maximumPositionSegments - 1 : parsed.count
        var segments = parsed.prefix(individualCount).map { item in
            let weight = NSDecimalNumber(decimal: item.value / total).doubleValue
            return HomeHoldingsSegment(
                id: item.id,
                kind: item.kind,
                value: NSDecimalNumber(decimal: item.value).doubleValue,
                weight: weight,
                unrealizedPL: item.unrealizedPL.map { NSDecimalNumber(decimal: $0).doubleValue },
                unpricedCount: item.unpricedCount
            )
        }

        let remainder = parsed.dropFirst(individualCount)
        if !remainder.isEmpty {
            let value = remainder.reduce(Decimal.zero) { $0 + $1.value }
            let remainderPLs = remainder.compactMap(\.unrealizedPL)
            let unpricedCount = remainder.reduce(0) { $0 + $1.unpricedCount }
            let unrealizedPL: Double? = remainderPLs.count != remainder.count || unpricedCount > 0
                ? nil
                : NSDecimalNumber(decimal: remainderPLs.reduce(Decimal.zero, +)).doubleValue
            segments.append(
                HomeHoldingsSegment(
                    id: "others",
                    kind: .others(count: remainder.count),
                    value: NSDecimalNumber(decimal: value).doubleValue,
                    weight: NSDecimalNumber(decimal: value / total).doubleValue,
                    unrealizedPL: unrealizedPL,
                    unpricedCount: unpricedCount
                )
            )
        }

        if cash > 0 {
            segments.append(
                HomeHoldingsSegment(
                    id: "cash",
                    kind: .cash,
                    value: NSDecimalNumber(decimal: cash).doubleValue,
                    weight: NSDecimalNumber(decimal: cash / total).doubleValue,
                    unrealizedPL: nil
                )
            )
        }
        return applyingDisplayWeights(segments) + unpriced
    }

    static func byCategory(allocation: PortfolioAllocationBreakdown) -> [HomeHoldingsSegment] {
        let visible = allocation.segments.filter { $0.weight.isFinite && $0.weight > 0 && $0.value.isFinite }
        let unpriced = allocation.segments.filter { $0.unpricedCount > 0 && $0.value == 0 }.map { segment in
            HomeHoldingsSegment(
                id: "category-\(segment.category.id)",
                kind: .category(segment.category),
                value: 0,
                weight: 0,
                unrealizedPL: nil,
                unpricedCount: segment.unpricedCount
            )
        }
        let total = visible.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return unpriced }

        return applyingDisplayWeights(visible.map { segment in
            HomeHoldingsSegment(
                id: "category-\(segment.category.id)",
                kind: segment.category == .cash ? .cash : .category(segment.category),
                value: segment.value,
                weight: segment.weight / total,
                unrealizedPL: segment.category == .cash || segment.unpricedCount > 0 ? nil : segment.unrealizedPL,
                unpricedCount: segment.unpricedCount
            )
        }) + unpriced
    }

    static func index(atFraction fraction: Double, in segments: [HomeHoldingsSegment]) -> Int? {
        guard !segments.isEmpty, fraction >= 0, fraction < 1 else { return nil }
        var cumulative = 0.0
        for (index, segment) in segments.enumerated() {
            cumulative += segment.displayWeight
            if fraction < cumulative {
                return index
            }
        }
        return segments.count - 1
    }

    static func fraction(at location: CGPoint, in size: CGSize) -> Double? {
        let radius = min(size.width, size.height) / 2
        let dx = location.x - size.width / 2
        let dy = location.y - size.height / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        guard radius > 0, distance >= radius * 0.5, distance <= radius * 1.05 else { return nil }

        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        return min(angle / (2 * .pi), 0.999_999)
    }
}

extension PortfolioAllocationCategory {
    var chartColor: Color {
        switch self {
        case .stock: Color.primary.opacity(0.85)
        case .etf: Color(.systemIndigo).opacity(0.75)
        case .option: Color(.systemTeal).opacity(0.8)
        case .crypto: Color(.systemPurple).opacity(0.78)
        case .cash: Color(.systemGray3)
        }
    }
}

struct HomeHoldingsRingCard: View {
    @Environment(\.marketColors) private var market
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let allocation: PortfolioAllocationBreakdown
    var showsInitialSkeleton = false

    @State private var grouping: HomeHoldingsGrouping = .holding
    @State private var selectedID: String?
    @State private var tapSelectionTick = 0

    private static let ringSide: CGFloat = 200

    var body: some View {
        if showsInitialSkeleton {
            HomeHoldingsRingSkeleton()
        } else {
            let positions = app.portfolio.positions
            let segments = segments(for: positions)
            let ringSegments = segments.filter { !$0.isUnpriced }
            let colors = colors(for: ringSegments)
            let colorByID = Dictionary(uniqueKeysWithValues: zip(ringSegments.map(\.id), colors))
            let selectedIndex = ringSegments.firstIndex { $0.id == selectedID } ?? 0

            VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
                header(positionCount: Set(positions.map(HomeHoldingsSegments.underlyingSymbol(for:))).count)

                if positions.isEmpty {
                    AppEmptyStateView(
                        title: L10n.Positions.emptyTitle,
                        message: L10n.Positions.emptyDescription,
                        systemImage: AppIcon.Position.empty,
                        minHeight: 160
                    )
                } else if segments.isEmpty {
                    zeroValuePositionsList(positions)
                } else {
                    Picker(L10n.HomeAI.holdingsGrouping, selection: $grouping) {
                        Text(L10n.HomeAI.holdingsByHolding).tag(HomeHoldingsGrouping.holding)
                        Text(L10n.HomeAI.holdingsByCategory).tag(HomeHoldingsGrouping.category)
                    }
                    .pickerStyle(.segmented)
                    .appFeedback(.selection, trigger: grouping)

                    VStack(spacing: 12) {
                        if !ringSegments.isEmpty {
                            ring(segments: ringSegments, colors: colors, selectedIndex: selectedIndex)
                                .padding(.top, 20)
                                .padding(.bottom, 4)
                        }

                        rows(segments: segments, colorByID: colorByID)
                    }
                    .background(
                        AppTheme.ColorToken.groupedSurface,
                        in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                    )
                }
            }
            .onChange(of: grouping) { _, _ in
                selectedID = nil
            }
        }
    }

    private func header(positionCount: Int) -> some View {
        NavigationLink {
            PositionsView()
        } label: {
            AppSectionHeader(L10n.Positions.sectionTitle) {
                HStack(spacing: 6) {
                    if positionCount > 0 {
                        Text("\(positionCount)")
                            .font(AppTypography.detail.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.Positions.viewAllAccessibility(count: positionCount, locale: locale))
    }

    private func ring(segments: [HomeHoldingsSegment], colors: [Color], selectedIndex: Int) -> some View {
        let selected = segments[selectedIndex]
        let segmentIDs = segments.map(\.id)

        return Chart(Array(zip(segments.indices, segments)), id: \.1.id) { index, segment in
            SectorMark(
                angle: .value("Weight", segment.displayWeight),
                innerRadius: .ratio(index == selectedIndex ? 0.72 : 0.78),
                outerRadius: .ratio(index == selectedIndex ? 1.0 : 0.94),
                angularInset: segments.count > 1 ? 1.5 : 0
            )
            .cornerRadius(5)
            .foregroundStyle(colors[index])
        }
        .id(segmentIDs)
        .chartLegend(.hidden)
        .frame(width: Self.ringSide, height: Self.ringSide)
        .overlay {
            ringCenter(for: selected)
                .frame(width: Self.ringSide * 0.62, height: Self.ringSide * 0.62)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .contentShape(Rectangle())
        .gesture(
            SpatialTapGesture().onEnded { tap in
                let size = CGSize(width: Self.ringSide, height: Self.ringSide)
                guard let fraction = HomeHoldingsSegments.fraction(at: tap.location, in: size),
                      let index = HomeHoldingsSegments.index(atFraction: fraction, in: segments) else {
                    return
                }
                let tappedID = segments[index].id
                guard tappedID != segments[selectedIndex].id else { return }
                selectedID = tappedID
                tapSelectionTick += 1
            }
        )
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selectedIndex)
        .appFeedback(.selection, trigger: tapSelectionTick)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func ringCenter(for segment: HomeHoldingsSegment) -> some View {
        VStack(spacing: 2) {
            Text(title(for: segment))
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(AppFormatter.percent(segment.weight, fractionLength: 1))
                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(AppFormatter.compactMoney(segment.value, currencyCode: allocation.currencyCode))
                .font(AppTypography.detail.monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(
                segment.unrealizedPL.map { AppFormatter.signedCompactMoney($0, currencyCode: allocation.currencyCode) }
                    ?? unpricedText(for: segment)
                    ?? " "
            )
                .font(AppTypography.detail.monospacedDigit())
                .foregroundStyle(profitLossColor(segment.unrealizedPL))
                .lineLimit(1)
        }
        .minimumScaleFactor(0.8)
    }

    private func rows(segments: [HomeHoldingsSegment], colorByID: [String: Color]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(zip(segments.indices, segments)), id: \.1.id) { index, segment in
                NavigationLink {
                    destination(for: segment)
                } label: {
                    row(segment, color: segment.isUnpriced ? Color(.systemGray3) : (colorByID[segment.id] ?? Color(.systemGray3)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rowAccessibilityLabel(for: segment))

                if index != segments.count - 1 {
                    Divider().padding(.leading, dividerInset(for: segment))
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func zeroValuePositionsList(_ positions: [Holding]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(positions.enumerated()), id: \.element.id) { index, position in
                let isPriced = NumberParser.decimal(from: position.marketValue) != nil
                let segment = HomeHoldingsSegment(
                    id: "position-\(position.id)",
                    kind: .position(position),
                    value: 0,
                    weight: 0,
                    unrealizedPL: isPriced ? NumberParser.double(from: position.unrealizedPL) : nil,
                    unpricedCount: isPriced ? 0 : 1
                )
                NavigationLink {
                    PositionDetailView(position: position)
                } label: {
                    row(segment, color: Color(.systemGray3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rowAccessibilityLabel(for: segment))

                if index != positions.count - 1 {
                    Divider().padding(.leading, 64)
                }
            }
        }
        .padding(.horizontal, 16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func row(_ segment: HomeHoldingsSegment, color: Color) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            if case .position(let position) = segment.kind {
                SymbolLogoView(
                    symbol: position.symbol,
                    size: 32,
                    assetClass: position.assetClass,
                    assetCategory: position.assetCategory
                )
            } else if case .underlying(let holding) = segment.kind {
                SymbolLogoView(
                    symbol: holding.symbol,
                    size: 32,
                    assetClass: holding.stock?.assetClass,
                    assetCategory: holding.stock?.assetCategory ?? .stock
                )
            }

            holdingIdentity(segment)
                .frame(maxWidth: .infinity, alignment: .leading)
            holdingMetrics(segment)
                .layoutPriority(1)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 5)
        .frame(minHeight: 56)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func holdingIdentity(_ segment: HomeHoldingsSegment) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title(for: segment))
                .font(AppTypography.rowTitle.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            if let subtitle = subtitle(for: segment) {
                Text(subtitle)
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.74)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func holdingMetrics(_ segment: HomeHoldingsSegment) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(segment.isUnpriced ? AppFormatter.placeholder : AppFormatter.percent(segment.weight, fractionLength: 1))
                .font(AppTypography.rowValue)
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let unrealizedPL = segment.unrealizedPL {
                Text(AppFormatter.signedCompactMoney(unrealizedPL, currencyCode: currencyCode(for: segment)))
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(profitLossColor(unrealizedPL))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            } else if let unpricedText = unpricedText(for: segment) {
                Text(unpricedText)
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func currencyCode(for segment: HomeHoldingsSegment) -> String {
        if case .position(let position) = segment.kind {
            return position.currencyCode
        }
        return allocation.currencyCode
    }

    private func rowAccessibilityLabel(for segment: HomeHoldingsSegment) -> String {
        var parts = [title(for: segment)]
        let segmentCurrency = currencyCode(for: segment)
        if let subtitleText = subtitle(for: segment) {
            if case .position = segment.kind {
                parts.append("\(L10n.string("positions.quantity_prefix", locale: locale)) \(subtitleText)")
            } else {
                parts.append(subtitleText)
            }
        }
        if !segment.isUnpriced {
            parts.append(AppFormatter.compactMoney(segment.value, currencyCode: segmentCurrency))
            parts.append(AppFormatter.percent(segment.weight, fractionLength: 1))
        }
        if let unpricedText = unpricedText(for: segment) {
            parts.append(unpricedText)
        }
        if let unrealizedPL = segment.unrealizedPL {
            let prefix = L10n.string("positions.profit_loss_prefix", locale: locale)
            let money = AppFormatter.signedCompactMoney(unrealizedPL, currencyCode: segmentCurrency)
            parts.append("\(prefix) \(money)")
        }
        return parts.joined(separator: ", ")
    }

    private func dividerInset(for segment: HomeHoldingsSegment) -> CGFloat {
        switch segment.kind {
        case .position, .underlying: return 64
        case .category, .others, .cash: return 20
        }
    }

    @ViewBuilder
    private func destination(for segment: HomeHoldingsSegment) -> some View {
        switch segment.kind {
        case .position(let position):
            PositionDetailView(position: position)
        case .underlying(let holding):
            if holding.positions.count == 1, let position = holding.positions.first {
                PositionDetailView(position: position)
            } else if let strategy = holding.soleStrategy {
                OptionStrategyDetailView(group: strategy)
            } else {
                PositionsView(underlying: holding.symbol)
            }
        case .category(let category):
            PositionsView(initialCategory: category.positionCategory)
        case .others:
            PositionsView()
        case .cash:
            AccountView()
        }
    }

    private func segments(for positions: [Holding]) -> [HomeHoldingsSegment] {
        switch grouping {
        case .holding:
            HomeHoldingsSegments.byHolding(
                positions: positions.inCurrency(allocation.currencyCode),
                cashBalance: allocation.cashBalance,
                precomputedStrategiesByUnderlying: app.portfolio.optionStrategiesByUnderlying
            )
        case .category:
            HomeHoldingsSegments.byCategory(allocation: allocation)
        }
    }

    private func colors(for segments: [HomeHoldingsSegment]) -> [Color] {
        let store = SymbolBrandColorStore.shared
        let tones: [SymbolBrandTone?] = segments.map { segment in
            let symbol: String
            switch segment.kind {
            case .position(let position): symbol = Self.brandSymbol(for: position)
            case .underlying(let holding): symbol = OCCOptionSymbol.baseUnderlying(from: holding.symbol)
            case .category, .others, .cash: return nil
            }
            let lookup = WatchlistSymbolParser.canonicalEquitySymbol(from: symbol) ?? symbol
            return store.tone(for: lookup) ?? SymbolBrandPalette.fallbackTone(for: lookup)
        }
        let steps = SymbolBrandPalette.lightnessSteps(for: tones)

        return segments.indices.map { index in
            if let tone = tones[index] {
                return SymbolBrandPalette.color(for: tone, colorScheme: colorScheme, lightnessStep: steps[index])
            }
            switch segments[index].kind {
            case .category(let category):
                return category.chartColor
            case .others:
                return Color(.systemGray2)
            case .cash, .position, .underlying:
                return PortfolioAllocationCategory.cash.chartColor
            }
        }
    }

    static func brandSymbol(for position: Holding) -> String {
        let cleaned = position.symbol
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
        guard position.assetCategory == .option, cleaned.count > 15 else {
            return cleaned
        }

        let suffix = cleaned.suffix(15)
        let date = suffix.prefix(6)
        let type = suffix.dropFirst(6).prefix(1)
        let strike = suffix.suffix(8)
        guard date.allSatisfy(\.isNumber),
              (type == "C" || type == "P"),
              strike.allSatisfy(\.isNumber) else {
            return cleaned
        }

        let root = cleaned.dropLast(15)
        let stripped = root.reversed().drop(while: \.isNumber).reversed()
        return stripped.isEmpty ? String(root) : String(stripped)
    }

    private func title(for segment: HomeHoldingsSegment) -> String {
        switch segment.kind {
        case .position(let position):
            return position.symbol
        case .underlying(let holding):
            return holding.symbol
        case .category(let category):
            return category.positionCategory?.title(locale: locale) ?? L10n.string("account.cash", locale: locale)
        case .others(let count):
            return L10n.HomeAI.holdingsOthers(count: count, locale: locale)
        case .cash:
            return L10n.string("account.cash", locale: locale)
        }
    }

    private func subtitle(for segment: HomeHoldingsSegment) -> String? {
        switch segment.kind {
        case .position(let position):
            return quantityText(for: position)
        case .underlying(let holding):
            return Self.subtitle(for: holding, locale: locale)
        case .category, .others, .cash:
            return nil
        }
    }

    private func unpricedText(for segment: HomeHoldingsSegment) -> String? {
        segment.unpricedCount > 0 ? L10n.HomeAI.holdingsUnpriced(count: segment.unpricedCount, locale: locale) : nil
    }

    private func quantityText(for position: Holding) -> String {
        Self.quantityText(for: position, locale: locale)
    }

    private static func quantityText(for position: Holding, locale: Locale) -> String {
        PositionDisplay.quantityText(
            position.quantity,
            assetClass: position.assetClass,
            symbol: position.symbol,
            locale: locale
        )
    }

    static func subtitle(for holding: HomeUnderlyingHolding, locale: Locale) -> String {
        var parts: [String] = []
        for stock in holding.positions where stock.assetCategory != .option {
            parts.append(quantityText(for: stock, locale: locale))
        }

        if holding.strategies.count == 1, let strategy = holding.strategies.first {
            parts.append(L10n.OptionStrategy.kind(strategy.kind, locale: locale))
            if holding.stock == nil {
                if strategy.kind.isSingleLeg, let position = holding.positions.first {
                    parts.append(quantityText(for: position, locale: locale))
                } else {
                    parts.append(L10n.OptionStrategy.units(strategy.units, locale: locale))
                }
            }
        } else if holding.strategies.count > 1 {
            parts.append(L10n.HomeAI.holdingsStrategies(count: holding.strategies.count, locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    private func profitLossColor(_ value: Double?) -> Color {
        market.money(value)
    }

    private var locale: Locale {
        app.appLanguage.locale
    }
}
