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
    private var realtimeDisposeBag = DisposeBag()

    init(overview: MarketOverview, app: AppModel) {
        self.overview = overview
        self.app = app
    }

    var displayedQuotes: [MarketIndexQuote] {
        liveQuotes.isEmpty ? overview.indexQuotes : liveQuotes
    }

    var realtimeFeed: AlpacaMarketDataFeed {
        MarketSessionSnapshot.current(for: overview).session == .overnight ? .overnight : .iex
    }

    func sync(overview newOverview: MarketOverview) {
        self.overview = newOverview
        if liveQuotes.isEmpty {
            liveQuotes = newOverview.indexQuotes
        } else {
            apply(newOverview.indexQuotes)
        }
    }

    func bindRealtime() {
        guard let app, app.canBrowseMarkets, !overview.indexQuotes.isEmpty else {
            stopRealtime()
            return
        }

        do {
            let source = try app.streamAssetMarketData(
                symbols: overview.indexQuotes.map(\.symbol),
                feed: realtimeFeed,
                channels: AlpacaRealtimeChannel.tradeQuote
            )
            let disposeBag = DisposeBag()
            var interruption = RealtimeInterruption()
            source
                .buffer(
                    timeSpan: Self.realtimeVisualRefreshInterval,
                    count: Self.realtimeVisualRefreshMaxBatchSize,
                    scheduler: MainScheduler.instance
                )
                .filter { !$0.isEmpty }
                .map { events in
                    var hasResumed = false
                    for case .connection(let status) in events where interruption.ends(with: status) {
                        hasResumed = true
                    }
                    return (updates: MarketIndexRealtimeReducer.latestPrices(from: events), hasResumed: hasResumed)
                }
                .observe(on: MainScheduler.instance)
                .subscribe(
                    onNext: { [weak self, weak app] batch in
                        Task { @MainActor [weak self, weak app] in
                            if let updates = batch.updates {
                                self?.apply(updates)
                            }
                            if batch.hasResumed, let app {
                                _ = try? await app.fetchMarketOverview(forceRefresh: true)
                            }
                        }
                    },
                    onError: { _ in }
                )
                .disposed(by: disposeBag)
            realtimeDisposeBag = disposeBag
        } catch {
            stopRealtime()
        }
    }

    func stopRealtime() {
        realtimeDisposeBag = DisposeBag()
    }

    private func apply(_ updates: [MarketIndexRealtimePrice]) {
        var nextQuotes = displayedQuotes
        var didChange = false

        for update in updates {
            guard let index = nextQuotes.firstIndex(where: { $0.symbol == update.symbol }) else {
                continue
            }

            let updatedQuote = nextQuotes[index].updating(price: update.price, previousClose: update.previousClose)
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

    private func apply(_ quotes: [MarketIndexQuote]) {
        var nextQuotes = displayedQuotes
        var didChange = false

        for quote in quotes {
            guard let index = nextQuotes.firstIndex(where: { $0.symbol == quote.symbol }) else {
                continue
            }

            let currentQuote = nextQuotes[index]
            let nextQuote = quote.price == nil && currentQuote.price != nil ? currentQuote : quote
            guard nextQuote != currentQuote else {
                continue
            }

            nextQuotes[index] = nextQuote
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

    var body: some View {
        IndexProxyGrid(quotes: store?.displayedQuotes ?? overview.indexQuotes)
            .onAppear {
                isVisible = true
                let current = ensureStore()
                current.sync(overview: overview)
                current.bindRealtime()
            }
            .onChange(of: baselineID) { _, _ in
                ensureStore().sync(overview: overview)
            }
            .onChange(of: realtimeStreamID) { _, _ in
                if isVisible {
                    ensureStore().bindRealtime()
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

    private var displayedQuotes: [MarketIndexQuote] {
        store?.displayedQuotes ?? overview.indexQuotes
    }

    private var baselineID: String {
        overview.indexQuotes
            .map { quote in
                [
                    quote.symbol,
                    quote.price.map(String.init(describing:)) ?? "",
                    quote.change.map(String.init(describing:)) ?? "",
                    quote.percentChange.map(String.init(describing:)) ?? ""
                ].joined(separator: ":")
            }
            .joined(separator: "|")
    }

    private var realtimeStreamID: String {
        guard app.canBrowseMarkets, !overview.indexQuotes.isEmpty else {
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
    let quotes: [MarketIndexQuote]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(quotes) { quote in
                IndexProxyTile(quote: quote)
                    .equatable()
            }
        }
    }
}

private struct IndexProxyTile: Equatable, View {
    let quote: MarketIndexQuote

    var body: some View {
        NavigationLink {
            AssetDetailView(symbol: quote.symbol)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: quote.symbol)
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    Text(shortTitle)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                AppPriceText(
                    quote.price,
                    priceCategory: .stock,
                    font: .system(size: 16, weight: .bold, design: .rounded),
                    minimumScaleFactor: 0.72,
                    isAnimated: true
                )

                Text(AppFormatter.signedPercent(quote.percentChange))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(percentTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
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
        guard quote.percentChange != nil else {
            return .secondary
        }
        return quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }
}

private struct MarketIndexRealtimePrice {
    let symbol: String
    let price: Double
    let previousClose: Double?

    init?(event: AssetRealtimeEvent) {
        guard case .trade(let trade) = event, let price = trade.price, price.isFinite, price > 0 else { return nil }
        symbol = trade.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.price = price
        previousClose = trade.previousClose
    }
}

private enum MarketIndexRealtimeReducer {
    static func latestPrices(from events: [AssetRealtimeEvent]) -> [MarketIndexRealtimePrice]? {
        var latestBySymbol: [String: MarketIndexRealtimePrice] = [:]
        for event in events {
            guard let update = MarketIndexRealtimePrice(event: event) else {
                continue
            }

            latestBySymbol[update.symbol] = update
        }

        return latestBySymbol.isEmpty ? nil : Array(latestBySymbol.values)
    }
}
