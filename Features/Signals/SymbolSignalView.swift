import SwiftUI

struct SymbolSignalView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let symbol: String
    let displayName: String
    let livePrice: Double?
    let initialSignals: SymbolSignals?
    let makeTradeSeed: (TradeSignalSeed) -> TradeSeedContext
    let onSubmittedOrder: (AlpacaOrder) -> Void
    let onSignalsUpdated: ((SymbolSignals) -> Void)?

    @UserPreference(AppConfigurationKeys.Signals.selectedHorizon) private var selectedHorizon
    @State private var requestedHorizon: SignalHorizon?
    @State private var signals: SymbolSignals?
    @State private var loadError = false
    @State private var isLoading = false
    @State private var isAnalysisDelayed = false
    @State private var retryToken = 0
    @State private var completedLoad: (symbol: String, id: UUID)?
    @State private var tradeDestination: SignalTradeDestination?
    @State private var scrollChrome = AssetDetailScrollChromeState()
    @State private var intervalSelection: SignalIntervalSelection?
    @State private var sharePayload: SignalSharePayload?

    init(
        symbol: String,
        displayName: String,
        livePrice: Double?,
        initialSignals: SymbolSignals? = nil,
        initialHorizon: SignalHorizon? = nil,
        makeTradeSeed: @escaping (TradeSignalSeed) -> TradeSeedContext,
        onSubmittedOrder: @escaping (AlpacaOrder) -> Void,
        onSignalsUpdated: ((SymbolSignals) -> Void)? = nil
    ) {
        self.symbol = symbol
        self.displayName = displayName
        self.livePrice = livePrice
        self.initialSignals = initialSignals
        self.makeTradeSeed = makeTradeSeed
        self.onSubmittedOrder = onSubmittedOrder
        self.onSignalsUpdated = onSignalsUpdated
        _signals = State(initialValue: initialSignals)
        _requestedHorizon = State(initialValue: initialHorizon)
    }

    private var availableHorizons: [SignalHorizon] {
        signals?.signals.map(\.horizon) ?? []
    }

    private var preferredHorizon: SignalHorizon {
        requestedHorizon ?? selectedHorizon
    }

    private var activeHorizon: SignalHorizon {
        guard let signals else { return preferredHorizon }
        if signals.signal(for: preferredHorizon) != nil {
            return preferredHorizon
        }
        if signals.signal(for: .medium) != nil {
            return .medium
        }
        return signals.signals.first?.horizon ?? preferredHorizon
    }

    private var current: SymbolSignal? {
        signals?.signal(for: activeHorizon)
    }

    private var showsTradeBar: Bool {
        current?.isAvailable == true
    }

    private func horizonTitle(_ horizon: SignalHorizon) -> String {
        let name = L10n.Signals.horizon(horizon, locale: locale)
        guard let signal = signals?.signal(for: horizon) else { return name }
        let status: String
        if !signal.isAvailable {
            status = L10n.Signals.text("horizon.no_data", locale: locale)
        } else if signal.isWeakening {
            status = L10n.Signals.text("horizon.weakening", locale: locale)
        } else {
            status = L10n.Signals.action(signal.action, locale: locale)
        }
        return "\(name) \(status)"
    }

    private var horizonBinding: Binding<SignalHorizon> {
        Binding(
            get: { activeHorizon },
            set: {
                requestedHorizon = nil
                selectedHorizon = $0
            }
        )
    }

    private var analysisFollowID: String {
        guard let completedLoad, completedLoad.symbol == symbol, !isLoading,
              current?.analysisState == .pending else { return "" }
        return "\(completedLoad.id)-\(activeHorizon.rawValue)"
    }

    var body: some View {
        ScrollView {
            AdaptiveColumns {
                if availableHorizons.count > 1 {
                    Picker(L10n.Signals.text("horizon.title", locale: locale), selection: horizonBinding) {
                        ForEach(availableHorizons) { item in
                            Text(horizonTitle(item)).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .appFeedback(.selection, trigger: selectedHorizon)
                }

                content
            }
            .pagePadding()
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .onScrollPhaseChange { _, newPhase in
            scrollChrome.updateScrollPhase(newPhase)
        }
        .onScrollGeometryChange(for: AssetDetailScrollMetrics.self) { geometry in
            AssetDetailScrollMetrics(geometry: geometry)
        } action: { _, metrics in
            scrollChrome.update(metrics: metrics)
        }
        .onAppear {
            scrollChrome.reset()
        }
        .onChange(of: activeHorizon) { _, _ in
            isAnalysisDelayed = false
            scrollChrome.reset()
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Signals.text("title", locale: locale))
        .adaptiveNavigationHeading(L10n.Signals.text("title", locale: locale), subtitle: symbol) {
            VStack(spacing: 0) {
                Text(L10n.Signals.text("title", locale: locale))
                    .font(.headline)
                Text(symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .hidesTabBarWhenCompact()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    sharePayload = makeSharePayload()
                } label: {
                    Label(L10n.Signals.text("share.title", locale: locale), systemImage: "square.and.arrow.up")
                }
                .disabled(!canShare)
                .accessibilityLabel(L10n.Signals.text("share.title", locale: locale))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NoticeTradeBar(scrollChrome: scrollChrome) {
                if let current, current.isAvailable {
                    AssetTradeActionBar(
                        requiresBrokerAccount: app.activeAccountContext == nil,
                        connectBrokerAccessibilityID: "signals.connectBrokerageButton",
                        connectBroker: { app.requireBrokerAccount() },
                        openTrade: { openTrade(current, side: $0) }
                    )
                    .modifier(AssetTradeBarPresentationModifier(isVisible: scrollChrome.isTradeBarVisible))
                }
            }
            .animation(
                reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82),
                value: showsTradeBar
            )
        }
        .navigationDestination(item: $tradeDestination) { destination in
            TradeView(
                symbol: destination.symbol,
                side: destination.side,
                seed: destination.seed,
                onSubmittedOrder: { order in
                    tradeDestination = nil
                    onSubmittedOrder(order)
                }
            )
        }
        .sheet(item: $intervalSelection) { selection in
            SignalIntervalSheet(symbol: symbol, displayName: displayName, selection: selection)
        }
        .sheet(item: $sharePayload) { payload in
            SignalShareSheet(payload: payload)
        }
        .task(id: "\(symbol)-\(retryToken)") {
            await load()
        }
        .task(id: analysisFollowID) {
            await followPendingAnalysis()
        }
        .vicuRefreshable {
            await load()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let current {
            if current.isAvailable {
                SignalSummaryCard(
                    signal: current,
                    showsHorizon: availableHorizons.count == 1,
                    locale: locale
                )
                .adaptiveColumn(.leading)
                if let interval = current.activeInterval {
                    ActiveSignalCard(signal: current, interval: interval, locale: locale) {
                        showInterval(interval, of: current)
                    }
                    .adaptiveColumn(.leading)
                }
                SignalAnalysisCard(
                    signal: current,
                    isDelayed: isAnalysisDelayed,
                    locale: locale,
                    retry: {
                        isAnalysisDelayed = false
                        retryToken += 1
                    }
                )
                .adaptiveColumn(.leading)
                SignalHistoryCard(signal: current, locale: locale) { interval in
                    showInterval(interval, of: current)
                }
                .id(current.horizon)
                .adaptiveColumn(.trailing)
                VStack(alignment: .leading, spacing: 8) {
                    SignalPrincipleSection(signal: current, locale: locale)
                        .id(current.horizon)
                    Text(L10n.Signals.text(current.disclaimerKey, locale: locale))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .adaptiveColumn(.trailing)
            } else {
                ContentUnavailableView(
                    L10n.Signals.text("insufficient.title", locale: locale),
                    systemImage: "chart.line.downtrend.xyaxis",
                    description: Text(L10n.Signals.text("insufficient.body", locale: locale))
                )
            }
        } else if loadError {
            ContentUnavailableView {
                Label(L10n.Signals.text("error.title", locale: locale), systemImage: "exclamationmark.triangle")
            } actions: {
                Button(L10n.Signals.text("retry", locale: locale)) {
                    retryToken += 1
                }
                .buttonStyle(.bordered)
            }
        } else if isLoading || signals == nil {
            VStack(spacing: AppTheme.Spacing.section) {
                let placeholder = SymbolSignal.placeholder(activeHorizon)
                SignalSummaryCard(signal: placeholder, showsHorizon: true, locale: locale)
                if let interval = placeholder.activeInterval {
                    ActiveSignalCard(signal: placeholder, interval: interval, locale: locale) {}
                }
            }
            .redacted(reason: .placeholder)
            .grayscale(1)
            .disabled(true)
        } else {
            ContentUnavailableView(
                L10n.Signals.text("unavailable.title", locale: locale),
                systemImage: "waveform.path.ecg",
                description: Text(L10n.Signals.text("unavailable.body", locale: locale))
            )
        }
    }

    private func showInterval(_ interval: SignalInterval, of signal: SymbolSignal) {
        intervalSelection = SignalIntervalSelection(
            interval: interval,
            signal: signal,
            asOfDate: signals?.asOfDate ?? ""
        )
    }

    private var canShare: Bool {
        makeSharePayload() != nil
    }

    private func makeSharePayload() -> SignalSharePayload? {
        guard let signals, let current else { return nil }
        return SignalSharePayload(
            symbol: symbol,
            displayName: displayName,
            signal: current,
            activeInterval: current.activeInterval,
            asOfDate: signals.asOfDate
        )
    }

    private func openTrade(_ signal: SymbolSignal, side: OrderSide) {
        tradeDestination = SignalTradeDestination(
            symbol: symbol,
            side: side,
            seed: makeTradeSeed(signal.tradeSeed(side: side, livePrice: livePriceDecimal))
        )
    }

    private var livePriceDecimal: Decimal? {
        guard let livePrice, livePrice.isFinite, livePrice > 0 else { return nil }
        return Decimal(string: String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), livePrice))
    }

    private func load() async {
        isAnalysisDelayed = false
        loadError = false
        isLoading = true
        defer {
            isLoading = false
            if !Task.isCancelled { completedLoad = (symbol, UUID()) }
        }
        do {
            let fetched = try await app.fetchSymbolSignals(symbol: symbol)
            try Task.checkCancellation()
            signals = fetched
            loadError = false
            onSignalsUpdated?(fetched)
        } catch where error.isRequestCancellation {
            return
        } catch {
            if signals == nil {
                loadError = true
            }
        }
    }

    private func followPendingAnalysis() async {
        isAnalysisDelayed = false
        guard !analysisFollowID.isEmpty else { return }
        let outcome = try? await app.signalAnalysis(symbol: symbol).follow(readsFirst: false) {
            let fetched = try await app.fetchSymbolSignals(symbol: symbol)
            try Task.checkCancellation()
            guard !isLoading else { throw CancellationError() }
            signals = fetched
            loadError = false
            onSignalsUpdated?(fetched)
            return fetched.signal(for: activeHorizon)?.analysisState == .pending ? .changing : .settled
        }
        if !Task.isCancelled, outcome != .settled, current?.analysisState == .pending {
            isAnalysisDelayed = true
        }
    }
}

private struct SignalTradeDestination: Identifiable, Hashable {
    let id = UUID()
    let symbol: String
    let side: OrderSide
    let seed: TradeSeedContext

    static func == (lhs: SignalTradeDestination, rhs: SignalTradeDestination) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

private extension SymbolSignal {
    var activeInterval: SignalInterval? {
        guard action != .hold else { return nil }
        return SignalInterval.intervals(from: history).first(where: \.isOngoing)
    }

    static func placeholder(_ horizon: SignalHorizon) -> SymbolSignal {
        SymbolSignal(
            horizon: horizon, isAvailable: true, signalID: "", action: .buy, sinceDate: "2026-01-02",
            sincePrice: 100, barsHeld: 10, gauge: 0.7, lockRemainingBars: 5, pendingAction: nil, pendingBars: 0,
            confirmBars: 0, riskLine: 90, isWeakening: false, positionLimit: 0.1, entryLimitPrice: nil, reasons: [],
            history: [
                SignalPeriod(
                    action: .buy, trigger: .score, startDate: "2026-01-02", endDate: "",
                    startPrice: 100, endPrice: 104, bars: 10
                )
            ],
            signalCount: 0, averageBars: 0,
            windowStartDate: "", analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 104
        )
    }
}

struct SignalCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(AppTypography.sectionHeader)
                    .foregroundStyle(.secondary)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }
}

enum SignalStyle {
    static func tint(_ action: SignalAction) -> Color {
        switch action {
        case .buy: AppTheme.ColorToken.positive
        case .sell: AppTheme.ColorToken.negative
        case .hold: .secondary
        }
    }

    static func symbol(_ action: SignalAction) -> String {
        switch action {
        case .buy: "arrow.up.circle.fill"
        case .sell: "arrow.down.circle.fill"
        case .hold: "pause.circle.fill"
        }
    }

    static func tint(_ signal: SymbolSignal) -> Color {
        signal.isWeakening ? AppTheme.ColorToken.warning : tint(signal.action)
    }

    static func symbol(_ signal: SymbolSignal) -> String {
        signal.isWeakening ? "exclamationmark.circle.fill" : symbol(signal.action)
    }

    static func title(_ signal: SymbolSignal, locale: Locale) -> String {
        signal.isWeakening
            ? L10n.Signals.text("action.weakening", locale: locale)
            : L10n.Signals.action(signal.action, locale: locale)
    }

    static func price(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    static func distance(_ value: Decimal) -> String {
        value.formatted(.percent.precision(.fractionLength(1)))
    }

    static func date(_ iso: String, locale: Locale) -> String {
        guard let date = SignalDateParser.parse(iso) else { return iso }
        var style = Date.FormatStyle.dateTime.year().month(.abbreviated).day().locale(locale)
        style.timeZone = SignalDateParser.timeZone
        return date.formatted(style)
    }

    static func shortDate(_ iso: String, locale: Locale) -> String {
        guard let date = SignalDateParser.parse(iso) else { return iso }
        var style = Date.FormatStyle.dateTime.month(.defaultDigits).day().locale(locale)
        style.timeZone = SignalDateParser.timeZone
        return date.formatted(style)
    }

    static func dateRange(from start: String, to end: String, locale: Locale) -> String {
        guard start != end,
              let from = SignalDateParser.parse(start),
              let to = SignalDateParser.parse(end),
              from < to else { return date(end, locale: locale) }
        let style = Date.IntervalFormatStyle(
            date: .abbreviated,
            time: .omitted,
            locale: locale,
            timeZone: SignalDateParser.timeZone
        )
        return (from..<to).formatted(style)
    }

    static func signedReturn(_ value: Decimal) -> String {
        roundedReturn(value).formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
    }

    static func returnTint(_ market: MarketColorMode, _ value: Decimal, neutral: Color = .primary) -> Color {
        market.color(for: MarketDirection(roundedReturn(value)), neutral: neutral)
    }

    static func roundedReturn(_ value: Decimal) -> Decimal {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 3, .plain)
        return result
    }
}

private struct SignalSummaryCard: View {
    let signal: SymbolSignal
    let showsHorizon: Bool
    let locale: Locale

    var body: some View {
        SignalCard(title: nil) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: SignalStyle.symbol(signal))
                    .font(.title2)
                    .foregroundStyle(SignalStyle.tint(signal))
                    .accessibilityHidden(true)
                Text(SignalStyle.title(signal, locale: locale))
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .foregroundStyle(SignalStyle.tint(signal))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if showsHorizon {
                    Text(L10n.Signals.horizon(signal.horizon, locale: locale))
                        .font(AppTypography.chip)
                        .foregroundStyle(.secondary)
                }
            }

            if let status = statusText {
                Text(status)
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            SignalGauge(value: signal.gauge, locale: locale)
        }
        .accessibilityElement(children: .combine)
    }

    private var statusText: String? {
        if let pending = signal.pendingAction, signal.pendingBars > 0, signal.confirmBars > 0 {
            return L10n.Signals.format(
                "pending",
                locale: locale,
                L10n.Signals.action(pending, locale: locale),
                signal.pendingBars,
                signal.confirmBars
            )
        }
        guard signal.action == .hold, !signal.sinceDate.isEmpty else { return nil }
        return L10n.Signals.format(
            "interval.since",
            locale: locale,
            SignalStyle.date(signal.sinceDate, locale: locale)
        )
    }
}

