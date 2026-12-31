import Foundation
import os

struct BrokerPrecision: Codable, Equatable, Hashable, Sendable {
    var shareQuantityDecimals: Int
    var equityPriceDecimals: Int
    var subDollarPriceDecimals: Int
    var optionPriceDecimals: Int
    var moneyDecimals: Int
    var percentDecimals: Int

    static let maxShareQuantityDecimals = 9
    static let maxEquityPriceDecimals = 6
    static let maxOptionPriceDecimals = 4
    static let maxMoneyDecimals = 4
    static let maxPercentDecimals = 4
    static let cryptoQuantityDecimals = 9
    static let cryptoStandardPriceDecimals = 4
    static let cryptoSubDollarPriceDecimals = 8

    static let alpacaDefault = BrokerPrecision(
        shareQuantityDecimals: 4,
        equityPriceDecimals: 2,
        subDollarPriceDecimals: 4,
        optionPriceDecimals: 2,
        moneyDecimals: 2,
        percentDecimals: 2
    )

    static let longbridgeDefault = BrokerPrecision(
        shareQuantityDecimals: 0,
        equityPriceDecimals: 2,
        subDollarPriceDecimals: 4,
        optionPriceDecimals: 2,
        moneyDecimals: 2,
        percentDecimals: 2
    )

    static let webullDefault = BrokerPrecision(
        shareQuantityDecimals: 5,
        equityPriceDecimals: 2,
        subDollarPriceDecimals: 4,
        optionPriceDecimals: 2,
        moneyDecimals: 2,
        percentDecimals: 2
    )

    static let defaultMap: [BrokerProvider: BrokerPrecision] = [
        .alpaca: .alpacaDefault,
        .longbridge: .longbridgeDefault,
        .webull: .webullDefault
    ]

    static func defaultPrecision(for provider: BrokerProvider?) -> BrokerPrecision {
        switch provider {
        case .longbridge:
            return .longbridgeDefault
        case .webull:
            return .webullDefault
        case .alpaca, .none:
            return .alpacaDefault
        }
    }

    func normalized() -> BrokerPrecision {
        BrokerPrecision(
            shareQuantityDecimals: min(max(shareQuantityDecimals, 0), Self.maxShareQuantityDecimals),
            equityPriceDecimals: min(max(equityPriceDecimals, 0), Self.maxEquityPriceDecimals),
            subDollarPriceDecimals: min(max(subDollarPriceDecimals, 0), Self.maxEquityPriceDecimals),
            optionPriceDecimals: min(max(optionPriceDecimals, 0), Self.maxOptionPriceDecimals),
            moneyDecimals: min(max(moneyDecimals, 0), Self.maxMoneyDecimals),
            percentDecimals: min(max(percentDecimals, 0), Self.maxPercentDecimals)
        )
    }

    func quantityDecimals(for category: PositionAssetCategory) -> Int {
        switch category {
        case .option:
            return 0
        case .crypto:
            return Self.cryptoQuantityDecimals
        case .stock, .etf:
            return min(max(shareQuantityDecimals, 0), Self.maxShareQuantityDecimals)
        }
    }

    func priceDecimals(for value: Decimal, category: PositionAssetCategory) -> Int {
        let magnitude = value < 0 ? -value : value
        switch category {
        case .option:
            return min(max(optionPriceDecimals, 0), Self.maxOptionPriceDecimals)
        case .crypto:
            return (magnitude == 0 || magnitude >= 1)
                ? Self.cryptoStandardPriceDecimals
                : Self.cryptoSubDollarPriceDecimals
        case .stock, .etf:
            if magnitude > 0 && magnitude < 1 {
                return min(max(subDollarPriceDecimals, 0), Self.maxEquityPriceDecimals)
            }
            return min(max(equityPriceDecimals, 0), Self.maxEquityPriceDecimals)
        }
    }
}

