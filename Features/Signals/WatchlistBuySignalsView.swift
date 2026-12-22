import SwiftUI

struct WatchlistBuySignalsView: View {
    let store: WatchlistsStore
    let openAsset: (String) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var result: BuySignalList?
    @State private var loadFailed = false
    @State private var retryCount = 0

    private var symbols: [String] {
        WatchlistSymbolParser.quotableEquitySymbols(from: store.watchlists.flatMap(\.symbols))
    }

    private var loadTaskID: String {
        "\(app.pageCacheScopeID ?? "none")-\(retryCount)-\(symbols.sorted().joined(separator: ","))"
    }

    private var heldSymbols: Set<String> {
        Set(app.portfolio.positions.map { WatchlistSymbolParser.listSymbol(from: $0.symbol) })
    }

    var body: some View {
        List {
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
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .overlay { emptyOrError }
        .navigationTitle(L10n.Signals.text("buys.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task(id: loadTaskID) {
            await load()
        }
        .refreshable {
            await load()
        }
        .sensoryFeedback(.selection, trigger: retryCount)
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
            }
        } header: {
            HStack(spacing: 12) {
                Text(L10n.Signals.text("buys.order", locale: locale))
                Spacer(minLength: 0)
                if let date = signals.map(\.asOfDate).max() {
                    Text(SignalStyle.date(date, locale: locale))
                        .monospacedDigit()
                }
            }
            .font(.footnote)
            .textCase(nil)
        } footer: {
            Text(L10n.Signals.text("disclaimer", locale: locale))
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
        let requested = symbols
        guard !requested.isEmpty else {
            result = BuySignalList(signals: [], unavailableSymbols: [])
            return
        }
        do {
            let fetched = try await app.fetchBuySignals(symbols: requested)
            guard !Task.isCancelled else { return }
            result = fetched
            loadFailed = false
            await store.loadCompanyNames(for: fetched.signals.map(\.symbol), app: app)
        } catch where error.isRequestCancellation {
            return
        } catch {
            loadFailed = true
        }
    }
}

private struct BuySignalRow: View {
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
                        SearchMicroTag(text: L10n.Search.badgeHeld, tint: AppTheme.ColorToken.brand)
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
                            .foregroundStyle(SignalStyle.returnTint(change))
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
            lastClose: 100, asOfDate: "2026-01-01", trendStrength: 0, trend: .rising
        )
    }
}
