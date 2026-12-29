import SwiftUI

enum OrderPriceBookSelection: String, Hashable, Sendable {
    case bid
    case mid
    case ask
}

enum OrderPricePrecision: Sendable {
    case equity
    case option
    case crypto

    func maxFractionDigits(
        for value: Decimal?,
        brokerPrecision: BrokerPrecision = AppPrecision.current
    ) -> Int {
        switch self {
        case .option:
            return brokerPrecision.optionPriceDecimals
        case .equity:
            guard let value, value > 0 else {
                return max(brokerPrecision.equityPriceDecimals, brokerPrecision.subDollarPriceDecimals)
            }
            return brokerPrecision.priceDecimals(for: value, category: .stock)
        case .crypto:
            if let value, value >= 1 { return 4 }
            return 9
        }
    }

    var maxIntegerDigits: Int {
        switch self {
        case .option:
            4
        case .equity:
            TradeInputLimit.priceMaxIntegerDigits
        case .crypto:
            7
        }
    }

    func minimumPrice(brokerPrecision: BrokerPrecision = AppPrecision.current) -> Decimal {
        switch self {
        case .option:
            return AppPrecision.step(forScale: brokerPrecision.optionPriceDecimals)
        case .equity:
            return AppPrecision.step(forScale: max(brokerPrecision.equityPriceDecimals, brokerPrecision.subDollarPriceDecimals))
        case .crypto:
            return Decimal(string: "0.000000001")!
        }
    }

    var minimumPrice: Decimal {
        minimumPrice(brokerPrecision: AppPrecision.current)
    }

    func tick(
        for base: Decimal,
        brokerPrecision: BrokerPrecision = AppPrecision.current
    ) -> Decimal {
        switch self {
        case .option:
            return AppPrecision.step(forScale: brokerPrecision.optionPriceDecimals)
        case .equity:
            let scale = base >= 1 ? brokerPrecision.equityPriceDecimals : brokerPrecision.subDollarPriceDecimals
            return AppPrecision.step(forScale: scale)
        case .crypto:
            var magnitude = Decimal(1)
            let minCrypto = minimumPrice(brokerPrecision: brokerPrecision)
            while magnitude > base, magnitude > minCrypto {
                magnitude /= 10
            }
            while magnitude * 10 <= base {
                magnitude *= 10
            }
            let tick = magnitude / 10_000
            let finest = AppPrecision.step(forScale: maxFractionDigits(for: base, brokerPrecision: brokerPrecision))
            return max(tick, finest)
        }
    }

    func sanitize(_ value: String) -> String {
        sanitize(value, brokerPrecision: AppPrecision.current)
    }

    func sanitize(
        _ value: String,
        brokerPrecision: BrokerPrecision
    ) -> String {
        let normalized = value.replacingOccurrences(of: ",", with: ".")
        return TradeInputFormat.sanitize(
            normalized,
            maxIntegerDigits: maxIntegerDigits,
            maxFractionDigits: maxFractionDigits(
                for: NumberParser.decimal(from: normalized),
                brokerPrecision: brokerPrecision
            )
        )
    }

    func apiPriceText(
        _ value: Decimal,
        brokerPrecision: BrokerPrecision = AppPrecision.current
    ) -> String {
        AppPrecision.plainDecimalString(
            value,
            scale: maxFractionDigits(for: value, brokerPrecision: brokerPrecision)
        )
    }
}

enum OrderPriceStepping {
    static func stepPrice(
        currentText: String,
        fallbackReference: Decimal?,
        steps: Int,
        precision: OrderPricePrecision,
        brokerPrecision: BrokerPrecision = AppPrecision.current
    ) -> String? {
        guard steps != 0 else { return nil }
        let trimmed = NumberText.trimTrailingZeros(currentText)
        let current = NumberParser.decimal(from: trimmed).flatMap { $0 > 0 ? $0 : nil }
        guard let base = current ?? fallbackReference, base > 0 else {
            return nil
        }

        let tick = precision.tick(for: base, brokerPrecision: brokerPrecision)
        let next = max(precision.minimumPrice(brokerPrecision: brokerPrecision), base + tick * Decimal(steps))
        return precision.apiPriceText(next, brokerPrecision: brokerPrecision)
    }

