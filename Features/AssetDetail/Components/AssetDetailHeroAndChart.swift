import SwiftUI

struct AssetIdentityHeader: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let store: AssetDetailStore
    let signals: SymbolSignals?
    let openSignal: (SignalHint) -> Void
    @State private var showsMarketStatusSheet = false

    private var hint: SignalHint? {
        app.signalHint(symbol: store.symbol, signals: signals, livePrice: store.currentPrice)
    }

    private var hintCandidate: SignalHint? {
        app.signalHintCandidate(signals: signals, livePrice: store.currentPrice)
    }

    private var companyNameLabel: some View {
        AppMarqueeText(
            store.displayName,
            font: .title2.weight(.semibold),
            foregroundColor: .primary
        )
    }

    private func hintCapsule(_ hint: SignalHint) -> some View {
        SignalHintCapsule(
            hint: hint,
            open: { openSignal(hint) },
            dismiss: { app.dismissSignalHint(hint) }
        )
    }

    private var hintHoldingsTaskID: String {
        let connected = (app.vicuSession?.connections ?? [])
            .filter(\.oauthConnected)
            .map(\.id)
            .sorted()
            .joined(separator: ",")
        return "\(hintCandidate?.signalID ?? "none")-\(app.pageCacheScopeID ?? "none")-\(connected)"
    }

    var body: some View {
        let hint = hint
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 7) {
                Text(verbatim: store.symbol)
                    .font(.title.weight(.bold))
                    .monospaced()
                    .foregroundStyle(.primary)

                if let exchangeText {
                    Text(verbatim: "·")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color(.tertiaryLabel))

                    Text(verbatim: exchangeText)
                        .font(.subheadline.weight(.bold))
                }

                if let status = store.marketDataStatus {
                    Button {
                        showsMarketStatusSheet = true
                    } label: {
                        AssetMarketDataStatusPill(status: status, locale: locale)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 2)
                } else {
                    MarketSessionTimelineView(
                        timeline: store.sessionTimeline,
                        selectedDate: nil,
                        style: .dot,
                        dotSize: 9
                    )
                    .padding(.leading, 2)
                }
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)

            Group {
                if let hint {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            companyNameLabel
                                .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                            hintCapsule(hint)
                                .padding(.vertical, -10)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            companyNameLabel
                            hintCapsule(hint)
                                .padding(.vertical, -6)
                        }
                    }
                    .transition(.opacity)
                } else {
                    companyNameLabel
                }
            }
            .animation(.easeOut(duration: 0.15), value: hint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: hintHoldingsTaskID) {
            guard hintCandidate != nil else { return }
            await app.loadOtherAccountHoldings()
        }
        .sheet(isPresented: $showsMarketStatusSheet) {
            if let status = store.marketDataStatus {
                AssetMarketDataStatusSheet(
                    status: status,
                    feed: store.feed,
                    locale: locale
                )
            }
        }
    }

    private var exchangeText: String? {
        store.exchangeText == AppFormatter.placeholder ? nil : store.exchangeText
    }
}

private struct AssetMarketDataStatusPill: View {
    let status: AssetMarketDataStatus
    let locale: Locale

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(dotTint)
                .frame(width: 6, height: 6)

            Text(status.pillTitle(locale: locale))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(.secondarySystemFill).opacity(0.75), in: Capsule())
        .contentShape(Capsule())
    }

    private var dotTint: Color {
        switch status {
        case .liveRegular:
            AppTheme.ColorToken.positive
        case .liveExtended(let session, _):
            switch session {
            case .preMarket:
                Color.yellow
            case .afterHours:
                Color.orange
            case .overnight:
                Color.indigo
            }
        case .extendedUnavailable, .closed:
            Color(.tertiaryLabel)
        }
    }
}

private struct AssetMarketDataStatusSheet: View {
    let status: AssetMarketDataStatus
    let feed: AlpacaMarketDataFeed
    let locale: Locale

