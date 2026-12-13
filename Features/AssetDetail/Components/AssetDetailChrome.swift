import Observation
import SwiftUI

@MainActor
@Observable
final class AssetDetailScrollChromeState {
    private static let headerTitleRevealOffset: CGFloat = 56
    private static let headerTitleHideOffset: CGFloat = 18

    private(set) var showsHeaderTitle = false
    private(set) var isTradeBarVisible = true

    @ObservationIgnored private let tradeBarScrollTracker = AssetDetailTradeBarScrollTracker()

    func reset() {
        tradeBarScrollTracker.reset()
        if !isTradeBarVisible {
            isTradeBarVisible = true
        }
    }

    func updateScrollPhase(_ phase: ScrollPhase) {
        tradeBarScrollTracker.updateScrollPhase(phase)
    }

    func update(metrics: AssetDetailScrollMetrics) {
        updateHeaderTitleVisibility(for: Self.headerRevealRegion(for: metrics.normalizedOffsetY))
        updateTradeBarVisibility(for: metrics)
    }

    private static func headerRevealRegion(for offset: CGFloat) -> AssetDetailHeaderRevealRegion {
        if offset >= headerTitleRevealOffset {
            return .visible
        }

        if offset <= headerTitleHideOffset {
            return .hidden
        }

        return .hold
    }

    private func updateHeaderTitleVisibility(for region: AssetDetailHeaderRevealRegion) {
        let nextValue: Bool?
        switch region {
        case .hidden:
            nextValue = false
        case .hold:
            nextValue = nil
        case .visible:
            nextValue = true
        }

        guard let nextValue, showsHeaderTitle != nextValue else {
            return
        }

        withAnimation(.easeOut(duration: 0.16)) {
            showsHeaderTitle = nextValue
        }
    }

    private func updateTradeBarVisibility(for metrics: AssetDetailScrollMetrics) {
        guard let nextVisible = tradeBarScrollTracker.update(
            offsetY: metrics.normalizedOffsetY,
            maxOffsetY: metrics.maxOffsetY
        ), nextVisible != isTradeBarVisible else {
            return
        }

        let animation: Animation = nextVisible
            ? .spring(response: 0.36, dampingFraction: 0.80)
            : .spring(response: 0.30, dampingFraction: 0.92)

        withAnimation(animation) {
            isTradeBarVisible = nextVisible
        }
    }
}

private enum AssetDetailHeaderRevealRegion: Equatable {
    case hidden
    case hold
    case visible
}

struct AssetDetailScrollMetrics: Equatable {
    let rawOffsetY: CGFloat
    let normalizedOffsetY: CGFloat
    let maxOffsetY: CGFloat

    init(geometry: ScrollGeometry) {
        let raw = geometry.contentOffset.y
        let normalized = raw + geometry.contentInsets.top
        let maxOffset = max(
            0,
            geometry.contentSize.height
                - geometry.containerSize.height
                + geometry.contentInsets.top
                + geometry.contentInsets.bottom
        )

        rawOffsetY = raw.rounded()
        normalizedOffsetY = normalized.rounded()
        maxOffsetY = maxOffset.rounded()
    }
}

final class AssetDetailTradeBarScrollTracker {
    private static let topRevealThreshold: CGFloat = 12
    private static let minimumScrollableDistance: CGFloat = 24
    private static let hideStartOffset: CGFloat = 36
    private static let hideDeltaThreshold: CGFloat = 22
    private static let showDeltaThreshold: CGFloat = 14

    private var lastClampedOffsetY: CGFloat?
    private var accumulatedDelta: CGFloat = 0
    private var scrollPhase: ScrollPhase = .idle
    private(set) var isVisible = true

    func reset() {
        lastClampedOffsetY = nil
        accumulatedDelta = 0
        scrollPhase = .idle
        isVisible = true
    }

    func updateScrollPhase(_ phase: ScrollPhase) {
        scrollPhase = phase
        if phase == .idle {
            accumulatedDelta = 0
        }
    }

