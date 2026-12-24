import SwiftUI

struct AssetPositionSharePayload: Identifiable {
    let id = UUID()
    let symbol: String
    let displayName: String
    let exchange: String
    let position: Holding
    let capturedAt: Date

    init(
        symbol: String,
        displayName: String,
        exchange: String,
        position: Holding,
        capturedAt: Date = .now
    ) {
        self.symbol = symbol
        self.displayName = displayName
        self.exchange = exchange
        self.position = position
        self.capturedAt = capturedAt
    }
}

enum AssetPositionShareScope: String, CaseIterable, Identifiable {
    case intraday
    case position

    var id: String { rawValue }

    func title(locale: Locale) -> String {
        switch self {
        case .intraday:
            L10n.AssetPositionShare.intradayPL(locale: locale)
        case .position:
            L10n.AssetPositionShare.positionPL(locale: locale)
        }
    }

    func performance(for position: Holding) -> AssetPositionSharePerformance {
        switch self {
        case .intraday:
            AssetPositionSharePerformance.intraday(position: position)
        case .position:
            AssetPositionSharePerformance.unrealized(position: position)
        }
    }

    static func defaultScope(for position: Holding) -> AssetPositionShareScope {
        let intraday = AssetPositionSharePerformance.intraday(position: position)
        let amountThreshold = Decimal(string: "0.0001")!
        let percentThreshold = Decimal(string: "0.000001")!
        let hasIntradayMovement = (intraday.amount.map { abs($0) > amountThreshold } ?? false)
            || (intraday.percent.map { abs($0) > percentThreshold } ?? false)
        if hasIntradayMovement {
            return .intraday
        }

        let positionPerformance = AssetPositionSharePerformance.unrealized(position: position)
        return positionPerformance.hasData ? .position : .intraday
    }
}

struct AssetPositionShareSheet: View {
    @Environment(\.locale) private var locale
    let payload: AssetPositionSharePayload
    @State private var selectedScope: AssetPositionShareScope

    init(payload: AssetPositionSharePayload) {
        self.payload = payload
        _selectedScope = State(initialValue: AssetPositionShareScope.defaultScope(for: payload.position))
    }

    var body: some View {
        SharePosterSheet(
            title: L10n.AssetPositionShare.title,
            previewAccessibility: L10n.AssetPositionShare.previewAccessibility,
            sharePreviewTitle: L10n.AssetPositionShare.sharePreviewTitle(symbol: payload.symbol, locale: locale),
            contentID: "\(payload.id)-\(selectedScope.rawValue)",
            card: { AssetPositionShareCard(payload: payload, scope: selectedScope) },
            header: { scopePicker }
        )
    }

    private var scopePicker: some View {
        Picker(L10n.AssetPositionShare.title, selection: $selectedScope) {
            ForEach(AssetPositionShareScope.allCases) { scope in
                Text(scope.title(locale: locale))
                    .tag(scope)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }
}

struct AssetPositionShareCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.shareCardStyle) private var style
    let payload: AssetPositionSharePayload
    let scope: AssetPositionShareScope

    var body: some View {
        let performance = scope.performance(for: payload.position)
        let tint: Color = performance.hasData
            ? (performance.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
            : style.secondaryText
        let subtitle: String? = payload.displayName.isEmpty || payload.displayName == AppFormatter.placeholder
            ? nil
            : payload.displayName
        let pills: [ShareCardPill] = performance.percent.map { percent in
            [
                .change(
                    AppFormatter.signedPercent(percent, fractionLength: 2),
                    isPositive: performance.isPercentPositive
                )
            ]
        } ?? []

        ShareCardStatement(
            accentTint: tint,
            timestampText: ShareCardFooter.timestamp(payload.capturedAt, locale: locale),
            title: ShareCardTitle(
                title: payload.symbol,
                badges: payload.exchange == AppFormatter.placeholder ? [] : [payload.exchange],
                subtitle: subtitle,
                emphasis: .large
            ),
            hero: ShareCardHero(
                caption: scope.title(locale: locale),
                value: AppFormatter.signedMoney(performance.amount, currencyCode: payload.position.currencyCode),
                valueTint: tint,
                pills: pills,
                emphasis: .large
            )
        ) {
            ShareCardMetricStrip(
                metrics: [
                    ShareCardMetric(
                        title: L10n.AssetPositionShare.entryPrice(locale: locale),
                        value: price(payload.position.averageEntryPrice)
                    ),
                    ShareCardMetric(
                        title: L10n.AssetPositionShare.latestPrice(locale: locale),
                        value: price(payload.position.currentPrice)
                    )
                ],
                emphasis: .large
            )
        }
    }

    private func price(_ value: String?) -> String {
        AppFormatter.price(
            value,
            category: payload.position.assetCategory,
            currencyCode: payload.position.currencyCode
        )
    }
}

struct AssetPositionSharePerformance {
    let amount: Decimal?
    let percent: Decimal?