    static func deltaFraction(priceText: String, referencePrice: Decimal?) -> Double? {
        guard let referencePrice,
              referencePrice > 0,
              let price = NumberParser.decimal(from: NumberText.trimTrailingZeros(priceText)),
              price > 0 else {
            return nil
        }

        let fraction = NSDecimalNumber(decimal: (price - referencePrice) / referencePrice).doubleValue
        guard fraction.isFinite, abs(fraction) >= 0.0001 else {
            return nil
        }
        return fraction
    }

    static func deltaDisplay(
        market: MarketColorMode,
        priceText: String,
        referencePrice: Decimal?,
        locale: Locale,
        brokerPrecision: BrokerPrecision = AppPrecision.current
    ) -> (text: String, tint: Color)? {
        guard let referencePrice,
              referencePrice > 0,
              let price = NumberParser.decimal(from: NumberText.trimTrailingZeros(priceText)),
              price > 0 else {
            return nil
        }

        let truncated = AppPrecision.truncatePercentRatio(
            (price - referencePrice) / referencePrice,
            precision: brokerPrecision
        )
        guard truncated != 0 else {
            return nil
        }

        let percentText = AppFormatter.signedPercent(truncated, precision: brokerPrecision)
        let label = L10n.Trade.limitVsMarket(percentText, locale: locale)
        let tint: Color = truncated > 0 ? market.up : market.down
        return (label, tint)
    }
}

enum OrderPriceFormatting {
    static func stockPrice(_ value: Decimal?) -> String {
        AppFormatter.price(value, category: .stock)
    }

    static func stockPrice(
        _ value: Decimal?,
        currencyCode: String,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        AppFormatter.price(value, category: .stock, currencyCode: currencyCode, precision: precision)
    }

    static func optionPrice(_ value: Decimal?) -> String {
        AppFormatter.price(value, category: .option)
    }

    static func optionPrice(
        _ value: Decimal?,
        precision: BrokerPrecision
    ) -> String {
        AppFormatter.price(value, category: .option, precision: precision)
    }
}

struct TradeSanitizedTextField: View {
    let placeholder: String
    let value: String
    let sanitize: (String) -> String
    let commit: (String) -> Void

    @State private var text: String

    init(
        _ placeholder: String,
        value: String,
        sanitize: @escaping (String) -> String,
        commit: @escaping (String) -> Void
    ) {
        self.placeholder = placeholder
        self.value = value
        self.sanitize = sanitize
        self.commit = commit
        _text = State(initialValue: value)
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .onChange(of: text) { _, newText in
                let sanitized = sanitize(newText)
                if sanitized != newText {
                    text = sanitized
                }
                if sanitized != value {
                    commit(sanitized)
                }
            }
            .onChange(of: value) { _, newValue in
                if newValue != text {
                    text = newValue
                }
            }
    }
}

struct TradeLimitStepperButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            action()
            AppFeedback.play(.priceStep)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(isEnabled ? .primary : Color(.tertiaryLabel))
                .frame(width: 44, height: 44)
                .background(
                    Color(.tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(TradeFlatPressButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

struct TradeLimitBookChip: View {
    let title: String
    let price: Decimal?
    let currencyCode: String
    var isSelected: Bool = false
    var priceFormatter: ((Decimal?) -> String)? = nil
    let action: () -> Void

    private var activeSelected: Bool {
        isSelected && price != nil
    }

    private var label: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(titleColor)
    }

    private var amount: some View {
        Text(formattedPrice)
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(priceColor)
    }

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    label
                    amount
                }
                VStack(spacing: 1) {
                    label
                    amount
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                fillColor,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TradeFlatPressButtonStyle())
        .disabled(price == nil)
        .accessibilityAddTraits(activeSelected ? .isSelected : [])
        .animation(.easeOut(duration: 0.14), value: activeSelected)
    }

    private var titleColor: Color {
        if price == nil {
            return Color(.tertiaryLabel)
        }
        return activeSelected ? Color(.systemBackground).opacity(0.78) : .secondary
    }

    private var priceColor: Color {
        if price == nil {
            return Color(.tertiaryLabel)
        }
        return activeSelected ? Color(.systemBackground) : .primary
    }

    private var fillColor: Color {
        if price == nil {
            return Color(.tertiarySystemFill).opacity(0.35)
        }
        return activeSelected ? Color.primary : Color(.tertiarySystemFill).opacity(0.72)
    }

    private var formattedPrice: String {
        if let priceFormatter {
            return priceFormatter(price)
        }
        return OrderPriceFormatting.stockPrice(price, currencyCode: currencyCode)
    }
}

