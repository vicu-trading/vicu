import SwiftUI

struct WatchlistBuySignalsView: View {
    let store: WatchlistsStore
    let openAsset: (String) -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var blockedPermission: AppPermissionGate?
    @State private var horizon: SignalHorizon
    @State private var result: BuySignalList?
    @State private var loadFailed = false
    @State private var retryCount = 0

    init(store: WatchlistsStore, initialHorizon: SignalHorizon, openAsset: @escaping (String) -> Void) {
        self.store = store
        self.openAsset = openAsset
        _horizon = State(initialValue: initialHorizon)
    }

    private var symbols: [String] {
        WatchlistSymbolParser.quotableEquitySymbols(from: store.watchlists.flatMap(\.symbols))
    }

    private var loadTaskID: String {
        "\(app.pageCacheScopeID ?? "none")-\(horizon.rawValue)-\(retryCount)-\(symbols.sorted().joined(separator: ","))"
    }

    private var heldSymbols: Set<String> {
        Set(app.portfolio.positions.map { WatchlistSymbolParser.listSymbol(from: $0.symbol) })
    }

    var body: some View {
        List {
            if let session = app.vicuSession, session.ready {
                if app.pushAlerts.wantsSignals {
                    AppPermissionReminder(.notifications, title: L10n.Permissions.signalsOff, dismissContext: "signals.\(session.userID)")
                } else if app.pushAlerts.showsSignalsOffReminder {
                    signalsOffSection
                }
            }
            Section {
                Picker(L10n.Signals.text("horizon.title", locale: locale), selection: $horizon) {
                    ForEach([SignalHorizon.short, .medium]) { item in
                        Text(L10n.Signals.horizon(item, locale: locale)).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if let result {
                if !result.unavailableSymbols.isEmpty {
                    Section {
                        unavailableRow(count: result.unavailableSymbols.count)
                    }
                }
                if !result.signals.isEmpty {
                    signalsSection(result.signals)
                }
            } else if !loadFailed {
                signalsSection(BuySignal.placeholders)
                    .redacted(reason: .placeholder)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            emptyOrError
                .listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(8)
        .contentMargins(.top, AppTheme.Spacing.pageTop, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Signals.text("buys.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .globalNotice()
        .hidesTabBarWhenCompact()
        .task(id: loadTaskID) {
            await load()
        }
        .vicuRefreshable {
            await load()
        }
        .onChange(of: horizon) { _, _ in
            result = nil
            loadFailed = false
        }
        .appFeedback(.selection, trigger: horizon)
        .onChange(of: app.pushAlerts.sessionGeneration) { blockedPermission = nil }
        .permissionSheet($blockedPermission)
    }

    private var signalsOffSection: some View {
        Section {
            AppPermissionBanner(
                systemImage: "bell.slash",
                title: L10n.Permissions.signalsOff,
                actionTitle: L10n.Permissions.turnOn,
                action: turnOnSignals,
                dismiss: {
                    withAnimation(reduceMotion ? nil : .default) {
                        app.pushAlerts.dismissSignalsOffReminder()
                    }
                }
            )
            .disabled(app.pushAlerts.isUpdating)
        }
    }

    private func turnOnSignals() {
        app.changePushAlert(.signals, isEnabled: true, blocked: $blockedPermission, toastCenter: toastCenter)
    }

    @ViewBuilder
    private var emptyOrError: some View {
        if loadFailed, result == nil {
            ContentUnavailableView {
                Label(L10n.Signals.text("error.title", locale: locale), systemImage: "exclamationmark.triangle")
            } actions: {
                Button(L10n.Signals.text("retry", locale: locale), action: retry)
                    .buttonStyle(.bordered)
            }
        } else if let result, result.signals.isEmpty, result.unavailableSymbols.isEmpty {
            ContentUnavailableView(
                L10n.Signals.text("buys.empty", locale: locale),
                systemImage: "waveform.path.ecg"
            )
        }
    }

    private func signalsSection(_ signals: [BuySignal]) -> some View {
        let held = heldSymbols
        return Section {
            ForEach(signals) { signal in
                Button {
                    openAsset(signal.symbol)
                } label: {
                    BuySignalRow(
                        signal: signal,
                        companyName: store.companyName(for: signal.symbol, app: app),
                        isHeld: held.contains(signal.symbol),
                        locale: locale
                    )
                }
                .buttonStyle(.plain)
                .listRowInsets(AppTheme.Spacing.assetRowInsets)
            }
        } header: {
            let order = Text(L10n.Signals.text(result?.isRankedByModel == true ? "buys.order.model" : "buys.order", locale: locale))
            ViewThatFits(in: .horizontal) {
                if let date = signals.map(\.asOfDate).max() {
                    let timestamp = Text(SignalStyle.date(date, locale: locale)).monospacedDigit()
                    HStack(spacing: 12) {
                        order
                        Spacer(minLength: 0)
                        timestamp
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        order
                        timestamp
                    }
                } else {
                    order
                }
            }
            .font(.footnote)
            .textCase(nil)
        } footer: {
            Text(L10n.Signals.text(result?.isRankedByModel == true ? "disclaimer.model.rank" : "disclaimer", locale: locale))
        }
    }

    private func unavailableRow(count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTheme.ColorToken.warning)
                .accessibilityHidden(true)
            Text(L10n.Signals.format("buys.unavailable", locale: locale, count))
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L10n.Signals.text("retry", locale: locale), action: retry)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .frame(minHeight: 44)
        }
    }

    private func retry() {
        loadFailed = false
        retryCount += 1
    }

    private func load() async {
        if symbols.isEmpty {
            await store.load(app: app)
            guard !Task.isCancelled else { return }
        }
        let requested = symbols
        let requestedHorizon = horizon
        guard !requested.isEmpty else {
            if store.hasLoadedOnce {
                result = BuySignalList(signals: [], unavailableSymbols: [])
                loadFailed = false
            } else {
                loadFailed = true
            }
            return
        }
        do {
            let fetched = try await app.fetchBuySignals(symbols: requested, horizon: requestedHorizon)
            guard !Task.isCancelled, requestedHorizon == horizon, requested == symbols else { return }
            result = fetched
            loadFailed = false
            await store.loadCompanyNames(for: fetched.signals.map(\.symbol), app: app)
        } catch where error.isRequestCancellation {
            return
        } catch {
            guard requestedHorizon == horizon, requested == symbols else { return }
            loadFailed = true
        }
    }
}

private struct BuySignalRow: View {
    @Environment(\.marketColors) private var market
    let signal: BuySignal
    let companyName: String?
    let isHeld: Bool
    let locale: Locale

    var body: some View {
        HStack(spacing: 12) {
            SymbolLogoView(symbol: signal.symbol, size: 36, assetClass: "us_equity", assetName: companyName)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: signal.symbol)
                        .font(AppTypography.rowTitle.weight(.semibold))
                        .minimumScaleFactor(0.7)
                    if isHeld {
                        SearchMicroTag(text: L10n.Search.badgeHeld, tint: .primary)
                    }
                }
                Text(verbatim: companyName ?? " ")
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                if let trend = signal.trend {
                    HStack(spacing: 4) {
                        Image(systemName: trend == .falling ? "arrow.down.right" : "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(L10n.Signals.text("trend.\(trend.rawValue)", locale: locale))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(trend == .strong ? .primary : .secondary)
                }
                HStack(spacing: 6) {
                    Text(L10n.Signals.format(
                        signal.isWeekly ? "history.weeks" : "history.days",
                        locale: locale,
                        signal.barsHeld
                    ))
                    .foregroundStyle(.secondary)
                    if let change = signal.changeSinceStart {
                        Text(SignalStyle.signedReturn(change))
                            .foregroundStyle(SignalStyle.returnTint(market, change))
                    }
                }
                .font(.footnote.monospacedDigit())
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 52)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 48 }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private extension BuySignal {
    static let placeholders: [BuySignal] = (0..<6).map { index in
        BuySignal(
            symbol: "SYM\(index)", sinceDate: "2026-01-01", sincePrice: 100, barsHeld: 10, isWeekly: false,
            lastClose: 100, asOfDate: "2026-01-01", trendStrength: 0, trend: .rising, entryLimitPrice: nil
        )
    }
}
