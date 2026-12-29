import SwiftUI

struct ThemeBriefDetailView: View {
    @Environment(\.marketColors) private var market
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let slug: String
    let themeName: String

    @State private var shareSession: SharePosterSession?

    private var brief: ThemeBriefSnapshot? {
        app.cloudThemeBriefsBySlug[slug]?.toBriefSnapshot(locale: locale)
    }

    var body: some View {
        ScrollView {
            if let brief {
                let hasSupportingDetails = brief.watch != nil || !brief.sources.isEmpty
                AdaptiveColumns {
                    Group {
                        header(brief)
                            .formPositionMarker("header")

                        if let analysis = brief.analysis {
                            section(analysisTitle(for: brief)) {
                                Text(analysis)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(16)
                            }
                            .formPositionMarker("analysis")
                        }
                    }
                    .adaptiveColumn(.leading)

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
                        .formPositionMarker("points")
                        .adaptiveColumn(hasSupportingDetails ? .leading : .trailing)
                    }

                    Group {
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
                            .formPositionMarker("watch")
                        }

                        if !brief.sources.isEmpty {
                            section(L10n.Markets.themeBriefSectionSources) {
                                rows(brief.sources) { source in
                                    ThemeBriefSourceRow(source: source)
                                }
                            }
                            .formPositionMarker("sources")
                        }

                        footer(brief)
                            .formEndMarker()
                    }
                    .adaptiveColumn(hasSupportingDetails || !brief.points.isEmpty ? .trailing : .leading)
                }
                .pagePadding()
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
        .preservesFormPosition()
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle(L10n.Markets.themeBriefTitle)
        .navigationBarTitleDisplayMode(.inline)
        .globalNotice()
        .hidesTabBarWhenCompact()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    shareSession = SharePosterSession()
                } label: {
                    Label(L10n.Common.share, systemImage: "square.and.arrow.up")
                        .foregroundStyle(.primary)
                }
                .disabled(brief == nil)
                .accessibilityLabel(L10n.Common.share)
            }
        }
        .sheet(item: $shareSession) { session in
            if let brief {
                ThemeBriefShareSheet(
                    session: session,
                    slug: slug,
                    themeName: themeName,
                    brief: brief
                )
            }
        }
        .task {
            await app.followThemeBrief(slug: slug)
        }
        .vicuRefreshable {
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
        market.percentRatio(changePercent / 100)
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
                    .fixedSize(horizontal: false, vertical: true)

                if !metaText.isEmpty {
                    Text(metaText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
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
