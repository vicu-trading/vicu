import SwiftUI

struct OrderModificationQuote: Equatable, Sendable {
    let bid: Decimal?
    let ask: Decimal?
    let mid: Decimal?
    let referencePrice: Decimal?

    static func from(stockSnapshot: AlpacaResolvedStockSnapshot?) -> OrderModificationQuote {
        let snapshot = stockSnapshot?.snapshot
        let bid = positiveDecimal(snapshot?.latestQuote?.bidPrice)
        let ask = positiveDecimal(snapshot?.latestQuote?.askPrice)
        let reference = [
            positiveDecimal(snapshot?.latestTrade?.price),
            positiveDecimal(snapshot?.minuteBar?.close),
            positiveDecimal(snapshot?.dailyBar?.close),
            positiveDecimal(snapshot?.previousDailyBar?.close)
        ].compactMap { $0 }.first

        let mid: Decimal?
        if let bid, let ask, bid <= ask {
            mid = (bid + ask) / 2
        } else {
            mid = reference
        }

        return OrderModificationQuote(
            bid: bid,
            ask: ask,
            mid: mid,
            referencePrice: reference ?? mid
        )
    }

    static func from(optionSnapshot: AlpacaOptionSnapshot?) -> OrderModificationQuote {
        let bid = positiveDecimal(optionSnapshot?.latestQuote?.bidPrice)
        let ask = positiveDecimal(optionSnapshot?.latestQuote?.askPrice)
        let mid: Decimal?
        if let bid, let ask, bid <= ask {
            mid = (bid + ask) / 2
        } else {
            mid = positiveDecimal(optionSnapshot?.latestQuote?.midpoint)
        }
        let reference = mid ?? positiveDecimal(optionSnapshot?.latestTrade?.price)

        return OrderModificationQuote(
            bid: bid,
            ask: ask,
            mid: mid ?? reference,
            referencePrice: reference
        )
    }

    func price(for selection: OrderPriceBookSelection) -> Decimal? {
        switch selection {
        case .bid:
            bid
        case .mid:
            mid ?? referencePrice
        case .ask:
            ask
        }
    }

    private static func positiveDecimal(_ value: Double?) -> Decimal? {
        guard let value, value.isFinite, value > 0 else {
            return nil
        }
        return Decimal(string: String(value)) ?? Decimal(value)
    }
}

struct OrderModificationDraft: Identifiable, Sendable {
    let order: AlpacaOrder
    let field: AlpacaOrderPriceField
    var allowsTimeInForceChange = true
    var allowsFractionalQuantity = true
    var restrictClosingQuantity = false
    var accountScope: String? = nil

    var id: String { "\(order.id)-\(field.rawValue)" }

    var isOption: Bool {
        order.assetClass?.lowercased() == "us_option" || order.symbol.count > 10
    }

    var isCrypto: Bool {
        order.assetClass?.lowercased() == "crypto" || order.symbol.contains("/")
    }

    var pricePrecision: OrderPricePrecision {
        if isOption { return .option }
        if isCrypto { return .crypto }
        return .equity
    }

    var isMultiLegOrder: Bool {
        let orderClass = order.orderClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return ["bracket", "oco", "oto", "mleg"].contains(orderClass)
    }

