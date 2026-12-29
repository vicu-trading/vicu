import SwiftUI

struct ThemeRotationSharePayload: Identifiable {
    let id = UUID()
    let posterSession = SharePosterSession()
    let themes: [InvestmentTheme]
    let temperatureScore: Int?
    let capturedAt: Date

    init(
        themes: [InvestmentTheme],
        temperatureScore: Int? = nil,
        capturedAt: Date = .now
    ) {
        self.themes = themes
        self.temperatureScore = temperatureScore
        self.capturedAt = capturedAt
    }

    var quotedThemes: [InvestmentTheme] {
        themes.filter { $0.quote != nil }
    }

    var advancingCount: Int { advancing.count }

    var decliningCount: Int { declining.count }

    var leaders: [InvestmentTheme] {
        Array(advancing.prefix(declining.isEmpty ? Self.singleSectionLimit : Self.sectionLimit))
    }

    var laggards: [InvestmentTheme] {
        Array(declining.prefix(advancing.isEmpty ? Self.singleSectionLimit : Self.sectionLimit))
    }

    private static let sectionLimit = 4
    private static let singleSectionLimit = 8

    private var advancing: [InvestmentTheme] {
        quotedThemes
            .filter { MarketDirection.percentPoints($0.quote?.changePercent) == .rising }
            .sorted { ($0.quote?.changePercent ?? 0) > ($1.quote?.changePercent ?? 0) }
    }

    private var declining: [InvestmentTheme] {
        quotedThemes
            .filter { MarketDirection.percentPoints($0.quote?.changePercent) == .falling }
            .sorted { ($0.quote?.changePercent ?? 0) < ($1.quote?.changePercent ?? 0) }
    }

    var sessionDateISO: String? {
        quotedThemes.compactMap { $0.quote?.sessionDateISO }.max()
    }
}

struct ThemeRotationShareSheet: View {
    @Environment(\.locale) private var locale
    let payload: ThemeRotationSharePayload

    var body: some View {
        SharePosterSheet(
            session: payload.posterSession,
            title: "theme_rotation_share.title",
            previewAccessibility: "theme_rotation_share.preview_accessibility",
            sharePreviewTitle: L10n.string("theme_rotation_share.title", locale: locale),
            contentID: payload.id,
            card: { ThemeRotationShareCard(payload: payload) }
        )
    }
}

struct ThemeRotationShareCard: View {
    @Environment(\.marketColors) private var market
    @Environment(\.locale) private var locale
    @Environment(\.shareCardStyle) private var style
    @Environment(\.sharePosterFormat) private var format
    let payload: ThemeRotationSharePayload

    private static let landscapeColumnLimit = 4
    private static let blockSpacing: CGFloat = 20
    private static let blockHeaderHeight: CGFloat = 18
    private static let blockHeaderSpacing: CGFloat = 10
    private static let baseRowHeight: CGFloat = 58
    private static let maximumRowHeight: CGFloat = 110
    private static let maximumRowScale: CGFloat = 1.2

    private struct Block: Identifiable {
        let id: String
        let title: String
        let tint: Color
        let themes: [InvestmentTheme]
        var firstRank = 1
    }

    private var accentTint: Color {
        if payload.advancingCount == payload.decliningCount {
            return style.secondaryText
        }
        return payload.advancingCount > payload.decliningCount
            ? market.up
            : market.down
    }

    private var blocks: [Block] {
        [
            Block(
                id: "leaders",
                title: L10n.string("theme_rotation_share.leaders", locale: locale),
                tint: market.up,
                themes: payload.leaders
            ),
            Block(
                id: "laggards",
                title: L10n.string("theme_rotation_share.laggards", locale: locale),
                tint: market.down,
                themes: payload.laggards
            )
        ].filter { !$0.themes.isEmpty }
    }

    private var landscapeBlocks: [Block] {
        guard blocks.count == 1, let block = blocks.first, block.themes.count > Self.landscapeColumnLimit else {
            return blocks
        }
        return stride(from: 0, to: block.themes.count, by: Self.landscapeColumnLimit).map { start in
            Block(
                id: "\(block.id)-\(start)",
                title: block.title,
                tint: block.tint,
                themes: Array(block.themes.dropFirst(start).prefix(Self.landscapeColumnLimit)),
                firstRank: start + 1
            )
        }
    }

