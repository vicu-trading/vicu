import SwiftUI

struct OptionTradeRequest: Hashable {
    private let id = UUID()
    let store: OptionTradeStore

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct OptionDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @State private var store: OptionDetailStore
    @State private var chartSelection: AssetChartSelection?
    @State private var isChartScrubbing = false
    @State private var tradeRequest: OptionTradeRequest?
    private let presentTrade: ((OptionTradeRequest) -> Void)?

    init(
        contractSymbol: String,
        initialSnapshot: AlpacaOptionSnapshot? = nil,
        presentTrade: ((OptionTradeRequest) -> Void)? = nil
    ) {
        self.presentTrade = presentTrade
        _store = State(initialValue: OptionDetailStore(contractSymbol: contractSymbol, initialSnapshot: initialSnapshot))
    }

    var body: some View {
        AppInfiniteScrollView(
            spacing: 20,
            canLoadMore: false,
            isLoadingMore: false,
            loadMoreTrigger: false,
            loadMore: {}
        ) {
            if !app.canBrowseMarkets {
                ContentUnavailableView(
                    "acct.noTrading",
                    systemImage: "building.columns",
                    description: Text(L10n.string("acct.connectBrokerDetail", locale: locale))
                )
                .frame(maxWidth: .infinity, minHeight: 420)
            } else if !store.hasInitialContent && store.isLoadingSnapshot {
                OptionDetailSkeleton()
            } else {
                OptionDetailContent(
                    store: store,
                    chartSelection: $chartSelection,
                    isChartScrubbing: $isChartScrubbing
                )
            }
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .globalNotice()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if app.canBrowseMarkets && store.hasInitialContent {
                OptionDetailTradeBar(
                    requiresBrokerAccount: app.activeAccountContext == nil,
                    connectBroker: { app.requireBrokerAccount() },
                    openTrade: { intent in
                        guard app.requireBrokerAccount() else {
                            return
                        }
                        let request = OptionTradeRequest(store: OptionTradeStore(
                            contractSymbol: store.descriptor.symbol,
                            initialIntent: intent,
                            initialSnapshotModel: store.snapshotModel
                        ))
                        if let presentTrade {
                            presentTrade(request)
                        } else {
                            tradeRequest = request
                        }
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationDestination(item: $tradeRequest) { request in
            OptionTradeView(presentedStore: request.store)
        }
        .navigationTitle(store.descriptor.underlyingSymbol)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            store.setShowsTradeMarkers(app.showsChartTradeMarkers)
            store.start(app: app)
        }
        .onChange(of: app.showsChartTradeMarkers) { _, isEnabled in
            store.setShowsTradeMarkers(isEnabled)
        }
        .onChange(of: app.pageCacheScopeID) { oldScope, newScope in
            if oldScope != newScope {
                chartSelection = nil
                isChartScrubbing = false
                store.handleAccountContextChanged()
            }
        }
        .vicuRefreshable(isLoading: store.isLoadingSnapshot || store.isLoadingChart) {
            store.reloadAll(forceReload: true)
        }
        .onChange(of: store.snapshotErrorMessage) { _, message in
            showErrorMessage(message)
        }
        .onChange(of: store.chartErrorMessage) { _, message in
            showErrorMessage(message)
        }
        .onDisappear {
            store.stop()
        }
    }

    private func showErrorMessage(_ message: String?) {
        guard let message else {
            return
        }

        toastCenter.showErrorMessage(message)
    }
}

private struct OptionDetailContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    let store: OptionDetailStore
    @Binding var chartSelection: AssetChartSelection?
    @Binding var isChartScrubbing: Bool

    var body: some View {
        AdaptiveColumns(spacing: 20) {
            Group {
                OptionDetailHeader(model: store.snapshotModel)

                OptionPriceHeroSection(store: store, chartSelection: $chartSelection)
                if app.isBrokerFeatureEnabled(.optionCharts) {
                    OptionChartSection(
                        store: store,
                        chartSelection: $chartSelection,
                        isChartScrubbing: $isChartScrubbing
                    )
                }
            }
            .adaptiveColumn(.leading)

            Group {
                OptionQuoteSection(model: store.snapshotModel)
                OptionMetricsSection(title: store.snapshotModel.metricsTitle, metrics: store.snapshotModel.metrics)
                OptionMetricsSection(title: L10n.AssetDetail.optionContractTitle, metrics: store.snapshotModel.specs(locale: locale))
            }
            .adaptiveColumn(.trailing)
        }
    }
}

private struct OptionDetailHeader: View {
    @Environment(\.locale) private var locale
    let model: OptionDetailSnapshotModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.descriptor.symbol)
                        .font(.title3.monospaced().weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.68)

                    Text(verbatim: "\(model.descriptor.expirationText(locale: locale))  \(model.descriptor.strikeText)")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(model.descriptor.typeText(locale: locale))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(model.typeTint)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(model.typeTint.opacity(0.10), in: Capsule())
            }

