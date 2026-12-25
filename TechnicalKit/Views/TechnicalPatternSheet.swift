import SwiftUI

struct TechnicalPatternSheet: View {
    @Environment(\.marketColors) private var market
    @Environment(\.locale) private var locale

    private let symbol: String
    private let pattern: TechnicalPattern
    private let figure: TechnicalPatternFigure

    @State private var selection: FinancialChartSelection?
    @State private var isScrubbing = false

    private static let chartHeight: CGFloat = 280

    init(symbol: String, pattern: TechnicalPattern, bars: [TechnicalBar]) {
        self.symbol = symbol
        self.pattern = pattern
        figure = TechnicalPatternFigure(pattern: pattern, bars: bars)
    }

    private var title: String {
        TechnicalPatternText.title(pattern.kind, locale: locale)
    }

    var body: some View {
        AppActionSheetContainer(
            title: "\(symbol) \(title)" as String,
            fallbackHeight: 600,
            allowsLargeDetent: true
        ) {
            VStack(spacing: AppTheme.Spacing.group) {
                VStack(alignment: .leading, spacing: 10) {
                    header
                        .padding(.horizontal, 4)
                    chart
                        .frame(height: Self.chartHeight)
                }
                .padding(12)
                .background(cardBackground)

                if !pattern.levels.isEmpty {
                    details
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .background(cardBackground)
                }
            }
            .padding(.bottom, AppTheme.Spacing.group)
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            .fill(AppTheme.ColorToken.groupedSurface)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(selection.map { TechnicalPatternText.price($0.point.close) }
                ?? TechnicalPatternText.stage(pattern, locale: locale))
                .font(.title.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(selection.map { scrubText($0.point) }
                ?? TechnicalPatternText.dateRange(figure, locale: locale))
                .font(AppTypography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        let series = figure.series(
            priceLabel: TechnicalPatternText.price,
            dateLabel: { TechnicalPatternText.shortDate($0, locale: locale) }
        )
        let longestLabel = series.annotations.priceLevels.map(\.label.count).max() ?? 0
        return FinancialChartView(
            series: series,
            style: FinancialChartStyle(market: market, showsEndpointPulse: false),
            insets: FinancialChartInsets(
                top: 16,
                leading: 6,
                bottom: 30,
                trailing: max(CGFloat(longestLabel) * 6.8 + 10, 44)
            ),
            selection: $selection,
            isScrubbing: $isScrubbing
        ) { _ in "" }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.Technicals.format(
            "chart.accessibility",
            locale: locale,
            title,
            TechnicalPatternText.stage(pattern, locale: locale),
            TechnicalPatternText.dateRange(figure, locale: locale)
        ))
    }

    private var details: some View {
        VStack(spacing: 0) {
            ForEach(Array(pattern.levels.enumerated()), id: \.offset) { index, level in
                if index > 0 { AppSheetDivider() }
                row(level)
            }
        }
    }

    private func row(_ level: TechnicalPatternLevel) -> some View {
        let titleView = HStack(spacing: 8) {
            if let style = averageStyle(level.kind) {
                Capsule()
                    .fill(style)
                    .frame(width: 14, height: 2)
                    .accessibilityHidden(true)
            }
            Text(TechnicalPatternText.level(level.kind, of: pattern, locale: locale))
        }
        let priceView = Text(TechnicalPatternText.price(level.price))
            .fontWeight(.medium)
            .foregroundStyle(level.kind == .invalidation ? AppTheme.ColorToken.warning : .primary)
        let percentView: String? = figure.bars.last.flatMap { last in
            last.close > 0 ? AppFormatter.signedPercent(level.price / last.close - 1, fractionLength: 1) : nil
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                titleView
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let percentView {
                    Text(percentView)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                priceView
                    .lineLimit(1)
                    .frame(minWidth: 72, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 4) {
                titleView
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        if let percentView {
                            Text(percentView)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        Spacer(minLength: 8)
                        priceView
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        priceView
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if let percentView {
                            Text(percentView)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                }
            }
            .padding(.vertical, 10)
        }
        .font(AppTypography.rowMeta)
        .monospacedDigit()
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func averageStyle(_ kind: TechnicalPatternLevel.Kind) -> Color? {
        switch kind {
        case .fastAverage: Color(.label)
        case .slowAverage: Color(.secondaryLabel)
        default: nil
        }
    }

    private func scrubText(_ point: FinancialChartPoint) -> String {
        let prices = L10n.Signals.format(
            "interval.ohl",
            locale: locale,
            TechnicalPatternText.price(point.open),
            TechnicalPatternText.price(point.high),
            TechnicalPatternText.price(point.low)
        )
        return "\(TechnicalPatternText.date(point.date, locale: locale))  \(prices)"
    }
}
