import SwiftUI

struct AssetOptionsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss

    @State private var store: AssetOptionsStore

    init(symbol: String, displayName: String) {
        _store = State(initialValue: AssetOptionsStore(symbol: symbol, displayName: displayName))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AssetOptionsFilterBar(store: store)
                Divider()
                AssetOptionsContent(
                    store: store,
                    hasCredentials: app.canBrowseMarkets
                )
                .vicuRefreshable(isLoading: store.isLoading || store.isLoadingExpirations) {
                    store.refreshAll(forceReload: true)
                }
            }
            .background(Color(.systemBackground))
            .navigationTitle(L10n.AssetDetail.optionsTitle(symbol: store.symbol, locale: app.appLanguage.locale))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton()
                }
            }
        }
        .task(id: app.marketContext) {
            store.start(app: app)
        }
        .onChange(of: store.expirationErrorMessage) { _, message in
            showErrorMessage(message)
        }
        .onChange(of: store.errorMessage) { _, message in
            guard store.firstPageError == nil else { return }
            showErrorMessage(message)
        }
        .onChange(of: store.loadMoreErrorMessage) { _, message in
            showErrorMessage(message)
        }
        .onDisappear {
            store.stop()
        }
    }

    private func showErrorMessage(_ message: String?) {
        guard let message else {
            return
        }

        toastCenter.showErrorMessage(message)
    }
}

