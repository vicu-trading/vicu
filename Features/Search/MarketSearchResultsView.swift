import SwiftUI

struct MarketSearchLandingView: View {
    let store: MarketSearchStore
    let favoriteSymbols: Set<String>
    let ownedSymbols: Set<String>
    let onSelectRecent: (String) -> Void
    let onRemoveRecent: (String) -> Void
    let onClearRecents: () -> Void
    let onChangePopularSort: (MarketMostActiveSort) -> Void
    let onExpandPopular: () -> Void
    let onSelectPopular: (String) -> Void
    let onToggleFavorite: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !store.recentSymbols.isEmpty {
                SearchRecentStrip(
                    symbols: store.recentSymbols,
                    onSelect: onSelectRecent,
                    onRemove: onRemoveRecent,
                    onClearAll: onClearRecents
                )
            }

            if store.shouldShowTrendingSection {
                SearchTrendingSection(
                    symbols: store.displayedPopularSymbols,
                    sort: store.popularSort,
                    showsSkeleton: store.shouldShowPopularSkeleton,
                    canExpand: store.canExpandPopularSymbols,
                    favoriteSymbols: favoriteSymbols,
                    ownedSymbols: ownedSymbols,
                    onChangeSort: onChangePopularSort,
                    onExpand: onExpandPopular,
                    onSelect: onSelectPopular,
                    onToggleFavorite: onToggleFavorite
                )
            }
        }
    }
}

struct MarketSearchResultsView: View {
    let query: String
    let store: MarketSearchStore
    let matchingThemes: [InvestmentTheme]
    let favoriteSymbols: Set<String>
    let onSelectScope: (MarketSearchScope) -> Void
    let onOpenAsset: (String) -> Void
    let onOpenTheme: (InvestmentTheme) -> Void
    let onToggleFavorite: (String) -> Void
    let onRetry: () -> Void

    @Environment(\.locale) private var locale

    private var normalizedTicker: String {
        MarketSearchIndex.normalizedTickerQuery(query)
    }

    private var showsDirectJump: Bool {
        MarketSearchIndex.looksLikeTicker(query)
            && !store.results.contains(where: { $0.symbol == normalizedTicker })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            themesCard

            SearchScopeFilterStrip(
                selection: store.scope,
                onSelect: onSelectScope
            )

            if store.isCatalogSyncing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(L10n.Search.syncingCatalog)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }

            if store.shouldShowResultsSkeleton {
                MarketSearchResultsSkeleton(rowCount: 6)
            } else if !store.results.isEmpty {
                resultsCard
                if showsDirectJump {
                    directJumpRow
                }
            } else if !matchingThemes.isEmpty {
                if store.didServerSearchFail {
                    ContentUnavailableView {
                        Label(L10n.Search.loadFailedTitle, systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(L10n.Search.loadFailedDescription)
                    } actions: {
                        Button(L10n.Common.retry, action: onRetry)
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else if store.scope != .all {
                    if showsDirectJump {
                        directJumpRow
                    }
                    AppEmptyStateView(
                        title: L10n.Markets.searchNoResults,
                        message: L10n.Markets.searchNoResultsDescription,
                        systemImage: "magnifyingglass",
                        style: .page,
                        minHeight: 150
                    ) {
                        Button {
                            onSelectScope(.all)
                        } label: {
                            AppEmptyStateActionButton(L10n.Search.resetScope)
                        }
                    }
                } else if showsDirectJump {
                    directJumpRow
                }
            } else if store.didServerSearchFail {
                ContentUnavailableView {
                    Label(L10n.Search.loadFailedTitle, systemImage: "wifi.exclamationmark")
                } description: {
                    Text(L10n.Search.loadFailedDescription)
                } actions: {
                    Button(L10n.Common.retry, action: onRetry)
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                if showsDirectJump {
                    directJumpRow
                }
                AppEmptyStateView(
                    title: L10n.Markets.searchNoResults,
                    message: L10n.Markets.searchNoResultsDescription,
                    systemImage: "magnifyingglass",
                    style: .page,
                    minHeight: 190
                ) {
                    if store.scope != .all {
                        Button {
                            onSelectScope(.all)
                        } label: {
                            AppEmptyStateActionButton(L10n.Search.resetScope)
                        }
                    }
                }
            }
        }
    }

    private var directJumpRow: some View {
        SearchDirectJumpRow(symbol: normalizedTicker) {
            onOpenAsset(normalizedTicker)
        }
    }

    private var resultsCard: some View {
        LazyVStack(spacing: 0) {
            ForEach(store.results) { row in
                SearchResultRow(
                    row: row,
                    displayName: row.displayName(locale: locale),
                    isFavorite: favoriteSymbols.contains(WatchlistSymbolParser.listSymbol(from: row.symbol)),
                    onSelect: { onOpenAsset(row.symbol) },
                    onToggleFavorite: { onToggleFavorite(row.symbol) }
                )
                .equatable()

                if row.id != store.results.last?.id {
                    Divider()
                        .padding(.leading, 56)
                }
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    @ViewBuilder
    private var themesCard: some View {
        if !matchingThemes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.Markets.themesTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    ForEach(Array(matchingThemes.enumerated()), id: \.element.id) { index, theme in
                        Button {
                            onOpenTheme(theme)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(theme.localizedName(locale: locale))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Text(theme.localizedDescription(locale: locale))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                if let quote = theme.quote {
                                    Text(AppFormatter.signedPercent(quote.changeFraction))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(quote.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if index < matchingThemes.count - 1 {
                            Divider()
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )
            }
        }
    }
}