    func update(offsetY: CGFloat, maxOffsetY: CGFloat, isUserDriven: Bool? = nil) -> Bool? {
        let userDriven = isUserDriven ?? (scrollPhase == .interacting || scrollPhase == .decelerating)
        if maxOffsetY <= Self.minimumScrollableDistance || offsetY <= Self.topRevealThreshold {
            lastClampedOffsetY = max(offsetY, 0)
            accumulatedDelta = 0
            guard !isVisible else { return nil }
            isVisible = true
            return true
        }

        let clampedY = min(max(offsetY, 0), maxOffsetY)
        defer { lastClampedOffsetY = clampedY }

        guard userDriven, let previousY = lastClampedOffsetY else {
            accumulatedDelta = 0
            return nil
        }

        let delta = clampedY - previousY
        guard delta != 0 else {
            return nil
        }

        if (delta > 0 && accumulatedDelta < 0) || (delta < 0 && accumulatedDelta > 0) {
            accumulatedDelta = delta
        } else {
            accumulatedDelta += delta
        }

        if accumulatedDelta >= Self.hideDeltaThreshold, clampedY >= Self.hideStartOffset {
            accumulatedDelta = 0
            guard isVisible else { return nil }
            isVisible = false
            return false
        }

        if accumulatedDelta <= -Self.showDeltaThreshold {
            accumulatedDelta = 0
            guard !isVisible else { return nil }
            isVisible = true
            return true
        }

        return nil
    }
}

struct AssetDetailNavPrincipalView: View {
    let store: AssetDetailStore
    let scrollChrome: AssetDetailScrollChromeState

    var body: some View {
        let connectionStatus = store.headerConnectionStatus
        let showsTitle = scrollChrome.showsHeaderTitle

        ZStack {
            if let connectionStatus {
                AssetRealtimeStatusPill(status: connectionStatus)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                Text(verbatim: store.symbol)
                    .font(.headline.weight(.bold))
                    .monospaced()
                    .foregroundStyle(.primary)
                    .opacity(showsTitle ? 1 : 0)
                    .scaleEffect(showsTitle ? 1 : 0.96)
                    .accessibilityHidden(!showsTitle)
            }
        }
        .animation(.smooth(duration: 0.18), value: showsTitle)
        .animation(.snappy(duration: 0.18), value: connectionStatus?.title)
    }
}

struct AssetDetailShareToolbarButton: View {
    let isPreparingShare: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isPreparingShare {
                ProgressView()
                    .controlSize(.small)
                    .tint(.primary)
            } else {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(.primary)
            }
        }
        .disabled(isPreparingShare)
        .accessibilityLabel(L10n.Common.share)
    }
}

struct AssetDetailFavoriteToolbarButton: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    let symbol: String

    @State private var pendingWatchlistIDs = Set<String>()

    private var normalizedSymbol: String {
        WatchlistSymbolParser.symbol(from: symbol)
    }

    var body: some View {
        let isFavorite = app.isFavoriteMarketSymbol(symbol)
        let watchlists = app.watchlistsStore.watchlists

        Menu {
            Button { app.togglePersonalSymbol(symbol) } label: {
                Label(isFavorite ? "acct.unstar" : "acct.star", systemImage: isFavorite ? "heart.slash" : "heart")
            }
            if app.hasCredentials && watchlists.isEmpty {
                Button {
                    Task { await app.toggleFavoriteMarketSymbol(symbol) }
                } label: {
                    Label(
                        app.favoriteMarketSymbols.contains(normalizedSymbol) ? "acct.removeBrokerSymbol" : "acct.brokerSymbol",
                        systemImage: "building.columns"
                    )
                }
            } else if !watchlists.isEmpty {
                Section(L10n.Watchlists.addToListsTitle(symbol: normalizedSymbol, locale: locale)) {
                    ForEach(watchlists) { watchlist in
                        let contains = watchlist.symbols.contains { WatchlistSymbolParser.symbol(from: $0) == normalizedSymbol }
                        Button {
                            Task { await toggle(watchlist, contains: contains) }
                        } label: {
                            if contains {
                                Label {
                                    Text(verbatim: watchlist.name)
                                } icon: {
                                    Image(systemName: "checkmark")
                                }
                            } else {
                                Text(verbatim: watchlist.name)
                            }
                        }
                        .disabled(pendingWatchlistIDs.contains(watchlist.id))
                    }
                }
            }
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .foregroundStyle(isFavorite ? AppTheme.ColorToken.brandText : .primary)
        } primaryAction: {
            app.togglePersonalSymbol(symbol)
        }
        .sensoryFeedback(.selection, trigger: isFavorite)
        .accessibilityLabel(L10n.Markets.favorites)
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .task(id: app.pageCacheScopeID ?? "none") {
            guard app.hasCredentials,
                  !app.watchlistsStore.hasLoadedOnce,
                  !app.watchlistsStore.isLoading else {
                return
            }
            await app.watchlistsStore.load(app: app)
        }
    }

    private func toggle(_ watchlist: AlpacaWatchlist, contains: Bool) async {
        pendingWatchlistIDs.insert(watchlist.id)
        defer { pendingWatchlistIDs.remove(watchlist.id) }

        do {
            _ = contains
                ? try await app.watchlistsStore.removeSymbol(normalizedSymbol, from: watchlist, app: app)
                : try await app.watchlistsStore.addSymbol(normalizedSymbol, to: watchlist, app: app)
            toastCenter.show(
                contains
                    ? L10n.Watchlists.symbolRemovedToast(symbol: normalizedSymbol, locale: locale)
                    : L10n.Watchlists.symbolsAddedToast(name: watchlist.name, locale: locale),
                systemImage: contains ? "minus.circle.fill" : "plus.circle.fill"
            )
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }
}

