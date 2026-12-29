import CoreImage.CIFilterBuiltins
import SwiftUI

struct ShareCardStyle {
    let backgroundColors: [Color]
    let primaryText: Color
    let secondaryText: Color
    let tertiaryText: Color
    let badgeText: Color
    let badgeBackground: Color
    let pillBackground: Color
    let metricTitleText: Color
    let metricBackground: Color
    let metricBorder: Color
    let divider: Color
    let ambientGlowOpacity: Double
    let dotGridColor: Color
    let dotGridOpacity: Double
    let chartGrid: Color
    let chartHighlight: Color
    let chartFillOpacity: Double
    let chartMarkerCutout: Color
}

extension ShareCardStyle {
    init(colorScheme: ColorScheme) {
        switch colorScheme {
        case .light:
            self.init(
                backgroundColors: [
                    Color(red: 0.992, green: 0.993, blue: 0.996),
                    Color(red: 0.957, green: 0.961, blue: 0.969)
                ],
                primaryText: Color(red: 0.060, green: 0.065, blue: 0.075),
                secondaryText: Color(red: 0.310, green: 0.330, blue: 0.360),
                tertiaryText: Color(red: 0.480, green: 0.500, blue: 0.530),
                badgeText: Color(red: 0.250, green: 0.270, blue: 0.300),
                badgeBackground: Color.black.opacity(0.055),
                pillBackground: Color.white.opacity(0.76),
                metricTitleText: Color(red: 0.450, green: 0.470, blue: 0.505),
                metricBackground: Color.white.opacity(0.78),
                metricBorder: Color.black.opacity(0.065),
                divider: Color.black.opacity(0.075),
                ambientGlowOpacity: 0.085,
                dotGridColor: Color.black,
                dotGridOpacity: 0.055,
                chartGrid: Color.black.opacity(0.055),
                chartHighlight: Color.white.opacity(0.82),
                chartFillOpacity: 0.16,
                chartMarkerCutout: Color(red: 0.974, green: 0.977, blue: 0.982)
            )
        case .dark:
            self.init(
                backgroundColors: [
                    Color(red: 0.072, green: 0.076, blue: 0.086),
                    Color(red: 0.024, green: 0.026, blue: 0.032)
                ],
                primaryText: .white,
                secondaryText: .white.opacity(0.76),
                tertiaryText: .white.opacity(0.42),
                badgeText: .white.opacity(0.76),
                badgeBackground: .white.opacity(0.09),
                pillBackground: .white.opacity(0.075),
                metricTitleText: .white.opacity(0.48),
                metricBackground: .white.opacity(0.065),
                metricBorder: .white.opacity(0.085),
                divider: .white.opacity(0.09),
                ambientGlowOpacity: 0.14,
                dotGridColor: .white,
                dotGridOpacity: 0.07,
                chartGrid: .white.opacity(0.055),
                chartHighlight: .white.opacity(0.22),
                chartFillOpacity: 0.18,
                chartMarkerCutout: Color(red: 0.048, green: 0.051, blue: 0.059)
            )
        @unknown default:
            self.init(colorScheme: .dark)
        }
    }
}

struct ShareCardBackground: View {
    @Environment(\.shareCardStyle) private var style
    let accentTint: Color