    var isTrailingPercent: Bool {
        guard field == .trail else { return false }
        let hasTrailPrice = !(order.trailPrice?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasTrailPercent = !(order.trailPercent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return !hasTrailPrice && hasTrailPercent
    }

    var showsBookChips: Bool {
        field != .trail
    }

    var initialPriceText: String {
        guard let raw = field.currentValue(in: order) else {
            return ""
        }
        guard !isTrailingPercent, let decimal = NumberParser.decimal(from: raw) else {
            return NumberText.trimTrailingZeros(raw)
        }
        return pricePrecision.apiPriceText(decimal)
    }

    var initialQuantityText: String {
        guard let raw = order.quantity,
              let decimal = NumberParser.decimal(from: raw) else {
            return NumberText.trimTrailingZeros(order.quantity ?? "")
        }
        let scale = isCrypto
            ? BrokerPrecision.cryptoQuantityDecimals
            : (isOption ? 0 : AppPrecision.current.shareQuantityDecimals)
        let truncated = AppPrecision.truncate(decimal, scale: scale)
        if decimal > 0 && truncated == 0 {
            return AppPrecision.plainDecimalString(decimal, scale: BrokerPrecision.maxShareQuantityDecimals)
        }
        return AppPrecision.plainDecimalString(truncated, scale: scale)
    }

    var filledQuantity: Decimal {
        guard let raw = NumberParser.decimal(from: order.filledQuantity), raw > 0 else {
            return 0
        }
        return raw
    }

    var supportsQuantityEditing: Bool {
        !initialQuantityText.isEmpty && !isMultiLegOrder
    }

    var maxQuantityIntegerDigits: Int {
        isCrypto ? 12 : TradeInputLimit.sharesMaxIntegerDigits
    }

    var initialTimeInForce: TimeInForce? {
        switch order.timeInForce?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "day":
            .day
        case "gtc":
            .gtc
        default:
            nil
        }
    }

    var supportsTimeInForceEditing: Bool {
        allowsTimeInForceChange && initialTimeInForce != nil && !isOption && !isCrypto && order.extendedHours != true
    }

    func maxQuantityFractionDigits(
        allowsFractionalShares: Bool,
        timeInForce: TimeInForce?,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Int {
        if isOption {
            return 0
        }
        if isCrypto {
            return BrokerPrecision.cryptoQuantityDecimals
        }
        if order.extendedHours == true
            || timeInForce == .gtc
            || isMultiLegOrder
            || !allowsFractionalQuantity {
            return 0
        }
        if allowsFractionalShares || (NumberParser.decimal(from: initialQuantityText)?.isFractional == true) {
            return max(0, precision.shareQuantityDecimals)
        }
        return 0
    }

    func hasChanges(
        priceText: String,
        quantityText: String,
        timeInForce: TimeInForce?
    ) -> Bool {
        let priceChanged = decimalChanged(from: initialPriceText, to: priceText)
        let quantityChanged = supportsQuantityEditing && decimalChanged(from: initialQuantityText, to: quantityText)
        let tifChanged = supportsTimeInForceEditing && timeInForce != nil && timeInForce != initialTimeInForce
        return priceChanged || quantityChanged || tifChanged
    }

    func validationError(
        priceText: String,
        quantityText: String,
        timeInForce: TimeInForce?,
        locale: Locale
    ) -> String? {
        let trimmedPrice = NumberText.trimTrailingZeros(priceText)
        guard let price = NumberParser.decimal(from: trimmedPrice), price > 0 else {
            return L10n.Orders.invalidPrice(locale: locale)
        }

        if supportsQuantityEditing {
            let trimmedQty = NumberText.trimTrailingZeros(quantityText)
            guard let qty = NumberParser.decimal(from: trimmedQty), qty > 0 else {
                return L10n.Orders.invalidQuantity(locale: locale)
            }
            if (isOption || !allowsFractionalQuantity) && qty.isFractional {
                return L10n.Orders.invalidQuantity(locale: locale)
            }
            let quantityChanged = decimalChanged(from: initialQuantityText, to: quantityText)
            if quantityChanged, restrictClosingQuantity, order.reportedPositionIntent?.isClosing == true,
               let original = NumberParser.decimal(from: order.quantity), qty > original {
                return L10n.string("orders.replace.close_quantity_increase", locale: locale)
            }
            if quantityChanged && filledQuantity > 0 && qty <= filledQuantity {
                let category = PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
                let filledText = AppFormatter.quantity(filledQuantity, category: category)
                return L10n.Orders.quantityBelowFilled(filledText, locale: locale)
            }
            if !isCrypto && timeInForce == .gtc && qty.isFractional {
                return L10n.Orders.gtcRequiresWholeShares(locale: locale)
            }
        }

        return nil
    }

    func makeReplaceRequest(
        priceText: String,
        quantityText: String,
        timeInForce: TimeInForce?
    ) -> AlpacaReplaceOrderRequest? {
        guard hasChanges(priceText: priceText, quantityText: quantityText, timeInForce: timeInForce),
              validationError(
                priceText: priceText,
                quantityText: quantityText,
                timeInForce: timeInForce,
                locale: Locale(identifier: "en_US_POSIX")
              ) == nil else {
            return nil
        }

        let updatedPrice = decimalChanged(from: initialPriceText, to: priceText)
            ? NumberText.trimTrailingZeros(priceText)
            : nil
        let updatedQty = supportsQuantityEditing && decimalChanged(from: initialQuantityText, to: quantityText)
            ? NumberText.trimTrailingZeros(quantityText)
            : nil
        let updatedTIF = supportsTimeInForceEditing && timeInForce != initialTimeInForce
            ? timeInForce
            : nil

        return AlpacaReplaceOrderRequest.modify(
            field: field,
            price: updatedPrice,
            quantity: updatedQty,
            timeInForce: updatedTIF
        )
    }

    private func decimalChanged(from initialText: String, to currentText: String) -> Bool {
        let trimmedInitial = NumberText.trimTrailingZeros(initialText)
        let trimmedCurrent = NumberText.trimTrailingZeros(currentText)
        if let lhs = NumberParser.decimal(from: trimmedInitial),
           let rhs = NumberParser.decimal(from: trimmedCurrent) {
            return lhs != rhs
        }
        return trimmedInitial != trimmedCurrent
    }
}

private enum OrderModificationFocusedField: Hashable {
    case price
    case quantity
}

struct OrderModificationSheet: View {
    @Environment(\.marketColors) private var market
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.positionIntents) private var positionIntents
    @Environment(\.locale) private var locale

    let draft: OrderModificationDraft
    var onReplaced: ((AlpacaOrder) -> Void)? = nil

    @State private var priceText: String
    @State private var quantityText: String
    @State private var selectedTimeInForce: TimeInForce?
    @State private var selectedBookChip: OrderPriceBookSelection?
    @State private var quote = OrderModificationQuote(bid: nil, ask: nil, mid: nil, referencePrice: nil)
    @State private var isSubmitting = false
    @State private var hasUserEdited = false
    @FocusState private var focusedField: OrderModificationFocusedField?

    init(draft: OrderModificationDraft, onReplaced: ((AlpacaOrder) -> Void)? = nil) {
        self.draft = draft
        self.onReplaced = onReplaced
        _priceText = State(initialValue: draft.initialPriceText)
        _quantityText = State(initialValue: draft.initialQuantityText)
        _selectedTimeInForce = State(initialValue: draft.initialTimeInForce)
    }

    private var order: AlpacaOrder { draft.order }

    private var sideTint: Color {
        OrderDisplay.sideTint(order.side)
    }

    private var accentTint: Color {
        OrderDisplay.sideTint(order.side)
    }

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Orders.replacePriceTitle,
            isSubmitting: isSubmitting,
            minHeight: 420,
            maxHeight: 680,
            fallbackHeight: 500,
            allowsLargeDetent: true
        ) {
            VStack(spacing: 14) {
                heroHeader
                    .padding(.top, 4)

                priceEditorSection

                if draft.supportsQuantityEditing || draft.supportsTimeInForceEditing {
                    parametersCard
                }

                validationErrorBanner

                submitButton
                    .padding(.top, 4)
                    .padding(.bottom, 4)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L10n.Trade.optionDone(locale: locale)) {
                    focusedField = nil
                }
                .font(.subheadline.weight(.semibold))
            }
        }
        .appFeedback(.selection, trigger: selectedTimeInForce)
        .task {
            await loadQuote()
        }
    }

    private var priceEditorSection: some View {
        let formatter: ((Decimal?) -> String)? = draft.isOption
            ? { OrderPriceFormatting.optionPrice($0) }
            : nil
        return OrderPriceEditorCard(
            title: draft.field.title(for: order, locale: locale),
            value: priceText,
            prefix: draft.isTrailingPercent ? nil : "$",
            suffix: draft.isTrailingPercent ? "%" : nil,
            accentTint: accentTint,
            focusedField: $focusedField,
            focusValue: OrderModificationFocusedField.price,
            deltaDisplay: priceDeltaDisplay,
            canStep: canStepPrice,
            showsBookChips: draft.showsBookChips,
            bidPrice: quote.bid,
            midPrice: quote.mid,
            askPrice: quote.ask,
            priceFormatter: formatter,
            selectedBookChip: $selectedBookChip,
            sanitize: { sanitizePriceInput($0) },
            onCommitText: { sanitized in
                hasUserEdited = true
                priceText = sanitized
            },
            onStep: { stepPrice($0) },
            onSelectBookChip: { selectBookPrice($0) }
        )
    }

    @ViewBuilder
    private var validationErrorBanner: some View {
        if hasUserEdited, let validationError {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                Text(validationError)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
            }
            .foregroundStyle(AppTheme.ColorToken.negative)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    private var submitButton: some View {
        AppSheetActionButton(
            title: L10n.Orders.savePrice(locale: locale),
            submittingTitle: L10n.Trade.simpleSubmitting(locale: locale),
            tint: AppTheme.ColorToken.actionPrimary,
            isEnabled: canSubmit,
            isSubmitting: isSubmitting
        ) {
            await submit()
        }
    }

    private var heroHeader: some View {
        VStack(alignment: .center, spacing: 6) {
            AppSheetBadgePill(
                title: sideOrderBadgeText,
                tint: sideTint
            )

            heroTitleView
                .padding(.top, 2)

            if !currentOrderSummaryText.isEmpty {
                Text(currentOrderSummaryText)
                    .font(.footnote.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var heroTitleView: some View {
        if draft.isOption {
            let descriptor = OptionContractDescriptor(symbol: order.symbol)
            if !descriptor.underlyingSymbol.isEmpty {
                VStack(spacing: 2) {
                    Text("\(descriptor.underlyingSymbol) \(descriptor.strikeText) \(descriptor.typeText(locale: locale))")
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    Text(descriptor.expirationText(locale: locale))
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                symbolTitleText
            }
        } else {
            symbolTitleText
        }
    }

    private var symbolTitleText: some View {
        Text(order.symbol)
            .font(.system(size: 32, weight: .bold, design: .rounded))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var parametersCard: some View {
        VStack(spacing: 0) {
            if draft.supportsQuantityEditing {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.Orders.Detail.quantity)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)

                        if draft.filledQuantity > 0, let filledText = order.filledQuantity {
                            Text(L10n.Orders.modifyFilledHint(NumberText.trimTrailingZeros(filledText), locale: locale))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        TradeSanitizedTextField(
                            "0",
                            value: quantityText,
                            sanitize: sanitizeQuantityInput
                        ) { sanitized in
                            hasUserEdited = true
                            quantityText = sanitized
                        }
                        .keyboardType(maxQuantityFractionDigits > 0 ? .decimalPad : .numberPad)
                        .focused($focusedField, equals: .quantity)
                        .multilineTextAlignment(.trailing)
                        .font(.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .tint(accentTint)
                        .frame(minWidth: 72, maxWidth: 130)

                        if let unit = quantityUnitText {
                            Text(unit)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Color(.tertiarySystemFill).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        if focusedField == .quantity {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(accentTint.opacity(0.55), lineWidth: 1.5)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            if draft.supportsQuantityEditing && draft.supportsTimeInForceEditing {
                AppSheetDivider()
                    .padding(.horizontal, 16)
            }

            if draft.supportsTimeInForceEditing {
                HStack(spacing: 12) {
                    Text(L10n.Trade.limitTimeInForce(locale: locale))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Picker(L10n.Trade.limitTimeInForce(locale: locale), selection: timeInForceBinding) {
                        Text(TimeInForce.day.title).tag(TimeInForce.day)
                        Text(TimeInForce.gtc.title).tag(TimeInForce.gtc)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 126)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private var timeInForceBinding: Binding<TimeInForce> {
        Binding(
            get: { selectedTimeInForce == .gtc ? .gtc : .day },
            set: { newValue in
                hasUserEdited = true
                selectedTimeInForce = newValue
            }
        )
    }

    private var sideOrderBadgeText: String {
        let side = OrderDisplay.sideText(of: order, intent: positionIntents[order.id], locale: locale)
        let type = OrderDisplay.orderTypeText(order.type ?? order.orderType, locale: locale)
        return "\(side) · \(type)"
    }

    private var currentOrderSummaryText: String {
        var parts: [String] = []
        if let rawPrice = draft.field.currentValue(in: order) {
            if draft.isTrailingPercent, let percent = OrderDisplay.percentTextIfPresent(rawPrice) {
                parts.append(percent)
            } else {
                let category = PositionAssetCategory(symbol: order.symbol, assetClass: order.assetClass)
                parts.append(AppFormatter.price(rawPrice, category: category))
            }
        }
        if draft.supportsQuantityEditing {
            let qtyText = PositionDisplay.quantityText(
                order.quantity,
                assetClass: order.assetClass,
                symbol: order.symbol,
                locale: locale
            )
            if qtyText != AppFormatter.placeholder {
                parts.append(qtyText)
            }
        }
        if let tif = draft.initialTimeInForce {
            parts.append(tif.title)
        }
        return parts.joined(separator: " · ")
    }

    private var quantityUnitText: String? {
        PositionQuantityUnit(assetClass: order.assetClass, symbol: order.symbol)
            .text(for: quantityText.isEmpty ? order.quantity : quantityText, locale: locale)
    }

    private var maxQuantityFractionDigits: Int {
        draft.maxQuantityFractionDigits(
            allowsFractionalShares: app.allowsFractionalShares,
            timeInForce: selectedTimeInForce
        )
    }

    private var canStepPrice: Bool {
        !priceText.isEmpty || quote.mid != nil || quote.referencePrice != nil
    }

    private var priceDeltaDisplay: (text: String, tint: Color)? {
        guard draft.showsBookChips else { return nil }
        return OrderPriceStepping.deltaDisplay(
            market: market,
            priceText: priceText,
            referencePrice: quote.referencePrice,
            locale: locale
        )
    }

    private var validationError: String? {
        draft.validationError(
            priceText: priceText,
            quantityText: quantityText,
            timeInForce: selectedTimeInForce,
            locale: locale
        )
    }

    private var canSubmit: Bool {
        draft.hasChanges(
            priceText: priceText,
            quantityText: quantityText,
            timeInForce: selectedTimeInForce
        ) && validationError == nil
    }

    private func sanitizePriceInput(_ rawValue: String) -> String {
        if draft.isTrailingPercent {
            return TradeInputFormat.sanitize(rawValue, maxIntegerDigits: 2, maxFractionDigits: 2)
        }
        return draft.pricePrecision.sanitize(rawValue)
    }

    private func sanitizeQuantityInput(_ rawValue: String) -> String {
        TradeInputFormat.sanitize(
            rawValue,
            maxIntegerDigits: draft.maxQuantityIntegerDigits,
            maxFractionDigits: maxQuantityFractionDigits
        )
    }

    private func stepPrice(_ steps: Int) {
        hasUserEdited = true
        if draft.isTrailingPercent {
            let current = NumberParser.decimal(from: NumberText.trimTrailingZeros(priceText)) ?? 1
            let step = Decimal(string: "0.5")! * Decimal(steps)
            let next = min(Decimal(99), max(Decimal(string: "0.1")!, current + step))
            priceText = OrderPricePrecision.equity.apiPriceText(next)
            return
        }

        if let next = OrderPriceStepping.stepPrice(
            currentText: priceText,
            fallbackReference: quote.mid ?? quote.referencePrice,
            steps: steps,
            precision: draft.pricePrecision
        ) {
            priceText = next
        }
    }

    private func selectBookPrice(_ selection: OrderPriceBookSelection) {
        guard let target = quote.price(for: selection), target > 0 else {
            return
        }
        hasUserEdited = true
        priceText = draft.pricePrecision.apiPriceText(target)
    }

    private func loadQuote() async {
        guard draft.showsBookChips else { return }

        if draft.isOption {
            if let optionSnapshot = try? await app.fetchOptionSnapshot(symbol: order.symbol, forceReload: true) {
                quote = OrderModificationQuote.from(optionSnapshot: optionSnapshot)
            }
        } else if let stockSnapshot = try? await app.fetchTradeSnapshot(symbol: order.symbol) {
            quote = OrderModificationQuote.from(stockSnapshot: stockSnapshot)
        }
    }

    private func submit() async {
        guard !isSubmitting else { return }
        guard let scope = draft.accountScope, scope == app.activeAccountContext?.cacheScopeID else {
            dismiss()
            return
        }
        focusedField = nil

        guard let request = draft.makeReplaceRequest(
            priceText: priceText,
            quantityText: quantityText,
            timeInForce: selectedTimeInForce
        ) else {
            hasUserEdited = true
            AppFeedback.play(.warning)
            return
        }

        AppFeedback.play(.confirm)
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let replaced = try await app.replaceOrder(draft.order, request: request)
            guard scope == app.activeAccountContext?.cacheScopeID else { return }
            if replaced.rejectedAtSubmission {
                toastCenter.showErrorMessage(L10n.string("trade.submission.rejected", locale: locale))
            } else if replaced.normalizedStatus == "pending_replace" {
                toastCenter.show(L10n.string("orders.replace.pending", locale: locale), systemImage: "clock", tone: .warning)
            } else if replaced.confirmsReplacement(request) {
                toastCenter.show(L10n.Orders.priceReplacedToast(symbol: draft.order.symbol, locale: locale))
            } else {
                toastCenter.show(
                    L10n.format("orders.replace.unconfirmed", locale: locale, OrderDisplay.statusText(replaced.status, locale: locale)),
                    systemImage: "exclamationmark.triangle.fill",
                    tone: .warning
                )
            }
            onReplaced?(replaced)
            dismiss()
        } catch {
            guard scope == app.activeAccountContext?.cacheScopeID else { return }
            toastCenter.showError(error, locale: locale)
        }
    }
}