    var body: some View {
        ShareCardScaffold(
            accentTint: accentTint,
            timestampText: ThemeSharePayload.sessionDateText(
                iso: payload.sessionDateISO,
                locale: locale,
                now: payload.capturedAt
            ),
            arrangement: .stacked
        ) {
            summary
        } detail: {
            GeometryReader { proxy in
                switch format {
                case .portrait:
                    let rowHeight = rowHeight(
                        in: proxy.size.height,
                        rows: blocks.reduce(0) { $0 + $1.themes.count },
                        headers: blocks.count
                    )
                    VStack(alignment: .leading, spacing: Self.blockSpacing) {
                        ForEach(blocks) { sectionBlock($0, rowHeight: rowHeight) }
                    }
                    .frame(height: proxy.size.height, alignment: .bottom)
                case .landscape:
                    let rowHeight = rowHeight(
                        in: proxy.size.height,
                        rows: landscapeBlocks.map(\.themes.count).max() ?? 0,
                        headers: 1
                    )
                    HStack(alignment: .top, spacing: SharePosterFormat.landscapeColumnSpacing) {
                        ForEach(landscapeBlocks) { sectionBlock($0, rowHeight: rowHeight) }
                    }
                    .frame(height: proxy.size.height, alignment: .bottom)
                }
            }
        }
    }

    private func rowHeight(in height: CGFloat, rows: Int, headers: Int) -> CGFloat {
        let headerHeight = CGFloat(headers) * (Self.blockHeaderHeight + Self.blockHeaderSpacing)
        let spacing = CGFloat(max(headers - 1, 0)) * Self.blockSpacing
        let available = max(height - headerHeight - spacing, 0)
        return min(available / CGFloat(max(rows, 1)), Self.maximumRowHeight)
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                ShareCardTitle(title: L10n.string("theme_rotation_share.title", locale: locale))

                HStack(spacing: 10) {
                    Text(L10n.ThemeShare.advancers(count: payload.advancingCount, locale: locale))
                        .foregroundStyle(market.up)
                    Text(L10n.ThemeShare.decliners(count: payload.decliningCount, locale: locale))
                        .foregroundStyle(market.down)
                }
                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
            }

            if let score = payload.temperatureScore {
                VStack(spacing: 2) {
                    Text(L10n.string("markets.dynamics.segment_temperature", locale: locale))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(style.metricTitleText)
                        .lineLimit(1)
                        .fixedSize()
                    Text(verbatim: "\(score)")
                        .font(.system(size: 28, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(style.primaryText)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .shareCardSurface(cornerRadius: 16)
            }
        }
    }

    private func sectionBlock(_ block: Block, rowHeight: CGFloat) -> some View {
        let scale = min(max(rowHeight / Self.baseRowHeight, 1), Self.maximumRowScale)

        return VStack(alignment: .leading, spacing: Self.blockHeaderSpacing) {
            HStack(spacing: 6) {
                Circle()
                    .fill(block.tint)
                    .frame(width: 8, height: 8)
                Text(block.title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(style.secondaryText)
            }
            .frame(height: Self.blockHeaderHeight)

            VStack(spacing: 0) {
                ForEach(Array(block.themes.enumerated()), id: \.element.id) { index, theme in
                    HStack(spacing: 12) {
                        Text(verbatim: "\(block.firstRank + index)")
                            .font(.system(size: 14 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(style.tertiaryText)
                            .frame(width: 18, alignment: .leading)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(theme.localizedName(locale: locale))
                                .font(.system(size: 17 * scale, weight: .bold, design: .rounded))
                                .foregroundStyle(style.primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            ThemeBreadthBar(quote: theme.quote, height: 3.5)
                                .frame(maxWidth: 160)
                        }

                        Spacer(minLength: 8)

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(ThemeSharePayload.formattedPercent(theme.quote?.changePercent))
                                .font(.system(size: 18 * scale, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(block.tint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)

                            if let heat = theme.heat {
                                Text("\(L10n.string("markets.themes.heat.change_5d", locale: locale)) \(ThemeSharePayload.formattedPercent(heat.change5DPercent))")
                                    .font(.system(size: 11 * scale, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(style.tertiaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: rowHeight)
                    .overlay(alignment: .bottom) {
                        if index < block.themes.count - 1 {
                            ShareCardDivider()
                                .padding(.leading, 46)
                        }
                    }
                }
            }
            .shareCardSurface(cornerRadius: 20)
        }
    }
}