private struct AssetRealtimeStatusPill: View {
    let status: AssetRealtimeConnectionStatus

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)

            Text(status.title)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(tint.opacity(0.12), in: Capsule())
    }

    private var tint: Color {
        switch status {
        case .live:
            AppTheme.ColorToken.positive
        case .connecting, .authenticating, .subscribing, .reconnecting:
            AppTheme.ColorToken.brandAlt
        case .disconnected:
            AppTheme.ColorToken.icon
        case .failed:
            AppTheme.ColorToken.negative
        }
    }
}

struct AssetDetailTradeBarContainer: View {
    let store: AssetDetailStore
    let scrollChrome: AssetDetailScrollChromeState
    let supportsNews: Bool
    let showOrders: () -> Void
    let showNews: () -> Void
    let showOptions: () -> Void
    let requiresBrokerAccount: Bool
    let connectBroker: () -> Void
    let openTrade: (OrderSide) -> Void

    var body: some View {
        let isVisible = scrollChrome.isTradeBarVisible

        ZStack {
            if store.canShowTradeActions {
                AssetDetailTradeBar(
                    symbol: store.symbol,
                    supportsNews: supportsNews,
                    supportsOptions: store.supportsOptions,
                    showOrders: showOrders,
                    showNews: showNews,
                    showOptions: showOptions,
                    requiresBrokerAccount: requiresBrokerAccount,
                    connectBroker: connectBroker,
                    openTrade: openTrade
                )
                .offset(y: isVisible ? 0 : 104)
                .scaleEffect(isVisible ? 1 : 0.90, anchor: .bottom)
                .opacity(isVisible ? 1 : 0)
                .allowsHitTesting(isVisible)
                .accessibilityHidden(!isVisible)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .bottom)
                            .combined(with: .opacity)
                            .combined(with: .scale(scale: 0.92, anchor: .bottom)),
                        removal: .move(edge: .bottom).combined(with: .opacity)
                    )
                )
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: store.canShowTradeActions)
    }
}

private struct AssetDetailTradeBar: View {
    let symbol: String
    let supportsNews: Bool
    let supportsOptions: Bool
    let showOrders: () -> Void
    let showNews: () -> Void
    let showOptions: () -> Void
    let requiresBrokerAccount: Bool
    let connectBroker: () -> Void
    let openTrade: (OrderSide) -> Void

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
        HStack(spacing: 12) {
            AssetTradeMoreButton(
                supportsNews: requiresBrokerAccount || supportsNews,
                supportsOptions: supportsOptions,
                usesGlass: usesGlass,
                showOrders: showOrders,
                showNews: showNews,
                showOptions: showOptions
            )

            if requiresBrokerAccount {
                AssetConnectBrokerButton(usesGlass: usesGlass, connectBroker: connectBroker)
                    .frame(maxWidth: .infinity)
            } else {
                AssetTradePrimaryGroup(symbol: symbol, usesGlass: usesGlass, openTrade: openTrade)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct AssetTradePrimaryGroup: View {
    let symbol: String
    let usesGlass: Bool
    let openTrade: (OrderSide) -> Void

    var body: some View {
        if usesGlass, #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    AssetTradeSideButton(side: .buy, usesGlass: true, openTrade: openTrade)
                    AssetTradeSideButton(side: .sell, usesGlass: true, openTrade: openTrade)
                }
            }
            .frame(height: 54)
        } else {
            HStack(spacing: 10) {
                AssetTradeSideButton(side: .buy, usesGlass: false, openTrade: openTrade)
                AssetTradeSideButton(side: .sell, usesGlass: false, openTrade: openTrade)
            }
            .frame(height: 54)
        }
    }
}

