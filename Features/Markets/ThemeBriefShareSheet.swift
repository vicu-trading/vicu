import SwiftUI

struct ThemeBriefShareSheet: View {
    private struct ContentID: Hashable {
        let slug: String
        let themeName: String
        let headline: String
        let analysis: String?
        let watch: String?
        let points: [String]
        let changePercent: Double?
        let generatedAt: Date?
    }

    @Environment(\.locale) private var locale

    let session: SharePosterSession
    let slug: String
    let themeName: String
    let brief: ThemeBriefSnapshot

    var body: some View {
        SharePosterSheet(
            session: session,
            title: L10n.Markets.themeBriefTitle,
            previewAccessibility: L10n.ThemeShare.previewAccessibility,
            sharePreviewTitle: L10n.ThemeShare.sharePreviewTitle(name: themeName, locale: locale),
            contentID: ContentID(
                slug: slug,
                themeName: themeName,
                headline: brief.headline,
                analysis: brief.analysis,
                watch: brief.watch,
                points: brief.points,
                changePercent: brief.changePercent,
                generatedAt: brief.generatedAt
            ),
            link: { VicuDeepLink.webThemeURL(slug: slug, locale: $0) },
            card: { ThemeBriefShareCard(themeName: themeName, brief: brief) }
        )
    }
}

struct ThemeBriefShareCard: View {
    @Environment(\.marketColors) private var market
    @Environment(\.locale) private var locale
    @Environment(\.shareCardStyle) private var style
    @Environment(\.sharePosterFormat) private var format
    let themeName: String
    let brief: ThemeBriefSnapshot

    private struct Density {
        var scale: CGFloat = 1
        var analysisLines: Int?
        var pointLines: Int?
        var watchLines: Int?

        var showsWatch: Bool { watchLines != 0 }
    }

    private static let expandedDensities = [1.5, 1.35, 1.25, 1.15, 1.08, 1].map { Density(scale: $0) }

    private static let portraitDensities = [
        Density(analysisLines: 6, pointLines: 3, watchLines: 3),
        Density(analysisLines: 4, pointLines: 2, watchLines: 2),
        Density(analysisLines: 3, pointLines: 2, watchLines: 0)
    ]

    private static let landscapeDensities = [
        Density(analysisLines: 9, pointLines: 5, watchLines: 5),
        Density(analysisLines: 9, pointLines: 3, watchLines: 3),
        Density(analysisLines: 6, pointLines: 3, watchLines: 3),
        Density(analysisLines: 5, pointLines: 3, watchLines: 0)
    ]

    private var densities: [Density] {
        Self.expandedDensities + (format == .portrait ? Self.portraitDensities : Self.landscapeDensities)
    }

    private var trimmedAnalysis: String? {
        nonEmptyText(brief.analysis)
    }

    private var trimmedWatch: String? {
        nonEmptyText(brief.watch)
    }

    private var visiblePoints: [String] {
        brief.points.compactMap(nonEmptyText)
    }

    private var accentTint: Color {
        guard let change = brief.changePercent else { return style.secondaryText }
        return market.percentPoints(change, neutral: style.secondaryText)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(Array(densities.enumerated()), id: \.offset) { _, density in
                content(density)
            }
        }
    }

    private func nonEmptyText(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func content(_ density: Density) -> some View {
        ShareCardScaffold(
            accentTint: accentTint,
            timestampText: ThemeSharePayload.sessionDateText(
                iso: nil,
                locale: locale,
                now: brief.generatedAt ?? .now
            ),
            showsDetail: !visiblePoints.isEmpty || (density.showsWatch && trimmedWatch != nil)
        ) {
            summary(density)
        } detail: {
            detail(density)
        }
    }

    private func summary(_ density: Density) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: AppIcon.Intelligence.copilot)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(style.primaryText)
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
                .font(.system(size: 20 * density.scale, weight: .bold, design: .rounded))
                .foregroundStyle(style.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 14)

            Text(brief.headline)
                .font(.system(size: (format == .landscape ? 25 : 28) * density.scale, weight: .black, design: .rounded))
                .foregroundStyle(style.primaryText)
                .lineSpacing(3 * density.scale)
                .lineLimit(format == .landscape ? 4 : 3)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            if let analysis = trimmedAnalysis {
                Text(analysis)
                    .font(.system(size: 16 * density.scale, weight: .medium, design: .rounded))
                    .foregroundStyle(style.secondaryText)
                    .lineSpacing(4 * density.scale)
                    .lineLimit(density.analysisLines)
                    .padding(.top, 14)
            }
        }
    }

    private func detail(_ density: Density) -> some View {
        let points = visiblePoints
        let limit = density.pointLines == nil ? points.count : 3
        return VStack(alignment: .leading, spacing: 14) {
            if !points.isEmpty {
                VStack(alignment: .leading, spacing: 12 * density.scale) {
                    ForEach(Array(points.prefix(limit).enumerated()), id: \.offset) { _, point in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(accentTint)
                                .frame(width: 6, height: 6)
                                .padding(.top, 7 * density.scale)
                            Text(point)
                                .font(.system(size: 15 * density.scale, weight: .semibold, design: .rounded))
                                .foregroundStyle(style.primaryText)
                                .lineSpacing(3 * density.scale)
                                .lineLimit(density.pointLines)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .shareCardSurface(cornerRadius: 20)
            }

            if density.showsWatch, let watch = trimmedWatch {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.string("markets.theme.brief_section_watch", locale: locale))
                        .font(.system(size: 12 * density.scale, weight: .bold, design: .rounded))
                        .foregroundStyle(style.metricTitleText)
                    Text(watch)
                        .font(.system(size: 14 * density.scale, weight: .medium, design: .rounded))
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(density.watchLines)
                        .lineSpacing(3 * density.scale)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: .infinity, alignment: format == .portrait ? .center : .top)
    }
}
