import SwiftUI

struct ThemeBreadthBar: View {
    @Environment(\.marketColors) private var market
    let quote: ThemeQuoteSummary?
    var height: CGFloat = 3.5

    private static let gap: CGFloat = 1.5

    var body: some View {
        ZStack {
            if let quote, quote.totalBreadthCount > 0 {
                let ratios = [quote.advancerRatio, quote.unchangedRatio, quote.declinerRatio]
                BreadthSegment(ratios: ratios, index: 0, gap: Self.gap).fill(market.up)
                BreadthSegment(ratios: ratios, index: 1, gap: Self.gap).fill(Color(.tertiaryLabel))
                BreadthSegment(ratios: ratios, index: 2, gap: Self.gap).fill(market.down)
            } else {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private struct BreadthSegment: Shape {
    let ratios: [Double]
    let index: Int
    let gap: CGFloat

    func path(in rect: CGRect) -> Path {
        guard ratios[index] > 0 else { return Path() }
        let visibleCount = ratios.count { $0 > 0 }
        let usableWidth = max(rect.width - gap * CGFloat(visibleCount - 1), 0)
        let width = { (ratio: Double) in max(usableWidth * ratio, 2) }
        let start = ratios[..<index].reduce(CGFloat.zero) { $1 > 0 ? $0 + width($1) + gap : $0 }
        let bar = CGRect(x: rect.minX + start, y: rect.minY, width: width(ratios[index]), height: rect.height)
        return RoundedRectangle(cornerRadius: rect.height / 2, style: .continuous).path(in: bar)
    }
}

struct ThemeFilterPill: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15), action)
        } label: {
            Text(verbatim: title)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(isSelected ? Color(.systemBackground) : .secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(
                    isSelected ? Color.primary : Color(.tertiarySystemFill),
                    in: Capsule()
                )
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct InvestmentThemesSection: View {
    let themes: [InvestmentTheme]
    let heldCountBySlug: [String: Int]
    var followedSlugs: Set<String> = []
    let isLoading: Bool
    let hasLoadedThemes: Bool
    let errorMessage: String?
    @Binding var sort: ThemeShelfSort
    let onSelectTheme: (InvestmentTheme) -> Void
    let onOpenDirectory: () -> Void
    let onRetry: () -> Void

    @Environment(\.locale) private var locale

    @Environment(\.prefersStackedMetrics) private var usesRows

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: usesRows ? 1 : 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if themes.isEmpty && (isLoading || (!hasLoadedThemes && errorMessage == nil)) {
                skeletonGrid
            } else if themes.isEmpty, let errorMessage {
                errorCard(message: errorMessage)
            } else if themes.isEmpty {
                emptyCard
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(displayedThemes) { theme in
                        InvestmentThemeCard(
                            usesRows: usesRows,
                            theme: theme,
                            heldCount: heldCountBySlug[theme.slug] ?? 0,
                            locale: locale,
                            onTap: { onSelectTheme(theme) }
                        )
                    }
                }
            }
        }
    }

    private var availableSorts: [ThemeShelfSort] {
        followedSlugs.isEmpty ? [.gainers, .losers, .hot] : ThemeShelfSort.allCases
    }

    private var activeSort: ThemeShelfSort {
        availableSorts.contains(sort) ? sort : .gainers
    }