            Label(L10n.AssetDetail.optionDelayedNotice, systemImage: "clock.badge.exclamationmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.76)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OptionPriceHeroSection: View {
    @Environment(\.locale) private var locale
    let store: OptionDetailStore
    @Binding var chartSelection: AssetChartSelection?

    var body: some View {
        let displayPrice = chartSelection?.point.close ?? store.snapshotModel.displayPrice

        VStack(alignment: .leading, spacing: 4) {
            AppPriceText(
                displayPrice,
                priceCategory: .option,
                font: .system(size: 44, weight: .medium, design: .rounded),
                minimumScaleFactor: 0.72,
                isAnimated: true,
                animationDuration: chartSelection == nil ? 0.18 : 0.08
            )

            VStack(alignment: .leading, spacing: 2) {
                if let chartSelection {
                    let selectedChange = store.selectedPriceChange(for: chartSelection)
                    AssetPriceChangeLine(
                        change: selectedChange.change,
                        percent: selectedChange.percentChange,
                        label: nil
                    )

                    if store.showsTradeMarkers {
                        let selectedMarkers = store.tradeMarkers(for: chartSelection.point)
                        if !selectedMarkers.isEmpty {
                            AssetChartTradeSelectionLine(markers: selectedMarkers)
                        }
                    }
                } else if let periodChange = store.chartRenderModels.model(for: store.effectiveChartMode).periodPriceChange {
                    AssetPriceChangeLine(
                        change: periodChange.change,
                        percent: periodChange.percentChange,
                        label: store.selectedRange.performanceLabel(locale: locale)
                    )
                } else {
                    Text(L10n.AssetDetail.optionUpdated(store.snapshotModel.updatedText(locale: locale), locale: locale))
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(height: 34, alignment: .top)
        }
        .redacted(reason: store.isLoadingSnapshot && store.snapshotModel.displayPrice == nil ? .placeholder : [])
    }
}

private struct OptionChartSection: View {
    @Environment(AppModel.self) private var app
    let store: OptionDetailStore
    @Binding var chartSelection: AssetChartSelection?
    @Binding var isChartScrubbing: Bool

    private static let linePlotHeight: CGFloat = 224
    private static let candlePlotHeight: CGFloat = 268

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AssetPriceChart(
                model: store.chartRenderModels.model(for: store.effectiveChartMode),
                isLoading: store.isLoadingChart,
                range: store.selectedRange,
                isLive: false,
                tradeMarkers: store.chartTradeMarkers,
                selection: $chartSelection,
                isScrubbing: $isChartScrubbing
            )
            .frame(maxWidth: .infinity)
            .frame(height: store.effectiveChartMode == .candles ? Self.candlePlotHeight : Self.linePlotHeight)
            .animation(.snappy(duration: 0.22), value: store.effectiveChartMode)

            ZStack {
                HStack(spacing: 8) {
                    AssetRangePicker(selection: store.selectedRange) { range in
                        chartSelection = nil
                        isChartScrubbing = false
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
                            )
                    )
                }
                .opacity(isChartScrubbing ? 0 : 1)
                .allowsHitTesting(!isChartScrubbing)

                if isChartScrubbing {
                    let ticks = scrubAxisTicks
                    if !ticks.isEmpty {
                        FinancialChartTimeAxisStrip(labels: ticks)
                            .transition(.opacity)
                    }
                }
            }
            .animation(.easeOut(duration: 0.16), value: isChartScrubbing)

        }
    }