    var body: some View {
        ZStack {
            LinearGradient(
                colors: style.backgroundColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    accentTint.opacity(style.ambientGlowOpacity),
                    accentTint.opacity(style.ambientGlowOpacity * 0.32),
                    .clear
                ],
                center: UnitPoint(x: 0.92, y: 0.14),
                startRadius: 10,
                endRadius: 360
            )

            Canvas { context, size in
                let spacing: CGFloat = 24
                let radius: CGFloat = 1.25
                let focal = CGPoint(x: size.width * 0.88, y: size.height * 0.22)
                let maxDistance = hypot(size.width * 0.72, size.height * 0.56)

                var y = spacing * 0.5
                while y < size.height {
                    var x = spacing * 0.5
                    while x < size.width {
                        let distance = hypot(x - focal.x, y - focal.y)
                        let normalized = max(0, 1 - distance / maxDistance)
                        let falloff = normalized * normalized
                        if falloff > 0.02 {
                            let rect = CGRect(
                                x: x - radius,
                                y: y - radius,
                                width: radius * 2,
                                height: radius * 2
                            )
                            context.fill(
                                Path(ellipseIn: rect),
                                with: .color(style.dotGridColor.opacity(style.dotGridOpacity * falloff))
                            )
                        }
                        x += spacing
                    }
                    y += spacing
                }
            }
        }
    }
}

enum ShareQRCodeRenderer {
    private static let context = CIContext()

    static func moduleImage(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return context.createCGImage(output, from: output.extent)
    }

    static func moduleSide(moduleCount: Int, size: CGFloat, displayScale: CGFloat) -> CGFloat {
        guard moduleCount > 0, displayScale > 0 else { return 0 }
        let modulesWithQuietZone = CGFloat(moduleCount + 4)
        return (size * displayScale / modulesWithQuietZone).rounded(.down) / displayScale
    }
}

struct ShareQRCodeView: View {
    let url: URL
    var size: CGFloat = 60
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let image = ShareQRCodeRenderer.moduleImage(for: url) {
            let side = ShareQRCodeRenderer.moduleSide(
                moduleCount: image.width,
                size: size,
                displayScale: displayScale
            ) * CGFloat(image.width)
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: side, height: side)
                .frame(width: size, height: size)
                .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct ShareCardFooter: View {
    @Environment(\.shareCardStyle) private var style
    @Environment(\.sharePosterQRCodeURL) private var qrCodeURL
    let timestampText: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 7) {
                VicuBrandMark()
                    .frame(width: 19, height: 19)

                Text(verbatim: "@Vicu")
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .foregroundStyle(style.primaryText)
            }

            Spacer()

            Text(timestampText)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.tertiaryText)
                .lineLimit(1)

            if let qrCodeURL {
                ShareQRCodeView(url: qrCodeURL)
            }
        }
    }

    static func timestamp(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }
}

enum ShareCardArrangement {
    case split
    case stacked
}

struct ShareCardScaffold<Summary: View, Detail: View>: View {
    @Environment(\.sharePosterFormat) private var format
    let accentTint: Color
    let timestampText: String
    var arrangement: ShareCardArrangement = .split
    var showsDetail = true
    @ViewBuilder let summary: Summary
    @ViewBuilder let detail: Detail

    private var isSplit: Bool {
        format == .landscape && arrangement == .split
    }

    var body: some View {
        ZStack {
            ShareCardBackground(accentTint: accentTint)

            VStack(alignment: .leading, spacing: 16) {
                if isSplit {
                    HStack(alignment: .top, spacing: SharePosterFormat.landscapeColumnSpacing) {
                        summary
                            .environment(\.shareCardIsSplit, true)
                            .frame(
                                maxWidth: showsDetail ? SharePosterFormat.landscapeSummaryWidth : .infinity,
                                maxHeight: .infinity,
                                alignment: .topLeading
                            )
                        if showsDetail {
                            detail
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        }
                    }
                } else {
                    summary
                        .environment(\.shareCardIsSplit, false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)
                    if showsDetail {
                        detail
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    } else {
                        Spacer(minLength: 0)
                    }
                }

                ShareCardFooter(timestampText: timestampText)
            }
            .padding(format.cardPadding)
        }
    }
}

struct ShareCardSummaryGap: View {
    @Environment(\.shareCardIsSplit) private var isSplit
    let spacing: CGFloat

    var body: some View {
        if isSplit {
            Spacer(minLength: spacing)
                .layoutPriority(-1)
        } else {
            Spacer()
                .frame(height: spacing)
        }
    }
}

