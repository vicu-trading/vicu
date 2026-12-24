import SwiftUI

struct ThemeBriefDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let slug: String
    let themeName: String

    @State private var isSharePresented = false

    private var brief: ThemeBriefSnapshot? {
        app.cloudThemeBriefsBySlug[slug]?.toBriefSnapshot(locale: locale)
    }

    var body: some View {
        ScrollView {
            if let brief {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
                    header(brief)

                    if let analysis = brief.analysis {
                        section(analysisTitle(for: brief)) {
                            Text(analysis)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(16)
                        }
                    }

                    if !brief.points.isEmpty {
                        section(L10n.Markets.themeBriefSectionPoints) {
                            rows(brief.points) { point in
                                Text(point)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(AppTypography.secondaryLineSpacing)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                            }
                        }
                    }

                    if let watch = brief.watch {
                        section(L10n.Markets.themeBriefSectionWatch) {
                            Text(watch)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineSpacing(AppTypography.secondaryLineSpacing)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                        }
                    }

                    if !brief.sources.isEmpty {
                        section(L10n.Markets.themeBriefSectionSources) {
                            rows(brief.sources) { source in
                                ThemeBriefSourceRow(source: source)
                            }
                        }
                    }

                    footer(brief)
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.pageTop)
                .padding(.bottom, AppTheme.Spacing.pageBottom)
            } else {
                ContentUnavailableView(
                    L10n.Markets.themeBriefUnavailable,
                    systemImage: AppIcon.Intelligence.copilot
                )
                .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.themeBriefTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isSharePresented = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(.primary)
                }
                .disabled(brief == nil)
                .accessibilityLabel(L10n.Common.share)
            }
        }
        .sheet(isPresented: $isSharePresented) {
            if let brief {
                ThemeBriefShareSheet(
                    slug: slug,
                    themeName: themeName,
                    brief: brief
                )
                .presentationDetents([.height(720)])
                .presentationDragIndicator(.visible)
            }
        }
        .task {
            await app.followThemeBrief(slug: slug)
        }
        .refreshable {
            await app.fetchCloudThemeBrief(slug: slug)
        }
    }

    private func header(_ brief: ThemeBriefSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(themeName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            Text(brief.headline)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            ThemeBriefMetaLine(brief: brief)

            if let changePercent = brief.changePercent {
                HStack(spacing: 6) {
                    Text(L10n.Markets.themeBriefChangeWhenWritten)
                        .foregroundStyle(.secondary)
                    Text(AppFormatter.signedPercent(changePercent / 100))
                        .fontWeight(.semibold)
                        .foregroundStyle(changeTint(changePercent))
                }
                .font(.footnote.monospacedDigit())
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func changeTint(_ changePercent: Double) -> Color {
        if changePercent > 0 { return AppTheme.ColorToken.positive }
        if changePercent < 0 { return AppTheme.ColorToken.negative }
        return .secondary
    }

    private func footer(_ brief: ThemeBriefSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let next = brief.nextUpdateAt, next > Date() {
                Text(L10n.format(
                    "markets.theme.brief_next_update_format",
                    locale: locale,
                    next.formatted(.dateTime.hour().minute().locale(locale))
                ))
                .monospacedDigit()
            }
            Text(L10n.Markets.themeBriefDisclaimer)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func analysisTitle(for brief: ThemeBriefSnapshot) -> LocalizedStringKey {
        switch brief.mode {
        case .move:
            (brief.changePercent ?? 0) < 0 ? L10n.Markets.themeBriefSectionWhyDown : L10n.Markets.themeBriefSectionWhyUp
        case .summary:
            L10n.Markets.themeBriefSectionSummary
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

struct ThemeBriefMetaLine: View {
    @Environment(\.locale) private var locale

    let slot: ThemeBriefSlot?
    let generatedAt: Date?

    init(brief: ThemeBriefSnapshot) {
        self.init(slot: brief.slot, generatedAt: brief.generatedAt)
    }

    init(slot: ThemeBriefSlot?, generatedAt: Date?) {
        self.slot = slot
        self.generatedAt = generatedAt
    }

    var body: some View {
        if let generatedAt {
            Group {
                if let slot {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            slotText(slot)
                                .lineLimit(1)
                            updatedText(generatedAt)
                                .lineLimit(1)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            slotText(slot)
                            updatedText(generatedAt)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    updatedText(generatedAt)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func slotText(_ slot: ThemeBriefSlot) -> some View {
        Text(slotLabel(slot))
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
    }

    private func updatedText(_ generatedAt: Date) -> some View {
        Text(L10n.format(
            "markets.theme.brief_updated_format",
            locale: locale,
            generatedAt.formatted(.relative(presentation: .named).locale(locale))
        ))
        .font(.caption.monospacedDigit())
        .foregroundStyle(.tertiary)
    }

    private func slotLabel(_ slot: ThemeBriefSlot) -> LocalizedStringKey {
        switch slot {
        case .preMarket: L10n.Markets.themeBriefSlotPreMarket
        case .intraday: L10n.Markets.themeBriefSlotIntraday
        case .postMarket: L10n.Markets.themeBriefSlotPostMarket
        }
    }
}

struct ThemeBriefSourceRow: View {
    @Environment(\.locale) private var locale
    let source: ThemeBriefSource

    private var metaText: String {
        var parts: [String] = []
        let publisher = source.source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !publisher.isEmpty {
            parts.append(publisher.prefix(1).uppercased() + publisher.dropFirst())
        }
        if let publishedAt = source.publishedAt {
            parts.append(publishedAt.formatted(.relative(presentation: .named).locale(locale)))
        }
        if !source.symbols.isEmpty {
            parts.append(source.symbols.prefix(3).joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        if let url = source.url {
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
                Text(source.headline)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                if !metaText.isEmpty {
                    Text(metaText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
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

struct ThemeBriefShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale

    let slug: String
    let themeName: String
    let brief: ThemeBriefSnapshot

    @State private var appearance: ThemeShareAppearance = .system
    @State private var showsQRCode = true

    private var shareURL: URL? {
        VicuDeepLink.webThemeURL(slug: slug, locale: locale)
    }

    private var renderTriggerID: String {
        "\(slug)-\(brief.headline)-\(locale.identifier)-\(colorScheme)-\(appearance.rawValue)-\(showsQRCode)"
    }

    var body: some View {
        SharePosterSheet(
            title: L10n.Markets.themeBriefTitle,
            previewAccessibility: L10n.ThemeShare.previewAccessibility,
            sharePreviewTitle: L10n.ThemeShare.sharePreviewTitle(name: themeName, locale: locale),
            aspectRatio: 3.0 / 4.0,
            contentMaxWidth: 370,
            topPadding: 12,
            renderTriggerID: renderTriggerID,
            copyURL: shareURL,
            render: {
                Self.makeRenderedImage(
                    slug: slug,
                    themeName: themeName,
                    brief: brief,
                    appearance: appearance,
                    showsQRCode: showsQRCode,
                    locale: locale,
                    colorScheme: colorScheme
                )
            },
            toolbarActions: { isSavingImage in
                Menu {
                    ThemeShareAppearancePicker(selection: $appearance)

                    Section {
                        ThemeShareQRCodeToggle(isOn: $showsQRCode)
                    }
                } label: {
                    ThemeShareOptionsLabel()
                }
                .tint(.primary)
                .disabled(isSavingImage)
            }
        )
        .sensoryFeedback(.selection, trigger: renderTriggerID)
    }

    @MainActor
    static func makeRenderedImage(
        slug: String,
        themeName: String,
        brief: ThemeBriefSnapshot,
        appearance: ThemeShareAppearance = .system,
        showsQRCode: Bool = true,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let size = ThemeShareFormat.portrait.renderSize
        let content = ThemeBriefShareCard(
            slug: slug,
            themeName: themeName,
            brief: brief,
            showsQRCode: showsQRCode,
            locale: locale
        )
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, appearance.resolvedColorScheme(system: colorScheme))
        .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = 2.0
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private struct ThemeBriefShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let slug: String
    let themeName: String
    let brief: ThemeBriefSnapshot
    let showsQRCode: Bool
    let locale: Locale

    private var style: ShareCardStyle {
        ShareCardStyle(colorScheme: colorScheme)
    }

    private var accentTint: Color {
        guard let change = brief.changePercent else { return AppTheme.ColorToken.brand }
        return switch ThemeSharePayload.direction(for: change) {
        case .positive: AppTheme.ColorToken.positive
        case .negative: AppTheme.ColorToken.negative
        case .neutral: style.secondaryText
        }
    }

    private struct Density {
        let analysisLines: Int
        let pointLines: Int
        let watchLines: Int
    }

    private static let densities = [
        Density(analysisLines: 6, pointLines: 3, watchLines: 3),
        Density(analysisLines: 4, pointLines: 2, watchLines: 2),
        Density(analysisLines: 3, pointLines: 2, watchLines: 0)
    ]

    var body: some View {
        ZStack {
            ShareCardBackground(accentTint: accentTint, style: style)

            ViewThatFits(in: .vertical) {
                ForEach(Array(Self.densities.enumerated()), id: \.offset) { _, density in
                    content(density)
                }
            }
            .padding(36)
        }
    }

    private func content(_ density: Density) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: AppIcon.Intelligence.copilot)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color("AccentColor"))
                Text(L10n.string("markets.theme.brief_title", locale: locale))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(style.secondaryText)

                Spacer(minLength: 8)

                if let change = brief.changePercent {
                    Text(ThemeSharePayload.formattedPercent(change))
                        .font(.system(size: 16, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(accentTint)
                }
            }

            Text(themeName)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(style.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 14)

            Text(brief.headline)
                .font(.system(size: 28, weight: .black, design: .rounded))
                .foregroundStyle(style.primaryText)
                .lineSpacing(3)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .padding(.top, 6)

            if let analysis = brief.analysis {
                Text(analysis)
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundStyle(style.secondaryText)
                    .lineSpacing(4)
                    .lineLimit(density.analysisLines)
                    .padding(.top, 14)
            }

            if !brief.points.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(brief.points.prefix(3).enumerated()), id: \.offset) { _, point in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(accentTint)
                                .frame(width: 6, height: 6)
                                .padding(.top, 7)
                            Text(point)
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(style.primaryText)
                                .lineSpacing(3)
                                .lineLimit(density.pointLines)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(style.metricBorder, lineWidth: 1)
                }
                .padding(.top, 16)
            }

            if density.watchLines > 0, let watch = brief.watch {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.string("markets.theme.brief_section_watch", locale: locale))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(style.metricTitleText)
                    Text(watch)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(density.watchLines)
                        .lineSpacing(3)
                }
                .padding(.top, 14)
            }

            Spacer(minLength: 14)

            ShareCardFooter(
                timestampText: ThemeSharePayload.sessionDateText(
                    iso: nil,
                    locale: locale,
                    now: brief.generatedAt ?? .now
                ),
                style: style,
                qrURL: showsQRCode ? VicuDeepLink.webThemeURL(slug: slug, locale: locale) : nil
            )
        }
    }
}
