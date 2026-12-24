import Foundation
import SwiftUI

struct OptionDetailSnapshotModel {
    let descriptor: OptionContractDescriptor
    let lastPrice: Double?
    let midPrice: Double?
    let displayPrice: Double?
    let bidPrice: Double?
    let askPrice: Double?
    let bidSize: Double?
    let askSize: Double?
    let spread: Double?
    let quoteTime: String?
    let lastTradeTime: String?
    let priceText: String
    let typeTint: Color
    let updatedAt: Date?
    let hasGreeks: Bool
    let metrics: [OptionDetailMetricModel]

    init(
        descriptor: OptionContractDescriptor,
        snapshot: AlpacaOptionSnapshot?,
        fallbackTrade: AlpacaOptionTrade? = nil
    ) {
        let quote = snapshot?.latestQuote
        let trade = snapshot?.latestTrade ?? fallbackTrade
        let greeks = snapshot?.greeks
        let lastPrice = trade?.price
        let midPrice = quote?.midpoint
        let displayPrice = lastPrice ?? midPrice ?? quote?.bidPrice ?? quote?.askPrice

        self.descriptor = descriptor
        self.lastPrice = lastPrice
        self.midPrice = midPrice
        self.displayPrice = displayPrice
        bidPrice = quote?.bidPrice
        askPrice = quote?.askPrice
        bidSize = quote?.bidSize
        askSize = quote?.askSize
        spread = quote?.spread
        quoteTime = quote?.timestamp
        lastTradeTime = trade?.timestamp
        priceText = OptionValueText.money(displayPrice)
        typeTint = descriptor.isPut ? AppTheme.ColorToken.negative : AppTheme.ColorToken.positive

        updatedAt = AlpacaDateParser.date(quote?.timestamp) ?? AlpacaDateParser.date(trade?.timestamp)

        var resolvedMetrics = [
            OptionDetailMetricModel(metric: .bid, value: OptionValueText.money(quote?.bidPrice)),
            OptionDetailMetricModel(metric: .ask, value: OptionValueText.money(quote?.askPrice)),
            OptionDetailMetricModel(metric: .mid, value: OptionValueText.money(midPrice)),
            OptionDetailMetricModel(metric: .last, value: OptionValueText.money(lastPrice))
        ]

        var greekMetrics: [OptionDetailMetricModel] = []
        Self.appendAvailableMetric(
            metric: .impliedVolatility,
            value: OptionValueText.percent(snapshot?.impliedVolatility),
            to: &greekMetrics
        )
        Self.appendAvailableMetric(
            metric: .delta,
            value: OptionValueText.decimal(greeks?.delta),
            to: &greekMetrics
        )
        Self.appendAvailableMetric(
            metric: .gamma,
            value: OptionValueText.decimal(greeks?.gamma),
            to: &greekMetrics
        )
        Self.appendAvailableMetric(
            metric: .theta,
            value: OptionValueText.decimal(greeks?.theta),
            to: &greekMetrics
        )
        Self.appendAvailableMetric(
            metric: .vega,
            value: OptionValueText.decimal(greeks?.vega),
            to: &greekMetrics
        )
        Self.appendAvailableMetric(
            metric: .rho,
            value: OptionValueText.decimal(greeks?.rho),
            to: &greekMetrics
        )

        hasGreeks = !greekMetrics.isEmpty
        resolvedMetrics.append(contentsOf: greekMetrics)
        resolvedMetrics.append(
            contentsOf: [
                OptionDetailMetricModel(metric: .bidSize, value: OptionValueText.size(quote?.bidSize)),
                OptionDetailMetricModel(metric: .askSize, value: OptionValueText.size(quote?.askSize))
            ]
        )
        metrics = resolvedMetrics
    }

    var metricsTitle: LocalizedStringKey {
        hasGreeks ? L10n.AssetDetail.optionGreeksTitle : L10n.AssetDetail.optionPricingTitle
    }

    func specs(locale: Locale) -> [OptionDetailMetricModel] {
        [
            OptionDetailMetricModel(metric: .underlying, value: descriptor.underlyingSymbol),
            OptionDetailMetricModel(metric: .type, value: descriptor.typeText(locale: locale)),
            OptionDetailMetricModel(metric: .expiration, value: descriptor.expirationText(locale: locale)),
            OptionDetailMetricModel(metric: .daysToExpiration, value: descriptor.daysToExpirationText(locale: locale)),
            OptionDetailMetricModel(metric: .strike, value: descriptor.strikeText),
            OptionDetailMetricModel(metric: .feed, value: L10n.MarketDataStatus.indicativeQuote(locale: locale))
        ]
    }

    func updatedText(locale: Locale) -> String {
        OptionValueText.time(updatedAt, locale: locale)
    }

    private static func appendAvailableMetric(
        metric: OptionDetailMetric,
        value: String,
        to metrics: inout [OptionDetailMetricModel]
    ) {
        guard value != AppFormatter.placeholder else {
            return
        }

        metrics.append(OptionDetailMetricModel(metric: metric, value: value))
    }
}

enum OptionDetailMetric: String {
    case bid
    case ask
    case mid
    case last
    case lastSize = "last_size"
    case impliedVolatility = "implied_volatility"
    case delta
    case gamma
    case theta
    case vega
    case rho
    case bidSize = "bid_size"
    case askSize = "ask_size"
    case underlying
    case type
    case expiration
    case daysToExpiration = "days_to_expiration"
    case strike
    case feed

    func title(locale: Locale) -> String {
        switch self {
        case .bid: L10n.Trade.limitBid(locale: locale)
        case .ask: L10n.Trade.limitAsk(locale: locale)
        case .mid: L10n.Trade.limitMid(locale: locale)
        default: L10n.AssetDetail.optionMetric(rawValue, locale: locale)
        }
    }
}

struct OptionDetailMetricModel: Identifiable, Equatable {
    let metric: OptionDetailMetric
    let value: String

    var id: OptionDetailMetric {
        metric
    }
}
