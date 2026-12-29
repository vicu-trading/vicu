import Foundation
import Observation
import RxSwift
import SwiftUI

@MainActor
@Observable
final class MarketIndexProxyStore {
    static let realtimeVisualRefreshInterval = RxTimeInterval.milliseconds(1_000)
    static let realtimeVisualRefreshMaxBatchSize = 512

    private(set) var liveQuotes: [MarketIndexQuote] = []

    private(set) var overview: MarketOverview
    private weak var app: AppModel?
    @ObservationIgnored private var realtimeDisposeBag = DisposeBag()

    init(overview: MarketOverview, app: AppModel) {
        self.overview = overview
        self.app = app
    }

    var displayedQuotes: [MarketIndexQuote] {
        liveQuotes.isEmpty ? overview.indexQuotes : liveQuotes
    }

    func sync(overview newOverview: MarketOverview) {
        let hasNewQuotes = newOverview.indexQuotes != overview.indexQuotes
        let current = displayedQuotes
        overview = newOverview
        guard hasNewQuotes || liveQuotes.isEmpty else { return }
        let next = newOverview.indexQuotes.map { quote in
            guard quote.price == nil,
                  let held = current.first(where: { $0.symbol == quote.symbol }),
                  held.price != nil else { return quote }
            return MarketIndexQuote(
                id: quote.id,
                title: quote.title,
                symbol: quote.symbol,
                price: held.price,
                change: held.change,
                percentChange: held.percentChange
            )
        }
        if liveQuotes != next { liveQuotes = next }
    }

    func bindRealtime(feed: AlpacaMarketDataFeed) {
        guard let app, app.canBrowseMarkets, !overview.indexQuotes.isEmpty else {
            stopRealtime()
            return
        }

        do {
            let source = try app.streamAssetMarketData(
                symbols: overview.indexQuotes.map(\.symbol),
                feed: feed,
                channels: AlpacaRealtimeChannel.tradeQuote
            )
            let disposeBag = DisposeBag()
            let previousBag = realtimeDisposeBag
            defer { withExtendedLifetime(previousBag) {} }
            realtimeDisposeBag = disposeBag
            realtimeTradeBatches(
                from: source,
                every: Self.realtimeVisualRefreshInterval,
                limit: Self.realtimeVisualRefreshMaxBatchSize
            )
                .observe(on: MainScheduler.instance)
                .subscribe(
                    onNext: { [weak self, weak app, weak disposeBag] batch in
                        guard let self, self.realtimeDisposeBag === disposeBag else { return }
                        self.apply(batch.trades)
                        if batch.hasResumed {
                            Task { @MainActor [weak self, weak app, weak disposeBag] in
                                guard let self, let app, self.realtimeDisposeBag === disposeBag else { return }
                                _ = try? await app.fetchMarketOverview(forceRefresh: true)
                            }
                        }
                    },
                    onError: { _ in }
                )
                .disposed(by: disposeBag)
        } catch {
            stopRealtime()
        }
    }

    func stopRealtime() {
        realtimeDisposeBag = DisposeBag()
    }

    private func apply(_ updates: [String: AlpacaRealtimeTrade]) {
        var nextQuotes = displayedQuotes
        var didChange = false

        for index in nextQuotes.indices {
            let symbol = WatchlistSymbolParser.listSymbol(from: nextQuotes[index].symbol)
            guard let trade = updates[symbol], let price = trade.price else {
                continue
            }

            let updatedQuote = nextQuotes[index].updating(price: price, previousClose: trade.previousClose)
            guard updatedQuote != nextQuotes[index] else {
                continue
            }

            nextQuotes[index] = updatedQuote
            didChange = true
        }

        if didChange {
            liveQuotes = nextQuotes
        }
    }
}

struct MarketIndexProxyPanel: View {
    @Environment(AppModel.self) private var app
    @State private var store: MarketIndexProxyStore?
    @State private var isVisible = false

    let overview: MarketOverview
    var session: MarketSession? = nil
    let showsLiveQuotes: Bool
    let onSelect: (String) -> Void

    var body: some View {
        LiveWhileVisible(isVisible && showsLiveQuotes) {
            store?.displayedQuotes ?? overview.indexQuotes
        } content: { quotes in
            let matches = quotes.elementsEqual(overview.indexQuotes) {
                $0.id == $1.id && $0.symbol == $1.symbol && $0.title == $1.title
            }
            IndexProxyGrid(quotes: matches ? quotes : overview.indexQuotes, onSelect: onSelect)
        }
        .onAppear {
            isVisible = true
            let current = ensureStore()
            current.sync(overview: overview)
            if showsLiveQuotes { current.bindRealtime(feed: realtimeFeed) }
        }
        .onChange(of: overview.indexQuotes) { _, _ in
            ensureStore().sync(overview: overview)
        }
        .onChange(of: realtimeStreamID) { _, _ in
            if isVisible && showsLiveQuotes {
                ensureStore().bindRealtime(feed: realtimeFeed)
            } else {
                store?.stopRealtime()
            }
        }
        .onDisappear {
            isVisible = false
            store?.stopRealtime()
        }
    }

    private func ensureStore() -> MarketIndexProxyStore {
        if let store {
            return store
        }
        let created = MarketIndexProxyStore(overview: overview, app: app)
        store = created
        return created
    }

    private var realtimeStreamID: String {
        guard showsLiveQuotes, app.canBrowseMarkets, !overview.indexQuotes.isEmpty else {
            return "none"
        }
        return "\(realtimeFeed.rawValue):\(symbolSummary)"
    }

    private var symbolSummary: String {
        overview.indexQuotes
            .map { $0.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var realtimeFeed: AlpacaMarketDataFeed {
        let resolvedSession = session ?? MarketSessionSnapshot.current(for: overview).session
        return resolvedSession == .overnight ? .overnight : .iex
    }
}

private struct IndexProxyGrid: View {
    @Environment(\.marketColors) private var market
    let quotes: [MarketIndexQuote]
    let onSelect: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(quotes) { quote in
                IndexProxyTile(market: market, quote: quote) { onSelect(quote.symbol) }
                    .equatable()
            }
        }
    }
}

private struct IndexProxyTile: Equatable, View {
    @Environment(\.usesSidebarControls) private var usesSidebarControls
    let market: MarketColorMode
    let quote: MarketIndexQuote
    let onSelect: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.market == rhs.market && lhs.quote == rhs.quote
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: quote.symbol)
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)

                    if !usesSidebarControls {
                        Spacer(minLength: 2)
                        Text(shortTitle)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }

                AppPriceText(
                    quote.price,
                    priceCategory: .stock,
                    font: .system(size: 16, weight: .bold, design: .rounded),
                    minimumScaleFactor: 0.72
                )

                Text(AppFormatter.signedPercent(quote.percentChange))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(percentTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, usesSidebarControls ? 6 : 10)
            .padding(.vertical, 10)
            .background(
                Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: usesSidebarControls ? shortTitle : ""))
    }

    private var shortTitle: String {
        switch quote.symbol.uppercased() {
        case "SPY":
            "S&P"
        case "QQQ":
            "NDX"
        case "DIA":
            "Dow"
        default:
            quote.title
        }
    }

    private var percentTint: Color {
        market.percentRatio(quote.percentChange)
    }
}