struct AssetConnectBrokerButton: View {
    @Environment(AppModel.self) private var app
    let usesGlass: Bool
    var height: CGFloat = 54
    var accessibilityID: String = "assetDetail.connectBrokerageButton"
    let connectBroker: () -> Void

    var body: some View {
        Button(action: connectBroker) {
            Text(app.isGuestSession ? "acct.enter" : app.vicuSession?.connections.isEmpty == true ? "acct.addBroker" : "acct.brokers")
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .foregroundStyle(.primary)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(AssetTradeGlassPillModifier(usesGlass: usesGlass))
        .accessibilityIdentifier(accessibilityID)
    }
}

private struct AssetTradeSideButton: View {
    @Environment(\.locale) private var locale

    let side: OrderSide
    let usesGlass: Bool
    let openTrade: (OrderSide) -> Void

    var body: some View {
        Button {
            openTrade(side)
        } label: {
            Text(side.titleText(locale: locale))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(AssetTradeSideButtonGlassModifier(tint: side.tradeActionTint, usesGlass: usesGlass))
    }
}

private struct AssetTradeSideButtonGlassModifier: ViewModifier {
    let tint: Color
    let usesGlass: Bool

    func body(content: Content) -> some View {
        if usesGlass, #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(tint.opacity(0.84)).interactive(), in: .capsule)
        } else {
            content
                .background(tint, in: Capsule())
                .shadow(color: tint.opacity(0.18), radius: 10, y: 4)
        }
    }
}

private struct AssetTradeMoreButton: View {
    @Environment(\.locale) private var locale

    let supportsNews: Bool
    let supportsOptions: Bool
    let usesGlass: Bool
    let showOrders: () -> Void
    let showNews: () -> Void
    let showOptions: () -> Void

    var body: some View {
        Menu {
            if supportsNews {
                Button(action: showNews) {
                    Label(L10n.AssetDetailMore.news(locale: locale), systemImage: "newspaper")
                }
            }

            Button(action: showOrders) {
                Label(L10n.Orders.title, systemImage: "doc.text.magnifyingglass")
            }

            if supportsOptions {
                Button(action: showOptions) {
                    Label(
                        L10n.PositionCategory.title(.option, locale: locale),
                        systemImage: "chart.line.uptrend.xyaxis"
                    )
                }
            }
        } label: {
            AssetMoreActionsIcon()
                .foregroundStyle(.primary)
                .frame(width: 54, height: 54)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(AssetTradeGlassPillModifier(usesGlass: usesGlass))
        .accessibilityLabel(L10n.AssetDetailMore.actions(locale: locale))
    }
}

private struct AssetMoreActionsIcon: View {
    var body: some View {
        Canvas { context, size in
            let color = Color.primary
            let lineWidth = max(2.2, size.width * 0.044)
            let bodyWidth = size.width * 0.48
            let bodyHeight = size.height * 0.38
            let bodyRect = CGRect(
                x: (size.width - bodyWidth) / 2,
                y: size.height * 0.44,
                width: bodyWidth,
                height: bodyHeight
            )
            let cornerRadius = size.width * 0.085

            let bodyPath = Path(roundedRect: bodyRect, cornerRadius: cornerRadius)
            context.stroke(bodyPath, with: .color(color), lineWidth: lineWidth)

            let lowerCapWidth = size.width * 0.40
            let lowerCapRect = CGRect(
                x: (size.width - lowerCapWidth) / 2,
                y: size.height * 0.305,
                width: lowerCapWidth,
                height: lineWidth
            )
            context.fill(Path(roundedRect: lowerCapRect, cornerRadius: lineWidth / 2), with: .color(color))

            let upperCapWidth = size.width * 0.30
            let upperCapRect = CGRect(
                x: (size.width - upperCapWidth) / 2,
                y: size.height * 0.205,
                width: upperCapWidth,
                height: lineWidth
            )
            context.fill(Path(roundedRect: upperCapRect, cornerRadius: lineWidth / 2), with: .color(color))
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }
}

private struct AssetTradeGlassPillModifier: ViewModifier {
    let usesGlass: Bool

    func body(content: Content) -> some View {
        if usesGlass, #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(Color.white.opacity(0.12)).interactive(), in: .capsule)
        } else {
            content
                .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(Color(.separator).opacity(0.14))
                }
                .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
        }
    }
}