    var hasData: Bool {
        amount != nil || percent != nil
    }

    var isPositive: Bool {
        if let amount {
            return AppPrecision.truncateMoney(amount) >= 0
        }
        if let percent {
            return AppPrecision.truncatePercentRatio(percent, fractionLength: 2) >= 0
        }
        return true
    }

    var isPercentPositive: Bool {
        guard let percent else {
            return isPositive
        }
        return AppPrecision.truncatePercentRatio(percent, fractionLength: 2) >= 0
    }

    static func intraday(position: Holding) -> AssetPositionSharePerformance {
        let amount = NumberParser.decimal(from: position.unrealizedIntradayPL)
            ?? calculatedIntradayAmount(position: position)
        let percent = NumberParser.decimal(from: position.unrealizedIntradayPLPC)
            ?? calculatedIntradayPercent(position: position)

        return AssetPositionSharePerformance(amount: amount, percent: percent)
    }

    static func unrealized(position: Holding) -> AssetPositionSharePerformance {
        let amount = NumberParser.decimal(from: position.unrealizedPL)
            ?? calculatedUnrealizedAmount(position: position)
        let percent = NumberParser.decimal(from: position.unrealizedPLPC)
            ?? calculatedUnrealizedPercent(position: position)

        return AssetPositionSharePerformance(amount: amount, percent: percent)
    }

    private static func calculatedUnrealizedAmount(position: Holding) -> Decimal? {
        let marketValue = NumberParser.decimal(from: position.marketValue)
        let costBasis = NumberParser.decimal(from: position.costBasis)
        guard let marketValue, let costBasis else {
            return nil
        }
        return marketValue - costBasis
    }

    private static func calculatedUnrealizedPercent(position: Holding) -> Decimal? {
        guard let costBasis = NumberParser.decimal(from: position.costBasis),
              costBasis != 0,
              let amount = calculatedUnrealizedAmount(position: position) else {
            return nil
        }
        return amount / abs(costBasis)
    }

    private static func calculatedIntradayAmount(position: Holding) -> Decimal? {
        guard position.assetCategory != .option,
              let currentPrice = NumberParser.decimal(from: position.currentPrice),
              let lastDayPrice = NumberParser.decimal(from: position.lastDayPrice),
              let rawQuantity = NumberParser.decimal(from: position.quantity) else {
            return nil
        }

        let quantity = AppPrecision.truncateQuantity(abs(rawQuantity), category: position.assetCategory)
        let direction = positionDirection(position)
        return (currentPrice - lastDayPrice) * quantity * direction
    }

    private static func calculatedIntradayPercent(position: Holding) -> Decimal? {
        if let changeToday = NumberParser.decimal(from: position.changeToday) {
            return changeToday * positionDirection(position)
        }

        guard position.assetCategory != .option,
              let currentPrice = NumberParser.decimal(from: position.currentPrice),
              let lastDayPrice = NumberParser.decimal(from: position.lastDayPrice),
              lastDayPrice != 0 else {
            return nil
        }

        let direction = positionDirection(position)
        return ((currentPrice - lastDayPrice) / lastDayPrice) * direction
    }

    private static func positionDirection(_ position: Holding) -> Decimal {
        if position.side?.lowercased() == "short" {
            return -1
        }

        if let quantity = NumberParser.decimal(from: position.quantity), quantity < 0 {
            return -1
        }

        return 1
    }
}
