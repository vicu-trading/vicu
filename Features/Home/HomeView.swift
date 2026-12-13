import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var accountPolling = HomeAccountPolling()
    @State private var isVisible = false
    @State private var intelligenceSnapshot: PortfolioIntelligenceSnapshot?
    @State private var assistantLaunch: AssistantLaunch?
    @State private var activeNavigation: HomeNavigationRoute?

    var body: some View {
        if app.activeAccountContext == nil {
            guestBody
        } else {
            connectedBody
        }
    }

    private var guestBody: some View {
        BasicLayout(L10n.HomeAI.cockpitTitle, style: .list) {
            PortfolioLockedPreview()
        }
    }

    @ViewBuilder
    private var connectedBody: some View {
        let loadingState = HomeInitialLoadingState(
            portfolio: app.portfolio,
            credentialsStatus: app.credentialsStatus
        )
        let snapshot = intelligenceSnapshot ?? LocalPortfolioIntelligenceService().analyzeSync(
            portfolio: app.portfolio,
            environment: app.environment,
            locale: app.appLanguage.locale
        )

        BasicLayout(L10n.HomeAI.cockpitTitle, style: .scroll(spacing: AppTheme.Spacing.section)) {
            HomeHeroView(showsInitialSkeleton: loadingState.history)

            HomeOverviewMetricsCard(
                allocation: snapshot.allocation,
                totalUnrealizedPL: snapshot.attribution.totalUnrealizedPL,
                hasPositions: !app.portfolio.positions.isEmpty,
                showsInitialSkeleton: loadingState.account
            )

            HomeHoldingsRingCard(
                allocation: snapshot.allocation,
                showsInitialSkeleton: loadingState.positions || loadingState.account
            )

            HomeAnalysisCard(
                snapshot: snapshot,
                showsInitialSkeleton: loadingState.account || loadingState.positions
            ) {
                activeNavigation = .analysis
            }

            RecentOrdersSummaryView(showsInitialSkeleton: loadingState.orders)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    assistantLaunch = AssistantLaunch(scope: .portfolio)
                } label: {
                    Image(systemName: AppIcon.Intelligence.copilot)
                }
                .accessibilityLabel(L10n.Assistant.title)
            }

            ToolbarItem(placement: .principal) {
                HomeAccountButton()
            }
        }
        .animation(.snappy(duration: 0.18), value: loadingState)
        .refreshable {
            await app.refresh()
        }
        .task(id: intelligenceSignature) {
            await recomputeIntelligence()
        }
        .onAppear {
            isVisible = true
            if scenePhase != .background {
                accountPolling.start(app: app)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if isVisible {
                    accountPolling.start(app: app)
                }
            case .background:
                accountPolling.stop()
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        .onDisappear {
            isVisible = false
            accountPolling.stop()
        }
        .navigationDestination(item: $activeNavigation) { route in
            switch route {
            case .asset(let symbol):
                AssetDetailView(symbol: symbol)
            case .analysis:
                PortfolioAnalysisView(snapshot: snapshot)
            }
        }
        .sheet(item: $assistantLaunch) { launch in
            VicuAssistantSheet(launch: launch) { destination in
                assistantLaunch = nil
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(220))
                    switch destination {
                    case .asset(let symbol):
                        activeNavigation = .asset(symbol: symbol)
                    case .theme:
                        break
                    }
                }
            }
        }
    }

    private var intelligenceSignature: Int {
        let portfolio = app.portfolio
        var hasher = Hasher()
        hasher.combine(portfolio.account)
        hasher.combine(portfolio.positions)
        for order in portfolio.orders {
            hasher.combine(order.id)
            hasher.combine(order.status)
            hasher.combine(order.symbol)
        }
        hasher.combine(portfolio.historyRange)
        hasher.combine(portfolio.historyUpdatedAtByRange[portfolio.historyRange])
        hasher.combine(app.environment)
        hasher.combine(app.appLanguage)
        return hasher.finalize()
    }

    private func recomputeIntelligence() async {
        let next = await app.analyzePortfolioIntelligence()
        guard !Task.isCancelled else { return }
        intelligenceSnapshot = next
    }
}