struct OrderPriceEditorCard<FocusField: Hashable>: View {
    let title: String
    let value: String
    var placeholder: String = "0.00"
    var prefix: String? = "$"
    var suffix: String? = nil
    let accentTint: Color
    let focusedField: FocusState<FocusField?>.Binding
    let focusValue: FocusField
    let deltaDisplay: (text: String, tint: Color)?
    let canStep: Bool
    var showsBookChips: Bool = true
    var bidPrice: Decimal? = nil
    var midPrice: Decimal? = nil
    var askPrice: Decimal? = nil
    var currencyCode: String = "USD"
    var priceFormatter: ((Decimal?) -> String)? = nil
    @Binding var selectedBookChip: OrderPriceBookSelection?
    let sanitize: (String) -> String
    let onCommitText: (String) -> Void
    let onStep: (Int) -> Void
    let onSelectBookChip: (OrderPriceBookSelection) -> Void

    @Environment(\.locale) private var locale

    private var isFocused: Bool {
        focusedField.wrappedValue == focusValue
    }

    private var hasPrice: Bool {
        !value.isEmpty
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isFocused ? .primary : .secondary)

                Spacer(minLength: 8)

                if let deltaDisplay {
                    Text(deltaDisplay.text)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(deltaDisplay.tint)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: 20)

            HStack(spacing: 12) {
                TradeLimitStepperButton(
                    systemImage: "minus",
                    accessibilityLabel: L10n.Trade.limitDecreasePrice(locale: locale)
                ) {
                    selectedBookChip = nil
                    onStep(-1)
                }
                .disabled(!canStep)

                HStack(alignment: .center, spacing: 2) {
                    if let prefix, !prefix.isEmpty {
                        Text(verbatim: prefix)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(hasPrice ? .secondary : Color(.tertiaryLabel))
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    TradeSanitizedTextField(
                        placeholder,
                        value: value,
                        sanitize: sanitize
                    ) { sanitized in
                        selectedBookChip = nil
                        onCommitText(sanitized)
                    }
                    .keyboardType(.decimalPad)
                    .focused(focusedField, equals: focusValue)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .tint(accentTint)
                    .frame(maxWidth: .infinity)

                    if let suffix, !suffix.isEmpty {
                        Text(verbatim: suffix)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(hasPrice ? .secondary : Color(.tertiaryLabel))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50, alignment: .center)
                .contentShape(Rectangle())
                .onTapGesture {
                    focusedField.wrappedValue = focusValue
                }

                TradeLimitStepperButton(
                    systemImage: "plus",
                    accessibilityLabel: L10n.Trade.limitIncreasePrice(locale: locale)
                ) {
                    selectedBookChip = nil
                    onStep(1)
                }
                .disabled(!canStep)
            }

            if showsBookChips {
                HStack(spacing: 8) {
                    bookChip(title: L10n.Trade.limitBid(locale: locale), price: bidPrice, selection: .bid)
                    bookChip(title: L10n.Trade.limitMid(locale: locale), price: midPrice, selection: .mid)
                    bookChip(title: L10n.Trade.limitAsk(locale: locale), price: askPrice, selection: .ask)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(accentTint.opacity(0.55), lineWidth: 1.5)
            }
        }
    }

    private func bookChip(
        title: String,
        price: Decimal?,
        selection: OrderPriceBookSelection
    ) -> some View {
        TradeLimitBookChip(
            title: title,
            price: price,
            currencyCode: currencyCode,
            isSelected: selectedBookChip == selection,
            priceFormatter: priceFormatter
        ) {
            AppFeedback.play(.selection)
            selectedBookChip = selection
            onSelectBookChip(selection)
            focusedField.wrappedValue = nil
        }
    }
}
