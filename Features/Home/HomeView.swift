import SwiftUI

private struct SelectedOrder: Identifiable, Hashable {
    let order: AlpacaOrder

    var id: String { order.id }

    static func == (lhs: SelectedOrder, rhs: SelectedOrder) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var intelligenceSnapshot: PortfolioIntelligenceSnapshot?
    @State private var assistantLaunch: AssistantLaunch?
    @State private var showsAnalysis = false
    @State private var selectedOrder: SelectedOrder?
    @State private var viewport = FormViewport()

    var body: some View {
        Group {
            if app.activeAccountContext == nil {
                guestBody
            } else {
                connectedBody
            }
        }
        .modifier(HomeNoticeToolbar())
    }

    private var guestBody: some View {
        BasicLayout(verbatim: L10n.HomeAI.cockpitTitle(locale: app.appLanguage.locale), style: .list) {
            VStack(spacing: 0) {
                HomeNoticeSection(topSpacing: AppTheme.Spacing.pageTop)
                    .pagePadding()
                PortfolioLockedPreview()
            }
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

        BasicLayout(verbatim: L10n.HomeAI.cockpitTitle(locale: app.appLanguage.locale), style: .scroll()) {
            AdaptiveColumns {
                HomeNoticeSection()

                HomeHeroView(showsInitialSkeleton: loadingState.history)
                    .formPositionMarker("history")
                    .adaptiveColumn(.leading)

                HomeOverviewMetricsCard(
                    allocation: snapshot.allocation,
                    totalUnrealizedPL: snapshot.attribution.totalUnrealizedPL,
                    hasLoadedPositions: app.portfolio.hasLoadedPositions,
                    hasPositions: !app.portfolio.positions.isEmpty,
                    showsInitialSkeleton: loadingState.account
                )
                .formPositionMarker("overview")
                .adaptiveColumn(.leading)

                HomeHoldingsRingCard(
                    allocation: snapshot.allocation,
                    showsInitialSkeleton: loadingState.positions || loadingState.account
                )
                .formPositionMarker("holdings")
                .adaptiveColumn(.trailing)

                HomeAnalysisCard(
                    snapshot: snapshot,
                    showsInitialSkeleton: loadingState.account || loadingState.positions
                ) {
                    showsAnalysis = true
                }
                .formPositionMarker("analysis")
                .adaptiveColumn(.leading)

                RecentOrdersSummaryView(showsInitialSkeleton: loadingState.orders) { order in
                    viewport.rememberNavigationSource("recentOrders")
                    selectedOrder = SelectedOrder(order: order)
                }
                .formPositionMarker("recentOrders")
                .adaptiveColumn(.trailing)
            }
            .overlay(alignment: .bottom) {
                Color.clear
                    .frame(height: 1)
                    .formEndMarker()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .preservesFormPosition(in: viewport, isActive: selectedOrder == nil)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    assistantLaunch = AssistantLaunch(scope: .portfolio)
                } label: {
                    Label(L10n.Assistant.title, systemImage: AppIcon.Intelligence.copilot)
                }
                .accessibilityLabel(L10n.Assistant.title)
            }
        }
        .animation(.snappy(duration: 0.18), value: loadingState)
        .vicuRefreshable {
            await app.refresh()
        }
        .task(id: intelligenceSignature) {
            await recomputeIntelligence()
        }
        .followsHoldingPrices(in: app)
        .navigationDestination(item: $selectedOrder) { selection in
            OrderDetailView(order: selection.order)
        }
        .navigationDestination(isPresented: $showsAnalysis) {
            PortfolioAnalysisView(snapshot: snapshot)
        }
        .assistantSheet($assistantLaunch)
    }

    private var intelligenceSignature: HomeIntelligenceKey {
        HomeIntelligenceKey(
            valuationRevision: app.portfolio.valuationRevision,
            environment: app.environment,
            language: app.appLanguage
        )
    }

    private func recomputeIntelligence() async {
        let next = await app.analyzePortfolioIntelligence()
        guard !Task.isCancelled, next != intelligenceSnapshot else { return }
        intelligenceSnapshot = next
    }
}

private struct HomeNoticeSection: View {
    var topSpacing: CGFloat = 0
    @Environment(AppModel.self) private var app

    var body: some View {
        if let notice = app.homeNotice, notice.severity != .info {
            HomeNoticeCard(notice: notice)
                .padding(.top, topSpacing)
                .transition(.opacity)
        }
    }
}

struct PortfolioLockedPreview: View {
    var onBrowseMarkets: (() -> Void)?

    var body: some View {
        BrokerLockedPreview(message: L10n.Guest.portfolioMessage, onBrowseMarkets: onBrowseMarkets) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                HomeHeroSkeleton()
                HomeOverviewMetricsSkeleton()
                HomeOrderRowsSkeleton(rowCount: 4)
            }
        }
    }
}

struct BrokerLockedPreview<Preview: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    let message: LocalizedStringKey
    var onBrowseMarkets: (() -> Void)?
    @ViewBuilder let preview: Preview

    var body: some View {
        Color.clear
            .overlay(alignment: .top) {
                if !reduceTransparency && contrast != .increased {
                    preview
                        .fixedSize(horizontal: false, vertical: true)
                        .pagePadding()
                        .padding(.top, AppTheme.Spacing.pageTop)
                        .blur(radius: 4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.7), location: 0),
                        .init(color: .clear, location: 0.38),
                        .init(color: .clear, location: 0.62),
                        .init(color: .black.opacity(0.6), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .background(AppTheme.ColorToken.pageBackground)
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
        let access = app.brokerAccessPrompt
        return VStack(spacing: 0) {
            if showMark {
                VicuBrandMark()
                    .frame(width: 54, height: 54)
                    .padding(.bottom, 18)
            }

            Text(access.detail(guestMessage: message))
                .font(.headline)
                .foregroundStyle(.primary)
                .lineSpacing(AppTypography.secondaryLineSpacing)
                .accessibilityAddTraits(.isHeader)

            Button {
                app.requireBrokerAccount()
            } label: {
                Text(access.title)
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
                onBrowseMarkets?()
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
        .frame(maxWidth: 304)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
    }
}

private struct HomeIntelligenceKey: Equatable {
    let valuationRevision: Int
    let environment: TradeEnvironment
    let language: AppLanguage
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

#Preview {
    NavigationStack {
        HomeView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
