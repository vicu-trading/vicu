import SwiftUI

struct SearchRecentStrip: View {
    let symbols: [String]
    let onSelect: (String) -> Void
    let onRemove: (String) -> Void
    let onClearAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.Search.recentTitle)
                    .font(AppTypography.sectionHeader)
                    .foregroundStyle(.secondary)

                Spacer()

                Button(action: onClearAll) {
                    Text(L10n.Common.clear)
                        .font(AppTypography.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(symbols, id: \.self) { symbol in
                        Button {
                            onSelect(symbol)
                        } label: {
                            HStack(spacing: 6) {
                                SymbolLogoView(symbol: symbol, size: 18, usesGlass: false)

                                Text(verbatim: symbol)
                                    .font(AppTypography.chip)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(.leading, 7)
                            .padding(.trailing, 11)
                            .frame(height: 34)
                            .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                onRemove(symbol)
                            } label: {
                                Label(L10n.Common.clear, systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .overflowsPageMargins()
        }
    }
}

struct SearchTrendingSection: View {
    let symbols: [MarketActiveSymbol]
    let showsSkeleton: Bool
    let canExpand: Bool
    let favoriteSymbols: Set<String>
    let ownedSymbols: Set<String>
    let selectedSymbol: String?
    let onExpand: () -> Void
    let onSelect: (String) -> Void
    let onToggleFavorite: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.Markets.popular)
                .font(AppTypography.sectionHeader)
                .foregroundStyle(.secondary)

            if showsSkeleton {
                MarketSearchResultsSkeleton(rowCount: 6)
            } else {
                VStack(spacing: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(symbols) { item in
                            let key = WatchlistSymbolParser.listSymbol(from: item.symbol)
                            SearchTrendingRow(
                                item: item,
                                isFavorite: favoriteSymbols.contains(key),
                                isHeld: ownedSymbols.contains(key),
                                onSelect: { onSelect(item.symbol) },
                                onToggleFavorite: { onToggleFavorite(item.symbol) }
                            )
                            .equatable()
                            .background(item.symbol == selectedSymbol ? AppTheme.ColorToken.selectedRow : .clear)

                            if item.id != symbols.last?.id {
                                Divider()
                                    .padding(.leading, 56)
                            }
                        }
                    }

                    if canExpand {
                        Divider()
                        Button(action: onExpand) {
                            HStack(spacing: 4) {
                                Text(L10n.Search.showMoreTrending)
                                    .font(AppTypography.caption.weight(.semibold))
                                Image(systemName: "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(AppTheme.ColorToken.groupedSurface)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
            }
        }
    }
}

private struct SearchTrendingRow: View, @MainActor Equatable {
    @Environment(\.marketColors) private var market
    let item: MarketActiveSymbol
    let isFavorite: Bool
    let isHeld: Bool
    let onSelect: () -> Void
    let onToggleFavorite: () -> Void

    static func == (lhs: SearchTrendingRow, rhs: SearchTrendingRow) -> Bool {
        lhs.item.symbol == rhs.item.symbol
            && lhs.item.companyName == rhs.item.companyName
            && lhs.item.price == rhs.item.price
            && lhs.item.percentChange == rhs.item.percentChange
            && lhs.isFavorite == rhs.isFavorite
            && lhs.isHeld == rhs.isHeld
    }

    var body: some View {
        HStack(spacing: 11) {
            Button(action: onSelect) {
                HStack(spacing: 11) {
                    SymbolLogoView(
                        symbol: item.symbol,
                        size: 32,
                        assetName: item.companyName,
                        usesGlass: false
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(verbatim: item.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                                .layoutPriority(1)

                            if isHeld {
                                HeldSymbolBadge()
                            }
                        }

                        if let companyName = resolvedCompanyName {
                            Text(companyName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    trailingMetric
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            SearchFavoriteIconButton(isFavorite: isFavorite, action: onToggleFavorite)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 54)
        .padding(.vertical, 4)
    }

    private var resolvedCompanyName: String? {
        guard let name = item.companyName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return nil
        }
        return name
    }

    @ViewBuilder
    private var trailingMetric: some View {
        if let price = item.price {
            VStack(alignment: .trailing, spacing: 2) {
                Text(AppFormatter.price(price, category: .stock))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let percentChange = item.percentChange {
                    Text(AppFormatter.signedPercent(percentChange))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(market.percentRatio(percentChange))
                        .lineLimit(1)
                }
            }
        }
    }
}

struct SearchScopeFilterStrip: View {
    let selection: MarketSearchScope
    let onSelect: (MarketSearchScope) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(MarketSearchScope.allCases) { scope in
                    let isSelected = scope == selection
                    Button {
                        onSelect(scope)
                    } label: {
                        Text(scope.localizedTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? AppTheme.ColorToken.actionPrimaryForeground : .secondary)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(
                                isSelected ? AppTheme.ColorToken.actionPrimary : AppTheme.ColorToken.groupedSurface,
                                in: Capsule()
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .overflowsPageMargins()
    }
}

extension MarketSearchScope {
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .all:
            L10n.Search.scopeAll
        case .saved:
            L10n.Search.scopeSaved
        case .etf:
            L10n.Markets.etf
        case .fractional:
            L10n.Search.scopeFractional
        }
    }
}

struct SearchResultRow: View, @MainActor Equatable {
    @Environment(\.marketColors) private var market
    let row: MarketSearchRowModel
    let displayName: String?
    let isFavorite: Bool
    let onSelect: () -> Void
    let onToggleFavorite: () -> Void

    static func == (lhs: SearchResultRow, rhs: SearchResultRow) -> Bool {
        lhs.row == rhs.row && lhs.displayName == rhs.displayName && lhs.isFavorite == rhs.isFavorite
    }

    var body: some View {
        HStack(spacing: 11) {
            Button(action: onSelect) {
                HStack(spacing: 11) {
                    SymbolLogoView(
                        symbol: row.symbol,
                        size: 32,
                        assetClass: row.assetClass,
                        assetName: row.companyName,
                        exchange: row.exchange,
                        isETF: row.isETF,
                        usesGlass: false
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(verbatim: row.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .layoutPriority(1)

                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 5) {
                                    exchangeTag
                                    statusTag
                                }
                                statusTag
                                exchangeTag
                                Color.clear.frame(width: 0, height: 0)
                            }
                        }

                        if let displayName {
                            Text(verbatim: displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let priceText = row.priceText {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(verbatim: priceText)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let percentText = row.percentChangeText {
                                Text(verbatim: percentText)
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(market.percentRatio(row.percentChange))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            SearchFavoriteIconButton(isFavorite: isFavorite, action: onToggleFavorite)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 54)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var exchangeTag: some View {
        if let exchange = row.exchange {
            Text(verbatim: exchange)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var statusTag: some View {
        if row.isHeld {
            SearchMicroTag(text: L10n.Search.badgeHeld, tint: .primary)
        } else if row.isETF {
            SearchMicroTag(text: L10n.Markets.etf, tint: .secondary)
        }
    }
}

struct HeldSymbolBadge: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            SearchMicroTag(text: L10n.Search.badgeHeld, tint: .primary)
                .fixedSize()
            Image(systemName: "briefcase.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.Search.badgeHeld)
        }
    }
}

struct SearchMicroTag: View {
    let text: LocalizedStringKey
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                Color(.tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .lineLimit(1)
    }
}

struct SearchFavoriteIconButton: View {
    let isFavorite: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isFavorite ? Color.primary : AppTheme.ColorToken.icon.opacity(0.75))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.Markets.favorites)
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
    }
}