private struct SignalGauge: View {
    let value: Double
    let locale: Locale

    private static let trackHeight: CGFloat = 10
    private static let markerSize = CGSize(width: 6, height: 18)
    private static let markerHaloPadding: CGFloat = 2

    private var clampedValue: Double {
        value.isFinite ? min(max(value, 0), 1) : 0.5
    }

    var body: some View {
        let clamped = clampedValue
        let markerOuterWidth = Self.markerSize.width + Self.markerHaloPadding * 2
        let markerOuterHeight = Self.markerSize.height + Self.markerHaloPadding * 2
        let halfMarker = markerOuterWidth / 2

        VStack(spacing: 8) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let middle = proxy.size.height / 2
                let position = clamped * width
                let center = width / 2

                HStack(spacing: 2) {
                    Rectangle()
                        .fill(AppTheme.ColorToken.negative.opacity(0.2))
                    Rectangle()
                        .fill(AppTheme.ColorToken.positive.opacity(0.2))
                }
                .frame(width: width, height: Self.trackHeight)
                .overlay {
                    Rectangle()
                        .fill(clamped < 0.5 ? AppTheme.ColorToken.negative : AppTheme.ColorToken.positive)
                        .frame(width: max(abs(position - center) - 1, 0), height: Self.trackHeight)
                        .position(
                            x: (position + center + (clamped < 0.5 ? -1 : 1)) / 2,
                            y: Self.trackHeight / 2
                        )
                }
                .clipShape(Capsule())
                .position(x: center, y: middle)

                Capsule()
                    .fill(Color.primary)
                    .frame(width: Self.markerSize.width, height: Self.markerSize.height)
                    .padding(Self.markerHaloPadding)
                    .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
                    .position(
                        x: min(max(position, halfMarker), max(width - halfMarker, halfMarker)),
                        y: middle
                    )
            }
            .frame(height: markerOuterHeight)
            HStack(spacing: 0) {
                Text(L10n.Signals.action(.sell, locale: locale))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(L10n.Signals.action(.hold, locale: locale))
                    .frame(maxWidth: .infinity)
                Text(L10n.Signals.action(.buy, locale: locale))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(AppTypography.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.Signals.text("gauge", locale: locale))
        .accessibilityValue(clamped.formatted(.percent.precision(.fractionLength(0))))
    }
}

