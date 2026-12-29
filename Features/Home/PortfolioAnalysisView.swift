import SwiftUI

struct PortfolioAnalysisView: View {
    @Environment(AppModel.self) private var app

    let snapshot: PortfolioIntelligenceSnapshot

    @State private var route: Route?
    @State private var trade: TradeRoute?
    @State private var assistantLaunch: AssistantLaunch?
    @State private var viewport = FormViewport()

    private static let assistantTasks: [(task: String, titleKey: String)] = [
        ("ASSISTANT_TASK_PORTFOLIO_TODAY", "home_ai.analysis.task.today"),
        ("ASSISTANT_TASK_PORTFOLIO_CONCENTRATION", "home_ai.analysis.task.concentration"),
        ("ASSISTANT_TASK_PORTFOLIO_THEMES", "home_ai.analysis.task.themes")
    ]

    var body: some View {
        ScrollView {
            AdaptiveColumns {
                briefing
                    .formPositionMarker("briefing")
                    .adaptiveColumn(.leading)

                if !snapshot.actions.isEmpty {
                    section(L10n.HomeAI.analysisFindingsTitle) {
                        VStack(spacing: AppTheme.Spacing.group) {
                            ForEach(snapshot.actions) { finding in
                                findingCard(finding)
                                    .formPositionMarker(finding.id)
                            }
                        }
                    }
                    .adaptiveColumn(.leading)
                }

                if snapshot.health.grade != .empty {
                    section(L10n.HomeAI.healthTitle) {
                        healthCard
                            .formPositionMarker("health")
                    }
                    .adaptiveColumn(.trailing)
                }

                section(L10n.Assistant.title) {
                    assistantTasks
                }
                .adaptiveColumn(.trailing)
            }
            .pagePadding()
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
            .overlay(alignment: .bottom) {
                Color.clear
                    .frame(height: 1)
                    .id(FormViewport.endMarker)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .preservesFormPosition(in: viewport, isActive: route == nil && trade == nil && assistantLaunch == nil)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.HomeAI.analysisTitle)
        .navigationBarTitleDisplayMode(.inline)
        .globalNotice()
        .hidesTabBarWhenCompact()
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
        .navigationDestination(item: $route) { route in
            switch route {
            case .account:
                AccountView()
            case .orders:
                OrdersView()
            case .positions:
                PositionsView()
            case .position(let symbol):
                if let position = app.portfolio.positions.first(where: { $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame }) {
                    PositionDetailView(position: position)
                } else {
                    PositionDetailView(symbol: symbol)
                }
            case .asset(let symbol):
                AssetDetailView(symbol: symbol)
            }
        }
        .sheet(item: $trade) { trade in
            NavigationStack {
                switch trade {
                case .stock(let symbol, let side):
                    TradeView(symbol: symbol, side: side, showsCloseButton: true)
                case .option(let symbol, let intent):
                    OptionTradeView(contractSymbol: symbol, initialIntent: intent, showsCloseButton: true)
                }
            }
        }
        .assistantSheet($assistantLaunch)
    }

    private var briefing: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(snapshot.briefing.headline)
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text(snapshot.briefing.summary)
                .font(.body)
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func findingCard(_ finding: PortfolioAIActionCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(PortfolioAnalysisStyle.tint(for: finding.severity))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)

                Text(finding.badge)
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Text(finding.metricLabel)
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(finding.title)
                .font(.headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text(finding.detail)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                viewport.rememberNavigationSource(finding.id)
                open(finding.destination)
            } label: {
                HStack(spacing: 4) {
                    Text(finding.ctaTitle)
                        .font(AppTypography.control)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.primary)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, -10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private var healthCard: some View {
        let health = snapshot.health

        let score = Text("\(health.score)")
            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.primary)
            .fixedSize()
        let grade = Text(L10n.HomeAI.healthGrade(health.grade, locale: locale))
            .font(AppTypography.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        let meters = Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
            meter(L10n.HomeAI.healthDiversification, score: health.diversificationScore)
            meter(L10n.HomeAI.healthLiquidity, score: health.liquidityScore)
            meter(L10n.HomeAI.healthMomentum, score: health.momentumScore)
        }

        return VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 2) {
                        score
                        grade
                    }
                    .frame(minWidth: 68, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityElement(children: .combine)

                    meters
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        score
                        grade
                    }
                    .accessibilityElement(children: .combine)

                    meters
                }
            }

            Divider()

            HStack(alignment: .top, spacing: 12) {
                metric(
                    L10n.HomeAI.healthTopHolding,
                    value: health.topHoldingSymbol.map {
                        "\($0) \(AppFormatter.percent(health.concentrationRatio, fractionLength: 1))"
                    } ?? AppFormatter.placeholder
                )
                metric(L10n.HomeAI.healthCashRatio, value: AppFormatter.percent(health.cashRatio, fractionLength: 1))
                metric(
                    L10n.HomeAI.healthMaxDrawdown,
                    value: health.maxDrawdown.map { AppFormatter.percent(-abs($0), fractionLength: 1) }
                        ?? AppFormatter.placeholder
                )
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func meter(_ title: LocalizedStringKey, score: Int) -> some View {
        GridRow {
            Text(title)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)

            ProgressView(value: Double(min(max(score, 0), 100)), total: 100)
                .tint(.primary)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)

            Text("\(score)")
                .font(AppTypography.caption.monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize()
                .gridColumnAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func metric(_ title: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var assistantTasks: some View {
        VStack(spacing: 0) {
            ForEach(Array(Self.assistantTasks.enumerated()), id: \.element.task) { index, item in
                Button {
                    viewport.rememberNavigationSource(item.task)
                    assistantLaunch = AssistantLaunch(scope: .portfolio, task: item.task)
                } label: {
                    HStack(spacing: 12) {
                        Text(L10n.string(item.titleKey, locale: locale))
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 12)

                        Image(systemName: AppIcon.Intelligence.copilot)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .formPositionMarker(item.task)

                if index != Self.assistantTasks.count - 1 {
                    Divider()
                }
            }
        }
        .padding(.horizontal, 16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func section<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            AppSectionHeader(title)
            content()
        }
    }

    private func open(_ destination: PortfolioAIActionDestination) {
        switch destination {
        case .position(let symbol):
            route = .position(symbol: symbol)
        case .asset(let symbol):
            route = .asset(symbol: symbol)
        case .account:
            route = .account
        case .orders:
            route = .orders
        case .positions:
            route = .positions
        case .trade(let symbol, let side):
            trade = .stock(symbol, side)
        case .closeOption(let symbol, let intent):
            trade = .option(symbol, intent)
        case .assistant:
            assistantLaunch = AssistantLaunch(scope: .portfolio)
        }
    }

    private var locale: Locale {
        app.appLanguage.locale
    }

    private enum Route: Hashable {
        case account
        case orders
        case positions
        case position(symbol: String)
        case asset(symbol: String)
    }

    private enum TradeRoute: Hashable, Identifiable {
        case stock(String, OrderSide)
        case option(String, OrderPositionIntent)

        var id: Self { self }
    }
}
