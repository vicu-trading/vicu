import SwiftUI
import UIKit

struct OrdersView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @State private var filterState = OrdersFilterCriteria()
    @State private var filterResult = OrdersFilterResult()
    @State private var filterPipeline = OrdersFilterPipeline()
    @State private var presentedSheet: OrdersSheet?
    @State private var pendingCancellationOrder: AlpacaOrder?
    @State private var actionOrderIDs = Set<String>()
    @State private var appliedRequestIDs = Set<UUID>()
    @State private var transientRequestCriteria: OrdersFilterCriteria?

    private let initialRequest: OrdersListRequest?

    init(initialRequest: OrdersListRequest? = nil) {
        self.initialRequest = initialRequest
        _filterState = State(initialValue: initialRequest?.criteria ?? OrdersFilterCriteria())
    }

    private var displayedOrders: [AlpacaOrder] {
        filterResult.orders
    }

    private var ordersFingerprint: String {
        app.portfolio.orders
            .map {
                "\($0.id)|\($0.summary)|\($0.filledQuantity ?? "")|\($0.filledAveragePrice ?? "")|\($0.limitPrice ?? "")|\($0.updatedAt ?? "")|\($0.createdAt ?? "")|\($0.submittedAt ?? "")|\($0.filledAt ?? "")|\($0.legs?.count ?? 0)"
            }
            .joined(separator: "\n")
    }

    var body: some View {
        if app.activeAccountContext == nil {
            BasicLayout(L10n.Orders.title, style: .list) {
                BrokerLockedPreview(message: L10n.Guest.ordersMessage) {
                    OrdersLockedSkeleton()
                }
            }
        } else {
            ordersBody
        }
    }

    private var ordersBody: some View {
        BasicLayout(L10n.Orders.title, style: .scroll(spacing: 14)) {
            content
        }
        .environment(\.closingCombinationIDs, app.portfolio.closingCombinationIDs)
        .environment(\.positionIntents, app.portfolio.positionIntents)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker(L10n.Orders.filterSide(locale: locale), selection: $filterState.side) {
                        ForEach(OrderSideFilter.allCases) { side in
                            Text(side.title(locale: locale)).tag(side)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(sideToolbarTint)
                }
                .accessibilityLabel(L10n.Orders.filterSide(locale: locale))

                OrdersFilterButton(criteria: filterState) {
                    presentedSheet = .filters
                }
            }
        }
        .vicuRefreshable {
            await app.refresh()
        }
        .sheet(item: $presentedSheet, onDismiss: handleSheetDismissed) { sheet in
            switch sheet {
            case .filters:
                OrdersFilterSheet(
                    criteria: $filterState,
                    orders: app.portfolio.orders,
                    availableSymbols: filterResult.availableSymbols
                )
            case .replacePrice(let draft):
                OrderModificationSheet(draft: draft)
            case .cancelOrder(let draft):
                OrderCancellationConfirmationSheet(draft: draft) {
                    await cancel(draft.order)
                }
            }
        }
        .task {
            bindFilterPipelineIfNeeded()
            applyOrdersListRequest(initialRequest)
            applyOrdersListRequest(app.pendingOrdersListRequest, consumesAppRequest: true)
        }
        .task(id: app.pendingCancellationOrderID) {
            await presentPendingCancellationIfNeeded()
        }
        .onChange(of: filterState) { _, newValue in
            reconcileTransientFilterTracking(with: newValue)
            filterPipeline.accept(newValue)
        }
        .onChange(of: ordersFingerprint) { _, _ in
            filterPipeline.acceptOrders(app.portfolio.orders)
        }
        .onChange(of: app.pendingOrdersListRequest) { _, request in
            applyOrdersListRequest(request, consumesAppRequest: true)
        }
        .onChange(of: app.selectedTab) { _, selectedTab in
            guard selectedTab != .orders else {
                return
            }

            clearTransientFilterIfNeeded()
        }
    }

    @ViewBuilder
    private var content: some View {
        if app.portfolio.orders.isEmpty, !app.portfolio.hasLoadedOrders {
            if app.portfolio.isRefreshing || app.credentialsStatus.isTesting {
                OrdersLockedSkeleton()
            } else {
                PortfolioLoadFailureView(style: .page)
            }
        } else if app.portfolio.orders.isEmpty {
            emptyState(systemImage: AppIcon.More.orders)
        } else {
            OrdersQuickStatusControl(
                selection: $filterState.status,
                locale: locale
            )

            if hasExtraActiveFilters {
                OrdersActiveFiltersStrip(
                    criteria: $filterState,
                    locale: locale
                )
            }

            if displayedOrders.isEmpty {
                AppEmptyStateView(
                    title: filterState.isDefault ? L10n.Orders.emptyTitle : L10n.Orders.filteredEmptyTitle,
                    message: filterState.isDefault ? L10n.Orders.emptyDescription : L10n.Orders.filteredEmptyDescription,
                    systemImage: "line.3.horizontal.decrease.circle",
                    style: .page
                ) {
                    if !filterState.isDefault {
                        Button {
                            withAnimation(.snappy) {
                                filterState = OrdersFilterCriteria()
                            }
                        } label: {
                            AppEmptyStateActionButton(
                                LocalizedStringKey(L10n.Orders.filterReset(locale: locale)),
                                systemImage: "arrow.counterclockwise"
                            )
                        }
                    }
                }
                .padding(.top, 20)
            } else {
                OrderActionList(
                    orders: displayedOrders,
                    onCancelRequested: { order in
                        presentCancellationSheet(for: order)
                    },
                    onReplacePrice: { order, field in
                        presentedSheet = .replacePrice(OrderModificationDraft(order: order, field: field))
                    }
                )
            }
        }
    }

    private var hasExtraActiveFilters: Bool {
        filterState.side != .all
            || filterState.timeRange != .lastWeek
            || !filterState.symbols.isEmpty
            || filterState.status == .other
    }

    private var sideToolbarTint: Color {
        switch filterState.side {
        case .all:
            .primary
        case .buy:
            AppTheme.ColorToken.positive
        case .sell:
            AppTheme.ColorToken.negative
        }
    }

    @discardableResult
    private func cancel(_ order: AlpacaOrder) async -> Bool {
        guard !actionOrderIDs.contains(order.id) else {
            pendingCancellationOrder = nil
            return false
        }

        pendingCancellationOrder = nil
        actionOrderIDs.insert(order.id)
        defer { actionOrderIDs.remove(order.id) }

        do {
            try await app.cancelOrder(order)
            let symbol = OrderOptionStrategy.underlyingSymbol(of: order)
                ?? (order.symbol.isEmpty ? AppFormatter.placeholder : order.symbol)
            toastCenter.show(L10n.Orders.cancelRequestedToast(symbol: symbol, locale: locale))
            return true
        } catch {
            toastCenter.showError(error, locale: locale)
            return false
        }
    }

    private func presentCancellationSheet(for order: AlpacaOrder) {
        pendingCancellationOrder = order
        presentedSheet = .cancelOrder(OrderCancellationDraft(order: order))
    }

    private func handleSheetDismissed() {
        pendingCancellationOrder = nil
    }

    private func presentPendingCancellationIfNeeded() async {
        guard let orderID = app.pendingCancellationOrderID else {
            return
        }

        if let order = app.portfolio.orders.first(where: { $0.id == orderID }) {
            app.pendingCancellationOrderID = nil
            presentCancellationSheet(for: order)
            return
        }

        await app.refresh()

        guard app.pendingCancellationOrderID == orderID else {
            return
        }

        if let order = app.portfolio.orders.first(where: { $0.id == orderID }) {
            app.pendingCancellationOrderID = nil
            presentCancellationSheet(for: order)
        } else {
            app.pendingCancellationOrderID = nil
        }
    }

    private func emptyState(systemImage: String) -> some View {
        AppEmptyStateView(
            title: L10n.Orders.emptyTitle,
            message: L10n.Orders.emptyDescription,
            systemImage: systemImage,
            style: .page
        )
    }

    private func bindFilterPipelineIfNeeded() {
        filterPipeline.bind { result in
            filterResult = result
        }
        filterPipeline.acceptOrders(app.portfolio.orders)
        filterPipeline.accept(filterState)
    }

    private func applyOrdersListRequest(
        _ request: OrdersListRequest?,
        consumesAppRequest: Bool = false
    ) {
        guard let request, !appliedRequestIDs.contains(request.id) else {
            return
        }

        appliedRequestIDs.insert(request.id)
        transientRequestCriteria = request.criteria.normalized()
        filterState = request.criteria
        filterPipeline.accept(request.criteria)

        if consumesAppRequest {
            app.consumeOrdersListRequest(request)
        }
    }

    private func reconcileTransientFilterTracking(with criteria: OrdersFilterCriteria) {
        guard let transientRequestCriteria else {
            return
        }

        if criteria.normalized() != transientRequestCriteria {
            self.transientRequestCriteria = nil
        }
    }

    private func clearTransientFilterIfNeeded() {
        guard let transientRequestCriteria else {
            return
        }

        self.transientRequestCriteria = nil
        guard filterState.normalized() == transientRequestCriteria else {
            return
        }

        let defaultCriteria = OrdersFilterCriteria()
        filterState = defaultCriteria
        filterPipeline.accept(defaultCriteria)
    }
}

