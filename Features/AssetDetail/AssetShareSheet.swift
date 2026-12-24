import SwiftUI

struct AssetSharePayload: Identifiable {
    let id = UUID()
    let symbol: String
    let displayName: String
    let exchange: String
    let assetClass: String
    let range: AssetChartRange
    let chartModel: AssetShareChartModel
    let currentPrice: Double?
    let priceChange: Double?
    let percentChange: Double?
    let isPositive: Bool
    let open: Double?
    let high: Double?
    let low: Double?
    let volume: Double?
    let updatedAt: Date?
    let capturedAt: Date
    let showsTradeMarkers: Bool

    @MainActor
    init(store: AssetDetailStore, showsTradeMarkers: Bool? = nil, capturedAt: Date = .now) {
        let model = store.chartRenderModels.line
        let fallbackModel = store.chartRenderModels.model(for: store.effectiveChartMode)
        let activeModel = model.points.isEmpty ? fallbackModel : model
        let periodChange = Self.priceChange(for: store, model: activeModel)
        let shouldShowMarkers = showsTradeMarkers ?? store.showsTradeMarkers
        let resolvedMarkers: [FinancialChartTradeMarker]
        if shouldShowMarkers {
            if !store.chartTradeMarkers.markers.isEmpty {
                resolvedMarkers = store.chartTradeMarkers.markers
            } else if !store.currentTradeExecutions.isEmpty, !activeModel.financialPoints.isEmpty {
                resolvedMarkers = AssetTradeMarkerMapper.map(
                    executions: store.currentTradeExecutions,
                    onto: activeModel.financialPoints,
                    range: store.selectedRange
                ).markers
            } else {
                resolvedMarkers = []
            }
        } else {
            resolvedMarkers = []
        }
        self.showsTradeMarkers = shouldShowMarkers
        symbol = store.symbol
        displayName = store.displayName
        exchange = store.exchangeText
        assetClass = store.assetClassText
        range = store.selectedRange
        chartModel = AssetShareChartModel(renderModel: activeModel, tradeMarkers: resolvedMarkers)
        currentPrice = store.currentPrice ?? activeModel.points.last?.close
        priceChange = periodChange.change
        percentChange = periodChange.percentChange
        isPositive = periodChange.isPositive
        open = store.dayOpen
        high = store.dayHigh
        low = store.dayLow
        volume = store.dayVolume
        updatedAt = store.lastEventDate ?? store.lastUpdatedAt
        self.capturedAt = capturedAt
    }

    @MainActor
    private static func priceChange(
        for store: AssetDetailStore,
        model: AssetChartRenderModel
    ) -> AssetSharePriceChange {
        if store.selectedRange == .oneDay {
            return AssetSharePriceChange(
                change: store.todayPriceChange,
                percentChange: store.todayPercentChange,
                isPositive: store.isTodayPositive
            )
        }

        if let periodChange = model.periodPriceChange {
            return AssetSharePriceChange(
                change: periodChange.change,
                percentChange: periodChange.percentChange,
                isPositive: model.isPeriodPositive
            )
        }

        return AssetSharePriceChange(
            change: store.priceChange,
            percentChange: store.percentChange,
            isPositive: store.isPositive
        )
    }
}

struct AssetShareChartModel {
    private static let maximumPointCount = 180

    let series: FinancialChartSeries
    let priceChangeBaseline: Double?

    init(
        renderModel: AssetChartRenderModel,
        tradeMarkers: [FinancialChartTradeMarker] = []
    ) {
        let sampled = FinancialChartDownsampler.lttb(
            renderModel.financialPoints[...],
            targetCount: Self.maximumPointCount
        )
        series = FinancialChartSeries(
            kind: .area,
            points: sampled,
            xDomain: renderModel.xDomain,
            baselinePolicy: .none,
            yScaleConfig: .sparkline,
            allowsZoomAndPan: false,
            tradeMarkers: tradeMarkers
        )
        priceChangeBaseline = renderModel.priceChangeBaseline
    }
}

struct AssetShareSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let payload: AssetSharePayload
    var store: AssetDetailStore?

    @State private var markerPreferenceSnapshot: AssetSharePayload?

    @MainActor
    private func resolvedPayloadForRender() -> AssetSharePayload {
        let current = markerPreferenceSnapshot ?? payload
        guard let store, current.showsTradeMarkers != app.showsChartTradeMarkers else {
            return current
        }

        let refreshed = AssetSharePayload(
            store: store,
            showsTradeMarkers: app.showsChartTradeMarkers
        )
        markerPreferenceSnapshot = refreshed
        return refreshed
    }

    var body: some View {
        SharePosterSheet(
            title: L10n.AssetShare.title,
            previewAccessibility: L10n.AssetShare.previewAccessibility,
            sharePreviewTitle: L10n.AssetShare.sharePreviewTitle(symbol: payload.symbol, locale: locale),
            contentID: "\(payload.id)-\(app.showsChartTradeMarkers)",
            card: { AssetShareCard(payload: resolvedPayloadForRender()) }
        )
    }
}

