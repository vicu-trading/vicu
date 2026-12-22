import SwiftUI

struct MarketDynamicsDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let onAskCopilot: () -> Void

    private enum Segment: Hashable {
        case insights
        case temperature
    }

    @State private var selectedSegment: Segment = .insights
    @State private var segmentFeedbackTrigger = 0
    @State private var rotationSharePayload: ThemeRotationSharePayload?

    private var pulse: CloudMarketPulse? { app.cloudMarketPulse }
    private var temperature: CloudMarketTemperature? { app.cloudMarketTemperature }

    private var hasInsights: Bool { pulse?.hasDetail == true }

    private var segment: Segment {
        if !hasInsights { return .temperature }
        if temperature == nil { return .insights }
        return selectedSegment
    }

    private var segmentPickerBinding: Binding<Segment> {
        Binding(
            get: { segment },
            set: { newValue in
                guard newValue != selectedSegment else { return }
                selectedSegment = newValue
                segmentFeedbackTrigger += 1
            }
        )
    }

    private func syncSelectedSegmentToAvailableData() {
        if hasInsights, temperature == nil {
            selectedSegment = .insights
        } else if !hasInsights, temperature != nil {
            selectedSegment = .temperature
        }
    }

    private var themesBySlug: [String: InvestmentTheme] {
        Dictionary(app.investmentThemes.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        ScrollView {
            if hasInsights || temperature != nil {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                    VStack(alignment: .leading, spacing: 16) {
                        header

                        if hasInsights, temperature != nil {
                            Picker(L10n.Markets.dynamicsTitle, selection: segmentPickerBinding) {
                                Text(L10n.Markets.dynamicsSegmentInsights).tag(Segment.insights)
                                Text(L10n.Markets.dynamicsSegmentTemperature).tag(Segment.temperature)
                            }
                            .pickerStyle(.segmented)
                            .sensoryFeedback(.selection, trigger: segmentFeedbackTrigger)
                        }
                    }

                    switch segment {
                    case .insights:
                        if let pulse {
                            insights(pulse)
                        }
                    case .temperature:
                        if let temperature {
                            MarketTemperatureBreakdown(temperature: temperature)
                        }
                    }

                    Text(L10n.Markets.themeBriefDisclaimer)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
            } else {
                ContentUnavailableView {
                    Label(L10n.Markets.dynamicsUnavailable, systemImage: AppIcon.Intelligence.copilot)
                } description: {
                    EmptyView()
                } actions: {
                    Button(L10n.Markets.retry) {
                        Task {
                            await refresh(forceRefresh: true)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.dynamicsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    rotationSharePayload = ThemeRotationSharePayload(
                        themes: app.investmentThemes,
                        temperatureScore: temperature?.score
                    )
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(.primary)
                }
                .disabled(!app.investmentThemes.contains { $0.quote != nil })
                .accessibilityLabel(L10n.Common.share)
            }
        }
        .sheet(item: $rotationSharePayload) { payload in
            ThemeRotationShareSheet(payload: payload)
                .presentationDetents([.height(720)])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            syncSelectedSegmentToAvailableData()
        }
        .onChange(of: hasInsights) { _, _ in
            syncSelectedSegmentToAvailableData()
        }
        .onChange(of: temperature != nil) { _, _ in
            syncSelectedSegmentToAvailableData()
        }
        .refreshable {
            await refresh(forceRefresh: true)
        }
        .task {
            while !Task.isCancelled {
                await refresh(forceRefresh: false)
                let delay = min(
                    AppModel.nextMarketIntelPollDelay(since: app.cloudMarketPulseUpdatedAt),
                    AppModel.nextMarketIntelPollDelay(since: app.cloudMarketTemperatureUpdatedAt)
                )
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
            }
        }
    }

    private func refresh(forceRefresh: Bool) async {
        async let pulse: Void = app.fetchCloudMarketPulse(forceRefresh: forceRefresh)
        async let temperature: Void = app.fetchCloudMarketTemperature(forceRefresh: forceRefresh)
        _ = await (pulse, temperature)
    }

    @ViewBuilder
    private var header: some View {
        let summary = pulse?.localizedSummary(locale: locale) ?? ""
        let meta = MarketDynamicsMeta.resolve(pulse: pulse, temperature: temperature)

        if !summary.isEmpty || temperature != nil || meta.generatedAt != nil {
            VStack(alignment: .leading, spacing: 12) {
                if !summary.isEmpty {
                    Text(summary)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let temperature {
                    MarketTemperatureReadout(temperature: temperature)
                }

                ThemeBriefMetaLine(slot: meta.slot, generatedAt: meta.generatedAt)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
    }

    @ViewBuilder
    private func insights(_ pulse: CloudMarketPulse) -> some View {
        let marketRead = pulse.localizedMarketRead(locale: locale)

        if let indices = pulse.indices, !indices.isEmpty {
            section(L10n.Markets.pulseSectionTape) {
                VStack(alignment: .leading, spacing: 12) {
                    MarketPulseIndexTable(indices: indices)
                    if let marketRead {
                        Text(marketRead)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }
        }

        let notes = (pulse.leaders ?? []) + (pulse.laggards ?? []) + (pulse.divergences ?? [])
        if !notes.isEmpty {
            section(L10n.Markets.pulseSectionMainLines) {
                rows(notes) { note in
                    themeNoteRow(note)
                }
            }
        }

        if let news = pulse.news, !news.isEmpty {
            section(L10n.Markets.pulseSectionNews) {
                rows(news) { item in
                    MarketPulseNewsRow(item: item)
                }
            }
        }

        let watch = pulse.localizedWatch(locale: locale)
        if !watch.isEmpty {
            section(L10n.Markets.pulseSectionWatch) {
                rows(watch) { item in
                    Text(item)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
            }
        }

        askCopilotRow
    }

    private func themeName(_ slug: String) -> String {
        themesBySlug[slug]?.localizedName(locale: locale) ?? slug
    }

    private func theme(_ slug: String) -> InvestmentTheme {
        themesBySlug[slug] ?? InvestmentTheme(id: slug, slug: slug, name: slug)
    }

    private func themeNoteRow(_ note: MarketPulseThemeNote) -> some View {
        NavigationLink {
            ThemeDetailView(theme: theme(note.slug))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                let change = themesBySlug[note.slug]?.quote?.changeFraction ?? note.changePercent / 100
                if dynamicTypeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(themeName(note.slug))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 8)

                        disclosureChevron
                    }

                    HStack(alignment: .center, spacing: 8) {
                        Text(AppFormatter.signedPercent(change))
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(MarketPulseIndexTable.tint(change))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        if let signal = note.flowSignal {
                            MarketPulseFlowBadge(signal: signal)
                        }
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(themeName(note.slug))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Spacer(minLength: 8)

                        if let signal = note.flowSignal {
                            MarketPulseFlowBadge(signal: signal)
                        }

                        Text(AppFormatter.signedPercent(change))
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(MarketPulseIndexTable.tint(change))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        disclosureChevron
                    }
                }

                if let reason = note.reason(locale: locale) {
                    Text(reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var disclosureChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private var askCopilotRow: some View {
        Button(action: onAskCopilot) {
            HStack(spacing: 8) {
                Image(systemName: AppIcon.Intelligence.copilot)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.ColorToken.brandText)
                    .accessibilityHidden(true)

                Text(L10n.Markets.pulseAskCopilot)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                disclosureChevron
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

    private func rows<Item>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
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

private struct MarketPulseIndexTable: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let indices: [MarketPulseIndex]

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(indices.enumerated()), id: \.element.id) { offset, index in
                    if offset > 0 {
                        Divider().opacity(0.6)
                    }
                    stackedRow(index)
                }
            }
        } else {
            Grid(alignment: .trailingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Color.clear
                        .gridCellUnsizedAxes([.horizontal, .vertical])
                    columnTitle(L10n.Markets.dynamicsIndexChange)
                    columnTitle(L10n.Markets.pulseIndexVsMA20)
                }
                .accessibilityHidden(true)

                ForEach(indices) { index in
                    let changeText = index.changePercent.map { AppFormatter.signedPercent($0 / 100) }
                    let vsMA20Text = index.vsMA20Percent.map { AppFormatter.signedPercent($0 / 100) }

                    GridRow {
                        Text(index.symbol)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        value(changeText)
                            .fontWeight(.semibold)
                            .foregroundStyle(Self.tint(index.changePercent ?? 0))
                            .accessibilityLabel(Text(metricAccessibilityLabel(titleKey: "markets.dynamics.index_change", value: changeText)))

                        value(vsMA20Text)
                            .accessibilityLabel(Text(metricAccessibilityLabel(titleKey: "markets.pulse.index_vs_ma20", value: vsMA20Text)))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func stackedRow(_ index: MarketPulseIndex) -> some View {
        let changeText = index.changePercent.map { AppFormatter.signedPercent($0 / 100) }
        let vsMA20Text = index.vsMA20Percent.map { AppFormatter.signedPercent($0 / 100) }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(index.symbol)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Text(changeText ?? "—")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Self.tint(index.changePercent ?? 0))
                    .accessibilityLabel(Text(metricAccessibilityLabel(titleKey: "markets.dynamics.index_change", value: changeText)))
            }

            stackedMetric(L10n.Markets.pulseIndexVsMA20, value: vsMA20Text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func stackedMetric(_ title: LocalizedStringKey, value: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Text(value ?? "—")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    static func tint(_ change: Double) -> Color {
        if change > 0 { return AppTheme.ColorToken.positive }
        if change < 0 { return AppTheme.ColorToken.negative }
        return .secondary
    }

    private func columnTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func value(_ text: String?) -> some View {
        Text(text ?? "—")
            .font(.callout.monospacedDigit())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func metricAccessibilityLabel(titleKey: String, value: String?) -> String {
        "\(L10n.string(titleKey, locale: locale)) \(value ?? "—")"
    }
}

private struct MarketPulseFlowBadge: View {
    let signal: MarketPulseFlowSignal

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .fixedSize()
    }

    private var title: LocalizedStringKey {
        switch signal {
        case .inflow: L10n.Markets.pulseFlowInflow
        case .outflow: L10n.Markets.pulseFlowOutflow
        case .divergence: L10n.Markets.pulseFlowDivergence
        }
    }
}

private struct MarketPulseNewsRow: View {
    @Environment(\.locale) private var locale

    let item: MarketPulseNews

    var body: some View {
        if let url = item.source.url {
            Link(destination: url) {
                content(showsLinkGlyph: true)
            }
            .buttonStyle(.plain)
        } else {
            content(showsLinkGlyph: false)
        }
    }

    private func content(showsLinkGlyph: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let why = item.why(locale: locale) {
                    Text(why)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(item.source.headline)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsLinkGlyph {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