enum AppPrecision {
    private struct State: Sendable {
        var ownerID: ObjectIdentifier? = nil
        var activeProvider: BrokerProvider? = nil
        var precisions: [BrokerProvider: BrokerPrecision] = BrokerPrecision.defaultMap
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    static var current: BrokerPrecision {
        state.withLock { current in
            let provider = current.activeProvider ?? .alpaca
            return current.precisions[provider] ?? BrokerPrecision.defaultPrecision(for: provider)
        }
    }

    static func precision(for provider: BrokerProvider?) -> BrokerPrecision {
        state.withLock { current in
            let resolved = provider ?? current.activeProvider ?? .alpaca
            return current.precisions[resolved] ?? BrokerPrecision.defaultPrecision(for: resolved)
        }
    }

    static func update(
        activeProvider: BrokerProvider?,
        precisions: [BrokerProvider: BrokerPrecision]? = nil,
        ownerID: ObjectIdentifier? = nil
    ) {
        state.withLock { current in
            if let ownerID {
                current.ownerID = ownerID
            }
            current.activeProvider = activeProvider
            if let precisions {
                var merged = BrokerPrecision.defaultMap
                for (provider, rule) in precisions {
                    merged[provider] = rule.normalized()
                }
                current.precisions = merged
            }
        }
    }

    static func resetIfOwned(by ownerID: ObjectIdentifier) {
        state.withLock { current in
            guard current.ownerID == ownerID else {
                return
            }
            current.ownerID = nil
            current.activeProvider = nil
            current.precisions = BrokerPrecision.defaultMap
        }
    }

    static func truncate(_ value: Decimal, scale: Int) -> Decimal {
        guard !value.isNaN else {
            return 0
        }
        if value == 0 {
            return 0
        }
        let clampedScale = min(max(scale, 0), 18)
        var input = value
        var output = Decimal()
        let mode: NSDecimalNumber.RoundingMode = value < 0 ? .up : .down
        NSDecimalRound(&output, &input, clampedScale, mode)
        return output == 0 ? 0 : output
    }

    static func step(forScale scale: Int) -> Decimal {
        Decimal(sign: .plus, exponent: -max(scale, 0), significand: 1)
    }

    static func decimal(from value: Double?) -> Decimal? {
        guard let value, value.isFinite else {
            return nil
        }
        if value == 0 {
            return 0
        }
        let raw = Decimal(string: String(value), locale: NumberParser.apiLocale)
            ?? NSDecimalNumber(value: value).decimalValue
        let absSignificand = raw.significand < 0 ? -raw.significand : raw.significand
        let significandDigits = NSDecimalNumber(decimal: absSignificand).stringValue.count
        guard significandDigits > 12 else {
            return raw
        }
        let leadingMagnitude = (significandDigits - 1) + raw.exponent
        let cleanScale = min(max(4, 11 - leadingMagnitude), 18)
        var input = raw
        var cleaned = Decimal()
        NSDecimalRound(&cleaned, &input, cleanScale, .plain)
        return cleaned == 0 ? 0 : cleaned
    }