private enum OrdersSheet: Identifiable {
    case filters
    case replacePrice(OrderModificationDraft)
    case cancelOrder(OrderCancellationDraft)

    var id: String {
        switch self {
        case .filters:
            "filters"
        case .replacePrice(let draft):
            draft.id
        case .cancelOrder(let draft):
            draft.id
        }
    }
}

struct OrderCancellationDraft: Identifiable {
    let order: AlpacaOrder

    var id: String { "cancel-\(order.id)" }
}

struct OrderCancellationConfirmationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let draft: OrderCancellationDraft
    let onConfirm: () async -> Bool

    @Environment(\.closingCombinationIDs) private var closingCombinationIDs
    @State private var isSubmitting = false
    private let resolvedStrategy: OrderOptionStrategy?

    init(draft: OrderCancellationDraft, onConfirm: @escaping () async -> Bool) {
        self.draft = draft
        self.onConfirm = onConfirm
        self.resolvedStrategy = OrderOptionStrategy.resolve(draft.order)
    }

    private var strategy: OrderOptionStrategy? {
        resolvedStrategy?.closing(closingCombinationIDs.contains(draft.order.id))
    }

    private var order: AlpacaOrder { draft.order }

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Orders.cancelSheetTitle(locale: locale),
            isSubmitting: isSubmitting,
            minHeight: 380,
            maxHeight: 660,
            fallbackHeight: 290 + CGFloat(detailItems.count) * 46,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 0) {
                OrderCancellationHeroHeader(order: order, strategy: strategy)
                    .padding(.top, 6)
                    .padding(.bottom, 22)

                AppSheetInfoCard(items: detailItems)

                AppSheetActionButton(
                    title: L10n.Orders.cancelOrder(locale: locale),
                    submittingTitle: L10n.Orders.cancelHoldSubmitting(locale: locale),
                    tint: AppTheme.ColorToken.negative,
                    isSubmitting: isSubmitting
                ) {
                    await submit()
                }
                .padding(.top, 20)
                .padding(.bottom, 4)
            }
        }
    }

    private var detailItems: [AppSheetInfoItem] {
        var items: [AppSheetInfoItem] = []

        if let strategy {
            if let limitPrice = strategy.limitNetPrice.map({ OrderStrategyDisplay.netPriceText($0, locale: locale) }) {
                items.append(AppSheetInfoItem(
                    title: L10n.Orders.Detail.limitPrice,
                    value: OrderStrategyDisplay.unitPriceText(limitPrice, strategy: strategy, locale: locale)
                ))
            }
        } else if let limitPrice = OrderDisplay.priceIfPresent(
            order.limitPrice,
            assetClass: order.assetClass,
            symbol: order.symbol
        ) {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.limitPrice,
                value: limitPrice
            ))
        }

        if let stopPrice = OrderDisplay.priceIfPresent(
            order.stopPrice,
            assetClass: order.assetClass,
            symbol: order.symbol
        ) {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.stopPrice,
                value: stopPrice
            ))
        }

        if let strategy, let filled = strategy.filledCombinations {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.filledQuantity,
                value: OrderStrategyDisplay.unitCountText(filled, locale: locale)
            ))
        } else if let filled = NumberParser.decimal(from: order.filledQuantity), filled > 0 {
            let category = PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.filledQuantity,
                value: AppFormatter.quantity(order.filledQuantity, category: category)
            ))
        }

        if OrderDisplay.clean(order.timeInForce) != nil {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.timeInForce,
                value: OrderDisplay.timeInForceText(order.timeInForce, locale: locale)
            ))
        }

        if order.extendedHours == true {
            items.append(AppSheetInfoItem(
                title: L10n.Orders.Detail.extendedHours,
                value: OrderDisplay.sessionText(extendedHours: true, locale: locale)
            ))
        }

        items.append(AppSheetInfoItem(
            title: L10n.Orders.Detail.createdAt,
            value: OrderDisplay.dateTime(order.createdAt, locale: locale)
        ))

        return items
    }

    private func submit() async {
        guard !isSubmitting else {
            return
        }

        AppFeedback.play(.confirm)
        isSubmitting = true
        let succeeded = await onConfirm()
        isSubmitting = false

        if succeeded {
            dismiss()
        }
    }
}

