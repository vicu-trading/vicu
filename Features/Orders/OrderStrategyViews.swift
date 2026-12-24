import SwiftUI

extension EnvironmentValues {
    @Entry var closingCombinationIDs: Set<String> = []
    @Entry var positionIntents: [String: OrderPositionIntent] = [:]
}

enum OrderStrategyDisplay {
    static func name(_ strategy: OrderOptionStrategy, locale: Locale) -> String {
        let kindName = strategy.kind.map { L10n.OptionStrategy.kind($0, locale: locale) }
            ?? L10n.OptionStrategy.customKind(locale: locale)
        return strategy.closesPosition ? L10n.OptionStrategy.closing(kindName, locale: locale) : kindName
    }

    static func contractSummary(_ strategy: OrderOptionStrategy) -> String {
        var parts: [String] = []
        let expirations = strategy.expirations
        if let first = expirations.first, let last = expirations.last {
            parts.append(
                first == last
                    ? OptionStrategyDisplay.shortExpiration(first)
                    : "\(OptionStrategyDisplay.shortExpiration(first))–\(OptionStrategyDisplay.shortExpiration(last))"
            )
        }
        for right in [OptionRight.put, .call] {
            let strikes = Set(strategy.legs.filter { $0.input.right == right }.map(\.input.strike)).sorted()
            guard !strikes.isEmpty else { continue }
            let suffix = right == .put ? "P" : "C"
            parts.append(strikes.map(OptionStrategyDisplay.strikeText).joined(separator: "/") + suffix)
        }
        return parts.joined(separator: " ")
    }

    static func unitCountText(_ value: Decimal, locale: Locale) -> String {
        if let whole = OptionStrategyMatcher.wholePositiveCount(value) {
            return L10n.OptionStrategy.units(whole, locale: locale)
        }
        return AppFormatter.quantity(value, maxFractionDigits: 4)
    }

    static func combinationsText(_ strategy: OrderOptionStrategy, locale: Locale) -> String? {
        guard let total = strategy.combinations, !total.isNaN, total > 0 else {
            return nil
        }
        if let filled = strategy.filledCombinations, !filled.isNaN, filled > 0, filled < total {
            if let totalWhole = OptionStrategyMatcher.wholePositiveCount(total),
               let filledWhole = OptionStrategyMatcher.wholePositiveCount(filled) {
                return L10n.OptionStrategy.partialUnits(filled: filledWhole, total: totalWhole, locale: locale)
            }
            let filledText = AppFormatter.quantity(filled, maxFractionDigits: 4)
            return "\(filledText)/\(unitCountText(total, locale: locale))"
        }
        return unitCountText(total, locale: locale)
    }

    static func netPriceText(_ netPrice: OrderOptionStrategy.NetPrice, locale: Locale) -> String {
        if netPrice.amount == 0 {
            return AppFormatter.money(Decimal.zero)
        }
        let money = AppFormatter.money(netPrice.amount)
        return netPrice.isCredit
            ? L10n.OptionStrategy.creditPrice(money, locale: locale)
            : L10n.OptionStrategy.debitPrice(money, locale: locale)
    }

    static func unitPriceText(_ price: String, strategy: OrderOptionStrategy, locale: Locale) -> String {
        strategy.stock == nil
            ? L10n.OptionStrategy.perSet(price, locale: locale)
            : L10n.OptionStrategy.perShare(price, locale: locale)
    }

    static func netPriceWithDirectionText(_ strategy: OrderOptionStrategy, locale: Locale) -> String? {
        strategy.displayNetPrice.map { netPriceText($0, locale: locale) }
    }

    static func signedPriceText(_ rawPrice: String?, orderSide: String?, locale: Locale) -> String? {
        guard let decimal = NumberParser.decimal(from: rawPrice), !decimal.isNaN else {
            return nil
        }
        let isCredit = decimal < 0
            ? true
            : (orderSide?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "sell")
        return netPriceText(
            OrderOptionStrategy.NetPrice(amount: abs(decimal), isCredit: isCredit),
            locale: locale
        )
    }

    static func legQuantityText(_ leg: OptionStrategyLeg, locale: Locale) -> String {
        let magnitude = NSDecimalNumber(decimal: abs(leg.quantity)).stringValue
        let text = PositionDisplay.quantityText(magnitude, assetClass: "us_option", symbol: leg.input.symbol, locale: locale)
        return leg.isLong ? "+\(text)" : "−\(text)"
    }

    static func stockQuantityText(_ stock: OptionStrategyStockLeg, locale: Locale) -> String {
        let magnitude = NSDecimalNumber(decimal: abs(stock.shares)).stringValue
        let text = PositionDisplay.quantityText(magnitude, assetClass: "us_equity", symbol: stock.input.underlying, locale: locale)
        return stock.shares > 0 ? "+\(text)" : "−\(text)"
    }
}

struct OrderStrategyLegsCard: View {
    let strategy: OrderOptionStrategy
    let locale: Locale

    private var sideMinWidth: CGFloat {
        locale.language.languageCode?.identifier == "zh" ? 22 : 34
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.OptionStrategy.legs(locale: locale))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                if strategy.hasSingleExpiration, let expiration = strategy.expirations.first {
                    Text(L10n.OptionStrategy.expires(OptionStrategyDisplay.longExpiration(expiration, locale: locale), locale: locale))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 10)

            AppSheetDivider()

            if let stock = strategy.stock {
                NavigationLink {
                    AssetDetailView(symbol: stock.input.underlying)
                } label: {
                    stockRow(stock)
                }
                .buttonStyle(AppSheetPressButtonStyle())

                if !strategy.legs.isEmpty {
                    AppSheetDivider()
                        .padding(.leading, sideMinWidth + 10)
                }
            }

            ForEach(Array(strategy.legs.enumerated()), id: \.offset) { index, leg in
                NavigationLink {
                    OptionDetailView(contractSymbol: leg.input.symbol)
                } label: {
                    legRow(leg)
                }
                .buttonStyle(AppSheetPressButtonStyle())

                if index != strategy.legs.count - 1 {
                    AppSheetDivider()
                        .padding(.leading, sideMinWidth + 10)
                }
            }
        }
        .appSheetCard(horizontalPadding: 18, verticalPadding: 6, cornerRadius: 20)
    }

    private func stockRow(_ stock: OptionStrategyStockLeg) -> some View {
        HStack(spacing: 10) {
            Text(stock.shares > 0 ? L10n.OptionStrategy.buyShort(locale: locale) : L10n.OptionStrategy.sellShort(locale: locale))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(stock.shares > 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                .lineLimit(1)
                .frame(minWidth: sideMinWidth, alignment: .leading)

            Text(L10n.OptionStrategy.shares(locale: locale))
                .font(AppTypography.rowTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(OrderStrategyDisplay.stockQuantityText(stock, locale: locale))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func legRow(_ leg: OptionStrategyLeg) -> some View {
        HStack(spacing: 10) {
            Text(OptionStrategyDisplay.sideText(leg, locale: locale))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(OptionStrategyDisplay.sideTint(leg))
                .lineLimit(1)
                .frame(minWidth: sideMinWidth, alignment: .leading)

            Text(OptionStrategyDisplay.contractText(leg, showsExpiration: !strategy.hasSingleExpiration))
                .font(AppTypography.rowTitle.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(OrderStrategyDisplay.legQuantityText(leg, locale: locale))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