    static func truncateQuantity(
        _ value: Decimal,
        category: PositionAssetCategory = .stock,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Decimal {
        truncate(value, scale: precision.quantityDecimals(for: category))
    }

    static func truncatePrice(
        _ value: Decimal,
        category: PositionAssetCategory = .stock,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Decimal {
        truncate(value, scale: precision.priceDecimals(for: value, category: category))
    }

    static func truncateMoney(
        _ value: Decimal,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Decimal {
        truncate(value, scale: precision.moneyDecimals)
    }

    static func truncatePercentRatio(
        _ ratio: Decimal,
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Decimal {
        let resolvedScale = max(0, fractionLength ?? precision.percentDecimals)
        return truncate(ratio, scale: resolvedScale + 2)
    }

    static func plainDecimalString(_ value: Decimal, scale: Int) -> String {
        let truncated = truncate(value, scale: scale)
        let raw = NSDecimalNumber(decimal: truncated).stringValue
        return NumberText.trimTrailingZeros(raw)
    }
}

enum AppFormatter {
    static let placeholder = "--"
    static let compactMoneyThreshold: Double = 1_000_000

    private static let moneyLocale = Locale(identifier: "en_US")
    private static let compactMoneyUnits: [(divisor: Double, decimalDivisor: Decimal, suffix: String)] = [
        (1_000_000_000_000, Decimal(1_000_000_000_000), "T"),
        (1_000_000_000, Decimal(1_000_000_000), "B"),
        (1_000_000, Decimal(1_000_000), "M"),
        (1_000, Decimal(1_000), "K")
    ]

    static func displayText(
        _ value: String?,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value else {
            return placeholder
        }

        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? placeholder : normalized
    }

    static func money(
        _ value: String?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return money(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func money(
        _ value: Decimal?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let resolvedScale = max(0, fractionLength ?? precision.moneyDecimals)
        let truncated = AppPrecision.truncate(value, scale: resolvedScale)
        return truncated.formatted(
            .currency(code: currencyCode)
                .precision(.fractionLength(resolvedScale))
                .locale(moneyLocale)
        )
    }

    static func money(
        _ value: Double?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return money(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func price(
        _ value: String?,
        category: PositionAssetCategory = .stock,
        currencyCode: String = "USD",
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return price(
            decimal,
            category: category,
            currencyCode: currencyCode,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func price(
        _ value: Decimal?,
        category: PositionAssetCategory = .stock,
        currencyCode: String = "USD",
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let initialMaxScale = max(0, precision.priceDecimals(for: value, category: category))
        let truncated = AppPrecision.truncate(value, scale: initialMaxScale)
        let maxScale = max(0, precision.priceDecimals(for: truncated, category: category))
        let magnitude = truncated < 0 ? -truncated : truncated
        let minScale: Int
        switch category {
        case .stock where magnitude > 0 && magnitude < 1,
             .etf where magnitude > 0 && magnitude < 1:
            minScale = min(max(0, precision.equityPriceDecimals), maxScale)
        default:
            minScale = maxScale
        }
        return truncated.formatted(
            .currency(code: currencyCode)
                .precision(.fractionLength(minScale...maxScale))
                .locale(moneyLocale)
        )
    }

    static func price(
        _ value: Double?,
        category: PositionAssetCategory = .stock,
        currencyCode: String = "USD",
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return price(
            decimal,
            category: category,
            currencyCode: currencyCode,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func compactPrice(
        _ value: String?,
        category: PositionAssetCategory = .stock,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return compactPrice(
            decimal,
            category: category,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            threshold: threshold,
            usesCompactFormatting: usesCompactFormatting,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func compactPrice(
        _ value: Decimal?,
        category: PositionAssetCategory = .stock,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let thresholdDecimal = AppPrecision.decimal(from: threshold) ?? Decimal(1_000_000)
        let magnitude = value < 0 ? -value : value
        guard usesCompactFormatting, magnitude >= thresholdDecimal else {
            return price(
                value,
                category: category,
                currencyCode: currencyCode,
                precision: precision,
                placeholder: placeholder
            )
        }

        return compactMoney(
            value,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            threshold: threshold,
            usesCompactFormatting: usesCompactFormatting,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func compactPrice(
        _ value: Double?,
        category: PositionAssetCategory = .stock,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return compactPrice(
            decimal,
            category: category,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            threshold: threshold,
            usesCompactFormatting: usesCompactFormatting,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func compactMoney(
        _ value: String?,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        standardFractionLength: Int? = nil,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return compactMoney(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            standardFractionLength: standardFractionLength,
            threshold: threshold,
            usesCompactFormatting: usesCompactFormatting,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func compactMoney(
        _ value: Decimal?,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        standardFractionLength: Int? = nil,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let resolvedStandardScale = max(0, standardFractionLength ?? precision.moneyDecimals)
        let thresholdDecimal = AppPrecision.decimal(from: threshold) ?? Decimal(1_000_000)
        let magnitude = value < 0 ? -value : value
        guard usesCompactFormatting,
              magnitude >= thresholdDecimal,
              let unit = compactMoneyUnits.first(where: { magnitude >= $0.decimalDivisor }) else {
            return money(
                value,
                currencyCode: currencyCode,
                fractionLength: resolvedStandardScale,
                precision: precision,
                placeholder: placeholder
            )
        }

        let compactScale = max(0, fractionLength)
        let scaledMagnitude = AppPrecision.truncate(magnitude / unit.decimalDivisor, scale: compactScale)
        let sign = value < 0 && scaledMagnitude > 0 ? "-" : ""
        let scaledText = scaledMagnitude.formatted(
            .currency(code: currencyCode)
                .precision(.fractionLength(0...compactScale))
                .locale(moneyLocale)
        )

        return "\(sign)\(scaledText)\(unit.suffix)"
    }

    static func compactMoney(
        _ value: Double?,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        standardFractionLength: Int? = nil,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return compactMoney(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            standardFractionLength: standardFractionLength,
            threshold: threshold,
            usesCompactFormatting: usesCompactFormatting,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func signedMoney(
        _ value: String?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return signedMoney(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func signedMoney(
        _ value: Decimal?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let resolvedScale = max(0, fractionLength ?? precision.moneyDecimals)
        let truncated = AppPrecision.truncate(value, scale: resolvedScale)
        let sign = truncated >= 0 ? "+" : ""
        return "\(sign)\(money(truncated, currencyCode: currencyCode, fractionLength: resolvedScale, precision: precision, placeholder: placeholder))"
    }

    static func signedMoney(
        _ value: Double?,
        currencyCode: String = "USD",
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return signedMoney(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func signedCompactMoney(
        _ value: String?,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        standardFractionLength: Int? = nil,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return signedCompactMoney(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            standardFractionLength: standardFractionLength,
            threshold: threshold,
            usesCompactFormatting: usesCompactFormatting,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func signedCompactMoney(
        _ value: Decimal?,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        standardFractionLength: Int? = nil,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let resolvedStandardScale = max(0, standardFractionLength ?? precision.moneyDecimals)
        let thresholdDecimal = AppPrecision.decimal(from: threshold) ?? Decimal(1_000_000)
        let magnitude = value < 0 ? -value : value
        if usesCompactFormatting,
           magnitude >= thresholdDecimal,
           let unit = compactMoneyUnits.first(where: { magnitude >= $0.decimalDivisor }) {
            let compactScale = max(0, fractionLength)
            let signedScaled = AppPrecision.truncate(value / unit.decimalDivisor, scale: compactScale)
            let sign = signedScaled >= 0 ? "+" : ""
            return "\(sign)\(compactMoney(value, currencyCode: currencyCode, fractionLength: compactScale, standardFractionLength: resolvedStandardScale, threshold: threshold, usesCompactFormatting: usesCompactFormatting, precision: precision, placeholder: placeholder))"
        }

        return signedMoney(
            value,
            currencyCode: currencyCode,
            fractionLength: resolvedStandardScale,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func signedCompactMoney(
        _ value: Double?,
        currencyCode: String = "USD",
        fractionLength: Int = 1,
        standardFractionLength: Int? = nil,
        threshold: Double = AppFormatter.compactMoneyThreshold,
        usesCompactFormatting: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return signedCompactMoney(
            decimal,
            currencyCode: currencyCode,
            fractionLength: fractionLength,
            standardFractionLength: standardFractionLength,
            threshold: threshold,
            usesCompactFormatting: usesCompactFormatting,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func percent(
        _ value: Decimal,
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        let resolvedScale = max(0, fractionLength ?? precision.percentDecimals)
        let truncatedRatio = AppPrecision.truncatePercentRatio(
            value,
            fractionLength: resolvedScale,
            precision: precision
        )
        return truncatedRatio.formatted(
            .percent
                .precision(.fractionLength(resolvedScale))
                .locale(moneyLocale)
        )
    }

    static func percent(
        _ value: Double,
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return percent(decimal, fractionLength: fractionLength, precision: precision)
    }

    static func signedPercent(
        _ value: String?,
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return signedPercent(
            decimal,
            fractionLength: fractionLength,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func signedPercent(
        _ value: Decimal?,
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let resolvedScale = max(0, fractionLength ?? precision.percentDecimals)
        let truncatedRatio = AppPrecision.truncatePercentRatio(
            value,
            fractionLength: resolvedScale,
            precision: precision
        )
        let sign = truncatedRatio >= 0 ? "+" : ""
        return "\(sign)\(percent(truncatedRatio, fractionLength: resolvedScale, precision: precision))"
    }

    static func signedPercent(
        _ value: Double?,
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return signedPercent(
            decimal,
            fractionLength: fractionLength,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func quantity(
        _ value: String?,
        category: PositionAssetCategory = .stock,
        maxFractionDigits: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = NumberParser.decimal(from: value) else {
            return placeholder
        }

        return quantity(
            decimal,
            category: category,
            maxFractionDigits: maxFractionDigits,
            precision: precision,
            placeholder: placeholder
        )
    }

    @_disfavoredOverload
    static func quantity(
        _ value: Decimal?,
        category: PositionAssetCategory = .stock,
        maxFractionDigits: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let value, !value.isNaN else {
            return placeholder
        }

        let scale = max(0, maxFractionDigits ?? precision.quantityDecimals(for: category))
        let truncated = AppPrecision.truncate(value, scale: scale)
        if value != 0, truncated == 0 {
            let stepText = NSDecimalNumber(decimal: AppPrecision.step(forScale: scale)).stringValue
            return value < 0 ? "-<\(stepText)" : "<\(stepText)"
        }
        let formatted = AppPrecision.plainDecimalString(truncated, scale: scale)
        return formatted.isEmpty ? placeholder : formatted
    }

    static func quantity(
        _ value: Double?,
        category: PositionAssetCategory = .stock,
        maxFractionDigits: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current,
        placeholder: String = AppFormatter.placeholder
    ) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return placeholder
        }

        return quantity(
            decimal,
            category: category,
            maxFractionDigits: maxFractionDigits,
            precision: precision,
            placeholder: placeholder
        )
    }

    static func latency(milliseconds: Int?, placeholder: String = AppFormatter.placeholder) -> String {
        guard let milliseconds else {
            return placeholder
        }

        return "\(milliseconds) ms"
    }

    static func httpStatus(_ statusCode: Int?, placeholder: String = AppFormatter.placeholder) -> String {
        guard let statusCode else {
            return placeholder
        }

        return String(statusCode)
    }

    static func time(_ date: Date?, placeholder: String = AppFormatter.placeholder) -> String {
        guard let date else {
            return placeholder
        }

        return date.formatted(date: .omitted, time: .standard)
    }
}

enum NumberParser {
    static let apiLocale = Locale(identifier: "en_US_POSIX")

    static func decimal(from text: String?) -> Decimal? {
        guard let text else {
            return nil
        }

        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else {
            return nil
        }

        return Decimal(string: cleanText, locale: apiLocale)
    }

    static func double(from text: String?) -> Double? {
        guard let text else {
            return nil
        }

        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else {
            return nil
        }

        return Double(cleanText)
    }
}

enum NumberText {
    static func trimTrailingZeros(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dotIndex = trimmed.firstIndex(of: ".") else {
            return trimmed == "-0" ? "0" : trimmed
        }

        var endIndex = trimmed.endIndex
        while endIndex > dotIndex {
            let prev = trimmed.index(before: endIndex)
            if trimmed[prev] == "0" {
                endIndex = prev
            } else {
                break
            }
        }

        if endIndex > dotIndex {
            let prev = trimmed.index(before: endIndex)
            if prev == dotIndex {
                endIndex = dotIndex
            }
        }

        let normalized = String(trimmed[..<endIndex])
        return normalized == "-0" ? "0" : normalized
    }

    static func nilIfEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
