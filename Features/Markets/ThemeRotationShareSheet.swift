import SwiftUI
import UIKit

struct ThemeRotationSharePayload: Identifiable {
    let id = UUID()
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
            .filter { ThemeSharePayload.direction(for: $0.quote?.changePercent) == .positive }
            .sorted { ($0.quote?.changePercent ?? 0) > ($1.quote?.changePercent ?? 0) }
    }

    private var declining: [InvestmentTheme] {
        quotedThemes
            .filter { ThemeSharePayload.direction(for: $0.quote?.changePercent) == .negative }
            .sorted { ($0.quote?.changePercent ?? 0) < ($1.quote?.changePercent ?? 0) }
    }

    var sessionDateISO: String? {
        quotedThemes.compactMap { $0.quote?.sessionDateISO }.max()
    }
}

struct ThemeRotationShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let payload: ThemeRotationSharePayload

    @State private var appearance: ThemeShareAppearance = .system
    @State private var showsQRCode = true

    private var shareURL: URL? {
        VicuDeepLink.webHomeURL(locale: locale)
    }

    private var renderTriggerID: String {
        "\(payload.id)-\(locale.identifier)-\(colorScheme)-\(appearance.rawValue)-\(showsQRCode)"
    }

    var body: some View {
        SharePosterSheet(
            title: "theme_rotation_share.title",
            previewAccessibility: "theme_rotation_share.preview_accessibility",
            sharePreviewTitle: L10n.string("theme_rotation_share.title", locale: locale),
            aspectRatio: 3.0 / 4.0,
            contentMaxWidth: 370,
            topPadding: 12,
            renderTriggerID: renderTriggerID,
            copyURL: shareURL,
            render: {
                Self.makeRenderedImage(
                    payload: payload,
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
        payload: ThemeRotationSharePayload,
        appearance: ThemeShareAppearance = .system,
        showsQRCode: Bool = true,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let resolvedScheme = appearance.resolvedColorScheme(system: colorScheme)
        let content = ThemeRotationShareCard(
            payload: payload,
            showsQRCode: showsQRCode,
            locale: locale
        )
        .frame(width: 600, height: 800)
        .environment(\.colorScheme, resolvedScheme)
        .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: 600, height: 800)
        renderer.scale = 2.0
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private struct ThemeRotationShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: ThemeRotationSharePayload
    let showsQRCode: Bool
    let locale: Locale

    private var style: ShareCardStyle {
        ShareCardStyle(colorScheme: colorScheme)
    }

    private var accentTint: Color {
        if payload.advancingCount == payload.decliningCount {
            return style.secondaryText
        }
        return payload.advancingCount > payload.decliningCount
            ? AppTheme.ColorToken.positive
            : AppTheme.ColorToken.negative
    }

    var body: some View {
        ZStack {
            ShareCardBackground(accentTint: accentTint, style: style)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.string("theme_rotation_share.title", locale: locale))
                            .font(.system(size: 32, weight: .black, design: .rounded))
                            .foregroundStyle(style.primaryText)

                        HStack(spacing: 10) {
                            Text(L10n.ThemeShare.advancers(count: payload.advancingCount, locale: locale))
                                .foregroundStyle(AppTheme.ColorToken.positive)
                            Text(L10n.ThemeShare.decliners(count: payload.decliningCount, locale: locale))
                                .foregroundStyle(AppTheme.ColorToken.negative)
                        }
                        .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                    }

                    Spacer(minLength: 0)

                    if let score = payload.temperatureScore {
                        VStack(spacing: 2) {
                            Text(L10n.string("markets.dynamics.segment_temperature", locale: locale))
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(style.metricTitleText)
                            Text(verbatim: "\(score)")
                                .font(.system(size: 28, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(style.primaryText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(style.metricBorder, lineWidth: 1)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 20) {
                    if !payload.leaders.isEmpty {
                        sectionBlock(
                            title: L10n.string("theme_rotation_share.leaders", locale: locale),
                            tint: AppTheme.ColorToken.positive,
                            themes: payload.leaders
                        )
                    }

                    if !payload.laggards.isEmpty {
                        sectionBlock(
                            title: L10n.string("theme_rotation_share.laggards", locale: locale),
                            tint: AppTheme.ColorToken.negative,
                            themes: payload.laggards
                        )
                    }
                }
                .padding(.top, 20)

                Spacer(minLength: 16)

                ShareCardFooter(
                    timestampText: ThemeSharePayload.sessionDateText(
                        iso: payload.sessionDateISO,
                        locale: locale,
                        now: payload.capturedAt
                    ),
                    style: style,
                    qrURL: showsQRCode ? VicuDeepLink.webHomeURL(locale: locale) : nil
                )
            }
            .padding(36)
        }
    }

    private func sectionBlock(title: String, tint: Color, themes: [InvestmentTheme]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(style.secondaryText)
            }

            VStack(spacing: 0) {
                ForEach(Array(themes.enumerated()), id: \.element.id) { index, theme in
                    HStack(spacing: 12) {
                        Text(verbatim: "\(index + 1)")
                            .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(style.tertiaryText)
                            .frame(width: 18, alignment: .leading)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(theme.localizedName(locale: locale))
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .foregroundStyle(style.primaryText)
                                .lineLimit(1)
                            ThemeBreadthBar(quote: theme.quote, height: 3.5)
                                .frame(maxWidth: 160)
                        }

                        Spacer(minLength: 8)

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(ThemeSharePayload.formattedPercent(theme.quote?.changePercent))
                                .font(.system(size: 18, weight: .black, design: .rounded).monospacedDigit())
                                .foregroundStyle(tint)

                            if let heat = theme.heat {
                                Text("\(L10n.string("markets.themes.heat.change_5d", locale: locale)) \(ThemeSharePayload.formattedPercent(heat.change5DPercent))")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(style.tertiaryText)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if index < themes.count - 1 {
                        Rectangle()
                            .fill(style.divider)
                            .frame(height: 1)
                            .padding(.leading, 46)
                    }
                }
            }
            .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(style.metricBorder, lineWidth: 1)
            }
        }
    }
}