struct PortfolioLockedPreview: View {
    var body: some View {
        BrokerLockedPreview(title: L10n.Guest.portfolioTitle, message: L10n.Guest.portfolioMessage) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                HomeHeroSkeleton()
                HomeOverviewMetricsSkeleton()
                HomeOrderRowsSkeleton(rowCount: 4, isNeutral: true)
            }
        }
    }
}

struct BrokerLockedPreview<Preview: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @ViewBuilder let preview: Preview

    private var actionTitle: LocalizedStringKey {
        if app.isGuestSession { return "acct.enter" }
        return app.vicuSession?.connections.isEmpty == true ? "acct.addBroker" : "acct.brokers"
    }

    private var detail: LocalizedStringKey {
        if app.isGuestSession { return message }
        return app.expiredOAuthIdentity != nil ? "acct.expired" : "acct.chooseHint"
    }

    var body: some View {
        AppTheme.ColorToken.pageBackground
            .overlay(alignment: .top) {
                if !reduceTransparency {
                    preview
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                        .padding(.top, AppTheme.Spacing.pageTop)
                        .blur(radius: 5)
                        .opacity(0.78)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .overlay {
                ViewThatFits(in: .vertical) {
                    prompt(showMark: true)
                    prompt(showMark: false)
                    ScrollView { prompt(showMark: false) }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .padding(.horizontal, 24)
            }
    }

    private func prompt(showMark: Bool) -> some View {
        VStack(spacing: 0) {
            if showMark {
                VicuBrandMark()
                    .frame(width: 54, height: 54)
                    .padding(.bottom, 18)
            }

            Text(app.isGuestSession ? title : "acct.noTrading")
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(AppTypography.description)
                .foregroundStyle(Color.primary.opacity(contrast == .increased ? 1 : 0.74))
                .lineSpacing(AppTypography.secondaryLineSpacing)
                .padding(.top, 8)
                .padding(.horizontal, 6)

            Button {
                app.requireBrokerAccount()
            } label: {
                Text(actionTitle)
                    .font(.headline)
                    .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(AppSheetPressButtonStyle())
            .accessibilityIdentifier("guest.connectBrokerageButton")
            .padding(.top, 24)

            Button {
                app.selectedTab = .markets
            } label: {
                Text(L10n.Guest.browseMarkets)
                    .font(AppTypography.control)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("guest.browseMarketsButton")
            .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, showMark ? 28 : 20)
        .padding(.bottom, 12)
        .frame(maxWidth: 352)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(BrokerPromptSurface(opaque: reduceTransparency || contrast == .increased))
        .padding(.vertical, 12)
    }
}

private struct BrokerPromptSurface: ViewModifier {
    let opaque: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        if opaque {
            content.background(AppTheme.ColorToken.groupedSurface, in: shape)
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private enum HomeNavigationRoute: Hashable {
    case asset(symbol: String)
    case analysis
}

private struct HomeInitialLoadingState: Equatable {
    let account: Bool
    let positions: Bool
    let orders: Bool
    let history: Bool

    init(portfolio: PortfolioState, credentialsStatus: CredentialsStatus) {
        let isInitialPortfolioRefresh = credentialsStatus.isTesting || portfolio.isRefreshing
        account = !portfolio.hasLoadedAccount && isInitialPortfolioRefresh
        positions = !portfolio.hasLoadedPositions && isInitialPortfolioRefresh
        orders = !portfolio.hasLoadedOrders && isInitialPortfolioRefresh
        history = !portfolio.hasLoadedHistory && (isInitialPortfolioRefresh || portfolio.isLoadingHistory)
    }
}

private struct HomeAccountButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        Button { app.showsBrokerManager = true } label: {
            if let active = app.activeLinkedIdentity {
                Label(active.brokerSummary(locale), systemImage: "chevron.up.chevron.down")
                    .labelStyle(.titleAndIcon).font(AppTypography.control)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .frame(minHeight: 44)
            }
        }
    }
}

#Preview {
    NavigationStack {
        HomeView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