struct AssetShareCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.shareCardStyle) private var style
    let payload: AssetSharePayload

    private var tint: Color {
        payload.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    var body: some View {
        let subtitle: String? = payload.displayName.isEmpty || payload.displayName == AppFormatter.placeholder
            ? nil
            : payload.displayName

        ShareCardScaffold(
            accentTint: tint,
            timestampText: ShareCardFooter.timestamp(payload.updatedAt ?? payload.capturedAt, locale: locale)
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ShareCardTitle(
                    title: payload.symbol,
                    badges: [payload.exchange, payload.assetClass].filter { $0 != AppFormatter.placeholder },
                    subtitle: subtitle
                )

                ShareCardHero(
                    value: AppFormatter.price(payload.currentPrice, category: .stock),
                    valueTint: style.primaryText,
                    pills: pills,
                    footnote: "\(payload.range.title) · \(payload.range.performanceLabel(locale: locale))"
                )
                .padding(.top, 10)

                ShareCardSummaryGap(spacing: 16)

                ShareCardMetricStrip(metrics: metrics)
            }
        } detail: {
            AssetShareSparklineChart(model: payload.chartModel, tint: tint)
        }
    }

    private var pills: [ShareCardPill] {
        let parts = [
            payload.priceChange.map { AppFormatter.signedMoney($0) },
            payload.percentChange.map { AppFormatter.signedPercent($0) }
        ].compactMap { $0 }
        guard !parts.isEmpty else {
            return []
        }
        return [
            .change(
                parts.joined(separator: " "),
                isPositive: payload.isPositive,
                tint: tint
            )
        ]
    }

    private var metrics: [ShareCardMetric] {
        [
            ShareCardMetric(
                title: L10n.AssetShare.open(locale: locale),
                value: AppFormatter.price(payload.open, category: .stock)
            ),
            ShareCardMetric(
                title: L10n.AssetShare.high(locale: locale),
                value: AppFormatter.price(payload.high, category: .stock)
            ),
            ShareCardMetric(
                title: L10n.AssetShare.low(locale: locale),
                value: AppFormatter.price(payload.low, category: .stock)
            ),
            ShareCardMetric(
                title: L10n.AssetShare.volume(locale: locale),
                value: AssetShareNumber.compact(payload.volume, locale: locale)
            )
        ]
    }
}

private struct AssetShareSparklineChart: View {
    @Environment(\.shareCardStyle) private var style
    private static let shareMarkerInsets = FinancialChartInsets(top: 26, leading: 14, bottom: 26, trailing: 16)
    private static let shareMarkerScale: CGFloat = 1.42

    let model: AssetShareChartModel
    let tint: Color

    var body: some View {
        let hasMarkers = !model.series.tradeMarkers.isEmpty

        StaticSparklineChartView(
            series: model.series,
            style: FinancialChartStyle(
                lineColor: tint.opacity(0.92),
                positiveColor: AppTheme.ColorToken.positive,
                negativeColor: AppTheme.ColorToken.negative,
                areaTopOpacity: style.chartFillOpacity,
                areaBottomOpacity: 0.01,
                lineWidth: 4.5,
                lineHighlightColor: style.chartHighlight,
                lineHighlightWidth: 1.4,
                gridColor: style.chartGrid,
                showsGrid: true,
                showsVolume: false,
                showsEndpointPulse: false,
                interpolation: .monotone
            ),
            insets: hasMarkers ? Self.shareMarkerInsets : .sparkline,
            showsEndpointDot: true,
            tradeMarkerScale: Self.shareMarkerScale,
            markerCutoutColor: style.chartMarkerCutout
        )
    }
}

private struct AssetSharePriceChange {
    let change: Double?
    let percentChange: Double?
    let isPositive: Bool
}

private enum AssetShareNumber {
    static func compact(_ value: Double?, locale: Locale) -> String {
        guard let value else {
            return AppFormatter.placeholder
        }

        return value.formatted(.number.notation(.compactName).precision(.fractionLength(0...2)).locale(locale))
    }
}
