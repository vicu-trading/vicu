import SwiftUI

struct SymbolSignalView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let symbol: String
    let displayName: String
    let livePrice: Double?
    let onTrade: (OrderSide, TradeSignalSeed) -> Void

    @AppStorage("signals.selected_horizon") private var horizonRaw = SignalHorizon.medium.rawValue
    @State private var signals: SymbolSignals?
    @State private var loadError = false
    @State private var isLoading = false

    private var horizon: SignalHorizon {
        SignalHorizon(rawValue: horizonRaw) ?? .medium
    }

    private var current: SymbolSignal? {
        signals?.signal(for: horizon)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                Picker(L10n.Signals.text("horizon.title", locale: locale), selection: $horizonRaw) {
                    ForEach(SignalHorizon.allCases) { item in
                        Text(L10n.Signals.horizon(item, locale: locale)).tag(item.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: horizonRaw)

                content
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, 96)
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Signals.text("title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(L10n.Signals.text("title", locale: locale))
                        .font(.headline)
                    Text(symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let current, current.isAvailable {
                tradeBar(current)
            }
        }
        .task(id: symbol) {
            await load()
        }
        .refreshable {
            await load()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let current {
            if current.isAvailable {
                SignalSummaryCard(signal: current, locale: locale)
                SignalReasonsCard(signal: current, locale: locale)
                SignalAnalysisCard(signal: current, locale: locale) {
                    Task { await load() }
                }
                SignalHorizonsCard(signals: signals?.signals ?? [], selected: horizon, locale: locale) { item in
                    horizonRaw = item.rawValue
                }
                SignalHistoryCard(signal: current, locale: locale)
                Text(L10n.Signals.text("disclaimer", locale: locale))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                    Task { await load() }
                }
                .buttonStyle(.bordered)
            }
        } else if isLoading || signals == nil {
            SignalSummaryCard(signal: .placeholder(horizon), locale: locale)
                .redacted(reason: .placeholder)
        } else {
            ContentUnavailableView(
                L10n.Signals.text("insufficient.title", locale: locale),
                systemImage: "chart.line.downtrend.xyaxis"
            )
        }
    }

    private func tradeBar(_ signal: SymbolSignal) -> some View {
        HStack(spacing: 12) {
            tradeButton(signal, side: .buy)
            tradeButton(signal, side: .sell)
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func tradeButton(_ signal: SymbolSignal, side: OrderSide) -> some View {
        let tint = side == .buy ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        return Button {
            onTrade(side, seed(for: signal))
        } label: {
            Text(L10n.Signals.text(side == .buy ? "trade.buy" : "trade.sell", locale: locale))
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
        .buttonBorderShape(.capsule)
    }

    private func seed(for signal: SymbolSignal) -> TradeSignalSeed {
        let live = livePrice.flatMap { $0 > 0 ? Decimal(string: String(format: "%.4f", $0)) : nil }
        return TradeSignalSeed(
            limitPrice: live ?? signal.lastClose,
            timeInForce: signal.horizon == .short ? .day : .gtc
        )
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await app.fetchSymbolSignals(symbol: symbol)
            signals = fetched
            loadError = false
            if fetched.signals.contains(where: { $0.analysisState == .pending && $0.horizon == horizon }) {
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                if let again = try? await app.fetchSymbolSignals(symbol: symbol) {
                    signals = again
                }
            }
        } catch {
            if signals == nil {
                loadError = true
            }
        }
    }
}

private extension SymbolSignal {
    static func placeholder(_ horizon: SignalHorizon) -> SymbolSignal {
        SymbolSignal(
            horizon: horizon, isAvailable: true, signalID: "", action: .hold, sinceDate: "2026-01-01",
            sincePrice: 100, barsHeld: 10, gauge: 0.5, lockRemainingBars: 0, pendingAction: nil, pendingBars: 0,
            confirmBars: 0, riskLine: nil, reasons: [], history: [], signalCount: 0, averageBars: 0,
            windowStartDate: "", analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 100
        )
    }
}

private struct SignalCard<Content: View>: View {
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

    static func price(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always()))
    }

    static func date(_ iso: String, locale: Locale) -> String {
        guard let date = SignalDate.parse(iso) else { return iso }
        return date.formatted(.dateTime.year().month(.abbreviated).day().locale(locale))
    }
}

private enum SignalDate {
    static func parse(_ iso: String) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

private struct SignalSummaryCard: View {
    let signal: SymbolSignal
    let locale: Locale

    private var change: Double? {
        guard signal.sincePrice > 0, signal.lastClose > 0 else { return nil }
        return NSDecimalNumber(decimal: (signal.lastClose - signal.sincePrice) / signal.sincePrice).doubleValue
    }

    var body: some View {
        SignalCard(title: nil) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: SignalStyle.symbol(signal.action))
                    .font(.title2)
                    .foregroundStyle(SignalStyle.tint(signal.action))
                    .accessibilityHidden(true)
                Text(L10n.Signals.action(signal.action, locale: locale))
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .foregroundStyle(SignalStyle.tint(signal.action))
                Spacer(minLength: 0)
                Text(L10n.Signals.horizon(signal.horizon, locale: locale))
                    .font(AppTypography.chip)
                    .foregroundStyle(.secondary)
            }

            if !signal.sinceDate.isEmpty {
                Text(L10n.Signals.format(
                    signal.isWeekly ? "since.weeks" : "since.days",
                    locale: locale,
                    SignalStyle.date(signal.sinceDate, locale: locale),
                    SignalStyle.price(signal.sincePrice),
                    signal.barsHeld
                ))
                .font(AppTypography.rowMeta)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }

            if let change, signal.action != .hold {
                HStack {
                    Text(L10n.Signals.text("change_since", locale: locale))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(SignalStyle.percent(change))
                        .font(AppTypography.rowValue)
                        .foregroundStyle(change >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                }
                .font(AppTypography.rowMeta)
            }

            SignalGauge(value: signal.gauge, locale: locale)

            if let status = statusText {
                Label(status, systemImage: "clock")
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if let risk = signal.riskLine, signal.action == .buy {
                HStack {
                    Text(L10n.Signals.text("risk_line", locale: locale))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(SignalStyle.price(risk))
                        .font(AppTypography.rowValue)
                }
                .font(AppTypography.rowMeta)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var statusText: String? {
        if let pending = signal.pendingAction, signal.confirmBars > 0 {
            return L10n.Signals.format(
                "pending",
                locale: locale,
                L10n.Signals.action(pending, locale: locale),
                signal.pendingBars,
                signal.confirmBars
            )
        }
        if signal.lockRemainingBars > 0 {
            return L10n.Signals.format("locked", locale: locale, signal.lockRemainingBars)
        }
        return nil
    }
}

private struct SignalGauge: View {
    let value: Double
    let locale: Locale

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 3, height: 14)
                        .offset(x: max(0, min(proxy.size.width - 3, proxy.size.width * value - 1.5)))
                }
            }
            .frame(height: 14)
            HStack {
                Text(L10n.Signals.action(.sell, locale: locale))
                Spacer()
                Text(L10n.Signals.action(.hold, locale: locale))
                Spacer()
                Text(L10n.Signals.action(.buy, locale: locale))
            }
            .font(AppTypography.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.Signals.text("gauge", locale: locale))
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

private struct SignalReasonsCard: View {
    let signal: SymbolSignal
    let locale: Locale

    var body: some View {
        if !signal.reasons.isEmpty {
            SignalCard(title: L10n.Signals.text("reasons", locale: locale)) {
                ForEach(Array(signal.reasons.enumerated()), id: \.offset) { index, reason in
                    if index > 0 { AppSheetDivider() }
                    HStack(spacing: 10) {
                        Image(systemName: reason.positive ? "plus.circle" : "minus.circle")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(L10n.Signals.reason(reason, locale: locale))
                            .font(AppTypography.rowTitle)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct SignalAnalysisCard: View {
    let signal: SymbolSignal
    let locale: Locale
    let retry: () -> Void

    var body: some View {
        SignalCard(title: L10n.Signals.text("analysis.title", locale: locale)) {
            switch signal.analysisState {
            case .ready:
                if let analysis = signal.analysis {
                    ready(analysis)
                }
            case .pending:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.Signals.text("analysis.pending", locale: locale))
                        .font(AppTypography.rowMeta)
                        .foregroundStyle(.secondary)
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
        if !analysis.keyLevels.isEmpty {
            VStack(spacing: 8) {
                ForEach(Array(analysis.keyLevels.enumerated()), id: \.offset) { _, level in
                    HStack {
                        Text(L10n.Signals.text("level.\(level.kind.rawValue)", locale: locale))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(SignalStyle.price(level.price))
                            .monospacedDigit()
                    }
                    .font(AppTypography.rowMeta)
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
                        Text("•").foregroundStyle(.secondary)
                        Text(line)
                            .font(AppTypography.rowMeta)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct SignalHorizonsCard: View {
    let signals: [SymbolSignal]
    let selected: SignalHorizon
    let locale: Locale
    let select: (SignalHorizon) -> Void

    var body: some View {
        let others = signals.filter { $0.horizon != selected && $0.isAvailable }
        if !others.isEmpty {
            SignalCard(title: L10n.Signals.text("other_horizons", locale: locale)) {
                ForEach(Array(others.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { AppSheetDivider() }
                    Button {
                        select(item.horizon)
                    } label: {
                        HStack {
                            Text(L10n.Signals.horizon(item.horizon, locale: locale))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(L10n.Signals.action(item.action, locale: locale))
                                .foregroundStyle(SignalStyle.tint(item.action))
                            Image(systemName: "chevron.right")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct SignalHistoryCard: View {
    let signal: SymbolSignal
    let locale: Locale

    var body: some View {
        let periods = signal.history.filter { $0.action != .hold }
        if !periods.isEmpty {
            SignalCard(title: L10n.Signals.text("history", locale: locale)) {
                if signal.signalCount > 0, !signal.windowStartDate.isEmpty {
                    Text(L10n.Signals.format(
                        "history.stats",
                        locale: locale,
                        SignalStyle.date(signal.windowStartDate, locale: locale),
                        signal.signalCount,
                        signal.averageBars
                    ))
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
                ForEach(Array(periods.prefix(12).enumerated()), id: \.element.id) { index, period in
                    if index > 0 { AppSheetDivider() }
                    row(period)
                }
            }
        }
    }

    private func row(_ period: SignalPeriod) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(L10n.Signals.action(period.action, locale: locale))
                .font(AppTypography.rowTitle.weight(.semibold))
                .foregroundStyle(SignalStyle.tint(period.action))
                .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(SignalStyle.date(period.startDate, locale: locale))
                    .font(AppTypography.rowMeta)
                Text(periodMeta(period))
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Spacer(minLength: 0)
            if let change = period.changeFraction {
                Text(SignalStyle.percent(change))
                    .font(AppTypography.rowValue)
                    .foregroundStyle(change >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func periodMeta(_ period: SignalPeriod) -> String {
        var parts = [SignalStyle.price(period.startPrice)]
        if period.isOngoing {
            parts.append(L10n.Signals.text("history.ongoing", locale: locale))
        } else {
            parts.append(L10n.Signals.format(signal.isWeekly ? "history.weeks" : "history.days", locale: locale, period.bars))
        }
        if period.trigger == .stop {
            parts.append(L10n.Signals.text("history.stop", locale: locale))
        }
        return parts.joined(separator: " · ")
    }
}