    var body: some View {
        AppActionSheetContainer(
            title: L10n.MarketDataStatus.sheetTitle(locale: locale),
            minHeight: 200,
            maxHeight: 380,
            fallbackHeight: 230,
            allowsLargeDetent: false
        ) {
            VStack(alignment: .leading, spacing: 12) {
                AppSheetInfoCard(
                    items: [
                        AppSheetInfoItem(
                            title: L10n.MarketDataStatus.sessionLabel(locale: locale),
                            value: status.sessionDisplayTitle(locale: locale),
                            tint: statusDotTint,
                            showsStatusDot: true
                        ),
                        AppSheetInfoItem(
                            title: L10n.MarketDataStatus.feedLabel(locale: locale),
                            value: feedDisplayName
                        ),
                        AppSheetInfoItem(
                            title: L10n.MarketDataStatus.chartBasisLabel(locale: locale),
                            value: status.isLive
                                ? L10n.MarketDataStatus.chartLive(locale: locale)
                                : L10n.MarketDataStatus.chartPreviousRegular(locale: locale)
                        )
                    ]
                )

                if let footnoteText {
                    Text(footnoteText)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 4)
        }
    }

    private var statusDotTint: Color {
        switch status {
        case .liveRegular:
            AppTheme.ColorToken.positive
        case .liveExtended(let session, _):
            switch session {
            case .preMarket:
                Color.yellow
            case .afterHours:
                Color.orange
            case .overnight:
                Color.indigo
            }
        case .extendedUnavailable, .closed:
            Color(.secondaryLabel)
        }
    }

    private var feedDisplayName: String {
        switch feed {
        case .iex:
            L10n.MarketDataStatus.feedIEX(locale: locale)
        case .sip:
            L10n.MarketDataStatus.feedSIP(locale: locale)
        case .delayedSIP:
            L10n.MarketDataStatus.feedDelayedSIP(locale: locale)
        case .boats, .overnight:
            status.isLive
                ? L10n.MarketDataStatus.feedOvernight(locale: locale)
                : L10n.MarketDataStatus.feedIEX(locale: locale)
        case .vicuServer:
            L10n.MarketDataStatus.feedVicuServer(locale: locale)
        }
    }

    private var footnoteText: String? {
        switch status {
        case .extendedUnavailable(_, let activeFeed):
            activeFeed == .vicuServer ? nil : L10n.MarketDataStatus.iexFootnote(locale: locale)
        case .liveExtended(let session, let activeFeed)
            where session == .overnight && (activeFeed == .overnight || activeFeed == .boats):
            L10n.MarketDataStatus.overnightFootnote(locale: locale)
        case .closed, .liveRegular, .liveExtended:
            nil
        }
    }
}

struct AssetHeroChartInteractionSection: View {
    let store: AssetDetailStore
    @State private var chartSelection: AssetChartSelection?
    @State private var isChartScrubbing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            AssetPriceHeroSection(store: store, chartSelection: chartSelection)
            AssetChartSection(
                store: store,
                chartSelection: $chartSelection,
                isChartScrubbing: $isChartScrubbing
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AssetPriceHeroSection: View {
    @Environment(\.locale) private var locale
    let store: AssetDetailStore
    let chartSelection: AssetChartSelection?

    var body: some View {
        let isScrubbing = chartSelection != nil
        let primaryLine = resolvedPrimaryChangeLine
        let secondaryExtendedLine = resolvedSecondaryExtendedLine
        let selectedTradeMarkers = (chartSelection != nil && store.showsTradeMarkers)
            ? store.tradeMarkers(for: chartSelection!.point)
            : []

        VStack(alignment: .leading, spacing: 4) {
            AppPriceText(
                displayedPrice,
                priceCategory: .stock,
                font: .system(size: 48, weight: .medium, design: .rounded),
                minimumScaleFactor: 0.72,
                isAnimated: !isScrubbing,
                animationDuration: 0.18
            )

            VStack(alignment: .leading, spacing: 2) {
                AssetPriceChangeLine(
                    change: primaryLine.change,
                    percent: primaryLine.percent,
                    label: primaryLine.label,
                    isPositive: primaryLine.isPositive
                )

                if let secondaryExtendedLine {
                    AssetPriceChangeLine(
                        change: secondaryExtendedLine.change,
                        percent: secondaryExtendedLine.percent,
                        label: secondaryExtendedLine.label,
                        isPositive: secondaryExtendedLine.isPositive
                    )
                } else if !selectedTradeMarkers.isEmpty {
                    AssetChartTradeSelectionLine(markers: selectedTradeMarkers)
                } else {
                    AssetPriceChangeLine(
                        change: nil,
                        percent: nil,
                        label: "Placeholder",
                        isPositive: true
                    )
                    .hidden()
                }
            }
            .frame(height: 38, alignment: .top)
            .transaction { transaction in
                if isScrubbing {
                    transaction.animation = nil
                }
            }
        }
        .redacted(reason: store.isLoading ? .placeholder : [])
    }

    private struct ChangeLineData {
        let change: Double?
        let percent: Double?
        let label: String?
        let isPositive: Bool
    }

    private var resolvedPrimaryChangeLine: ChangeLineData {
        if let chartSelection {
            let selectedChange = store.selectedPriceChange(for: chartSelection)
            return ChangeLineData(
                change: selectedChange.change,
                percent: selectedChange.percentChange,
                label: nil,
                isPositive: selectedChange.isPositive
            )
        }

        if store.selectedRange != .oneDay,
           let periodChange = store.chartRenderModels.line.periodPriceChange {
            return ChangeLineData(
                change: periodChange.change,
                percent: periodChange.percentChange,
                label: store.selectedRange.performanceLabel(locale: locale),
                isPositive: periodChange.isPositive
            )
        }

        return ChangeLineData(
            change: store.todayPriceChange,
            percent: store.todayPercentChange,
            label: store.isOneDayLive
                ? L10n.Chart.rangeToday(locale: locale)
                : L10n.Chart.rangeLastSession(locale: locale),
            isPositive: store.isTodayPositive
        )
    }

    private var resolvedSecondaryExtendedLine: ChangeLineData? {
        guard chartSelection == nil,
              store.selectedRange == .oneDay,
              let extendedSession = store.extendedSession,
              let extendedChange = store.extendedPriceChange else {
            return nil
        }

        return ChangeLineData(
            change: extendedChange,
            percent: store.extendedPercentChange,
            label: store.extendedSessionTitle(locale: locale) ?? extendedSession.title(locale: locale),
            isPositive: extendedChange >= 0
        )
    }

    private var displayedPrice: Double? {
        chartSelection?.point.close ?? store.currentPrice
    }
}

private struct AssetChartSection: View {
    @Environment(AppModel.self) private var app
    let store: AssetDetailStore
    @Binding var chartSelection: AssetChartSelection?
    @Binding var isChartScrubbing: Bool

    @State private var cachedScrubAxisDates: [Date?] = []
    @State private var cachedScrubAxisRange: AssetChartRange = .oneDay
    @State private var cachedScrubAxisTicks: [String] = []

    private static let linePlotHeight: CGFloat = 228
    private static let candlePlotHeight: CGFloat = 272
    private static let timelineHeight: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottom) {
                AssetPriceChart(
                    model: store.chartRenderModels.model(for: store.effectiveChartMode),
                    isLoading: store.isLoadingChart,
                    range: store.selectedRange,
                    isLive: store.isOneDayLive,
                    usesMutedHistoricalTintWhenNotLive: true,
                    tradeMarkers: store.chartDisplayMarkers,
                    selection: $chartSelection,
                    isScrubbing: $isChartScrubbing
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if store.selectedRange == .oneDay {
                    MarketSessionTimelineView(
                        timeline: store.sessionTimeline,
                        selectedDate: chartSelection?.point.date
                    )
                    .frame(height: Self.timelineHeight)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                    .opacity(isChartScrubbing ? 1 : 0)
                    .animation(.easeOut(duration: 0.16), value: isChartScrubbing)
                    .allowsHitTesting(false)
                }
            }
            .frame(height: resolvedPlotHeight)
            .animation(.snappy(duration: 0.22), value: store.effectiveChartMode)

            ZStack {
                HStack(spacing: 8) {
                    AssetRangePicker(selection: store.selectedRange) { range in
                        chartSelection = nil
                        isChartScrubbing = false
                        app.preferences[AppConfigurationKeys.Chart.assetDetailRange] = range
                        store.selectRange(range)
                    }

                    AssetChartModePicker(
                        selection: Binding(
                            get: { store.chartMode },
                            set: { store.selectChartMode($0) }
                        ),
                        supportsCandles: store.selectedRange != .oneDay,
                        showsTradeMarkers: app.activeAccountContext == nil
                            ? nil
                            : Binding(
                                get: { app.showsChartTradeMarkers },
                                set: { app.showsChartTradeMarkers = $0 }
                            ),
                        showsSignalMarkers: store.asset?.assetClass == "us_equity"
                            ? Binding(
                                get: { app.showsChartSignalMarkers },
                                set: { app.showsChartSignalMarkers = $0 }
                            )
                            : nil
                    )
                }
                .opacity(isChartScrubbing ? 0 : 1)
                .allowsHitTesting(!isChartScrubbing)

                if isChartScrubbing, !cachedScrubAxisTicks.isEmpty {
                    FinancialChartTimeAxisStrip(labels: cachedScrubAxisTicks)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.16), value: isChartScrubbing)
        }
        .onChange(of: chartSelection?.axisDates) { _, nextDates in
            syncScrubAxisTicks(for: nextDates ?? [], range: store.selectedRange)
        }
        .onChange(of: store.selectedRange) { _, nextRange in
            if isChartScrubbing {
                syncScrubAxisTicks(for: chartSelection?.axisDates ?? [], range: nextRange)
            } else {
                cachedScrubAxisDates = []
                cachedScrubAxisTicks = []
            }
        }
    }

    private func syncScrubAxisTicks(for dates: [Date?], range: AssetChartRange) {
        if dates == cachedScrubAxisDates && range == cachedScrubAxisRange {
            return
        }
        cachedScrubAxisDates = dates
        cachedScrubAxisRange = range
        cachedScrubAxisTicks = dates.map { date in
            date.map { AssetChartDateLabelFormatter.axisTick(from: $0, range: range) } ?? ""
        }
    }

    private var resolvedPlotHeight: CGFloat {
        store.effectiveChartMode == .candles ? Self.candlePlotHeight : Self.linePlotHeight
    }
}