private struct AssetOptionsFilterBar: View {
    @Environment(\.locale) private var locale
    let store: AssetOptionsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.symbol)
                        .font(.headline.monospaced().weight(.bold))
                        .foregroundStyle(.primary)

                    if !store.displayName.isEmpty, store.displayName != AppFormatter.placeholder {
                        Text(store.displayName)
                            .font(AppTypography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 12)

                Label(L10n.AssetDetail.optionsDelayedQuotes, systemImage: "clock.badge.exclamationmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                    .accessibilityLabel(L10n.AssetDetail.optionsDelayedQuotesAccessibility)
            }

            Picker(L10n.AssetDetail.optionsType, selection: Binding(
                get: { store.selectedFilter },
                set: { store.selectFilter($0) }
            )) {
                ForEach(AssetOptionTypeFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)

            expirationFilterRow
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var expirationFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(expirationPickerOptions) { expiration in
                    AssetOptionExpirationMaterialChip(
                        title: expiration.title,
                        isSelected: store.selectedExpiration == expiration
                    ) {
                        store.selectExpiration(expiration)
                    }
                }

                if store.isLoadingExpirations {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 32, height: 32)
                }

                if store.shouldShowMoreExpirations {
                    moreExpirationMenu
                }
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.vertical, 1)
        }
        .padding(.horizontal, -AppTheme.Spacing.pageHorizontal)
    }

    private var expirationPickerOptions: [AssetOptionExpirationFilter] {
        [.all] + store.quickExpirationOptions.map(AssetOptionExpirationFilter.exact)
    }

    private var moreExpirationMenu: some View {
        Menu {
            Button {
                store.selectExpiration(.all)
            } label: {
                Label(L10n.AssetDetail.optionsAllExpirations, systemImage: store.selectedExpiration == .all ? "checkmark" : "calendar")
            }

            ForEach(store.expirationMenuGroups) { group in
                Section(group.title) {
                    ForEach(group.expirations) { expiration in
                        Button {
                            store.selectExpiration(.exact(expiration))
                        } label: {
                            Label(
                                expiration.dateText(locale: locale),
                                systemImage: store.selectedExpiration == .exact(expiration) ? "checkmark" : "calendar"
                            )
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(L10n.AssetDetail.optionsMore)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color(.separator).opacity(0.08))
            }
        }
        .buttonStyle(.plain)
    }
}

private struct AssetOptionExpirationMaterialChip: View {
    let title: Text
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            title
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: 42, height: 30)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .fill(isSelected ? Color.primary.opacity(0.14) : Color.clear)
        }
        .overlay {
            Capsule()
                .strokeBorder(Color(.separator).opacity(isSelected ? 0.16 : 0.08), lineWidth: 0.75)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct AssetOptionsContent: View {
    @Environment(\.locale) private var locale
    let store: AssetOptionsStore
    let hasCredentials: Bool

    @ViewBuilder
    var body: some View {
        if !hasCredentials {
            ContentUnavailableView(
                "acct.noTrading",
                systemImage: "building.columns",
                description: Text(L10n.string("acct.connectBrokerDetail", locale: locale))
            )
        } else if store.awaitsFirstPage {
            AssetOptionsLoadingView()
        } else {
            optionList
        }
    }

    private var optionList: some View {
        AppInfiniteScrollView(
            alignment: .leading,
            spacing: 0,
            contentMargins: EdgeInsets(
                top: 4,
                leading: AppTheme.Spacing.pageHorizontal,
                bottom: AppTheme.Spacing.pageBottom,
                trailing: AppTheme.Spacing.pageHorizontal
            ),
            canLoadMore: store.canLoadMore,
            isLoadingMore: store.isLoadingMore,
            loadMoreTrigger: store.loadMoreTrigger,
            loadMore: {
                store.loadMoreIfNeeded()
            }
        ) {
            if let message = store.firstPageError {
                ContentUnavailableView {
                    Label(L10n.Markets.dataUnavailable, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(verbatim: message)
                } actions: {
                    Button(L10n.Common.retry) { store.refreshAll() }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 360)
            } else if store.rows.isEmpty {
                ContentUnavailableView(
                    L10n.AssetDetailEmpty.optionsTitle,
                    systemImage: AppIcon.Position.option,
                    description: Text(L10n.AssetDetailEmpty.optionsDescription)
                )
                .frame(maxWidth: .infinity, minHeight: 360)
            } else {
                let rows = store.rows
                let lastRowID = rows.last?.id

                ForEach(rows) { row in
                    NavigationLink {
                        OptionDetailView(
                            contractSymbol: row.contractSymbol,
                            initialSnapshot: row.snapshot
                        )
                    } label: {
                        AssetOptionRow(row: row)
                            .equatable()
                    }
                    .buttonStyle(.plain)

                    if row.id != lastRowID {
                        Divider()
                    }
                }
            }

            if store.loadMoreErrorMessage != nil {
                LoadMoreRetryButton { store.loadMoreIfNeeded(force: true) }
            }
        }
    }
}

private struct AssetOptionRow: Equatable, View {
    @Environment(\.locale) private var locale
    let row: AssetOptionRowModel

    nonisolated static func == (lhs: AssetOptionRow, rhs: AssetOptionRow) -> Bool {
        lhs.row == rhs.row
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.contractSymbol)
                        .font(.callout.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    Text(row.summaryText(locale: locale))
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(row.contract.typeText(locale: locale))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(row.typeTint)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(row.typeTint.opacity(0.10), in: Capsule())
            }

            LazyVGrid(columns: Self.metricColumns, alignment: .leading, spacing: 10) {
                AssetOptionMetric(title: OptionDetailMetric.bid.title(locale: locale), value: row.bidText)
                AssetOptionMetric(title: OptionDetailMetric.ask.title(locale: locale), value: row.askText)
                AssetOptionMetric(title: OptionDetailMetric.mid.title(locale: locale), value: row.midText)
                AssetOptionMetric(title: OptionDetailMetric.last.title(locale: locale), value: row.lastText)
                AssetOptionMetric(title: OptionDetailMetric.impliedVolatility.title(locale: locale), value: row.ivText)
                AssetOptionMetric(title: OptionDetailMetric.delta.title(locale: locale), value: row.deltaText)
                AssetOptionMetric(title: OptionDetailMetric.theta.title(locale: locale), value: row.thetaText)
                AssetOptionMetric(title: OptionDetailMetric.lastSize.title(locale: locale), value: row.volumeText)
            }

            Text(OptionValueText.time(row.updatedAt, locale: locale))
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private static let metricColumns = [
        GridItem(.flexible(minimum: 62), spacing: 10),
        GridItem(.flexible(minimum: 62), spacing: 10),
        GridItem(.flexible(minimum: 62), spacing: 10),
        GridItem(.flexible(minimum: 62), spacing: 10)
    ]
}

private struct AssetOptionMetric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(value == AppFormatter.placeholder ? .secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AssetOptionsLoadingView: View {
    var body: some View {
        OptionsChainSkeleton(rowCount: 6)
    }
}
