import Observation
import SwiftUI

@MainActor
@Observable
final class AssetDetailScrollChromeState {
    private static let headerTitleRevealOffset: CGFloat = 56
    private static let headerTitleHideOffset: CGFloat = 18

    private(set) var viewportHeight: CGFloat = 0
    private(set) var showsHeaderTitle = false
    private(set) var isTradeBarVisible = true

    @ObservationIgnored var noticeHeight: CGFloat = 0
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
        if viewportHeight != metrics.viewportHeight {
            viewportHeight = metrics.viewportHeight
        }
        updateHeaderTitleVisibility(for: Self.headerRevealRegion(for: metrics.normalizedOffsetY - noticeHeight))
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
    let viewportHeight: CGFloat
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

        viewportHeight = geometry.containerSize.height.rounded(.down)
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

struct AssetDetailActionsToolbarItems: View {
    @Environment(\.locale) private var locale
    let supportsSignals: Bool
    let isPreparingShare: Bool
    let showSignals: () -> Void
    let share: () -> Void

    @ViewBuilder
    var body: some View {
        if supportsSignals {
            Button(action: showSignals) {
                Label(L10n.Signals.text("toolbar", locale: locale), systemImage: "waveform.path.ecg")
            }
        }

        Button(action: share) {
            Label(L10n.Common.share, systemImage: "square.and.arrow.up")
        }
        .disabled(isPreparingShare)
    }
}

struct AssetDetailFavoriteToolbarButton: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    let symbol: String

    private var normalizedSymbol: String {
        WatchlistSymbolParser.listSymbol(from: symbol)
    }

    var body: some View {
        let isFavorite = app.isFavoriteMarketSymbol(symbol)

        Menu {
            Section(L10n.Watchlists.addToListsTitle(symbol: normalizedSymbol, locale: locale)) {
                ForEach(app.watchlistsStore.watchlists) { watchlist in
                    let name = watchlist.displayName(locale: locale)
                    let contains = watchlist.contains(symbol)
                    Button {
                        Task { await toggle(watchlist, contains: contains) }
                    } label: {
                        if contains {
                            Label {
                                Text(verbatim: name)
                            } icon: {
                                Image(systemName: "checkmark")
                            }
                        } else {
                            Text(verbatim: name)
                        }
                    }
                }
            }
        } label: {
            Label(L10n.Markets.favorites, systemImage: isFavorite ? "heart.fill" : "heart")
                .foregroundStyle(.primary)
        } primaryAction: {
            Task { await toggleFavorite() }
        }
        .accessibilityLabel(L10n.Markets.favorites)
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .task(id: app.pageCacheScopeID ?? "none") {
            await app.watchlistsStore.load(app: app)
        }
    }

