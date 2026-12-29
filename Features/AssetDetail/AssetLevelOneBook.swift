import SwiftUI

struct AssetLevelOneBook: View {
    @Environment(\.locale) private var locale
    let bidPrice: Double?
    let askPrice: Double?
    let bidSize: Double?
    let askSize: Double?
    let spread: Double?
    let quoteTime: String?
    var isLive: Bool = true
    var showsEquitySessions: Bool = true

    private var sanitizedBidPrice: Double? {
        Self.validPrice(bidPrice)
    }

    private var sanitizedAskPrice: Double? {
        Self.validPrice(askPrice)
    }

    private var sanitizedBidSize: Double? {
        sanitizedBidPrice != nil ? bidSize : nil
    }

    private var sanitizedAskSize: Double? {
        sanitizedAskPrice != nil ? askSize : nil
    }

    private var sanitizedSpread: Double? {
        guard sanitizedBidPrice != nil, sanitizedAskPrice != nil else {
            return nil
        }
        return spread
    }

    var body: some View {
        AssetDetailSection(L10n.AssetDetail.levelOneTitle) {
            AssetLevelOneQuoteContent(
                bidPrice: sanitizedBidPrice,
                askPrice: sanitizedAskPrice,
                bidSize: sanitizedBidSize,
                askSize: sanitizedAskSize,
                spread: sanitizedSpread,
                sizeUnit: showsEquitySessions ? L10n.MarketDataStatus.sharesUnit(locale: locale) : "",
                isLive: isLive
            )
            .padding(14)
            .assetDetailCard()
        } trailing: {
            if showsEquitySessions || sanitizedBidPrice != nil || sanitizedAskPrice != nil {
                AssetQuoteMetaLine(
                    label: isLive || !showsEquitySessions
                        ? L10n.MarketDataStatus.indicativeQuote(locale: locale)
                        : L10n.MarketDataStatus.lastIndicativeQuote(locale: locale),
                    time: AssetQuoteTimeFormatter.shortTime(quoteTime) ?? AppFormatter.placeholder
                )
            }
        }
    }

    private static func validPrice(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else {
            return nil
        }
        return value
    }
}

struct AssetQuoteMetaLine: View {
    let label: String
    let time: String

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(time)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

struct AssetLevelOneQuoteContent: View {
    @Environment(\.locale) private var locale
    let bidPrice: Double?
    let askPrice: Double?
    let bidSize: Double?
    let askSize: Double?
    let spread: Double?
    let sizeUnit: String
    let isLive: Bool
    let priceFormatter: (Double?) -> String

    init(
        bidPrice: Double?,
        askPrice: Double?,
        bidSize: Double?,
        askSize: Double?,
        spread: Double?,
        sizeUnit: String,
        isLive: Bool = true,
        priceFormatter: @escaping (Double?) -> String = { AppFormatter.price($0, category: .stock) }
    ) {
        self.bidPrice = bidPrice
        self.askPrice = askPrice
        self.bidSize = bidSize
        self.askSize = askSize
        self.spread = spread
        self.sizeUnit = sizeUnit
        self.isLive = isLive
        self.priceFormatter = priceFormatter
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            AssetBookQuoteSide(
                title: L10n.Trade.limitBid(locale: locale),
                price: bidPrice,
                size: bidSize,
                sizeUnit: sizeUnit,
                priceFormatter: priceFormatter,
                alignment: .leading,
                tint: bidPrice != nil ? AppTheme.ColorToken.positive : .secondary
            )

            AssetOrderSizeBalance(
                bidSize: bidSize,
                askSize: askSize,
                spread: spread,
                isLive: isLive,
                locale: locale,
                priceFormatter: priceFormatter
            )
            .frame(width: 92)

            AssetBookQuoteSide(
                title: L10n.Trade.limitAsk(locale: locale),
                price: askPrice,
                size: askSize,
                sizeUnit: sizeUnit,
                priceFormatter: priceFormatter,
                alignment: .trailing,
                tint: askPrice != nil ? AppTheme.ColorToken.negative : .secondary
            )
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AssetBookQuoteSide: View {
    enum AlignmentMode {
        case leading
        case trailing
    }

    let title: String
    let price: Double?
    let size: Double?
    let sizeUnit: String
    let priceFormatter: (Double?) -> String
    let alignment: AlignmentMode
    let tint: Color

    var body: some View {
        VStack(alignment: horizontalAlignment, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(priceFormatter(price))
                .font(.callout.monospacedDigit().weight(.bold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            Text(sizeText)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(size != nil ? .primary : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
    }

    private var sizeText: String {
        guard let size else {
            return AppFormatter.placeholder
        }
        let amount = AssetQuoteNumber.format(size)
        return sizeUnit.isEmpty ? amount : "\(amount) \(sizeUnit)"
    }

    private var horizontalAlignment: HorizontalAlignment {
        alignment == .leading ? .leading : .trailing
    }

    private var frameAlignment: Alignment {
        alignment == .leading ? .leading : .trailing
    }
}

private struct AssetOrderSizeBalance: View {
    let bidSize: Double?
    let askSize: Double?
    let spread: Double?
    let isLive: Bool
    let locale: Locale
    let priceFormatter: (Double?) -> String

    var body: some View {
        VStack(spacing: 6) {
            QuoteSizeRatioBar(
                bidSize: bidSize,
                askSize: askSize,
                height: 30,
                spacing: 2,
                cornerRadius: 3,
                bidOpacity: isLive ? 0.62 : 0.32,
                askOpacity: isLive ? 0.62 : 0.32
            )

            Text(L10n.MarketDataStatus.spread(priceFormatter(spread), locale: locale))
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(height: 52)
    }
}

private enum AssetQuoteNumber {
    static func format(_ value: Double?) -> String {
        guard let value else {
            return AppFormatter.placeholder
        }

        return value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

@MainActor
private enum AssetQuoteTimeFormatter {
    static func shortTime(_ text: String?) -> String? {
        guard let date = AlpacaDateParser.date(text) else {
            return nil
        }

        return timeFormatter.string(from: date)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter
    }()
}