    private var displayedThemes: [InvestmentTheme] {
        let sorted: [InvestmentTheme]
        switch activeSort {
        case .following:
            let followed = themes.filter { followedSlugs.contains($0.slug) }
            sorted = followed.isEmpty ? themes : followed
        case .gainers:
            sorted = themes.sorted {
                ($0.quote?.changePercent ?? -.infinity) > ($1.quote?.changePercent ?? -.infinity)
            }
        case .losers:
            sorted = themes.sorted {
                ($0.quote?.changePercent ?? .infinity) < ($1.quote?.changePercent ?? .infinity)
            }
        case .hot:
            sorted = themes
        }
        return Array(sorted.prefix(6))
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                headerTitle
                if showsHeaderControls {
                    sortChips
                }
                Spacer(minLength: 4)
                if showsHeaderControls {
                    directoryButton
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    headerTitle
                    Spacer(minLength: 4)
                    if showsHeaderControls {
                        directoryButton
                    }
                }
                if showsHeaderControls {
                    sortChips
                }
            }
        }
    }

    private var showsHeaderControls: Bool {
        !themes.isEmpty
    }

    private var headerTitle: some View {
        Text(L10n.Markets.themesTitle)
            .font(.headline)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
    }

    private var sortChips: some View {
        HStack(spacing: 2) {
            ForEach(availableSorts) { option in
                let isSelected = activeSort == option
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        sort = option
                    }
                } label: {
                    Text(sortTitle(for: option))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(isSelected ? Color(.systemBackground) : .secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(
                            isSelected ? Color.primary : Color.clear,
                            in: Capsule()
                        )
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 2)
        .background {
            Capsule().fill(Color(.tertiarySystemFill)).padding(.vertical, 8)
        }
        .appFeedback(.selection, trigger: sort)
    }

    private var directoryButton: some View {
        Button(action: onOpenDirectory) {
            HStack(spacing: 3) {
                Text(L10n.format("markets.themes_all_format", locale: locale, themes.count))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sortTitle(for option: ThemeShelfSort) -> LocalizedStringKey {
        switch option {
        case .following:
            "markets.themes.filter_following"
        case .gainers:
            L10n.Markets.themesSortGainers
        case .losers:
            L10n.Markets.themesSortLosers
        case .hot:
            L10n.Markets.themesSortHot
        }
    }

    private var skeletonGrid: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(0..<4, id: \.self) { idx in
                InvestmentThemeCard(
                    usesRows: usesRows,
                    theme: InvestmentTheme(
                        id: "placeholder-\(idx)",
                        slug: "placeholder-\(idx)",
                        name: "AI Infrastructure",
                        nameZh: "投资主题占位",
                        memberCount: 7,
                        quote: ThemeQuoteSummary(
                            changePercent: 1.25,
                            advancers: 5,
                            decliners: 2,
                            unchanged: 0,
                            quotedCount: 7,
                            memberCount: 7,
                            sessionDateISO: nil,
                            priceAsOf: nil,
                            updatedAt: nil
                        )
                    ),
                    heldCount: 0,
                    locale: locale,
                    isPlaceholder: true,
                    onTap: {}
                )
                .redacted(reason: .placeholder)
                .allowsHitTesting(false)
            }
        }
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: AppIcon.Market.overviewEmpty)
                .font(.title3)
                .foregroundStyle(.secondary)

            Text(L10n.Markets.themesEmpty)
                .font(AppTypography.detail.weight(.medium))
                .foregroundStyle(.secondary)

            Button(L10n.Markets.retry, action: onRetry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func errorCard(message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text(L10n.Markets.themesLoadFailed)
                .font(AppTypography.detail.weight(.semibold))
                .foregroundStyle(.primary)

            Text(message)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Button(L10n.Markets.retry, action: onRetry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }
}

struct InvestmentThemeCard: View {
    let usesRows: Bool
    @Environment(\.marketColors) private var market
    let theme: InvestmentTheme
    let heldCount: Int
    let locale: Locale
    var isPlaceholder: Bool = false
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Text(theme.localizedName(locale: locale))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(usesRows ? 2 : 1)
                        .minimumScaleFactor(0.88)

                    Spacer(minLength: 4)

                    if usesRows {
                        changeLabel.fixedSize()
                    } else {
                        holdingBadge
                    }
                }

                if !usesRows {
                    changeLabel
                }

                VStack(alignment: .leading, spacing: 4) {
                    ThemeBreadthBar(quote: isPlaceholder ? nil : theme.quote, height: 3.5)

                    HStack(spacing: 4) {
                        Text(breadthLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if usesRows {
                            holdingBadge
                        }

                        Text(countLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var changeLabel: some View {
        Text(changeText)
            .font(usesRows ? .subheadline.bold().monospacedDigit() : .system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(changeTint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var holdingBadge: some View {
        if heldCount > 0 {
            Text(L10n.format("markets.themes_held_badge_format", locale: locale, heldCount))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
    }

    private var changeText: String {
        guard let quote = theme.quote else {
            return AppFormatter.placeholder
        }
        return AppFormatter.signedPercent(quote.changeFraction)
    }

    private var changeTint: Color {
        if isPlaceholder {
            return .secondary
        }
        guard let quote = theme.quote else {
            return .secondary
        }
        return market.percentRatio(quote.changeFraction)
    }

    private var breadthLabel: String {
        guard let quote = theme.quote, quote.totalBreadthCount > 0 else {
            return AppFormatter.placeholder
        }
        return L10n.format("markets.themes_breadth_format", locale: locale, quote.advancers, quote.decliners)
    }

    private var countLabel: String {
        if let quote = theme.quote, quote.isPartialQuote {
            return "\(quote.quotedCount)/\(quote.memberCount)"
        }
        return L10n.format("markets.themes_member_count_format", locale: locale, theme.memberCount)
    }
}
