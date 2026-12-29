import SwiftUI

struct StockInsightDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let symbol: String
    let displayName: String

    @State private var insightRefreshToken = 0
    @State private var retryRequested = false
    @State private var assistantLaunch: AssistantLaunch?

    private var insight: StockInsightSnapshot? {
        app.stockInsight(for: symbol)?.snapshot(locale: locale)
    }

    private var normalizedSymbol: String {
        app.normalizedStockInsightSymbol(symbol)
    }

    private var subtitleText: String {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              trimmedName != AppFormatter.placeholder,
              trimmedName.caseInsensitiveCompare(normalizedSymbol) != .orderedSame else {
            return normalizedSymbol
        }
        return "\(normalizedSymbol)  \(trimmedName)"
    }

    var body: some View {
        ScrollView {
            if let insight {
                AdaptiveColumns {
                    Group {
                        header(insight)
                            .formPositionMarker("header")

                        textSection(L10n.Markets.insightSectionDrivers, insight.drivers)
                            .formPositionMarker("drivers")
                        textSection(L10n.Markets.insightSectionValuation, insight.valuation)
                            .formPositionMarker("valuation")
                        textSection(L10n.Markets.insightSectionLevels, insight.levels)
                            .formPositionMarker("levels")
                    }
                    .adaptiveColumn(.leading)

                    Group {
                        figureSection(L10n.Markets.insightSectionTrendFigures, trendFigures(insight.metrics))
                            .formPositionMarker("trend")
                        figureSection(L10n.Markets.insightSectionValuationFigures, valuationFigures(insight.metrics))
                            .formPositionMarker("funds")

                        if !insight.sources.isEmpty {
                            section(L10n.Markets.themeBriefSectionSources) {
                                indexedRows(insight.sources) { source in
                                    ThemeBriefSourceRow(source: source)
                                }
                            }
                            .formPositionMarker("sources")
                        }

                        Text(L10n.Markets.themeBriefDisclaimer)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .adaptiveColumn(.trailing)
                }
                .pagePadding()
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
                .overlay(alignment: .bottom) {
                    Color.clear
                        .frame(height: 1)
                        .formEndMarker()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            } else {
                ContentUnavailableView {
                    Label(L10n.Markets.insightUnavailable, systemImage: AppIcon.Intelligence.copilot)
                } description: {
                    EmptyView()
                } actions: {
                    Button(L10n.Markets.retry) {
                        retryRequested = true
                        insightRefreshToken += 1
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .preservesFormPosition(anchorsEndOnResize: true)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.insightTitle)
        .navigationBarTitleDisplayMode(.inline)
        .globalNotice()
        .hidesTabBarWhenCompact()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    guard app.requireRegisteredAccount() else { return }
                    assistantLaunch = AssistantLaunch(scope: .stock(symbol: normalizedSymbol))
                } label: {
                    Label(L10n.Assistant.title, systemImage: AppIcon.Intelligence.copilot)
                }
                .accessibilityLabel(L10n.Assistant.title)
            }
        }
        .assistantSheet($assistantLaunch)
        .task(id: "\(normalizedSymbol)-\(insightRefreshToken)") {
            if app.stockInsight(for: symbol) == nil || app.isStockInsightRefreshing(for: symbol) {
                let retry = retryRequested
                retryRequested = false
                await app.followStockInsight(symbol: symbol, forceRefresh: retry)
            }
        }
        .vicuRefreshable {
            if await app.fetchStockInsight(symbol: symbol, forceRefresh: true).isGenerating {
                insightRefreshToken += 1
            }
        }
    }

    private func header(_ insight: StockInsightSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(subtitleText)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            StockInsightHeadline(text: insight.headline)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            ThemeBriefMetaLine(slot: insight.slot, generatedAt: insight.generatedAt)
        }
    }

    private struct Figure: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let value: String
    }

    private func trendFigures(_ m: StockInsightMetrics) -> [Figure] {
        [
            figure("price", L10n.Markets.insightFigurePrice, m.price.map { AppFormatter.price($0, category: .stock) }),
            figure("dayChange", L10n.Markets.insightFigureDayChange, percentPoints(m.changePercent)),
            figure("ma20", L10n.Markets.insightFigureMA20, m.ma20.map { AppFormatter.price($0, category: .stock) }),
            figure("ma50", L10n.Markets.insightFigureMA50, m.ma50.map { AppFormatter.price($0, category: .stock) }),
            figure("range20", L10n.Markets.insightFigureRange20, range(m.low20d, m.high20d)),
            figure("range60", L10n.Markets.insightFigureRange60, range(m.low60d, m.high60d)),
            figure("change5", L10n.Markets.insightFigureChange5, percentPoints(m.change5dPercent)),
            figure("change10", L10n.Markets.insightFigureChange10, percentPoints(m.change10dPercent)),
            figure("change30", L10n.Markets.insightFigureChange30, percentPoints(m.change30dPercent)),
            figure("changeHalfYear", L10n.Markets.insightFigureChangeHalfYear, percentPoints(m.changeHalfYearPercent)),
            figure("changeYtd", L10n.Markets.insightFigureChangeYTD, percentPoints(m.changeYtdPercent)),
            figure("upDownVolume", L10n.Markets.insightFigureUpDownVolume, m.upDownVolumeRatio.map { ratio($0) + "×" })
        ].compactMap { $0 }
    }

    private func valuationFigures(_ m: StockInsightMetrics) -> [Figure] {
        [
            figure("marketCap", L10n.Markets.insightFigureMarketCap, m.marketCap.map { AppFormatter.compactMoney($0, fractionLength: 2) }),
            figure("pe", L10n.Markets.insightFigurePE, m.peTtm.map { ratio($0) }),
            figure("pb", L10n.Markets.insightFigurePB, m.pb.map { ratio($0) }),
            figure("dividend", L10n.Markets.insightFigureDividendYield, m.dividendYieldPercent.map { AppFormatter.percent($0 / 100) }),
            figure("turnover", L10n.Markets.insightFigureTurnoverRate, m.turnoverRatePercent.map { AppFormatter.percent($0 / 100) }),
            figure("volumeRatio", L10n.Markets.insightFigureVolumeRatio, m.volumeRatio.map { ratio($0) }),
            figure("netInflow", L10n.Markets.insightFigureNetInflow, m.netInflow.map { AppFormatter.signedCompactMoney($0, fractionLength: 2) }),
            figure("largeNetInflow", L10n.Markets.insightFigureLargeNetInflow, m.largeNetInflow.map { AppFormatter.signedCompactMoney($0, fractionLength: 2) })
        ].compactMap { $0 }
    }

    private func figure(_ id: String, _ title: LocalizedStringKey, _ value: String?) -> Figure? {
        value.map { Figure(id: id, title: title, value: $0) }
    }

    private func range(_ low: Double?, _ high: Double?) -> String? {
        guard let low, let high else { return nil }
        return "\(AppFormatter.price(low, category: .stock)) – \(AppFormatter.price(high, category: .stock))"
    }

    private func percentPoints(_ value: Double?) -> String? {
        value.map { AppFormatter.signedPercent($0 / 100) }
    }

    private func ratio(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    @ViewBuilder
    private func textSection(_ title: LocalizedStringKey, _ text: String?) -> some View {
        if let text {
            section(title) {
                Text(text)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    @ViewBuilder
    private func figureSection(_ title: LocalizedStringKey, _ figures: [Figure]) -> some View {
        if !figures.isEmpty {
            section(title) {
                VStack(spacing: 0) {
                    ForEach(figures) { figure in
                        AdaptiveLabelValue {
                            Text(figure.title)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } value: {
                            Text(verbatim: figure.value)
                                .font(.callout.monospacedDigit().weight(.medium))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .accessibilityElement(children: .combine)

                        if figure.id != figures.last?.id {
                            Divider()
                                .padding(.leading, 16)
                                .opacity(0.6)
                        }
                    }
                }
            }
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            AppSectionHeader(title)
                .accessibilityAddTraits(.isHeader)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )
        }
    }

    private func indexedRows<Item>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                row(item)
                if index < items.count - 1 {
                    Divider()
                        .padding(.leading, 16)
                        .opacity(0.6)
                }
            }
        }
    }
}