    private func toggleFavorite() async {
        do {
            try await app.toggleFavoriteMarketSymbol(symbol)
        } catch where error.isRequestCancellation {
            return
        } catch {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func toggle(_ watchlist: UserWatchlist, contains: Bool) async {
        do {
            if contains {
                try await app.watchlistsStore.removeSymbols([symbol], from: watchlist.id, app: app)
                toastCenter.show(
                    L10n.Watchlists.symbolRemovedToast(symbol: normalizedSymbol, locale: locale),
                    systemImage: "minus.circle.fill"
                )
            } else {
                try await app.watchlistsStore.addSymbols([symbol], to: watchlist.id, app: app)
                toastCenter.show(
                    L10n.Watchlists.symbolsAddedToast(name: watchlist.displayName(locale: locale), locale: locale),
                    systemImage: "plus.circle.fill"
                )
            }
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
        case .connecting, .authenticating, .subscribing, .reconnecting, .disconnected:
            AppTheme.ColorToken.icon
        case .failed:
            AppTheme.ColorToken.negative
        }
    }
}

struct AssetDetailTradeBarContainer: View {
    let store: AssetDetailStore
    let isPresentingOptions: Bool
    let scrollChrome: AssetDetailScrollChromeState
    let supportsNews: Bool
    let showOrders: () -> Void
    let showNews: () -> Void
    let showOptions: () -> Void
    let requiresBrokerAccount: Bool
    let connectBroker: () -> Void
    let openTrade: (OrderSide) -> Void

    var body: some View {
        let isVisible = scrollChrome.isTradeBarVisible && !isPresentingOptions

        ZStack {
            if store.canShowTradeActions {
                AssetDetailTradeBar(
                    supportsNews: supportsNews,
                    supportsOptions: store.supportsOptions,
                    showOrders: showOrders,
                    showNews: showNews,
                    showOptions: showOptions,
                    requiresBrokerAccount: requiresBrokerAccount,
                    connectBroker: connectBroker,
                    openTrade: openTrade
                )
                .modifier(AssetTradeBarPresentationModifier(isVisible: isVisible))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: store.canShowTradeActions)
        .animation(.easeOut(duration: 0.15), value: isPresentingOptions)
    }
}

struct AssetTradeBarPresentationModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isVisible: Bool

    func body(content: Content) -> some View {
        content
            .offset(y: isVisible || reduceMotion ? 0 : 104)
            .scaleEffect(isVisible || reduceMotion ? 1 : 0.90, anchor: .bottom)
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
            .transition(
                reduceMotion
                    ? .opacity
                    : .asymmetric(
                        insertion: .move(edge: .bottom)
                            .combined(with: .opacity)
                            .combined(with: .scale(scale: 0.92, anchor: .bottom)),
                        removal: .move(edge: .bottom).combined(with: .opacity)
                    )
            )
    }
}

private struct AssetDetailTradeBar: View {
    let supportsNews: Bool
    let supportsOptions: Bool
    let showOrders: () -> Void
    let showNews: () -> Void
    let showOptions: () -> Void
    let requiresBrokerAccount: Bool
    let connectBroker: () -> Void
    let openTrade: (OrderSide) -> Void

    var body: some View {
        AssetTradeActionBar(
            requiresBrokerAccount: requiresBrokerAccount,
            connectBroker: connectBroker,
            openTrade: openTrade
        ) { usesGlass in
            AssetTradeMoreButton(
                supportsNews: requiresBrokerAccount || supportsNews,
                supportsOptions: supportsOptions,
                usesGlass: usesGlass,
                showOrders: showOrders,
                showNews: showNews,
                showOptions: showOptions
            )
        }
    }
}

struct AssetTradeActionBar<Leading: View>: View {
    let requiresBrokerAccount: Bool
    var connectBrokerAccessibilityID: String = "assetDetail.connectBrokerageButton"
    let connectBroker: () -> Void
    let openTrade: (OrderSide) -> Void
    @ViewBuilder let leading: (Bool) -> Leading

    var body: some View {
        TrailingColumn {
            tradeContent
        }
        .pagePadding(16)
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

    private func content(usesGlass: Bool) -> some View {
        HStack(spacing: 12) {
            leading(usesGlass)

            if requiresBrokerAccount {
                AssetConnectBrokerButton(
                    usesGlass: usesGlass,
                    accessibilityID: connectBrokerAccessibilityID,
                    connectBroker: connectBroker
                )
                .frame(maxWidth: .infinity)
            } else {
                AssetTradePrimaryGroup(usesGlass: usesGlass, openTrade: openTrade)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

extension AssetTradeActionBar where Leading == EmptyView {
    init(
        requiresBrokerAccount: Bool,
        connectBrokerAccessibilityID: String = "assetDetail.connectBrokerageButton",
        connectBroker: @escaping () -> Void,
        openTrade: @escaping (OrderSide) -> Void
    ) {
        self.init(
            requiresBrokerAccount: requiresBrokerAccount,
            connectBrokerAccessibilityID: connectBrokerAccessibilityID,
            connectBroker: connectBroker,
            openTrade: openTrade,
            leading: { _ in EmptyView() }
        )
    }
}

private struct AssetTradePrimaryGroup: View {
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
        let access = app.brokerAccessPrompt
        Button(action: connectBroker) {
            ViewThatFits(in: .horizontal) {
                Text(access.title).fixedSize()
                Text(access.compactTitle)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.primary)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(AssetTradeGlassPillModifier(usesGlass: usesGlass))
        .accessibilityLabel(access.title)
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