private struct SignalAnalysisCard: View {
    let signal: SymbolSignal
    let isDelayed: Bool
    let locale: Locale
    let retry: () -> Void

    var body: some View {
        SignalCard(title: L10n.Signals.text("analysis.title", locale: locale)) {
            switch signal.analysisState {
            case .ready:
                if let analysis = signal.analysis {
                    ready(analysis)
                } else {
                    Text(L10n.Signals.text("analysis.unavailable", locale: locale))
                        .font(AppTypography.rowMeta)
                        .foregroundStyle(.secondary)
                }
            case .pending:
                if isDelayed {
                    HStack(spacing: 12) {
                        Text(L10n.Signals.text("analysis.delayed", locale: locale))
                            .font(AppTypography.rowMeta)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button(L10n.Signals.text("retry", locale: locale), action: retry)
                            .font(AppTypography.rowMeta.weight(.medium))
                            .frame(minHeight: 44)
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.Signals.text("analysis.pending", locale: locale))
                            .font(AppTypography.rowMeta)
                            .foregroundStyle(.secondary)
                    }
                }
            case .unavailable:
                Text(L10n.Signals.text("analysis.unavailable", locale: locale))
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func ready(_ analysis: SignalAnalysis) -> some View {
        let summary = analysis.summary.text(locale: locale)
        if !summary.isEmpty {
            Text(summary)
                .font(AppTypography.rowTitle)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let conviction = analysis.conviction {
            HStack {
                Text(L10n.Signals.text("analysis.conviction", locale: locale))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L10n.Signals.text("conviction.\(conviction.rawValue)", locale: locale))
            }
            .font(AppTypography.rowMeta)
            .accessibilityElement(children: .combine)
        }
        bullets(L10n.Signals.text("analysis.thesis", locale: locale), analysis.thesis)
        bullets(L10n.Signals.text("analysis.risks", locale: locale), analysis.risks)
        let invalidation = analysis.invalidation.text(locale: locale)
        if !invalidation.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.Signals.text("analysis.invalidation", locale: locale))
                    .font(AppTypography.rowMeta.weight(.semibold))
                Text(invalidation)
                    .font(AppTypography.rowMeta)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        let levels = analysis.keyLevels.filter { $0.kind != .risk || signal.riskLine == nil }
        if !levels.isEmpty {
            VStack(spacing: 8) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    HStack {
                        Text(L10n.Signals.text("level.\(level.kind.rawValue)", locale: locale))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(SignalStyle.price(level.price))
                            .monospacedDigit()
                    }
                    .font(AppTypography.rowMeta)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private func bullets(_ title: String, _ items: [SignalBilingualText]) -> some View {
        let lines = items.map { $0.text(locale: locale) }.filter { !$0.isEmpty }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(AppTypography.rowMeta.weight(.semibold))
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(line)
                            .font(AppTypography.rowMeta)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