private struct OrderCancellationHeroHeader: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder
    let strategy: OrderOptionStrategy?
    @Environment(\.positionIntents) private var positionIntents

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            HStack(spacing: 6) {
                AppSheetBadgePill(
                    title: sideOrderBadgeText,
                    tint: strategy == nil ? OrderDisplay.sideTint(order.side) : .primary
                )

                AppSheetBadgePill(
                    title: OrderDisplay.statusText(order.status, locale: locale),
                    tint: OrderDisplay.statusTint(order.status),
                    horizontalPadding: 10,
                    backgroundOpacity: 0.14
                )
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }

            Text(heroPrimaryText)
                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.58)
                .padding(.top, 14)

            if let heroSubtitleText {
                Text(heroSubtitleText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var sideOrderBadgeText: String {
        let type = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        if let strategy {
            return "\(OrderStrategyDisplay.name(strategy, locale: locale)) · \(type)"
        }
        let side = OrderDisplay.sideText(of: order, intent: positionIntents[order.id], locale: locale)
        return "\(side) · \(type)"
    }

    private var hasNotional: Bool {
        NumberParser.decimal(from: order.notional) != nil
    }

    private var hasQuantity: Bool {
        NumberParser.decimal(from: order.quantity) != nil
    }

    private var heroPrimaryText: String {
        if let strategy {
            return [strategy.underlying, OrderStrategyDisplay.combinationsText(strategy, locale: locale)]
                .compactMap { $0 }
                .joined(separator: " ")
        }
        if hasNotional {
            return AppFormatter.money(order.notional)
        }
        if hasQuantity, order.symbol.count <= 10 {
            let category = PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
            return "\(AppFormatter.quantity(order.quantity, category: category)) \(order.symbol)"
        }
        return order.symbol
    }

    private var heroSubtitleText: String? {
        if let strategy {
            return OrderStrategyDisplay.contractSummary(strategy)
        }
        if hasNotional {
            return order.symbol
        }
        if hasQuantity, order.symbol.count > 10 {
            let category = PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
            return "\(L10n.Orders.quantityPrefix(locale: locale)) \(AppFormatter.quantity(order.quantity, category: category))"
        }
        return nil
    }
}

private struct OrdersQuickStatusControl: View {
    @Binding var selection: OrderStatusFilter
    let locale: Locale

    private let primaryStatuses: [OrderStatusFilter] = [.all, .open, .filled, .canceled]

    var body: some View {
        Picker(L10n.Orders.filterStatus(locale: locale), selection: $selection.withFeedback(.selection)) {
            ForEach(primaryStatuses) { status in
                Text(status.title(locale: locale))
                    .tag(status)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
    }
}

private struct OrdersActiveFiltersStrip: View {
    @Binding var criteria: OrdersFilterCriteria
    let locale: Locale

    private var sortedSymbols: [String] {
        criteria.symbols.sorted()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if criteria.status == .other {
                    removablePill(criteria.status.title(locale: locale)) {
                        withAnimation(.snappy) {
                            criteria.status = .all
                        }
                    }
                }

                if criteria.side != .all {
                    removablePill(criteria.side.title(locale: locale)) {
                        withAnimation(.snappy) {
                            criteria.side = .all
                        }
                    }
                }

                if criteria.timeRange != .lastWeek {
                    removablePill(criteria.timeRange.title(locale: locale)) {
                        withAnimation(.snappy) {
                            criteria.timeRange = .lastWeek
                        }
                    }
                }

                ForEach(sortedSymbols, id: \.self) { symbol in
                    removablePill(symbol) {
                        withAnimation(.snappy) {
                            _ = criteria.symbols.remove(symbol)
                        }
                    }
                }

                Button {
                    withAnimation(.snappy) {
                        criteria = OrdersFilterCriteria()
                    }
                } label: {
                    Text(L10n.Orders.filterReset(locale: locale))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func removablePill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct OrderActionList: View {
    let orders: [AlpacaOrder]
    let onCancelRequested: (AlpacaOrder) -> Void
    let onReplacePrice: (AlpacaOrder, AlpacaOrderPriceField) -> Void
    @Environment(\.closingCombinationIDs) private var closingCombinationIDs
    @Environment(\.positionIntents) private var positionIntents
    @State private var selectedOrder: SelectedActionOrder?

    private var hasActionableRow: Bool {
        orders.contains { $0.hasRowActions }
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            let lastID = orders.last?.id
            let reservesActionSlot = hasActionableRow

            ForEach(orders) { order in
                OrderListRow(
                    order: order,
                    siblingOrders: orders,
                    reservesActionSlot: reservesActionSlot,
                    isClosingCombination: closingCombinationIDs.contains(order.id),
                    positionIntent: positionIntents[order.id],
                    onSelect: {
                        selectedOrder = SelectedActionOrder(order: order)
                    },
                    onCancelRequested: {
                        onCancelRequested(order)
                    },
                    onReplacePrice: { field in
                        onReplacePrice(order, field)
                    }
                )

                if order.id != lastID {
                    AppSheetDivider()
                        .padding(.leading, 66)
                }
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .navigationDestination(item: $selectedOrder) { selectedOrder in
            OrderDetailView(order: selectedOrder.order)
        }
    }
}

private struct OrderListRow: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder
    let siblingOrders: [AlpacaOrder]
    let reservesActionSlot: Bool
    let isClosingCombination: Bool
    let positionIntent: OrderPositionIntent?
    let onSelect: () -> Void
    let onCancelRequested: () -> Void
    let onReplacePrice: (AlpacaOrderPriceField) -> Void
    private let resolvedStrategy: OrderOptionStrategy?

    init(
        order: AlpacaOrder,
        siblingOrders: [AlpacaOrder],
        reservesActionSlot: Bool,
        isClosingCombination: Bool,
        positionIntent: OrderPositionIntent?,
        onSelect: @escaping () -> Void,
        onCancelRequested: @escaping () -> Void,
        onReplacePrice: @escaping (AlpacaOrderPriceField) -> Void
    ) {
        self.order = order
        self.siblingOrders = siblingOrders
        self.reservesActionSlot = reservesActionSlot
        self.isClosingCombination = isClosingCombination
        self.positionIntent = positionIntent
        self.onSelect = onSelect
        self.onCancelRequested = onCancelRequested
        self.onReplacePrice = onReplacePrice
        self.resolvedStrategy = OrderOptionStrategy.resolve(order)
    }

    private var strategy: OrderOptionStrategy? {
        resolvedStrategy?.closing(isClosingCombination)
    }

    private var isOpenOrder: Bool {
        OrderStatusFilter.open.matches(order)
    }

    private var isInactiveOrder: Bool {
        OrderStatusFilter.canceled.matches(order) || order.isReplaced
    }

    private var sideTint: Color {
        OrderDisplay.sideTint(order.side)
    }

    private var sessionKind: OrderSessionKind? {
        OrderSessionKind.resolve(for: order)
    }

    private var bracketRole: OrderBracketRole? {
        OrderBracketRole.resolve(for: order, in: siblingOrders)
    }

    private var optionUnderlying: String? {
        if let strategy {
            return OCCOptionSymbol.baseUnderlying(from: strategy.underlying)
        }
        if order.assetClass?.lowercased() == "us_option" || order.symbol.count > 10 {
            let descriptor = OptionContractDescriptor(symbol: order.symbol)
            if !descriptor.underlyingSymbol.isEmpty {
                return OCCOptionSymbol.baseUnderlying(from: descriptor.underlyingSymbol)
            }
        }
        return nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onSelect) {
                HStack(alignment: .center, spacing: 10) {
                    rowSummary

                    if !order.hasRowActions {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: reservesActionSlot ? 44 : nil, alignment: .center)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(AppSheetPressButtonStyle())

            if order.hasRowActions {
                OrderRowActionMenu(
                    order: order,
                    onCancelRequested: { _ in onCancelRequested() },
                    onReplacePrice: { _, field in onReplacePrice(field) }
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var rowSummary: some View {
        HStack(alignment: .center, spacing: 12) {
            SymbolLogoView(
                symbol: optionUnderlying ?? order.symbol,
                size: 38,
                assetClass: optionUnderlying != nil ? nil : order.assetClass,
                assetCategory: optionUnderlying != nil ? .stock : PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(strategy?.underlying ?? order.symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                        .layoutPriority(1)

                    if let strategy {
                        Text(OrderStrategyDisplay.name(strategy, locale: locale))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .truncationMode(.tail)
                    } else {
                        Text(OrderDisplay.sideText(of: order, intent: positionIntent, locale: locale))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(sideTint)
                            .lineLimit(1)
                    }

                    if let bracketRole {
                        OrderBracketRoleBadgeView(role: bracketRole, locale: locale)
                    }

                    if let sessionKind {
                        OrderSessionBadgeView(session: sessionKind, locale: locale)
                    }

                    Spacer(minLength: 6)

                    Text(primaryValueText)
                        .font(.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isInactiveOrder ? .secondary : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .layoutPriority(1)
                }

                ViewThatFits(in: .horizontal) {
                    secondaryLine(statusAndTimeText, truncatesDetail: false)
                    secondaryLine(statusAndDateText, truncatesDetail: false)
                    secondaryLine(statusAndDateText, truncatesDetail: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var primaryValueText: String {
        if let strategy, let combinations = OrderStrategyDisplay.combinationsText(strategy, locale: locale) {
            return combinations
        }

        let assetClass = order.assetClass ?? "us_equity"
        let category = PositionAssetCategory(symbol: order.symbol, assetClass: assetClass)

        if let qty = NumberParser.decimal(from: order.quantity), qty > 0 {
            if let filled = NumberParser.decimal(from: order.filledQuantity),
               filled > 0,
               filled < qty,
               let compactFilled = OrderQuantityFormatter.compactNumeric(order.filledQuantity, category: category) {
                let totalWithUnit = PositionDisplay.quantityText(
                    order.quantity,
                    assetClass: assetClass,
                    symbol: order.symbol,
                    locale: locale
                )
                return "\(compactFilled)/\(totalWithUnit)"
            }

            return PositionDisplay.quantityText(
                order.quantity,
                assetClass: assetClass,
                symbol: order.symbol,
                locale: locale
            )
        }

        if let filled = NumberParser.decimal(from: order.filledQuantity),
           filled > 0 {
            return PositionDisplay.quantityText(
                order.filledQuantity,
                assetClass: assetClass,
                symbol: order.symbol,
                locale: locale
            )
        }

        if let notional = NumberParser.decimal(from: order.notional), notional > 0 {
            return AppFormatter.money(notional)
        }

        return AppFormatter.placeholder
    }

    private var secondaryDetailText: String {
        let typeText = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        let priceText = OrderDisplay.priceIfPresent(order.filledAveragePrice, assetClass: order.assetClass, symbol: order.symbol)
            ?? OrderDisplay.priceIfPresent(order.limitPrice, assetClass: order.assetClass, symbol: order.symbol)
            ?? OrderDisplay.priceIfPresent(order.stopPrice, assetClass: order.assetClass, symbol: order.symbol)

        if let priceText {
            return "\(typeText) · \(priceText)"
        }
        return typeText
    }

    private func secondaryLine(_ statusText: String, truncatesDetail: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if let strategy {
                let typeText = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
                let tail = OrderStrategyDisplay.netPriceWithDirectionText(strategy, locale: locale) ?? typeText
                HStack(spacing: 4) {
                    Text(OrderStrategyDisplay.contractSummary(strategy))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: !truncatesDetail, vertical: false)

                    Text("· \(tail)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            } else {
                Text(secondaryDetailText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: !truncatesDetail, vertical: false)
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                if isOpenOrder {
                    Circle()
                        .fill(AppTheme.ColorToken.warning)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }

                Text(statusText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(isOpenOrder ? Color.primary.opacity(0.78) : Color.secondary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
    }

    private var statusAndTimeText: String {
        statusText(time: orderTimeText(includesTimeOfDay: true))
    }

    private var statusAndDateText: String {
        statusText(time: orderTimeText(includesTimeOfDay: false))
    }

    private func statusText(time: String?) -> String {
        let status = OrderDisplay.statusText(order.status, locale: locale)
        guard let time else {
            return status
        }
        return "\(status) · \(time)"
    }

    private func orderTimeText(includesTimeOfDay: Bool) -> String? {
        guard let date = AlpacaDateParser.date(order.filledAt ?? order.submittedAt ?? order.createdAt) else {
            return nil
        }

        if Self.easternCalendar.isDateInToday(date) {
            return Self.todayTimeFormatter.string(from: date)
        }

        return includesTimeOfDay
            ? Self.monthDayTimeFormatter.string(from: date)
            : Self.monthDayFormatter.string(from: date)
    }

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = easternCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = OrderDisplay.easternTimeZone
        formatter.dateFormat = "MM/dd"
        return formatter
    }()

    private static let easternCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = OrderDisplay.easternTimeZone
        return calendar
    }()

    private static let todayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = easternCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = OrderDisplay.easternTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = easternCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = OrderDisplay.easternTimeZone
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()
}

private struct OrderRowActionMenu: View {
    @Environment(\.locale) private var locale

    let order: AlpacaOrder
    let onCancelRequested: (AlpacaOrder) -> Void
    let onReplacePrice: (AlpacaOrder, AlpacaOrderPriceField) -> Void

    private var canReplacePrice: Bool {
        order.supportsPriceReplacement && order.editablePriceField != nil
    }

    var body: some View {
        Menu {
            if order.supportsPriceReplacement, let field = order.editablePriceField {
                Button {
                    onReplacePrice(order, field)
                } label: {
                    Label(L10n.Orders.replacePrice(locale: locale), systemImage: "pencil")
                }
            }

            if order.supportsCancellation {
                if canReplacePrice {
                    Divider()
                }

                Button(role: .destructive) {
                    onCancelRequested(order)
                } label: {
                    Label(L10n.Orders.cancelOrder(locale: locale), systemImage: "xmark.circle")
                }
            }
        } label: {
            OrderRowActionMenuLabel(isEnabled: true)
        }
        .accessibilityLabel(L10n.Orders.actionMenu(locale: locale))
    }
}

private struct OrderRowActionMenuLabel: View {
    let isEnabled: Bool

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isEnabled ? Color.secondary : Color(.tertiaryLabel))
            .frame(width: 32, height: 32)
            .background(Color(.tertiarySystemFill).opacity(isEnabled ? 0.9 : 0.45), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

private struct SelectedActionOrder: Identifiable, Hashable {
    let order: AlpacaOrder

    var id: String { order.id }

    static func == (lhs: SelectedActionOrder, rhs: SelectedActionOrder) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

private extension AlpacaOrder {
    var hasRowActions: Bool {
        supportsCancellation || supportsPriceReplacement
    }
}

private struct OrdersFilterButton: View {
    @Environment(\.locale) private var locale

    let criteria: OrdersFilterCriteria
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: criteria.activeFilterCount > 0
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle")

                if criteria.activeFilterCount > 0 {
                    Text("\(criteria.activeFilterCount)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                }
            }
        }
        .accessibilityLabel(L10n.Orders.filterTitle(locale: locale))
        .accessibilityValue(L10n.Orders.filterActiveCount(criteria.activeFilterCount, locale: locale))
    }
}

#Preview {
    NavigationStack {
        OrdersView()
            .environment(AppModel())
    }
}
