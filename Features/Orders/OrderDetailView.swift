import SwiftUI

private struct OrderSyncState: Hashable {
    let status: String?
    let filledQuantity: String?
    let filledAveragePrice: String?
    let quantity: String?
    let limitPrice: String?
    let stopPrice: String?
    let updatedAt: String?
    let isReadOnly: Bool
    let positionIntent: String?
    let nonstandard: Bool?
    let contractMultiplier: String?

    init(_ order: AlpacaOrder) {
        status = order.status
        filledQuantity = order.filledQuantity
        filledAveragePrice = order.filledAveragePrice
        quantity = order.quantity
        limitPrice = order.limitPrice
        stopPrice = order.stopPrice
        updatedAt = order.updatedAt
        isReadOnly = order.isReadOnly
        positionIntent = order.positionIntent
        nonstandard = order.nonstandard
        contractMultiplier = order.contractMultiplier
    }
}

struct OrderDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var order: AlpacaOrder
    @State private var loadState: LoadState<AlpacaOrder>
    @State private var isAdditionalExpanded = false
    @State private var hasRealOrder: Bool
    @State private var isFetching = false
    @State private var liveMarketPrice: Decimal?
    @State private var isFetchingPerformance = false
    @State private var symbolOrders: [AlpacaOrder] = []
    @State private var hasLoadedSymbolOrders = false
    @State private var assetDisplayName: String?
    @State private var hasAttemptedCompanyNameLookup = false
    @State private var activeActionSheet: OrderDetailActionSheet?
    @State private var performanceSnapshot: OrderPerformanceSnapshot?
    @State private var historyPositionIntent: OrderPositionIntent?
    @State private var resolvedStrategy: OrderOptionStrategy?

    init(order: AlpacaOrder) {
        _order = State(initialValue: order)
        _loadState = State(initialValue: .loaded(order))
        _hasRealOrder = State(initialValue: true)
        _resolvedStrategy = State(initialValue: OrderOptionStrategy.resolve(order))
    }

    init(orderID: String, symbol: String? = nil) {
        let placeholder = AlpacaOrder.navigationPlaceholder(id: orderID, symbol: symbol)
        _order = State(initialValue: placeholder)
        _loadState = State(initialValue: .loading)
        _hasRealOrder = State(initialValue: false)
        _resolvedStrategy = State(initialValue: nil)
    }

    private var locale: Locale {
        app.appLanguage.locale
    }

    private var resolvedCurrentPrice: Decimal? {
        guard order.nonstandard != true else { return nil }
        if let liveMarketPrice, liveMarketPrice > 0 {
            return liveMarketPrice
        }
        if let strategy {
            if strategy.isExpired() {
                return nil
            }
            let underlying = OCCOptionSymbol.baseUnderlying(from: strategy.underlying)
            if let position = app.portfolio.positions.first(where: {
                $0.symbol.caseInsensitiveCompare(underlying) == .orderedSame
            }),
               let price = NumberParser.decimal(from: position.currentPrice),
               price > 0 {
                return price
            }
            return nil
        }
        if let position = app.portfolio.positions.first(where: {
            $0.isTradableBySymbol && $0.symbol.caseInsensitiveCompare(order.symbol) == .orderedSame
        }),
           let price = NumberParser.decimal(from: position.currentPrice),
           price > 0 {
            return price
        }
        return nil
    }

    private var currentPositionQuantity: Decimal? {
        app.portfolio.heldQuantity(of: order.symbol)
    }

    private var mergedSymbolOrders: [AlpacaOrder] {
        var ordersByID: [String: AlpacaOrder] = [:]
        ordersByID.reserveCapacity(symbolOrders.count + 8)
        for item in symbolOrders {
            ordersByID[item.id] = item
        }
        for item in app.portfolio.orders where item.symbol.caseInsensitiveCompare(order.symbol) == .orderedSame {
            ordersByID[item.id] = item
        }
        ordersByID[order.id] = order
        return Array(ordersByID.values)
    }

    private var symbolHistoryMayBeTruncated: Bool {
        guard app.isBrokerFeatureEnabled(.completeOrderHistory) else { return true }
        if hasLoadedSymbolOrders {
            return symbolOrders.count >= AppModel.symbolOrdersFetchLimit
        }
        return (app.cachedSymbolOrders(for: order.symbol)?.count ?? 0) >= AppModel.symbolOrdersFetchLimit
    }

    private var hasFilledExecution: Bool {
        if let filled = NumberParser.decimal(from: order.filledQuantity),
           filled > 0,
           let avg = NumberParser.decimal(from: order.filledAveragePrice),
           avg > 0 {
            return true
        }
        return false
    }

    private var effectiveSymbolOrders: [AlpacaOrder]? {
        if hasLoadedSymbolOrders {
            return mergedSymbolOrders
        }
        if let cached = app.cachedSymbolOrders(for: order.symbol) {
            var ordersByID: [String: AlpacaOrder] = [:]
            ordersByID.reserveCapacity(cached.count + 1)
            for item in cached {
                ordersByID[item.id] = item
            }
            ordersByID[order.id] = order
            return Array(ordersByID.values)
        }
        return nil
    }

    private var strategy: OrderOptionStrategy? {
        resolvedStrategy?.closing(app.portfolio.closingCombinationIDs.contains(order.id))
    }

    private var strategyPayoffSpec: OrderPayoffContext? {
        guard let strategy else {
            return nil
        }
        guard let spec = strategy.payoffSpec(underlyingPrice: resolvedCurrentPrice) else {
            return nil
        }
        return OrderPayoffContext(spec: spec, underlying: OCCOptionSymbol.baseUnderlying(from: strategy.underlying))
    }

    private var positionIntent: OrderPositionIntent? {
        if let reported = order.reportedPositionIntent {
            return reported
        }
        if hasFilledExecution, effectiveSymbolOrders != nil {
            return historyPositionIntent
        }
        return app.portfolio.positionIntents[order.id]
    }

    private var performanceInputs: OrderPerformanceInputs? {
        if order.nonstandard == true || order.isMultiLegOptionOrder {
            return nil
        }
        if hasFilledExecution {
            guard let orders = effectiveSymbolOrders else {
                return nil
            }
            return OrderPerformanceInputs(
                order: order,
                symbolOrders: orders,
                currentPrice: resolvedCurrentPrice,
                currentPositionQuantity: currentPositionQuantity,
                historyMayBeTruncated: symbolHistoryMayBeTruncated
            )
        }
        return OrderPerformanceInputs(
            order: order,
            symbolOrders: [],
            currentPrice: resolvedCurrentPrice,
            currentPositionQuantity: currentPositionQuantity,
            historyMayBeTruncated: false
        )
    }

    private var expectsPerformanceCard: Bool {
        if order.nonstandard == true || order.isMultiLegOptionOrder {
            return false
        }
        if hasFilledExecution {
            return true
        }
        if OrderStatusFilter.open.matches(order) {
            return NumberParser.decimal(from: order.limitPrice).map { $0 > 0 } == true
                || NumberParser.decimal(from: order.stopPrice).map { $0 > 0 } == true
        }
        return false
    }

    private var performancePlaceholderSnapshot: OrderPerformanceSnapshot {
        if hasFilledExecution {
            return .filledPlaceholder
        }
        let isLimit = NumberParser.decimal(from: order.limitPrice).map { $0 > 0 } == true
        return .openPlaceholder(isLimit: isLimit)
    }

    private var isOptionOrder: Bool {
        order.assetClass?.lowercased() == "us_option" || order.symbol.count > 10
    }

    private var assetNavigationSymbol: String {
        if let strategy {
            return strategy.underlying
        }
        if isOptionOrder {
            let descriptor = OptionContractDescriptor(symbol: order.symbol)
            if !descriptor.underlyingSymbol.isEmpty {
                return descriptor.underlyingSymbol
            }
        }
        return order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var resolvedCompanyName: String? {
        assetDisplayName ?? app.cachedCompanyName(for: assetNavigationSymbol)
    }

    private var reservesCompanyNameLine: Bool {
        let symbol = assetNavigationSymbol
        guard !symbol.isEmpty, symbol != AppFormatter.placeholder else {
            return false
        }
        return resolvedCompanyName != nil || !hasAttemptedCompanyNameLookup
    }

    private var canReplacePrice: Bool {
        order.supportsPriceReplacement && order.editablePriceField != nil
    }

    var body: some View {
        BasicLayout(L10n.Orders.Detail.navigationTitle, titleDisplayMode: .inline, style: .reading(spacing: 16)) {
            if isLoading {
                OrderDetailFullPagePlaceholder(symbolHint: order.symbol, locale: locale)
                    .transition(.opacity)
            } else if case .failed(let message) = loadState {
                ContentUnavailableView {
                    Label(L10n.Orders.Detail.errorTitle, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button(L10n.Orders.Detail.retry) {
                        Task { await reloadAfterFailure() }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 320)
            } else {
                AdaptiveColumns(spacing: 16) {
                    OrderDetailHeroHeader(
                        order: order,
                        companyName: resolvedCompanyName,
                        reservesCompanyNameLine: reservesCompanyNameLine,
                        bracketRole: order.isMultiLegOptionOrder ? nil : OrderBracketRole.resolve(for: order, in: mergedSymbolOrders),
                        strategy: strategy,
                        positionIntent: positionIntent,
                        locale: locale
                    )
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .formPositionMarker("hero")
                    .adaptiveColumn(.leading)

                    if let strategyPayoffSpec {
                        OptionPayoffChartCard(
                            spec: strategyPayoffSpec.spec,
                            underlyingSymbol: strategyPayoffSpec.underlying,
                            showsScrubHint: false
                        )
                        .formPositionMarker("payoff")
                        .adaptiveColumn(.leading)
                    }

                    if let performanceSnapshot {
                        OrderDetailPerformanceCard(
                            snapshot: performanceSnapshot,
                            order: order,
                            locale: locale
                        )
                        .transition(.opacity)
                        .formPositionMarker("performance")
                        .adaptiveColumn(.leading)
                    } else if expectsPerformanceCard && isFetchingPerformance {
                        OrderDetailPerformanceCard(
                            snapshot: performancePlaceholderSnapshot,
                            order: order,
                            locale: locale,
                            isPlaceholder: true
                        )
                        .transition(.opacity)
                        .formPositionMarker("performance")
                        .adaptiveColumn(.leading)
                    }

                    if order.isWorkingReadOnly {
                        AppSheetWarningBanner(
                            message: L10n.Orders.managedByBroker(locale: locale),
                            systemImage: "info.circle"
                        )
                        .formPositionMarker("managedByBroker")
                        .adaptiveColumn(.trailing)
                    }

                    OrderDetailCard(fields: primaryFields)
                        .formPositionMarker("fields")
                        .adaptiveColumn(.trailing)

                    if let strategy {
                        OrderStrategyLegsCard(strategy: strategy, locale: locale)
                            .formPositionMarker("legs")
                            .adaptiveColumn(.trailing)
                    } else if !order.isMultiLegOptionOrder, let legs = order.legs, !legs.isEmpty {
                        OrderDetailLinkedLegsCard(
                            parentOrder: order,
                            legs: legs,
                            locale: locale
                        )
                        .formPositionMarker("linkedLegs")
                        .adaptiveColumn(.trailing)
                    }

                    if !additionalFields.isEmpty {
                        OrderDisclosureCard(
                            title: L10n.Orders.Detail.additionalDetails,
                            isExpanded: $isAdditionalExpanded,
                            fields: additionalFields
                        )
                        .formPositionMarker("disclosure")
                        .adaptiveColumn(.trailing)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: performanceSnapshot)
                .animation(.easeOut(duration: 0.2), value: isFetchingPerformance)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isLoading)
        .onChange(of: performanceInputs, initial: true) { _, inputs in
            performanceSnapshot = inputs?.resolve()
            historyPositionIntent = hasFilledExecution ? inputs?.resolvePositionIntent() : nil
        }
        .hidesTabBarWhenCompact()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if hasRealOrder, !assetNavigationSymbol.isEmpty {
                    NavigationLink {
                        AssetDetailView(symbol: assetNavigationSymbol)
                    } label: {
                        Label(L10n.PositionDetail.viewAsset, systemImage: "chart.line.uptrend.xyaxis")
                    }
                    .accessibilityLabel(L10n.PositionDetail.viewAsset)
                }
            }

            if hasRealOrder, order.supportsCancellation || canReplacePrice {
                PageOverflowMenu(title: L10n.Orders.actionMenu(locale: locale)) {
                    if order.supportsPriceReplacement, let field = order.editablePriceField {
                        Button {
                            activeActionSheet = .replacePrice(OrderModificationDraft(
                                order: order,
                                field: field,
                                allowsTimeInForceChange: app.isBrokerFeatureEnabled(.timeInForceReplacement),
                                allowsFractionalQuantity: !app.isBrokerFeatureEnabled(.fractionalOrderLimits),
                                restrictClosingQuantity: app.isBrokerFeatureEnabled(.guardedPositionClose),
                                accountScope: app.activeAccountContext?.cacheScopeID
                            ))
                        } label: {
                            Label(L10n.Orders.replacePrice(locale: locale), systemImage: "pencil")
                        }
                    }

                    if order.supportsCancellation {
                        if canReplacePrice {
                            Divider()
                        }

                        Button(role: .destructive) {
                            activeActionSheet = .cancelOrder(OrderCancellationDraft(order: order, account: app.activeAccountContext))
                        } label: {
                            Label(L10n.Orders.cancelOrder(locale: locale), systemImage: "xmark.circle")
                        }
                    }
                }
            }
        }
        .sheet(item: $activeActionSheet) { sheet in
            Group {
                switch sheet {
                case .replacePrice(let draft):
                    OrderModificationSheet(draft: draft) { replacedOrder in
                        order = replacedOrder
                        resolvedStrategy = OrderOptionStrategy.resolve(replacedOrder)
                        loadState = .loaded(replacedOrder)
                        Task { await loadOrder() }
                    }
                case .cancelOrder(let draft):
                    OrderCancellationConfirmationSheet(draft: draft) {
                        await cancelCurrentOrder(draft)
                    }
                }
            }
            .environment(\.closingCombinationIDs, app.portfolio.closingCombinationIDs)
            .environment(\.positionIntents, positionIntent.map { [order.id: $0] } ?? [:])
        }
        .vicuRefreshable {
            await loadOrder()
        }
        .task(id: order.id) {
            await loadOrder()
        }
        .onChange(of: app.activeAccountContext?.cacheScopeID) {
            activeActionSheet = nil
            dismiss()
        }
        .task(id: latestSyncState) {
            await reloadIfOutdated()
        }
    }

    private func cancelCurrentOrder(_ draft: OrderCancellationDraft) async -> Bool {
        guard let account = draft.account, app.isCurrentAccountContext(account) else { return false }
        let targetOrder = app.portfolio.orders.first { $0.id == draft.order.id } ?? draft.order
        do {
            try await app.cancelOrder(targetOrder)
            guard app.isCurrentAccountContext(account) else { return false }
            let symbol = OrderOptionStrategy.underlyingSymbol(of: targetOrder) ?? targetOrder.symbol
            toastCenter.show(L10n.Orders.cancelRequestedToast(symbol: symbol, locale: locale))
            await loadOrder()
            return true
        } catch {
            guard app.isCurrentAccountContext(account) else { return false }
            toastCenter.showError(error, locale: locale)
            return false
        }
    }

    private var primaryFields: [OrderDetailField] {
        var fields: [OrderDetailField] = [
            OrderDetailField(
                id: "orderType",
                title: L10n.Orders.Detail.orderType,
                value: OrderDisplay.orderTypeText(order.orderType ?? order.type, locale: locale)
            )
        ]

        let assetClass = order.assetClass ?? "us_equity"
        if let strategy {
            fields.append(contentsOf: strategyQuantityFields(strategy))
        } else if let qty = NumberParser.decimal(from: order.quantity), qty > 0 {
            fields.append(OrderDetailField(
                id: "quantity",
                title: L10n.Orders.Detail.quantity,
                value: PositionDisplay.quantityText(order.quantity, assetClass: assetClass, symbol: order.symbol, locale: locale)
            ))
        } else if let notional = OrderDisplay.moneyIfPresent(order.notional) {
            fields.append(OrderDetailField(
                id: "notional",
                title: L10n.Orders.Detail.notional,
                value: notional
            ))
        }

        if strategy == nil, let filled = NumberParser.decimal(from: order.filledQuantity), filled > 0 {
            fields.append(OrderDetailField(
                id: "filledQuantity",
                title: L10n.Orders.Detail.filledQuantity,
                value: PositionDisplay.quantityText(order.filledQuantity, assetClass: assetClass, symbol: order.symbol, locale: locale)
            ))
        }

        if let strategy {
            if let limitPrice = strategy.limitNetPrice.map({ OrderStrategyDisplay.netPriceText($0, locale: locale) }) {
                fields.append(OrderDetailField(
                    id: "limitPrice",
                    title: L10n.Orders.Detail.limitPrice,
                    value: OrderStrategyDisplay.unitPriceText(limitPrice, strategy: strategy, locale: locale)
                ))
            }
        } else if let limitPrice = OrderDisplay.priceIfPresent(
            order.limitPrice,
            assetClass: assetClass,
            symbol: order.symbol
        ) {
            fields.append(OrderDetailField(
                id: "limitPrice",
                title: L10n.Orders.Detail.limitPrice,
                value: limitPrice
            ))
        }

        if let stopPrice = OrderDisplay.priceIfPresent(
            order.stopPrice,
            assetClass: assetClass,
            symbol: order.symbol
        ) {
            fields.append(OrderDetailField(
                id: "stopPrice",
                title: L10n.Orders.Detail.stopPrice,
                value: stopPrice
            ))
        }

        if let takeProfitLegPrice = attachedTakeProfitPrice {
            fields.append(OrderDetailField(
                id: "takeProfitPrice",
                title: L10n.Orders.Detail.takeProfitPrice,
                value: takeProfitLegPrice
            ))
        }

        if let stopLossLegPrice = attachedStopLossPrice {
            fields.append(OrderDetailField(
                id: "stopLossPrice",
                title: L10n.Orders.Detail.stopLossPrice,
                value: stopLossLegPrice
            ))
        }

        if let strategy {
            if let avgPrice = strategy.filledNetPrice.map({ OrderStrategyDisplay.netPriceText($0, locale: locale) }) {
                fields.append(OrderDetailField(
                    id: "averageFillPrice",
                    title: L10n.Orders.Detail.averageFillPrice,
                    value: OrderStrategyDisplay.unitPriceText(avgPrice, strategy: strategy, locale: locale)
                ))
            }
        } else if let avgPrice = OrderDisplay.priceIfPresent(
            order.filledAveragePrice,
            assetClass: assetClass,
            symbol: order.symbol
        ) {
            fields.append(OrderDetailField(
                id: "averageFillPrice",
                title: L10n.Orders.Detail.averageFillPrice,
                value: avgPrice
            ))
        }

        if let amountField = computedAmountField {
            fields.append(amountField)
        }

        if OrderDisplay.clean(order.timeInForce) != nil {
            fields.append(OrderDetailField(
                id: "timeInForce",
                title: L10n.Orders.Detail.timeInForce,
                value: OrderDisplay.timeInForceText(order.timeInForce, locale: locale)
            ))
        }

        fields.append(OrderDetailField(
            id: "session",
            title: L10n.Orders.Detail.session,
            value: sessionDisplayText
        ))

        if let submittedAt = OrderDisplay.compactDateTimeIfPresent(order.submittedAt ?? order.createdAt, locale: locale) {
            fields.append(OrderDetailField(
                id: "submittedAt",
                title: L10n.Orders.Detail.submittedAt,
                value: submittedAt
            ))
        }

        if let filledAt = OrderDisplay.compactDateTimeIfPresent(order.filledAt, locale: locale) {
            fields.append(OrderDetailField(
                id: "filledAt",
                title: L10n.Orders.Detail.filledAt,
                value: filledAt
            ))
        }

        if let canceledAt = OrderDisplay.compactDateTimeIfPresent(order.canceledAt, locale: locale) {
            fields.append(OrderDetailField(
                id: "canceledAt",
                title: L10n.Orders.Detail.canceledAt,
                value: canceledAt
            ))
        }

        if OrderStatusFilter.open.matches(order),
           let expiresAt = OrderDisplay.compactDateTimeIfPresent(order.expiresAt, locale: locale) {
            fields.append(OrderDetailField(
                id: "expiresAt",
                title: L10n.Orders.Detail.expiresAt,
                value: expiresAt
            ))
        }

        return fields
    }

    private func strategyQuantityFields(_ strategy: OrderOptionStrategy) -> [OrderDetailField] {
        var fields: [OrderDetailField] = []
        if let combinations = strategy.combinations {
            fields.append(OrderDetailField(
                id: "quantity",
                title: L10n.Orders.Detail.quantity,
                value: OrderStrategyDisplay.unitCountText(combinations, locale: locale)
            ))
        }
        if let filled = strategy.filledCombinations {
            fields.append(OrderDetailField(
                id: "filledQuantity",
                title: L10n.Orders.Detail.filledQuantity,
                value: OrderStrategyDisplay.unitCountText(filled, locale: locale)
            ))
        }
        return fields
    }

    private var computedAmountField: OrderDetailField? {
        if let strategy {
            guard let multiplier = strategy.legs.first?.input.multiplier,
                  strategy.legs.allSatisfy({ $0.input.multiplier == multiplier }) else {
                return nil
            }
            if let filled = strategy.filledCombinations, filled > 0,
               let fillPrice = strategy.filledNetPrice?.amount {
                return OrderDetailField(
                    id: "filledAmount",
                    title: L10n.Orders.Detail.filledAmount,
                    value: AppFormatter.money(filled * fillPrice * multiplier)
                )
            }
            if let total = strategy.combinations, total > 0,
               let limitPrice = strategy.limitNetPrice?.amount {
                return OrderDetailField(
                    id: "orderAmount",
                    title: L10n.Orders.Detail.orderAmount,
                    value: AppFormatter.money(total * limitPrice * multiplier)
                )
            }
            return nil
        }

        guard let multiplier = order.notionalMultiplier else { return nil }

        if let filledQty = NumberParser.decimal(from: order.filledQuantity),
           filledQty > 0,
           let avgPrice = NumberParser.decimal(from: order.filledAveragePrice),
           avgPrice > 0 {
            return OrderDetailField(
                id: "filledAmount",
                title: L10n.Orders.Detail.filledAmount,
                value: AppFormatter.money(filledQty * avgPrice * multiplier)
            )
        }

        if let qty = NumberParser.decimal(from: order.quantity),
           qty > 0,
           let limitPrice = NumberParser.decimal(from: order.limitPrice),
           limitPrice > 0 {
            return OrderDetailField(
                id: "orderAmount",
                title: L10n.Orders.Detail.orderAmount,
                value: AppFormatter.money(qty * limitPrice * multiplier)
            )
        }

        return nil
    }

    private var sessionDisplayText: String {
        if let specificSession = OrderSessionKind.resolve(for: order) {
            return specificSession.title(locale: locale)
        }
        return OrderDisplay.sessionText(extendedHours: order.extendedHours ?? false, locale: locale)
    }

    private var additionalFields: [OrderDetailField] {
        [
            identifierField(id: "orderID", title: L10n.Orders.Detail.orderID, value: order.id),
            identifierField(id: "clientOrderID", title: L10n.Orders.Detail.clientOrderID, value: order.clientOrderID),
            identifierField(id: "assetID", title: L10n.Orders.Detail.assetID, value: order.assetID),
            textField(id: "assetClass", title: L10n.Orders.Detail.assetClass, value: OrderDisplay.assetClassTextIfPresent(order.assetClass, locale: locale)),
            apiField(id: "source", title: L10n.Orders.Detail.source, value: order.source),
            textField(id: "positionIntent", title: L10n.Orders.Detail.positionIntent, value: OrderDisplay.positionIntentTextIfPresent(positionIntent?.rawValue ?? order.positionIntent, locale: locale)),
            textField(id: "orderClass", title: L10n.Orders.Detail.orderClass, value: OrderDisplay.orderClassTextIfPresent(order.orderClass, locale: locale)),
            moneyField(id: "trailPrice", title: L10n.Orders.Detail.trailPrice, value: order.trailPrice),
            percentField(id: "trailPercent", title: L10n.Orders.Detail.trailPercent, value: order.trailPercent),
            moneyField(id: "highWaterMark", title: L10n.Orders.Detail.highWaterMark, value: order.highWaterMark),
            dateTimeField(id: "createdAt", title: L10n.Orders.Detail.createdAt, value: order.createdAt),
            dateTimeField(id: "updatedAt", title: L10n.Orders.Detail.updatedAt, value: order.updatedAt),
            dateTimeField(id: "expiredAt", title: L10n.Orders.Detail.expiredAt, value: order.expiredAt),
            dateTimeField(id: "failedAt", title: L10n.Orders.Detail.failedAt, value: order.failedAt),
            dateTimeField(id: "replacedAt", title: L10n.Orders.Detail.replacedAt, value: order.replacedAt),
            identifierField(id: "replacedBy", title: L10n.Orders.Detail.replacedBy, value: order.replacedBy),
            identifierField(id: "replaces", title: L10n.Orders.Detail.replaces, value: order.replaces),
            textField(id: "subtag", title: L10n.Orders.Detail.subtag, value: order.subtag),
            legsField
        ].compactMap { $0 }
    }

    private var isLoading: Bool {
        if case .loading = loadState {
            return true
        }

        return false
    }

    private var attachedTakeProfitPrice: String? {
        guard !order.isMultiLegOptionOrder, let legs = order.legs else { return nil }
        for leg in legs {
            let legType = (leg.type ?? leg.orderType ?? "").lowercased()
            if legType == "limit",
               let price = OrderDisplay.priceIfPresent(
                leg.limitPrice,
                assetClass: leg.assetClass ?? order.assetClass,
                symbol: leg.symbol.isEmpty ? order.symbol : leg.symbol
               ) {
                return price
            }
        }
        return nil
    }

    private var attachedStopLossPrice: String? {
        guard !order.isMultiLegOptionOrder, let legs = order.legs else { return nil }
        for leg in legs {
            let legType = (leg.type ?? leg.orderType ?? "").lowercased()
            if (legType == "stop" || legType == "stop_limit"),
               let price = OrderDisplay.priceIfPresent(
                leg.stopPrice,
                assetClass: leg.assetClass ?? order.assetClass,
                symbol: leg.symbol.isEmpty ? order.symbol : leg.symbol
               ) {
                return price
            }
        }
        return nil
    }

    private var legsField: OrderDetailField? {
        guard let legs = order.legs, !legs.isEmpty else {
            return nil
        }

        return OrderDetailField(id: "legs", title: L10n.Orders.Detail.legs, value: "\(legs.count)")
    }

    private func identifierField(id: String, title: LocalizedStringKey, value: String?) -> OrderDetailField? {
        guard let value = OrderDisplay.clean(value) else {
            return nil
        }

        return OrderDetailField(
            id: id,
            title: title,
            value: value,
            copyValue: value
        )
    }

    private func apiField(id: String, title: LocalizedStringKey, value: String?) -> OrderDetailField? {
        guard let value = OrderDisplay.apiValueIfPresent(value) else {
            return nil
        }

        return OrderDetailField(id: id, title: title, value: value)
    }

    private func textField(id: String, title: LocalizedStringKey, value: String?) -> OrderDetailField? {
        guard let value = OrderDisplay.clean(value) else {
            return nil
        }

        return OrderDetailField(id: id, title: title, value: value)
    }

    private func moneyField(id: String, title: LocalizedStringKey, value: String?) -> OrderDetailField? {
        guard let value = OrderDisplay.moneyIfPresent(value) else {
            return nil
        }

        return OrderDetailField(id: id, title: title, value: value)
    }

    private func percentField(id: String, title: LocalizedStringKey, value: String?) -> OrderDetailField? {
        guard let value = OrderDisplay.percentTextIfPresent(value) else {
            return nil
        }

        return OrderDetailField(id: id, title: title, value: value)
    }

    private func dateTimeField(id: String, title: LocalizedStringKey, value: String?) -> OrderDetailField? {
        guard let value = OrderDisplay.compactDateTimeIfPresent(value, locale: locale) else {
            return nil
        }

        return OrderDetailField(id: id, title: title, value: value)
    }

    private var latestSyncState: OrderSyncState? {
        app.portfolio.orders.first { $0.id == order.id }.map(OrderSyncState.init)
    }

    private func reloadIfOutdated() async {
        guard let cachedOrder = app.portfolio.orders.first(where: { $0.id == order.id }),
              OrderSyncState(cachedOrder) != OrderSyncState(order),
              !isFetching else {
            return
        }
        if cachedOrder.isMultiLegOptionOrder && (cachedOrder.legs?.isEmpty ?? true) {
            await loadOrder()
            return
        }
        let fillChanged = cachedOrder.status != order.status || cachedOrder.filledQuantity != order.filledQuantity
        order = cachedOrder
        resolvedStrategy = OrderOptionStrategy.resolve(cachedOrder)
        hasRealOrder = true
        loadState = .loaded(cachedOrder)
        guard fillChanged else { return }
        async let ordersTask = fetchSymbolOrderHistory(for: cachedOrder)
        async let quoteTask = fetchLiveMarketPrice(for: cachedOrder)
        let (orders, price) = await (ordersTask, quoteTask)
        guard !Task.isCancelled else { return }
        if let orders {
            symbolOrders = orders
            hasLoadedSymbolOrders = true
        }
        if let price {
            liveMarketPrice = price
        }
    }

    private func loadOrder() async {
        guard !isFetching else {
            return
        }

        isFetching = true
        isFetchingPerformance = true
        defer {
            isFetching = false
            isFetchingPerformance = false
        }

        async let quoteTask: Decimal? = fetchLiveMarketPrice(for: order)
        async let symbolOrdersTask: [AlpacaOrder]? = fetchSymbolOrderHistory(for: order)

        if let cachedName = app.cachedCompanyName(for: assetNavigationSymbol) {
            assetDisplayName = cachedName
            hasAttemptedCompanyNameLookup = true
        }

        let initialOrder = order
        let companyNameTask: Task<Void, Never>? = resolvedCompanyName == nil
            ? Task { @MainActor in
                let fetchedName = await fetchCompanyName(for: initialOrder)
                guard !Task.isCancelled else { return }
                if let fetchedName {
                    assetDisplayName = fetchedName
                }
                hasAttemptedCompanyNameLookup = true
            }
            : nil

        do {
            let fetchedOrder = try await app.fetchOrderDetail(orderID: order.id)
            try Task.checkCancellation()
            let previousSymbol = (resolvedStrategy?.underlying ?? order.symbol).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let fetchedStrategy = OrderOptionStrategy.resolve(fetchedOrder)
            let fetchedSymbol = (fetchedStrategy?.underlying ?? fetchedOrder.symbol).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            order = fetchedOrder
            resolvedStrategy = fetchedStrategy
            hasRealOrder = true
            loadState = .loaded(fetchedOrder)

            if previousSymbol != fetchedSymbol {
                companyNameTask?.cancel()
                if let cachedName = app.cachedCompanyName(for: assetNavigationSymbol) {
                    assetDisplayName = cachedName
                    hasAttemptedCompanyNameLookup = true
                } else {
                    assetDisplayName = nil
                    hasAttemptedCompanyNameLookup = false
                    Task { @MainActor in
                        let fetchedName = await fetchCompanyName(for: fetchedOrder)
                        guard !Task.isCancelled else { return }
                        if let fetchedName {
                            assetDisplayName = fetchedName
                        }
                        hasAttemptedCompanyNameLookup = true
                    }
                }
            }

            if let orders = await symbolOrdersTask, previousSymbol == fetchedSymbol {
                symbolOrders = orders
                hasLoadedSymbolOrders = true
            } else if let refetchedOrders = await fetchSymbolOrderHistory(for: fetchedOrder) {
                symbolOrders = refetchedOrders
                hasLoadedSymbolOrders = true
            } else {
                hasLoadedSymbolOrders = true
            }

            if let price = await quoteTask, previousSymbol == fetchedSymbol {
                liveMarketPrice = price
            } else if liveMarketPrice == nil || previousSymbol != fetchedSymbol {
                liveMarketPrice = await fetchLiveMarketPrice(for: fetchedOrder)
            }
        } catch where error.isOrderDetailCancellation {
            companyNameTask?.cancel()
            guard !Task.isCancelled, !hasRealOrder else {
                return
            }

            loadState = .failed(APIErrorDisplayMessage.message(for: error, locale: locale))
        } catch {
            if hasRealOrder {
                loadState = .loaded(order)
                toastCenter.showError(error, locale: locale)
                if let orders = await symbolOrdersTask {
                    symbolOrders = orders
                }
                hasLoadedSymbolOrders = true
                if let price = await quoteTask {
                    liveMarketPrice = price
                }
            } else {
                companyNameTask?.cancel()
                loadState = .failed(APIErrorDisplayMessage.message(for: error, locale: locale))
            }
        }
    }

    private func fetchSymbolOrderHistory(for targetOrder: AlpacaOrder) async -> [AlpacaOrder]? {
        let cleanSymbol = targetOrder.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanSymbol.isEmpty, cleanSymbol != AppFormatter.placeholder else {
            return nil
        }

        let isFilled = (NumberParser.decimal(from: targetOrder.filledQuantity) ?? 0) > 0
        guard isFilled, targetOrder.nonstandard != true, !targetOrder.isMultiLegOptionOrder else {
            return nil
        }

        return try? await app.fetchSymbolOrders(symbol: cleanSymbol, after: nil, forceRefresh: false)
    }

    private func fetchCompanyName(for targetOrder: AlpacaOrder) async -> String? {
        let lookupSymbol: String
        if let underlying = OrderOptionStrategy.underlyingSymbol(of: targetOrder) {
            lookupSymbol = underlying
        } else {
            let rawSymbol = targetOrder.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !rawSymbol.isEmpty, rawSymbol != AppFormatter.placeholder else {
                return nil
            }
            if targetOrder.assetClass?.lowercased() == "us_option" || rawSymbol.count > 10 {
                let descriptor = OptionContractDescriptor(symbol: rawSymbol)
                lookupSymbol = descriptor.underlyingSymbol.isEmpty ? rawSymbol : descriptor.underlyingSymbol
            } else {
                lookupSymbol = rawSymbol
            }
        }
        guard !lookupSymbol.isEmpty, lookupSymbol != AppFormatter.placeholder else {
            return nil
        }

        guard let asset = try? await app.fetchInstrument(symbol: lookupSymbol),
              let name = asset.name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              name != AppFormatter.placeholder else {
            return nil
        }

        return name
    }

    private func fetchLiveMarketPrice(for targetOrder: AlpacaOrder) async -> Decimal? {
        guard targetOrder.nonstandard != true else { return nil }
        if let resolved = OrderOptionStrategy.resolve(targetOrder) {
            let strategy = resolved.closing(app.portfolio.closingCombinationIDs.contains(targetOrder.id))
            guard strategy.supportsPayoffChart, !strategy.isExpired() else {
                return nil
            }
            let baseSymbol = OCCOptionSymbol.baseUnderlying(from: strategy.underlying)
            guard !baseSymbol.isEmpty, baseSymbol != AppFormatter.placeholder else {
                return nil
            }
            return await fetchEquityMarketPrice(symbol: baseSymbol)
        }

        guard !targetOrder.isMultiLegOptionOrder else {
            return nil
        }

        let cleanSymbol = targetOrder.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanSymbol.isEmpty, cleanSymbol != AppFormatter.placeholder else {
            return nil
        }

        let isFilled = (NumberParser.decimal(from: targetOrder.filledQuantity) ?? 0) > 0
        let isOpen = OrderStatusFilter.open.matches(targetOrder)
        guard isFilled || isOpen else {
            return nil
        }

        let isOption = targetOrder.assetClass?.lowercased() == "us_option" || cleanSymbol.count > 10
        if isOption {
            guard let snapshot = try? await app.fetchOptionSnapshot(symbol: cleanSymbol, forceReload: false) else {
                return nil
            }
            let candidates = [
                snapshot.latestTrade?.price,
                snapshot.latestQuote?.midpoint,
                snapshot.latestQuote?.bidPrice,
                snapshot.latestQuote?.askPrice
            ]
            if let price = candidates.compactMap({ $0 }).first(where: { $0.isFinite && $0 > 0 }) {
                return Decimal(string: String(price), locale: NumberParser.apiLocale)
            }
            return nil
        }

        return await fetchEquityMarketPrice(symbol: cleanSymbol)
    }

    private func fetchEquityMarketPrice(symbol: String) async -> Decimal? {
        guard let resolved = try? await app.fetchTradeSnapshot(symbol: symbol) else {
            return nil
        }
        let snapshot = resolved.snapshot
        let quoteMid: Double? = {
            guard let bid = snapshot?.latestQuote?.bidPrice,
                  let ask = snapshot?.latestQuote?.askPrice,
                  bid > 0, ask > 0, bid <= ask else {
                return nil
            }
            return (bid + ask) / 2
        }()
        let candidates = [
            snapshot?.latestTrade?.price,
            quoteMid,
            snapshot?.minuteBar?.close,
            snapshot?.dailyBar?.close,
            snapshot?.previousDailyBar?.close
        ]
        if let price = candidates.compactMap({ $0 }).first(where: { $0.isFinite && $0 > 0 }) {
            return Decimal(string: String(price), locale: NumberParser.apiLocale)
        }
        return nil
    }

    private func reloadAfterFailure() async {
        loadState = .loading
        await loadOrder()
    }
}

enum OrderPerformanceSnapshot: Equatable {
    struct RealizedMetrics: Equatable {
        let isShort: Bool
        let matchedQuantity: Decimal
        let orderFilledQuantity: Decimal
        let pnlAmount: Decimal
        let pnlPercent: Double
        let avgEntryPrice: Decimal
        let avgExitPrice: Decimal
        let filledNotional: Decimal
    }

    struct UnrealizedMetrics: Equatable {
        let isShort: Bool
        let openQuantity: Decimal
        let pnlAmount: Decimal
        let pnlPercent: Double
        let entryPrice: Decimal
        let currentPrice: Decimal
        let marketValue: Decimal
    }

    case realized(RealizedMetrics)
    case unrealized(UnrealizedMetrics)
    case mixed(realized: RealizedMetrics, unrealized: UnrealizedMetrics?)
    case openPriceGap(
        isLimit: Bool,
        targetPrice: Decimal,
        currentPrice: Decimal,
        gapPercent: Double
    )

    private struct FilledLedgerEntry {
        enum Side { case buy, sell }

        let order: AlpacaOrder
        let side: Side
        let intent: OrderPositionIntent?
        let filledQty: Decimal
        let fillPrice: Decimal
        let executionDate: Date
        let createdDate: Date
    }

    private struct TaxLot {
        let orderID: String
        var remainingQty: Decimal
        let price: Decimal
        var isKnown = true
    }

    private struct OrderLotAccumulator {
        var closedLongQty: Decimal = 0
        var closedLongEntryCost: Decimal = 0
        var closedLongRealizedPL: Decimal = 0

        var closedShortQty: Decimal = 0
        var closedShortEntryCost: Decimal = 0
        var closedShortRealizedPL: Decimal = 0

        var openedLongClosedQty: Decimal = 0
        var openedLongExitWeightedPriceSum: Decimal = 0
        var openedLongRealizedPL: Decimal = 0

        var openedShortClosedQty: Decimal = 0
        var openedShortExitWeightedPriceSum: Decimal = 0
        var openedShortRealizedPL: Decimal = 0
    }

    private static let quantityDustThreshold = Decimal(string: "0.0000001") ?? Decimal(0)

    static func positionIntents(
        for order: AlpacaOrder,
        symbolOrders: [AlpacaOrder],
        currentPositionQuantity: Decimal?
    ) -> [String: OrderPositionIntent] {
        let normalized = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let symbol = OCCOptionSymbol(normalized)?.symbol ?? normalized
        return OrderPositionEffect.intents(
            in: symbolOrders.filter { $0.id != order.id } + [order],
            held: currentPositionQuantity.map { [symbol: $0] }
        )
    }

    static func resolve(
        order: AlpacaOrder,
        symbolOrders: [AlpacaOrder] = [],
        currentPrice: Decimal?,
        currentPositionQuantity: Decimal? = nil,
        historyMayBeTruncated: Bool = false,
        now: Date = Date()
    ) -> OrderPerformanceSnapshot? {
        guard order.nonstandard != true, !order.isMultiLegOptionOrder else {
            return nil
        }
        let intents = positionIntents(
            for: order,
            symbolOrders: symbolOrders,
            currentPositionQuantity: currentPositionQuantity
        )
        let symbolOrders = symbolOrders.filter { $0.nonstandard != true && !$0.isMultiLegOptionOrder }
        guard let multiplier = order.notionalMultiplier else { return nil }

        if let filledQty = NumberParser.decimal(from: order.filledQuantity),
           filledQty > quantityDustThreshold,
           let fillPrice = NumberParser.decimal(from: order.filledAveragePrice),
           fillPrice > 0 {
            return resolveFilledPerformance(
                targetOrder: order,
                targetFilledQty: filledQty,
                targetFillPrice: fillPrice,
                multiplier: multiplier,
                symbolOrders: symbolOrders,
                intents: intents,
                currentPrice: currentPrice,
                currentPositionQuantity: currentPositionQuantity,
                historyMayBeTruncated: historyMayBeTruncated,
                now: now
            )
        }

        if OrderStatusFilter.open.matches(order), let currentPrice, currentPrice > 0 {
            if let limitPrice = NumberParser.decimal(from: order.limitPrice), limitPrice > 0 {
                let gapPercent = NSDecimalNumber(decimal: (currentPrice - limitPrice) / limitPrice).doubleValue
                return .openPriceGap(
                    isLimit: true,
                    targetPrice: limitPrice,
                    currentPrice: currentPrice,
                    gapPercent: gapPercent
                )
            }
            if let stopPrice = NumberParser.decimal(from: order.stopPrice), stopPrice > 0 {
                let gapPercent = NSDecimalNumber(decimal: (currentPrice - stopPrice) / stopPrice).doubleValue
                return .openPriceGap(
                    isLimit: false,
                    targetPrice: stopPrice,
                    currentPrice: currentPrice,
                    gapPercent: gapPercent
                )
            }
        }

        return nil
    }

    private static func resolveFilledPerformance(
        targetOrder: AlpacaOrder,
        targetFilledQty: Decimal,
        targetFillPrice: Decimal,
        multiplier: Decimal,
        symbolOrders: [AlpacaOrder],
        intents: [String: OrderPositionIntent],
        currentPrice: Decimal?,
        currentPositionQuantity: Decimal?,
        historyMayBeTruncated: Bool,
        now: Date
    ) -> OrderPerformanceSnapshot? {
        let normalizedSymbol = targetOrder.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        var deduplicated: [String: AlpacaOrder] = [:]
        deduplicated.reserveCapacity(symbolOrders.count + 1)
        for item in symbolOrders where item.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == normalizedSymbol {
            deduplicated[item.id] = item
        }
        deduplicated[targetOrder.id] = targetOrder

        let chronologicalEntries: [FilledLedgerEntry] = deduplicated.values.compactMap { item in
            guard let qty = NumberParser.decimal(from: item.filledQuantity),
                  qty > quantityDustThreshold,
                  let price = NumberParser.decimal(from: item.filledAveragePrice),
                  price > 0 else {
                return nil
            }
            let side: FilledLedgerEntry.Side
            switch item.side?.lowercased() {
            case "buy":
                side = .buy
            case "sell":
                side = .sell
            default:
                return nil
            }

            let createdDate = AlpacaDateParser.date(item.createdAt) ?? .distantPast
            let executionDate = AlpacaDateParser.date(item.filledAt)
                ?? AlpacaDateParser.date(item.updatedAt)
                ?? AlpacaDateParser.date(item.submittedAt)
                ?? createdDate

            return FilledLedgerEntry(
                order: item,
                side: side,
                intent: intents[item.id],
                filledQty: qty,
                fillPrice: price,
                executionDate: executionDate,
                createdDate: createdDate
            )
        }
        .sorted { lhs, rhs in
            if lhs.executionDate != rhs.executionDate {
                return lhs.executionDate < rhs.executionDate
            }
            if lhs.createdDate != rhs.createdDate {
                return lhs.createdDate < rhs.createdDate
            }
            return lhs.order.id < rhs.order.id
        }

        let hasExplicitShortCoverHistory = chronologicalEntries.contains { $0.intent == .buyToClose }
        let holdsCurrentShort = (currentPositionQuantity ?? 0) < -quantityDustThreshold

        var longLots: [TaxLot] = []
        var shortLots: [TaxLot] = []
        var accumulators: [String: OrderLotAccumulator] = [:]

        if historyMayBeTruncated {
            guard let currentPositionQuantity else {
                return nil
            }
            let netWindowQty = chronologicalEntries.reduce(Decimal(0)) { total, entry in
                entry.side == .buy ? total + entry.filledQty : total - entry.filledQty
            }
            let priorQty = currentPositionQuantity - netWindowQty
            if priorQty > quantityDustThreshold {
                longLots.append(TaxLot(orderID: "", remainingQty: priorQty, price: 0, isKnown: false))
            } else if priorQty < -quantityDustThreshold {
                shortLots.append(TaxLot(orderID: "", remainingQty: -priorQty, price: 0, isKnown: false))
            }
        }

        for entry in chronologicalEntries {
            var remaining = entry.filledQty

            switch entry.side {
            case .buy:
                if entry.intent != .buyToOpen {
                    while remaining > quantityDustThreshold, !shortLots.isEmpty {
                        let matched = min(remaining, shortLots[0].remainingQty)
                        guard shortLots[0].isKnown else {
                            remaining -= matched
                            shortLots[0].remainingQty -= matched
                            if shortLots[0].remainingQty <= quantityDustThreshold {
                                shortLots.removeFirst()
                            }
                            continue
                        }
                        let entryPrice = shortLots[0].price
                        let entryCost = entryPrice * matched * multiplier
                        let realizedPL = (entryPrice - entry.fillPrice) * matched * multiplier

                        accumulators[entry.order.id, default: OrderLotAccumulator()].closedShortQty += matched
                        accumulators[entry.order.id, default: OrderLotAccumulator()].closedShortEntryCost += entryCost
                        accumulators[entry.order.id, default: OrderLotAccumulator()].closedShortRealizedPL += realizedPL

                        let shortOrderID = shortLots[0].orderID
                        accumulators[shortOrderID, default: OrderLotAccumulator()].openedShortClosedQty += matched
                        accumulators[shortOrderID, default: OrderLotAccumulator()].openedShortExitWeightedPriceSum += entry.fillPrice * matched
                        accumulators[shortOrderID, default: OrderLotAccumulator()].openedShortRealizedPL += realizedPL

                        remaining -= matched
                        shortLots[0].remainingQty -= matched
                        if shortLots[0].remainingQty <= quantityDustThreshold {
                            shortLots.removeFirst()
                        }
                    }
                }

                if remaining > quantityDustThreshold, entry.intent != .buyToClose {
                    longLots.append(TaxLot(orderID: entry.order.id, remainingQty: remaining, price: entry.fillPrice))
                }

            case .sell:
                if entry.intent != .sellToOpen {
                    while remaining > quantityDustThreshold, !longLots.isEmpty {
                        let matched = min(remaining, longLots[0].remainingQty)
                        guard longLots[0].isKnown else {
                            remaining -= matched
                            longLots[0].remainingQty -= matched
                            if longLots[0].remainingQty <= quantityDustThreshold {
                                longLots.removeFirst()
                            }
                            continue
                        }
                        let entryPrice = longLots[0].price
                        let entryCost = entryPrice * matched * multiplier
                        let realizedPL = (entry.fillPrice - entryPrice) * matched * multiplier

                        accumulators[entry.order.id, default: OrderLotAccumulator()].closedLongQty += matched
                        accumulators[entry.order.id, default: OrderLotAccumulator()].closedLongEntryCost += entryCost
                        accumulators[entry.order.id, default: OrderLotAccumulator()].closedLongRealizedPL += realizedPL

                        let buyOrderID = longLots[0].orderID
                        accumulators[buyOrderID, default: OrderLotAccumulator()].openedLongClosedQty += matched
                        accumulators[buyOrderID, default: OrderLotAccumulator()].openedLongExitWeightedPriceSum += entry.fillPrice * matched
                        accumulators[buyOrderID, default: OrderLotAccumulator()].openedLongRealizedPL += realizedPL

                        remaining -= matched
                        longLots[0].remainingQty -= matched
                        if longLots[0].remainingQty <= quantityDustThreshold {
                            longLots.removeFirst()
                        }
                    }
                }

                let canOpenShort = entry.intent == .sellToOpen
                    || (entry.intent != .sellToClose && (holdsCurrentShort || hasExplicitShortCoverHistory))
                if remaining > quantityDustThreshold, canOpenShort {
                    shortLots.append(TaxLot(orderID: entry.order.id, remainingQty: remaining, price: entry.fillPrice))
                }
            }
        }

        let stats = accumulators[targetOrder.id] ?? OrderLotAccumulator()
        let filledNotional = targetFilledQty * targetFillPrice * multiplier

        let realized: RealizedMetrics? = {
            if stats.closedLongQty > quantityDustThreshold {
                let matched = stats.closedLongQty
                let avgEntry = stats.closedLongEntryCost / (matched * multiplier)
                let pct = stats.closedLongEntryCost > 0
                    ? NSDecimalNumber(decimal: stats.closedLongRealizedPL / stats.closedLongEntryCost).doubleValue
                    : 0
                return RealizedMetrics(
                    isShort: false,
                    matchedQuantity: matched,
                    orderFilledQuantity: targetFilledQty,
                    pnlAmount: stats.closedLongRealizedPL,
                    pnlPercent: pct,
                    avgEntryPrice: avgEntry,
                    avgExitPrice: targetFillPrice,
                    filledNotional: filledNotional
                )
            }

            if stats.closedShortQty > quantityDustThreshold {
                let matched = stats.closedShortQty
                let avgEntry = stats.closedShortEntryCost / (matched * multiplier)
                let pct = stats.closedShortEntryCost > 0
                    ? NSDecimalNumber(decimal: stats.closedShortRealizedPL / stats.closedShortEntryCost).doubleValue
                    : 0
                return RealizedMetrics(
                    isShort: true,
                    matchedQuantity: matched,
                    orderFilledQuantity: targetFilledQty,
                    pnlAmount: stats.closedShortRealizedPL,
                    pnlPercent: pct,
                    avgEntryPrice: avgEntry,
                    avgExitPrice: targetFillPrice,
                    filledNotional: filledNotional
                )
            }

            if stats.openedLongClosedQty > quantityDustThreshold {
                let matched = stats.openedLongClosedQty
                let avgExit = stats.openedLongExitWeightedPriceSum / matched
                let costBasis = targetFillPrice * matched * multiplier
                let pct = costBasis > 0
                    ? NSDecimalNumber(decimal: stats.openedLongRealizedPL / costBasis).doubleValue
                    : 0
                return RealizedMetrics(
                    isShort: false,
                    matchedQuantity: matched,
                    orderFilledQuantity: targetFilledQty,
                    pnlAmount: stats.openedLongRealizedPL,
                    pnlPercent: pct,
                    avgEntryPrice: targetFillPrice,
                    avgExitPrice: avgExit,
                    filledNotional: filledNotional
                )
            }

            if stats.openedShortClosedQty > quantityDustThreshold {
                let matched = stats.openedShortClosedQty
                let avgExit = stats.openedShortExitWeightedPriceSum / matched
                let costBasis = targetFillPrice * matched * multiplier
                let pct = costBasis > 0
                    ? NSDecimalNumber(decimal: stats.openedShortRealizedPL / costBasis).doubleValue
                    : 0
                return RealizedMetrics(
                    isShort: true,
                    matchedQuantity: matched,
                    orderFilledQuantity: targetFilledQty,
                    pnlAmount: stats.openedShortRealizedPL,
                    pnlPercent: pct,
                    avgEntryPrice: targetFillPrice,
                    avgExitPrice: avgExit,
                    filledNotional: filledNotional
                )
            }

            return nil
        }()

        let rawOpenLongQty = longLots
            .filter { $0.orderID == targetOrder.id }
            .reduce(Decimal(0)) { $0 + $1.remainingQty }
        let rawOpenShortQty = shortLots
            .filter { $0.orderID == targetOrder.id }
            .reduce(Decimal(0)) { $0 + $1.remainingQty }

        let targetFilledDate = AlpacaDateParser.date(targetOrder.filledAt)
            ?? AlpacaDateParser.date(targetOrder.updatedAt)
        let isFreshFill = targetFilledDate.map { abs(now.timeIntervalSince($0)) <= 60 } ?? false

        let effectiveOpen: (isShort: Bool, qty: Decimal)? = {
            if rawOpenLongQty > quantityDustThreshold {
                if let posQty = currentPositionQuantity {
                    if posQty <= quantityDustThreshold {
                        return isFreshFill ? (false, rawOpenLongQty) : nil
                    }
                    let clamped = min(rawOpenLongQty, posQty)
                    return clamped > quantityDustThreshold ? (false, clamped) : nil
                }
                return (false, rawOpenLongQty)
            }

            if rawOpenShortQty > quantityDustThreshold {
                let isExplicitShortOpen = intents[targetOrder.id] == .sellToOpen
                if let posQty = currentPositionQuantity {
                    if posQty >= -quantityDustThreshold {
                        return (isFreshFill && isExplicitShortOpen) ? (true, rawOpenShortQty) : nil
                    }
                    let clamped = min(rawOpenShortQty, -posQty)
                    return clamped > quantityDustThreshold ? (true, clamped) : nil
                }
                return isExplicitShortOpen ? (true, rawOpenShortQty) : nil
            }

            return nil
        }()

        let unrealized: UnrealizedMetrics? = {
            guard let effectiveOpen,
                  let currentPrice,
                  currentPrice > 0 else {
                return nil
            }
            let priceDelta = effectiveOpen.isShort
                ? (targetFillPrice - currentPrice)
                : (currentPrice - targetFillPrice)
            let pnlAmount = priceDelta * effectiveOpen.qty * multiplier
            let costBasis = targetFillPrice * effectiveOpen.qty * multiplier
            let pnlPercent = costBasis > 0
                ? NSDecimalNumber(decimal: pnlAmount / costBasis).doubleValue
                : 0
            let marketValue = currentPrice * effectiveOpen.qty * multiplier

            return UnrealizedMetrics(
                isShort: effectiveOpen.isShort,
                openQuantity: effectiveOpen.qty,
                pnlAmount: pnlAmount,
                pnlPercent: pnlPercent,
                entryPrice: targetFillPrice,
                currentPrice: currentPrice,
                marketValue: marketValue
            )
        }()

        if let realized {
            if effectiveOpen != nil {
                return .mixed(realized: realized, unrealized: unrealized)
            }
            return .realized(realized)
        }

        if let unrealized {
            return .unrealized(unrealized)
        }

        return nil
    }

    static var filledPlaceholder: OrderPerformanceSnapshot {
        .realized(
            RealizedMetrics(
                isShort: false,
                matchedQuantity: Decimal(10),
                orderFilledQuantity: Decimal(10),
                pnlAmount: Decimal(string: "128.50") ?? Decimal(128),
                pnlPercent: 0.0425,
                avgEntryPrice: Decimal(string: "184.20") ?? Decimal(184),
                avgExitPrice: Decimal(string: "197.05") ?? Decimal(197),
                filledNotional: Decimal(string: "1970.50") ?? Decimal(1970)
            )
        )
    }

    static func openPlaceholder(isLimit: Bool) -> OrderPerformanceSnapshot {
        .openPriceGap(
            isLimit: isLimit,
            targetPrice: Decimal(string: "185.00") ?? Decimal(185),
            currentPrice: Decimal(string: "188.40") ?? Decimal(188),
            gapPercent: 0.0184
        )
    }
}

struct OrderPerformanceInputs: Equatable {
    let order: AlpacaOrder
    let symbolOrders: [AlpacaOrder]
    let currentPrice: Decimal?
    let currentPositionQuantity: Decimal?
    let historyMayBeTruncated: Bool
    private let orderFingerprint: Fingerprint
    private let historyFingerprint: Set<Fingerprint>

    init(
        order: AlpacaOrder,
        symbolOrders: [AlpacaOrder],
        currentPrice: Decimal?,
        currentPositionQuantity: Decimal?,
        historyMayBeTruncated: Bool
    ) {
        self.order = order
        self.symbolOrders = symbolOrders
        self.currentPrice = currentPrice
        self.currentPositionQuantity = currentPositionQuantity
        self.historyMayBeTruncated = historyMayBeTruncated
        orderFingerprint = Fingerprint(order)
        historyFingerprint = Set(symbolOrders.map(Fingerprint.init))
    }

    func resolvePositionIntent() -> OrderPositionIntent? {
        OrderPerformanceSnapshot.positionIntents(
            for: order,
            symbolOrders: symbolOrders,
            currentPositionQuantity: currentPositionQuantity
        )[order.id]
    }

    func resolve() -> OrderPerformanceSnapshot? {
        OrderPerformanceSnapshot.resolve(
            order: order,
            symbolOrders: symbolOrders,
            currentPrice: currentPrice,
            currentPositionQuantity: currentPositionQuantity,
            historyMayBeTruncated: historyMayBeTruncated
        )
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.currentPrice == rhs.currentPrice
            && lhs.currentPositionQuantity == rhs.currentPositionQuantity
            && lhs.historyMayBeTruncated == rhs.historyMayBeTruncated
            && lhs.orderFingerprint == rhs.orderFingerprint
            && lhs.historyFingerprint == rhs.historyFingerprint
    }

    private struct Fingerprint: Hashable {
        let id: String
        let symbol: String
        let assetClass: String?
        let side: String?
        let positionIntent: String?
        let nonstandard: Bool?
        let contractMultiplier: String?
        let status: String?
        let filledQuantity: String?
        let filledAveragePrice: String?
        let limitPrice: String?
        let stopPrice: String?
        let filledAt: String?
        let updatedAt: String?
        let submittedAt: String?
        let createdAt: String?

        init(_ order: AlpacaOrder) {
            id = order.id
            symbol = order.symbol
            assetClass = order.assetClass
            side = order.side
            positionIntent = order.positionIntent
            nonstandard = order.nonstandard
            contractMultiplier = order.contractMultiplier
            status = order.status
            filledQuantity = order.filledQuantity
            filledAveragePrice = order.filledAveragePrice
            limitPrice = order.limitPrice
            stopPrice = order.stopPrice
            filledAt = order.filledAt
            updatedAt = order.updatedAt
            submittedAt = order.submittedAt
            createdAt = order.createdAt
        }
    }
}

private struct OrderPayoffContext {
    let spec: OptionPayoffSpec
    let underlying: String
}

private struct OrderDetailHeroHeader: View {
    let order: AlpacaOrder
    let companyName: String?
    let reservesCompanyNameLine: Bool
    var bracketRole: OrderBracketRole? = nil
    var strategy: OrderOptionStrategy? = nil
    var positionIntent: OrderPositionIntent? = nil
    let locale: Locale
    var isPlaceholder: Bool = false

    private var isCanceled: Bool {
        OrderStatusFilter.canceled.matches(order)
    }

    private var isInactive: Bool {
        isCanceled || order.isReplaced
    }

    private var isFilled: Bool {
        OrderStatusFilter.filled.matches(order)
    }

    private var isOpen: Bool {
        OrderStatusFilter.open.matches(order)
    }

    private var sessionKind: OrderSessionKind? {
        OrderSessionKind.resolve(for: order)
    }

    private var primaryHeroText: String {
        if let strategy, let combinations = OrderStrategyDisplay.combinationsText(strategy, locale: locale) {
            return combinations
        }
        let assetClass = order.assetClass ?? "us_equity"
        if let qty = NumberParser.decimal(from: order.quantity), qty > 0 {
            return PositionDisplay.quantityText(order.quantity, assetClass: assetClass, symbol: order.symbol, locale: locale)
        }
        if let filled = NumberParser.decimal(from: order.filledQuantity), filled > 0 {
            return PositionDisplay.quantityText(order.filledQuantity, assetClass: assetClass, symbol: order.symbol, locale: locale)
        }
        if let notional = NumberParser.decimal(from: order.notional), notional > 0 {
            return AppFormatter.money(notional)
        }
        return AppFormatter.placeholder
    }

    private var heroSymbolText: String {
        if let underlying = strategy?.underlying ?? OrderOptionStrategy.underlyingSymbol(of: order),
           !underlying.isEmpty {
            return underlying
        }
        return order.symbol.isEmpty ? AppFormatter.placeholder : order.symbol
    }

    private var heroSymbol: some View {
        Text(verbatim: heroSymbolText)
            .font(.title2.weight(.bold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }

    @ViewBuilder
    private var tradeDirection: some View {
        if let strategy {
            Text(OrderStrategyDisplay.name(strategy, locale: locale))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        } else {
            Text(OrderDisplay.sideText(of: order, intent: positionIntent, locale: locale))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isPlaceholder ? Color.secondary : OrderDisplay.sideTint(order.side))
        }
    }

    @ViewBuilder
    private var badges: some View {
        if let bracketRole, !isPlaceholder {
            OrderBracketRoleBadgeView(role: bracketRole, locale: locale)
        }

        if let sessionKind, !isPlaceholder {
            OrderSessionBadgeView(session: sessionKind, locale: locale)
        }
    }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    heroSymbol
                    tradeDirection
                    badges
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(spacing: 4) {
                    heroSymbol
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) {
                            tradeDirection
                            badges
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: 4) {
                            tradeDirection
                            badges
                        }
                        .multilineTextAlignment(.center)
                    }
                }
            }

            if reservesCompanyNameLine {
                Text(companyName ?? " ")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(companyName == nil && !isPlaceholder ? 0 : 1)
                    .animation(.easeOut(duration: 0.16), value: companyName != nil)
                    .padding(.top, 4)
                    .accessibilityHidden(companyName == nil)
            }

            Text(primaryHeroText)
                .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(isInactive ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.58)
                .padding(.top, 12)

            HStack(spacing: 6) {
                if isOpen || isFilled {
                    Circle()
                        .fill(
                            isPlaceholder
                                ? Color.secondary.opacity(0.35)
                                : (isFilled ? AppTheme.ColorToken.positive : AppTheme.ColorToken.warning)
                        )
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }

                Text("\(OrderDisplay.statusText(order.status, locale: locale)) · \(OrderDisplay.orderTypeText(order.orderType ?? order.type, locale: locale))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .redacted(reason: isPlaceholder ? .placeholder : [])
    }
}

private struct OrderDetailPerformanceCard: View {
    @Environment(\.marketColors) private var market
    let snapshot: OrderPerformanceSnapshot
    let order: AlpacaOrder
    let locale: Locale
    var isPlaceholder: Bool = false

    private var assetClass: String {
        order.assetClass ?? "us_equity"
    }

    private func formattedQuantity(_ qty: Decimal) -> String {
        PositionDisplay.quantityText(
            NSDecimalNumber(decimal: qty).stringValue,
            assetClass: assetClass,
            symbol: order.symbol,
            locale: locale
        )
    }

    private func plTint(for amount: Decimal) -> Color {
        if isPlaceholder { return .primary }
        let displayed = AppPrecision.truncateMoney(amount)
        if displayed > 0 { return market.up }
        if displayed < 0 { return market.down }
        return .secondary
    }

    var body: some View {
        cardContent
            .redacted(reason: isPlaceholder ? .placeholder : [])
            .allowsHitTesting(!isPlaceholder)
            .accessibilityHidden(isPlaceholder)
    }

    private var orderCategory: PositionAssetCategory {
        PositionAssetCategory(symbol: order.symbol, assetClass: assetClass)
    }

    @ViewBuilder
    private var cardContent: some View {
        let category = orderCategory
        switch snapshot {
        case .realized(let metrics):
            let tint = plTint(for: metrics.pnlAmount)
            let isPartialMatch = (metrics.orderFilledQuantity - metrics.matchedQuantity) > (Decimal(string: "0.0001") ?? 0)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L10n.Orders.Detail.realizedPL)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 8)

                        if isPartialMatch {
                            Text(L10n.Orders.Detail.matchedQuantity(formattedQuantity(metrics.matchedQuantity), locale: locale))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(AppFormatter.signedMoney(metrics.pnlAmount))
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        Text(AppFormatter.signedPercent(metrics.pnlPercent))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(tint)
                            .lineLimit(1)
                    }
                }

                AppSheetDivider()

                metricGroup(
                    Metric(
                        title: metrics.isShort ? L10n.Orders.Detail.avgEntryPrice : L10n.Orders.Detail.avgBuyPrice,
                        value: AppFormatter.price(metrics.avgEntryPrice, category: category)
                    ),
                    Metric(
                        title: metrics.isShort ? L10n.Orders.Detail.avgExitPrice : L10n.Orders.Detail.avgSellPrice,
                        value: AppFormatter.price(metrics.avgExitPrice, category: category)
                    ),
                    Metric(
                        title: L10n.Orders.Detail.filledAmount,
                        value: AppFormatter.money(metrics.filledNotional)
                    )
                )
            }
            .appSheetCard(horizontalPadding: 18, verticalPadding: 16, cornerRadius: 20)

        case .unrealized(let metrics):
            let tint = plTint(for: metrics.pnlAmount)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.Orders.Detail.unrealizedPL)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(AppFormatter.signedMoney(metrics.pnlAmount))
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        Text(AppFormatter.signedPercent(metrics.pnlPercent))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(tint)
                            .lineLimit(1)
                    }
                }

                AppSheetDivider()

                metricGroup(
                    Metric(
                        title: metrics.isShort ? L10n.Orders.Detail.avgEntryPrice : L10n.Orders.Detail.avgBuyPrice,
                        value: AppFormatter.price(metrics.entryPrice, category: category)
                    ),
                    Metric(
                        title: L10n.Orders.Detail.livePrice,
                        value: AppFormatter.price(metrics.currentPrice, category: category)
                    ),
                    Metric(
                        title: L10n.Orders.Detail.marketValue,
                        value: AppFormatter.money(metrics.marketValue)
                    )
                )
            }
            .appSheetCard(horizontalPadding: 18, verticalPadding: 16, cornerRadius: 20)

        case let .mixed(realized, unrealized):
            let realizedTint = plTint(for: realized.pnlAmount)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L10n.Orders.Detail.realizedPL)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 8)

                        Text(L10n.Orders.Detail.closedQuantity(formattedQuantity(realized.matchedQuantity), locale: locale))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(AppFormatter.signedMoney(realized.pnlAmount))
                            .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(realizedTint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        Text(AppFormatter.signedPercent(realized.pnlPercent))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(realizedTint)
                            .lineLimit(1)
                    }
                }

                if let unrealized {
                    let unrealizedTint = plTint(for: unrealized.pnlAmount)

                    AppSheetDivider()

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(L10n.Orders.Detail.unrealizedPL)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 8)

                            Text(L10n.Orders.Detail.openQuantity(formattedQuantity(unrealized.openQuantity), locale: locale))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(AppFormatter.signedMoney(unrealized.pnlAmount))
                                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(unrealizedTint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)

                            Text(AppFormatter.signedPercent(unrealized.pnlPercent))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(unrealizedTint)
                                .lineLimit(1)
                        }
                    }
                }

                AppSheetDivider()

                metricGroup(
                    Metric(
                        title: realized.isShort ? L10n.Orders.Detail.avgEntryPrice : L10n.Orders.Detail.avgBuyPrice,
                        value: AppFormatter.price(realized.avgEntryPrice, category: category)
                    ),
                    Metric(
                        title: realized.isShort ? L10n.Orders.Detail.avgExitPrice : L10n.Orders.Detail.avgSellPrice,
                        value: AppFormatter.price(realized.avgExitPrice, category: category)
                    ),
                    unrealized.map {
                        Metric(
                            title: L10n.Orders.Detail.livePrice,
                            value: AppFormatter.price($0.currentPrice, category: category)
                        )
                    } ?? Metric(
                        title: L10n.Orders.Detail.filledAmount,
                        value: AppFormatter.money(realized.filledNotional)
                    )
                )
            }
            .appSheetCard(horizontalPadding: 18, verticalPadding: 16, cornerRadius: 20)

        case let .openPriceGap(isLimit, targetPrice, currentPrice, gapPercent):
            let gapTint: Color = isPlaceholder
                ? .primary
                : market.percentRatio(gapPercent)

            metricGroup(
                Metric(
                    title: isLimit ? L10n.Orders.Detail.limitPrice : L10n.Orders.Detail.stopPrice,
                    value: AppFormatter.price(targetPrice, category: category)
                ),
                Metric(
                    title: L10n.Orders.Detail.livePrice,
                    value: AppFormatter.price(currentPrice, category: category)
                ),
                Metric(
                    title: L10n.Orders.Detail.priceGap,
                    value: AppFormatter.signedPercent(gapPercent),
                    tint: gapTint
                )
            )
            .appSheetCard(horizontalPadding: 18, verticalPadding: 16, cornerRadius: 20)
        }
    }

    private func metricGroup(_ first: Metric, _ second: Metric, _ third: Metric) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                first.column()
                second.column()
                third.column(alignment: .trailing)
            }

            VStack(spacing: 10) {
                first.row
                second.row
                third.row
            }
        }
    }

    @MainActor
    private struct Metric {
        let title: LocalizedStringKey
        let value: String
        var tint: Color = .primary

        private var label: some View {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        private var amount: some View {
            Text(verbatim: value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }

        func column(alignment: HorizontalAlignment = .leading) -> some View {
            VStack(alignment: alignment, spacing: 4) {
                label
                amount
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : .leading)
            .accessibilityElement(children: .combine)
        }

        var row: some View {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    label
                    Spacer(minLength: 0)
                    amount
                }

                VStack(alignment: .leading, spacing: 4) {
                    label
                    amount
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct OrderDetailFullPagePlaceholder: View {
    let symbolHint: String
    let locale: Locale

    private var placeholderOrder: AlpacaOrder {
        let cleaned = symbolHint.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let symbol = (!cleaned.isEmpty && cleaned != AppFormatter.placeholder) ? cleaned : "AAPL"
        return AlpacaOrder(
            id: "placeholder",
            clientOrderID: nil,
            createdAt: "2026-10-01T14:30:00Z",
            updatedAt: "2026-10-01T14:30:00Z",
            submittedAt: "2026-10-01T14:30:00Z",
            filledAt: "2026-10-01T14:30:05Z",
            expiredAt: nil,
            canceledAt: nil,
            failedAt: nil,
            replacedAt: nil,
            replacedBy: nil,
            replaces: nil,
            assetID: nil,
            symbol: symbol,
            assetClass: "us_equity",
            quantity: "10",
            filledQuantity: "10",
            filledAveragePrice: "197.05",
            notional: nil,
            orderClass: nil,
            orderType: "limit",
            side: "buy",
            type: "limit",
            positionIntent: "buy_to_open",
            timeInForce: "day",
            limitPrice: "197.00",
            stopPrice: nil,
            status: "filled",
            extendedHours: false,
            legs: nil,
            trailPercent: nil,
            trailPrice: nil,
            highWaterMark: nil,
            subtag: nil,
            source: nil,
            expiresAt: nil
        )
    }

    private var placeholderFields: [OrderDetailField] {
        [
            OrderDetailField(id: "p1", title: L10n.Orders.Detail.orderType, value: OrderDisplay.orderTypeText("limit", locale: locale)),
            OrderDetailField(id: "p2", title: L10n.Orders.Detail.quantity, value: "10.00"),
            OrderDetailField(id: "p3", title: L10n.Orders.Detail.filledQuantity, value: "10.00"),
            OrderDetailField(id: "p4", title: L10n.Orders.Detail.averageFillPrice, value: "$197.05"),
            OrderDetailField(id: "p5", title: L10n.Orders.Detail.filledAmount, value: "$1,970.50"),
            OrderDetailField(id: "p6", title: L10n.Orders.Detail.submittedAt, value: "2026/10/01 10:30 ET")
        ]
    }

    var body: some View {
        let sampleOrder = placeholderOrder

        AdaptiveColumns(spacing: 16) {
            OrderDetailHeroHeader(
                order: sampleOrder,
                companyName: "Apple Inc. Common Stock",
                reservesCompanyNameLine: true,
                locale: locale,
                isPlaceholder: true
            )
            .padding(.top, 8)
            .padding(.bottom, 4)
            .adaptiveColumn(.leading)

            OrderDetailPerformanceCard(
                snapshot: .filledPlaceholder,
                order: sampleOrder,
                locale: locale,
                isPlaceholder: true
            )
            .adaptiveColumn(.leading)

            OrderDetailCard(fields: placeholderFields)
                .redacted(reason: .placeholder)
                .adaptiveColumn(.trailing)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct OrderDetailCard: View {
    let fields: [OrderDetailField]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                OrderDetailRow(field: field)

                if index != fields.count - 1 {
                    AppSheetDivider()
                }
            }
        }
        .appSheetCard(horizontalPadding: 18, verticalPadding: 4, cornerRadius: 20)
    }
}

private struct OrderDetailLinkedLegsCard: View {
    let parentOrder: AlpacaOrder
    let legs: [AlpacaOrder]
    let locale: Locale

    private var siblingContext: [AlpacaOrder] {
        [parentOrder] + legs
    }

    private var sortedLegs: [AlpacaOrder] {
        legs.sorted { sortRank(for: $0) < sortRank(for: $1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.Orders.Detail.linkedLegs)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.vertical, 10)

            AppSheetDivider()

            let orderedLegs = sortedLegs
            ForEach(Array(orderedLegs.enumerated()), id: \.offset) { index, leg in
                NavigationLink {
                    OrderDetailView(order: leg)
                } label: {
                    legRow(leg)
                }
                .buttonStyle(AppSheetPressButtonStyle())

                if index != orderedLegs.count - 1 {
                    AppSheetDivider()
                }
            }
        }
        .appSheetCard(horizontalPadding: 18, verticalPadding: 6, cornerRadius: 20)
    }

    private func legRow(_ leg: AlpacaOrder) -> some View {
        let role = OrderBracketRole.resolve(for: leg, in: siblingContext)
        let isOpen = OrderStatusFilter.open.matches(leg)
        let isFilled = OrderStatusFilter.filled.matches(leg)

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if let role {
                        OrderBracketRoleBadgeView(role: role, locale: locale)
                    }

                    Text(OrderDisplay.sideText(leg.side, locale: locale))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(OrderDisplay.sideTint(leg.side))
                        .lineLimit(1)
                }

                Text(secondaryText(for: leg))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 5) {
                if isOpen || isFilled {
                    Circle()
                        .fill(isFilled ? AppTheme.ColorToken.positive : AppTheme.ColorToken.warning)
                        .frame(width: 6, height: 6)
                }

                Text(OrderDisplay.statusText(leg.status, locale: locale))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isOpen ? Color.primary.opacity(0.82) : Color.secondary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func secondaryText(for leg: AlpacaOrder) -> String {
        let typeText = OrderDisplay.orderTypeText(leg.type ?? leg.orderType, locale: locale)
        let priceText = OrderDisplay.moneyIfPresent(leg.filledAveragePrice)
            ?? OrderDisplay.moneyIfPresent(leg.limitPrice)
            ?? OrderDisplay.moneyIfPresent(leg.stopPrice)

        if let priceText {
            return "\(typeText) · \(priceText)"
        }
        return typeText
    }

    private func sortRank(for leg: AlpacaOrder) -> Int {
        switch OrderBracketRole.resolve(for: leg, in: siblingContext) {
        case .takeProfit:
            0
        case .stopLoss:
            1
        case .bracketEntry:
            2
        case nil:
            3
        }
    }
}

private struct OrderDisclosureCard: View {
    let title: LocalizedStringKey
    @Binding var isExpanded: Bool
    let fields: [OrderDetailField]

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(spacing: 0) {
                AppSheetDivider()
                    .padding(.top, 8)

                ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                    OrderDetailRow(field: field)

                    if index != fields.count - 1 {
                        AppSheetDivider()
                    }
                }
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
        }
        .tint(.secondary)
        .appSheetCard(horizontalPadding: 18, verticalPadding: 3, cornerRadius: 20)
    }
}

private struct OrderDetailRow: View {
    let field: OrderDetailField

    var body: some View {
        Group {
            if let copyValue = field.copyValue, OrderDisplay.clean(copyValue) != nil {
                HStack(spacing: 14) {
                    label
                        .lineLimit(1)
                    Spacer(minLength: 10)
                    AppCopyableIdentifier(
                        value: copyValue,
                        displayValue: field.value,
                        accessibilityLabel: field.title
                    )
                }
            } else {
                AdaptiveLabelValue {
                    label
                } value: {
                    Text(verbatim: field.value)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(field.value == AppFormatter.placeholder ? Color.secondary : field.tint ?? Color.primary)
                }
            }
        }
        .padding(.vertical, field.copyValue == nil ? 13 : 3)
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(field.title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
}

private enum OrderDetailActionSheet: Identifiable {
    case replacePrice(OrderModificationDraft)
    case cancelOrder(OrderCancellationDraft)

    var id: String {
        switch self {
        case .replacePrice(let draft):
            draft.id
        case .cancelOrder(let draft):
            draft.id
        }
    }
}

private struct OrderDetailField: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let value: String
    var tint: Color?
    var copyValue: String?
}

enum OrderDisplay {
    static func clean(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedValue.isEmpty ? nil : trimmedValue
    }

    static func apiValue(_ value: String?) -> String {
        guard let value = clean(value) else {
            return AppFormatter.placeholder
        }

        return value
            .replacingOccurrences(of: "_", with: " ")
            .uppercased()
    }

    static func apiValueIfPresent(_ value: String?) -> String? {
        guard let value = clean(value) else {
            return nil
        }

        return value
            .replacingOccurrences(of: "_", with: " ")
            .uppercased()
    }

    static func sideText(_ side: String?, locale: Locale) -> String {
        switch side?.lowercased() {
        case "buy":
            L10n.Orders.Detail.sideBuy(locale: locale)
        case "sell":
            L10n.Orders.Detail.sideSell(locale: locale)
        default:
            apiValue(side)
        }
    }

    static func sideText(of order: AlpacaOrder, intent: OrderPositionIntent?, locale: Locale) -> String {
        guard OCCOptionSymbol(order.symbol) == nil, order.assetClass?.lowercased() != "us_option" else {
            return sideText(order.side, locale: locale)
        }
        return switch intent {
        case .sellToOpen:
            L10n.Orders.Detail.sideShortSell(locale: locale)
        case .buyToClose:
            L10n.Orders.Detail.sideBuyToCover(locale: locale)
        case .buyToOpen, .sellToClose, nil:
            sideText(order.side, locale: locale)
        }
    }

    static func positionIntentTextIfPresent(_ value: String?, locale: Locale) -> String? {
        guard let cleaned = clean(value) else {
            return nil
        }
        switch cleaned.lowercased() {
        case "buy_to_open":
            return L10n.Orders.Detail.positionIntentBuyToOpen(locale: locale)
        case "buy_to_close":
            return L10n.Orders.Detail.positionIntentBuyToClose(locale: locale)
        case "sell_to_open":
            return L10n.Orders.Detail.positionIntentSellToOpen(locale: locale)
        case "sell_to_close":
            return L10n.Orders.Detail.positionIntentSellToClose(locale: locale)
        default:
            return apiValueIfPresent(cleaned)
        }
    }

    static func assetClassTextIfPresent(_ value: String?, locale: Locale) -> String? {
        guard let cleaned = clean(value) else {
            return nil
        }
        switch cleaned.lowercased() {
        case "us_equity":
            return L10n.Orders.Detail.assetClassEquity(locale: locale)
        case "us_option":
            return L10n.Orders.Detail.assetClassOption(locale: locale)
        case "crypto":
            return L10n.Orders.Detail.assetClassCrypto(locale: locale)
        default:
            return apiValueIfPresent(cleaned)
        }
    }

    static func orderClassTextIfPresent(_ value: String?, locale: Locale) -> String? {
        guard let cleaned = clean(value) else {
            return nil
        }
        switch cleaned.lowercased() {
        case "simple":
            return L10n.Orders.Detail.orderClassSimple(locale: locale)
        case "bracket":
            return L10n.Orders.Detail.orderClassBracket(locale: locale)
        case "oco":
            return L10n.Orders.Detail.orderClassOCO(locale: locale)
        case "oto":
            return L10n.Orders.Detail.orderClassOTO(locale: locale)
        case "mleg":
            return L10n.Orders.Detail.orderClassMultiLeg(locale: locale)
        default:
            return apiValueIfPresent(cleaned)
        }
    }

    static func statusText(_ status: String?, locale: Locale) -> String {
        switch status?.lowercased() {
        case "filled":
            L10n.Orders.Detail.statusFilled(locale: locale)
        case "partially_filled":
            L10n.Orders.Detail.statusPartiallyFilled(locale: locale)
        case "accepted", "new", "pending_new", "accepted_for_bidding", "calculated":
            L10n.Orders.Detail.statusAccepted(locale: locale)
        case "held":
            L10n.Orders.Detail.statusHeld(locale: locale)
        case "pending_cancel":
            L10n.Orders.Detail.statusPendingCancel(locale: locale)
        case "pending_replace":
            L10n.Orders.Detail.statusPendingReplace(locale: locale)
        case "replaced":
            L10n.Orders.Detail.statusReplaced(locale: locale)
        case "stopped":
            L10n.Orders.Detail.statusStopped(locale: locale)
        case "suspended":
            L10n.Orders.Detail.statusSuspended(locale: locale)
        case "canceled", "cancelled":
            L10n.Orders.Detail.statusCanceled(locale: locale)
        case "expired":
            L10n.Orders.Detail.statusExpired(locale: locale)
        case "failed", "rejected":
            L10n.Orders.Detail.statusFailed(locale: locale)
        default:
            apiValue(status)
        }
    }

    static func orderTypeText(_ type: String?, locale: Locale) -> String {
        switch type?.lowercased() {
        case "market":
            L10n.Orders.Detail.orderTypeMarket(locale: locale)
        case "limit":
            L10n.Orders.Detail.orderTypeLimit(locale: locale)
        case "stop":
            L10n.Orders.Detail.orderTypeStop(locale: locale)
        case "stop_limit":
            L10n.Orders.Detail.orderTypeStopLimit(locale: locale)
        case "trailing_stop":
            L10n.Orders.Detail.orderTypeTrailingStop(locale: locale)
        default:
            apiValue(type)
        }
    }

    static func timeInForceText(_ value: String?, locale: Locale) -> String {
        switch value?.lowercased() {
        case "day":
            L10n.Orders.Detail.timeInForceDay(locale: locale)
        case "gtc":
            L10n.Orders.Detail.timeInForceGTC(locale: locale)
        case "opg":
            L10n.Orders.Detail.timeInForceOPG(locale: locale)
        case "cls":
            L10n.Orders.Detail.timeInForceCLS(locale: locale)
        case "ioc":
            L10n.Orders.Detail.timeInForceIOC(locale: locale)
        case "fok":
            L10n.Orders.Detail.timeInForceFOK(locale: locale)
        default:
            apiValue(value)
        }
    }

    static func sessionText(extendedHours: Bool?, locale: Locale) -> String {
        guard let extendedHours else {
            return AppFormatter.placeholder
        }

        return extendedHours
            ? L10n.Orders.Detail.extendedSession(locale: locale)
            : L10n.Orders.Detail.regularSession(locale: locale)
    }

    static func dateTime(_ value: String?, locale: Locale) -> String {
        let lines = dateLines(value, locale: locale)
        guard lines.date != AppFormatter.placeholder else {
            return AppFormatter.placeholder
        }

        return [lines.date, lines.time].compactMap { $0 }.joined(separator: " ")
    }

    static func compactDateTimeIfPresent(_ value: String?, locale: Locale) -> String? {
        guard let date = AlpacaDateParser.date(value) else {
            return nil
        }

        return "\(fullDateFormatter.string(from: date)) \(compactTimeFormatter.string(from: date)) ET"
    }

    static func dateLines(_ value: String?, locale: Locale) -> (date: String, time: String?) {
        guard let date = AlpacaDateParser.date(value) else {
            return (AppFormatter.placeholder, nil)
        }

        return (
            fullDateFormatter.string(from: date),
            "\(timeFormatter.string(from: date)) \(L10n.Orders.Detail.timezoneET(locale: locale))"
        )
    }

    static func percentTextIfPresent(_ value: String?) -> String? {
        guard let decimal = NumberParser.decimal(from: value) else {
            return nil
        }

        return AppFormatter.percent(decimal / Decimal(100))
    }

    static func moneyIfPresent(_ value: String?) -> String? {
        guard NumberParser.decimal(from: value) != nil else {
            return nil
        }

        return AppFormatter.money(value)
    }

    static func priceIfPresent(
        _ value: String?,
        assetClass: String?,
        symbol: String?,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String? {
        guard let decimal = NumberParser.decimal(from: value) else {
            return nil
        }

        let category = PositionAssetCategory(symbol: symbol ?? "", assetClass: assetClass)
        return AppFormatter.price(decimal, category: category, precision: precision)
    }

    static func sideTint(_ side: String?) -> Color {
        side?.lowercased() == "buy" ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    static func statusTint(_ status: String?) -> Color {
        switch status?.lowercased() {
        case "filled":
            AppTheme.ColorToken.positive
        case "canceled", "rejected", "expired", "failed":
            AppTheme.ColorToken.negative
        case "accepted", "new", "pending_new", "partially_filled",
             "held", "pending_cancel", "pending_replace", "accepted_for_bidding", "calculated":
            AppTheme.ColorToken.warning
        default:
            .secondary
        }
    }

    static let easternTimeZone = TimeZone(identifier: "America/New_York") ?? .current

    private static let fullDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = easternTimeZone
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = easternTimeZone
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let compactTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = easternTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

private extension Error {
    var isOrderDetailCancellation: Bool {
        if self is CancellationError {
            return true
        }

        if let apiError = self as? APIClientError, apiError == .cancelled {
            return true
        }

        if let urlError = self as? URLError {
            return urlError.code == .cancelled
        }

        return false
    }
}

#Preview {
    NavigationStack {
        OrderDetailView(
            order: AlpacaOrder(
                id: "5d2fd07b-6706-4cc2-9f60-10ddd6547fe4",
                clientOrderID: "addea887-5ad4-46b2-ac91-5dd695420055",
                createdAt: "2026-06-13T18:39:59.991835877Z",
                updatedAt: "2026-06-13T18:39:59.993064397Z",
                submittedAt: "2026-06-13T18:39:59.991835877Z",
                filledAt: nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: "2d9e926c-e17c-47c3-ad8c-26c7a594e48f",
                symbol: "QQQ",
                assetClass: "us_equity",
                quantity: "1",
                filledQuantity: "0",
                filledAveragePrice: nil,
                notional: nil,
                orderClass: "",
                orderType: "market",
                side: "buy",
                type: "market",
                positionIntent: "buy_to_open",
                timeInForce: "day",
                limitPrice: nil,
                stopPrice: nil,
                status: "accepted",
                extendedHours: false,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: "2026-06-15T20:00:00Z"
            )
        )
        .environment(AppModel())
        .environment(AppToastCenter())
    }
}