enum ShareCardEmphasis {
    case compact
    case standard
    case large

    func titleSize(for format: SharePosterFormat) -> CGFloat {
        switch (self, format) {
        case (.large, .portrait): 46
        case (.large, .landscape): 42
        case (_, .portrait): 32
        case (_, .landscape): 28
        }
    }

    func valueSize(for format: SharePosterFormat) -> CGFloat {
        switch (self, format) {
        case (.compact, _): 46
        case (.standard, .portrait): 68
        case (.standard, .landscape): 56
        case (.large, .portrait): 84
        case (.large, .landscape): 88
        }
    }
}

struct ShareCardTitle: View {
    @Environment(\.sharePosterFormat) private var format
    @Environment(\.shareCardStyle) private var style
    let title: String
    var badges: [String] = []
    var subtitle: String?
    var emphasis: ShareCardEmphasis = .standard

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if badges.isEmpty {
                titleText(lineLimit: 2)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        titleText(lineLimit: 1)
                        badgeViews
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        titleText(lineLimit: 1)
                        HStack(spacing: 8) {
                            badgeViews
                        }
                    }
                }
            }

            if let subtitle, !subtitle.isEmpty, subtitle.caseInsensitiveCompare(title) != .orderedSame {
                Text(subtitle)
                    .font(.system(size: emphasis == .large ? 20 : 16, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func titleText(lineLimit: Int) -> some View {
        Text(title)
            .font(.system(size: emphasis.titleSize(for: format), weight: .black, design: .rounded))
            .foregroundStyle(style.primaryText)
            .lineLimit(lineLimit)
            .minimumScaleFactor(0.65)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
    }

    private var badgeViews: some View {
        ForEach(Array(badges.enumerated()), id: \.offset) { _, badge in
            Text(badge)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(style.badgeText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(style.badgeBackground, in: Capsule())
        }
    }
}

struct ShareCardPill {
    enum Accessory {
        case change(MarketDirection)
        case dot(Color)
    }

    let text: String
    var accessory: Accessory?
    var tint: Color?

    static func percentChange(_ ratio: Decimal, fractionLength: Int? = nil) -> ShareCardPill {
        let direction = MarketDirection.percentRatio(ratio, fractionLength: fractionLength)
        let text = direction == .flat
            ? AppFormatter.percent(ratio, fractionLength: fractionLength)
            : AppFormatter.signedPercent(ratio, fractionLength: fractionLength)
        return .change(text, direction: direction)
    }

    static func change(_ text: String, direction: MarketDirection) -> ShareCardPill {
        ShareCardPill(text: text, accessory: .change(direction))
    }
}

private struct ShareCardPillLabel: View {
    @Environment(\.marketColors) private var market
    @Environment(\.shareCardStyle) private var style
    let pill: ShareCardPill
    let emphasis: ShareCardEmphasis

    private var fontSize: CGFloat { emphasis == .large ? 21 : 13 }

    private var textColor: Color {
        if case .change(let direction) = pill.accessory {
            return market.color(for: direction, neutral: style.secondaryText)
        }
        return pill.tint ?? style.secondaryText
    }

    var body: some View {
        HStack(spacing: 5) {
            switch pill.accessory {
            case .change(let direction):
                Image(systemName: direction.symbolName)
                    .font(.system(size: fontSize - 2, weight: .bold))
            case .dot(let color):
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
            case nil:
                EmptyView()
            }

            Text(pill.text)
                .font(.system(size: fontSize, weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, emphasis == .large ? 15 : 10)
        .frame(height: emphasis == .large ? 40 : 26)
        .background(style.pillBackground, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }
}

struct ShareCardHero: View {
    @Environment(\.sharePosterFormat) private var format
    @Environment(\.shareCardStyle) private var style
    var caption: String?
    let value: String
    let valueTint: Color
    var pills: [ShareCardPill] = []
    var footnote: String?
    var emphasis: ShareCardEmphasis = .standard

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let caption {
                Text(caption)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(style.metricTitleText)
                    .lineLimit(1)
            }

            if pills.isEmpty {
                valueText
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        valueText
                        VStack(alignment: .leading, spacing: 6) {
                            pillLabels
                        }
                    }

                    VStack(alignment: .leading, spacing: emphasis == .large ? 10 : 6) {
                        valueText
                        HStack(spacing: 6) {
                            pillLabels
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let footnote, !footnote.isEmpty {
                Text(footnote)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(style.metricTitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
                    .padding(.top, 4)
            }
        }
    }

    private var valueText: some View {
        Text(value)
            .font(.system(size: emphasis.valueSize(for: format), weight: .black, design: .rounded))
            .monospacedDigit()
            .tracking(-1.5)
            .foregroundStyle(valueTint)
            .lineLimit(1)
            .minimumScaleFactor(0.45)
    }

    private var pillLabels: some View {
        ForEach(Array(pills.enumerated()), id: \.offset) { _, pill in
            ShareCardPillLabel(pill: pill, emphasis: emphasis)
        }
    }
}

struct ShareCardMetric {
    let title: String
    let value: String
    var tint: Color?
}

struct ShareCardMetricRow: View {
    @Environment(\.shareCardStyle) private var style
    let metrics: [ShareCardMetric]
    var emphasis: ShareCardEmphasis = .standard

    private var isLarge: Bool { emphasis == .large }
    private var horizontalPadding: CGFloat {
        if isLarge { return 20 }
        return metrics.count >= 4 ? 10 : 14
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(metrics.enumerated()), id: \.offset) { index, metric in
                if index > 0 {
                    ShareCardDivider(axis: .vertical)
                        .padding(.vertical, 12)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(metric.title)
                        .font(.system(size: isLarge ? 13 : 11, weight: .bold, design: .rounded))
                        .foregroundStyle(style.metricTitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    Text(metric.value)
                        .font(.system(size: isLarge ? 26 : 17, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(metric.tint ?? style.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.56)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, isLarge ? 18 : 13)
                .padding(.horizontal, horizontalPadding)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ShareCardMetricList: View {
    @Environment(\.shareCardStyle) private var style
    let metrics: [ShareCardMetric]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(metrics.enumerated()), id: \.offset) { index, metric in
                if index > 0 {
                    ShareCardDivider()
                        .padding(.horizontal, 20)
                }

                HStack(spacing: 16) {
                    Text(metric.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(style.metricTitleText)

                    Spacer(minLength: 0)

                    Text(metric.value)
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(metric.tint ?? style.primaryText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 20)
                .frame(height: 56)
            }
        }
    }
}

struct ShareCardMetricStrip: View {
    let metrics: [ShareCardMetric]
    var emphasis: ShareCardEmphasis = .standard

    var body: some View {
        ShareCardMetricRow(metrics: metrics, emphasis: emphasis)
            .shareCardSurface(cornerRadius: 20)
    }
}

struct ShareCardDivider: View {
    @Environment(\.shareCardStyle) private var style
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(style.divider)
            .frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
    }
}

private struct ShareCardSurface: ViewModifier {
    @Environment(\.shareCardStyle) private var style
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(style.metricBackground, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(style.metricBorder, lineWidth: 1)
            }
    }
}

extension View {
    func shareCardSurface(cornerRadius: CGFloat = 22) -> some View {
        modifier(ShareCardSurface(cornerRadius: cornerRadius))
    }
}

struct ShareCardStatement<Detail: View>: View {
    let accentTint: Color
    let timestampText: String
    let title: ShareCardTitle
    let hero: ShareCardHero
    @ViewBuilder let detail: Detail

    var body: some View {
        ShareCardScaffold(accentTint: accentTint, timestampText: timestampText, arrangement: .stacked) {
            title
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                hero
                Spacer(minLength: 0)
                detail
            }
        }
    }
}
