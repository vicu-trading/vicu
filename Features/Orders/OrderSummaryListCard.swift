import SwiftUI

struct OrderSummaryListCard: View {
    let orders: [AlpacaOrder]
    var usesLazyStack = false
    var allowsNavigation = true
    @Environment(\.closingCombinationIDs) private var closingCombinationIDs
    @Environment(\.positionIntents) private var positionIntents
    let openOrder: (AlpacaOrder) -> Void

    var body: some View {
        stack
            .padding(.horizontal, 16)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    @ViewBuilder
    private var stack: some View {
        if usesLazyStack {
            LazyVStack(spacing: 0) {
                rows
            }
        } else {
            VStack(spacing: 0) {
                rows
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
        let lastOrderID = orders.last?.id

        ForEach(orders) { order in
            let isClosingCombination = closingCombinationIDs.contains(order.id)
            if allowsNavigation {
                Button {
                    openOrder(order)
                } label: {
                    OrderSummaryRow(
                        order: order,
                        siblingOrders: orders,
                        showsDisclosure: true,
                        isClosingCombination: isClosingCombination,
                        positionIntent: positionIntents[order.id]
                    )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                OrderSummaryRow(
                    order: order,
                    siblingOrders: orders,
                    isClosingCombination: isClosingCombination,
                    positionIntent: positionIntents[order.id]
                )
            }

            if order.id != lastOrderID {
                Divider()
            }
        }
    }
}

struct OrderSummaryRow: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder
    let siblingOrders: [AlpacaOrder]
    let showsDisclosure: Bool
    let isClosingCombination: Bool
    let positionIntent: OrderPositionIntent?
    private let resolvedStrategy: OrderOptionStrategy?

    init(
        order: AlpacaOrder,
        siblingOrders: [AlpacaOrder] = [],
        showsDisclosure: Bool = false,
        isClosingCombination: Bool = false,
        positionIntent: OrderPositionIntent? = nil
    ) {
        self.order = order
        self.siblingOrders = siblingOrders
        self.showsDisclosure = showsDisclosure
        self.isClosingCombination = isClosingCombination
        self.positionIntent = positionIntent
        self.resolvedStrategy = OrderOptionStrategy.resolve(order)
    }

    private var strategy: OrderOptionStrategy? {
        resolvedStrategy?.closing(isClosingCombination)
    }

    private var sideColor: Color {
        order.side?.lowercased() == "buy" ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    private var statusColor: Color {
        OrderDisplay.statusTint(order.status)
    }

    private var bracketRole: OrderBracketRole? {
        OrderBracketRole.resolve(for: order, in: siblingOrders)
    }

    var body: some View {
        HStack(spacing: 8) {
            if strategy == nil, PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass) == .option {
                ViewThatFits(in: .horizontal) {
                    orderSummary(includesSymbol: true)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(verbatim: order.symbol)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                        orderSummary(includesSymbol: false)
                    }
                }
            } else {
                orderSummary(includesSymbol: true)
            }

            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, AppTheme.Spacing.rowVertical)
        .accessibilityElement(children: .combine)
    }

    private func orderSummary(includesSymbol: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    if includesSymbol {
                        Text(strategy?.underlying ?? order.symbol)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }

                    if let strategy {
                        Text(OrderStrategyDisplay.name(strategy, locale: locale))
                            .font(AppTypography.badge)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(OrderDisplay.sideText(of: order, intent: positionIntent, locale: locale))
                            .font(AppTypography.badge)
                            .foregroundStyle(sideColor)
                            .lineLimit(2)
                    }

                    if let bracketRole {
                        OrderBracketRoleBadgeView(role: bracketRole, locale: locale)
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        detailAndSession
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        detailAndSession
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 7) {
                Text(OrderDisplay.statusText(order.status, locale: locale))
                    .font(AppTypography.badge)
                    .foregroundStyle(statusColor)
                    .lineLimit(1)

                Text(submittedTimeText)
                    .font(AppTypography.detail.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private var detailAndSession: some View {
        Text(orderDetailText)
            .font(AppTypography.rowMeta.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if let session = OrderSessionKind.resolve(for: order) {
            OrderSessionBadgeView(session: session, locale: locale)
        }
    }

    private var orderDetailText: String {
        if let strategy {
            let size = OrderStrategyDisplay.combinationsText(strategy, locale: locale) ?? AppFormatter.placeholder
            return "\(size) · \(OrderStrategyDisplay.contractSummary(strategy))"
        }
        let category = PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
        let size = order.quantity.map {
            "\(L10n.Orders.quantityPrefix(locale: locale)) \(OrderQuantityFormatter.compactDisplay($0, category: category))"
        }
            ?? order.filledQuantity.flatMap { qty in
                guard let value = NumberParser.decimal(from: qty), value > 0 else { return nil }
                return "\(L10n.Orders.quantityPrefix(locale: locale)) \(OrderQuantityFormatter.compactDisplay(qty, category: category))"
            }
            ?? order.notional.map { "\(L10n.Orders.notionalPrefix(locale: locale)) \(AppFormatter.money($0))" }
            ?? AppFormatter.placeholder
        let type = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        return "\(size) · \(type)"
    }

    private var submittedTimeText: String {
        let date = AlpacaDateParser.date(order.filledAt ?? order.submittedAt ?? order.createdAt)
        return AppFormatter.time(date)
    }
}

enum OrderQuantityFormatter {
    static func compactNumeric(
        _ value: String?,
        category: PositionAssetCategory = .stock,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String? {
        guard let decimal = NumberParser.decimal(from: value), decimal > 0 else {
            return nil
        }

        let text = AppFormatter.quantity(
            decimal,
            category: category,
            precision: precision,
            placeholder: ""
        )
        return text.isEmpty ? nil : text
    }

    static func compactDisplay(
        _ value: String?,
        category: PositionAssetCategory = .stock,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        guard let numeric = compactNumeric(value, category: category, precision: precision) else {
            return AppFormatter.placeholder
        }
        return numeric
    }
}

enum OrderSessionKind: Equatable, Sendable {
    case preMarket
    case afterHours
    case overnight
    case extended

    static func resolve(for order: AlpacaOrder) -> OrderSessionKind? {
        guard order.extendedHours == true else {
            return nil
        }

        let isFilled = order.status?.lowercased() == "filled"
        let timestamp = isFilled
            ? (order.filledAt ?? order.submittedAt ?? order.createdAt)
            : (order.submittedAt ?? order.createdAt)

        guard let date = AlpacaDateParser.date(timestamp) else {
            return .extended
        }

        return resolve(at: date, isFilled: isFilled)
    }

    static func resolve(at date: Date, isFilled: Bool) -> OrderSessionKind? {
        let components = easternCalendar.dateComponents([.weekday, .hour, .minute], from: date)
        let weekday = components.weekday ?? 2
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)

        if weekday == 7 || (weekday == 1 && minutes < 20 * 60) || (weekday == 6 && minutes >= 20 * 60) {
            return .overnight
        }

        switch minutes {
        case 4 * 60 ..< 9 * 60 + 30:
            return .preMarket
        case 9 * 60 + 30 ..< 16 * 60:
            return isFilled ? nil : .extended
        case 16 * 60 ..< 20 * 60:
            return .afterHours
        default:
            return .overnight
        }
    }

    var systemImage: String {
        switch self {
        case .preMarket:
            AppIcon.Market.preMarket
        case .afterHours:
            AppIcon.Market.afterHours
        case .overnight:
            AppIcon.Market.overnight
        case .extended:
            "clock"
        }
    }

    var tint: Color {
        switch self {
        case .preMarket:
            AppTheme.ColorToken.warning
        case .afterHours:
            Color.orange
        case .overnight:
            Color.indigo
        case .extended:
            AppTheme.ColorToken.warning
        }
    }

    func title(locale: Locale) -> String {
        switch self {
        case .preMarket:
            L10n.string("markets.pre_market", locale: locale)
        case .afterHours:
            L10n.string("markets.after_hours", locale: locale)
        case .overnight:
            L10n.string("markets.overnight", locale: locale)
        case .extended:
            L10n.Orders.extendedHoursTag(locale: locale)
        }
    }

    private static let easternCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return calendar
    }()
}

struct OrderSessionBadgeView: View {
    let session: OrderSessionKind
    let locale: Locale

    var body: some View {
        Text(session.title(locale: locale))
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .fixedSize()
    }
}

enum OrderBracketRole: Equatable, Sendable {
    case takeProfit
    case stopLoss
    case bracketEntry

    func title(locale: Locale) -> String {
        switch self {
        case .takeProfit:
            L10n.Orders.Detail.roleTakeProfit(locale: locale)
        case .stopLoss:
            L10n.Orders.Detail.roleStopLoss(locale: locale)
        case .bracketEntry:
            L10n.Orders.Detail.roleBracket(locale: locale)
        }
    }

    static func resolve(for order: AlpacaOrder, in siblingOrders: [AlpacaOrder] = []) -> OrderBracketRole? {
        if order.isMultiLegOptionOrder {
            return nil
        }

        if let legs = order.legs, !legs.isEmpty {
            return .bracketEntry
        }

        let orderClass = normalized(order.orderClass)
        let orderType = normalized(order.type ?? order.orderType)
        let status = normalized(order.status)
        let intent = normalized(order.positionIntent)
        let side = normalized(order.side)

        let isBracketClass = orderClass == "bracket" || orderClass == "oco" || orderClass == "oto"
        let isOpeningIntent = intent == "buy_to_open" || intent == "sell_to_open"
        let isClosingIntent = intent == "buy_to_close" || intent == "sell_to_close"
        let isStopType = Self.isStopOrderType(orderType)
        let isLimitType = orderType == "limit"

        let peers = matchingPeers(for: order, in: siblingOrders)
        let hasSameSideStopPeer = peers.contains { peer in
            normalized(peer.side) == side && isStopOrderType(normalized(peer.type ?? peer.orderType))
        }
        let hasSameSideLimitPeer = peers.contains { peer in
            normalized(peer.side) == side && normalized(peer.type ?? peer.orderType) == "limit"
        }
        let hasOppositeBracketEntryPeer = peers.contains { peer in
            let peerSide = normalized(peer.side)
            guard !side.isEmpty, !peerSide.isEmpty, peerSide != side else {
                return false
            }
            if let peerLegs = peer.legs, !peerLegs.isEmpty {
                return true
            }
            let peerClass = normalized(peer.orderClass)
            let peerIntent = normalized(peer.positionIntent)
            let peerStatus = normalized(peer.status)
            let peerIsOpening = peerIntent == "buy_to_open" || peerIntent == "sell_to_open"
            let peerIsClosing = peerIntent == "buy_to_close" || peerIntent == "sell_to_close"
            if peerIsOpening && (peerClass == "bracket" || peerClass == "oto" || isBracketClass || status == "held") {
                return true
            }
            if (peerClass == "bracket" || peerClass == "oto") && !peerIsClosing && peerStatus != "held" {
                let peerMatchesStopSide = peers.contains { other in
                    other.id != peer.id
                        && normalized(other.side) == peerSide
                        && isStopOrderType(normalized(other.type ?? other.orderType))
                }
                return !peerMatchesStopSide
            }
            return false
        }

        if isStopType {
            if isBracketClass || status == "held" || hasSameSideLimitPeer || hasOppositeBracketEntryPeer {
                return .stopLoss
            }
            return nil
        }

        if isLimitType && !isOpeningIntent {
            if orderClass == "oco"
                || hasSameSideStopPeer
                || hasOppositeBracketEntryPeer
                || ((isBracketClass || status == "held") && (isClosingIntent || status == "held")) {
                return .takeProfit
            }
        }

        if (orderClass == "bracket" || orderClass == "oto") && !isClosingIntent && status != "held" {
            return .bracketEntry
        }

        return nil
    }

    private static func isStopOrderType(_ orderType: String) -> Bool {
        orderType == "stop" || orderType == "stop_limit" || orderType == "trailing_stop"
    }

    private static func normalized(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func effectiveQuantity(of order: AlpacaOrder) -> Decimal? {
        if let qty = NumberParser.decimal(from: order.quantity), qty > 0 {
            return qty
        }
        if let filled = NumberParser.decimal(from: order.filledQuantity), filled > 0 {
            return filled
        }
        return nil
    }

    private static func creationDate(of order: AlpacaOrder) -> Date? {
        AlpacaDateParser.date(order.createdAt ?? order.submittedAt)
    }

    private static func matchingPeers(for order: AlpacaOrder, in siblingOrders: [AlpacaOrder]) -> [AlpacaOrder] {
        guard !siblingOrders.isEmpty else { return [] }
        let targetSymbol = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let targetQty = effectiveQuantity(of: order)
        let targetDate = creationDate(of: order)

        return siblingOrders.filter { candidate in
            guard candidate.id != order.id, !candidate.isMultiLegOptionOrder else { return false }
            guard candidate.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == targetSymbol else {
                return false
            }
            if let targetQty, let candidateQty = effectiveQuantity(of: candidate), targetQty != candidateQty {
                return false
            }
            if let targetDate, let candidateDate = creationDate(of: candidate) {
                return abs(targetDate.timeIntervalSince(candidateDate)) <= 15
            }
            return true
        }
    }
}

struct OrderBracketRoleBadgeView: View {
    let role: OrderBracketRole
    let locale: Locale

    var body: some View {
        Text(role.title(locale: locale))
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .fixedSize()
    }
}