    private var scrubAxisTicks: [String] {
        chartSelection?.axisDates.map { date in
            date.map { AssetChartDateLabelFormatter.axisTick(from: $0, range: store.selectedRange) } ?? ""
        } ?? []
    }
}

private struct OptionQuoteSection: View {
    @Environment(\.locale) private var locale
    let model: OptionDetailSnapshotModel

    var body: some View {
        AssetDetailSection(L10n.AssetDetail.levelOneTitle) {
            AssetLevelOneQuoteContent(
                bidPrice: model.bidPrice,
                askPrice: model.askPrice,
                bidSize: model.bidSize,
                askSize: model.askSize,
                spread: model.spread,
                sizeUnit: L10n.PositionDetail.quantityUnitContracts(locale: locale),
                priceFormatter: OptionValueText.money
            )
            .padding(14)
            .assetDetailCard()
        } trailing: {
            AssetQuoteMetaLine(
                label: L10n.MarketDataStatus.indicativeQuote(locale: locale),
                time: model.updatedText(locale: locale)
            )
        }
    }
}

private struct OptionMetricsSection: View {
    @Environment(\.locale) private var locale
    let title: LocalizedStringKey
    let metrics: [OptionDetailMetricModel]

    var body: some View {
        AssetDetailSection(title) {
            LazyVGrid(columns: AssetDetailGrid.twoColumns, spacing: 12) {
                ForEach(metrics) { metric in
                    AssetMetricTile(title: metric.metric.title(locale: locale), value: metric.value)
                }
            }
        }
    }
}

private struct OptionDetailTradeBar: View {
    @Environment(\.locale) private var locale
    let requiresBrokerAccount: Bool
    let connectBroker: () -> Void
    let openTrade: (OrderPositionIntent) -> Void

    var body: some View {
        tradeContent
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
    }

    @ViewBuilder
    private var tradeContent: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 12) {
                content(usesGlass: true)
            }
        } else {
            content(usesGlass: false)
        }
    }

    @ViewBuilder
    private func content(usesGlass: Bool) -> some View {
        if requiresBrokerAccount {
            AssetConnectBrokerButton(
                usesGlass: usesGlass,
                height: 56,
                accessibilityID: "optionDetail.connectBrokerageButton",
                connectBroker: connectBroker
            )
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 12) {
                OptionTradeIntentButton(
                    intent: .buyToOpen,
                    title: L10n.Order.sideBuyText(locale: locale),
                    tint: OrderSide.buy.tradeActionTint,
                    usesGlass: usesGlass,
                    openTrade: openTrade
                )

                OptionTradeIntentButton(
                    intent: .sellToOpen,
                    title: L10n.Order.sideSellText(locale: locale),
                    tint: OrderSide.sell.tradeActionTint,
                    usesGlass: usesGlass,
                    openTrade: openTrade
                )
            }
            .frame(height: 56)
        }
    }
}

private struct OptionTradeIntentButton: View {
    let intent: OrderPositionIntent
    let title: String
    let tint: Color
    let usesGlass: Bool
    let openTrade: (OrderPositionIntent) -> Void

    var body: some View {
        Button {
            openTrade(intent)
        } label: {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(OptionTradeIntentButtonGlassModifier(tint: tint, usesGlass: usesGlass))
    }
}

private struct OptionTradeIntentButtonGlassModifier: ViewModifier {
    let tint: Color
    let usesGlass: Bool

    func body(content: Content) -> some View {
        if usesGlass, #available(iOS 26.0, *) {
            content
                .background {
                    Capsule()
                        .fill(tint.opacity(0.18))
                }
                .glassEffect(.regular.tint(tint.opacity(0.68)).interactive(), in: .capsule)
                .overlay {
                    Capsule()
                        .strokeBorder(tint.opacity(0.46), lineWidth: 0.75)
                }
                .shadow(color: tint.opacity(0.18), radius: 10, y: 4)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .fill(tint.opacity(0.40))
                }
                .overlay {
                    Capsule()
                        .strokeBorder(tint.opacity(0.36), lineWidth: 0.75)
                }
                .shadow(color: tint.opacity(0.14), radius: 10, y: 4)
        }
    }
}
