import SwiftUI

@MainActor
@Observable
final class AssetOptionsPresentation: Identifiable {
    enum Destination: Hashable {
        case contract(String)
        case trade(OptionTradeRequest)
    }

    let store: AssetOptionsStore
    var path: [Destination] = []

    init(symbol: String, displayName: String) {
        store = AssetOptionsStore(symbol: symbol, displayName: displayName)
    }
}

extension EnvironmentValues {
    @Entry var isPresentingAssetOptions = false
}

private struct AssetOptionsPresenter: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var options: AssetOptionsPresentation?

    func body(content: Content) -> some View {
        let hasOptions = options != nil
        content
            .transformEnvironment(\.isPresentingAssetOptions) { isPresented in
                isPresented = isPresented || hasOptions
            }
            .sheet(item: $options) { presentation in
                AssetOptionsSheet(presentation: presentation)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .onChange(of: app.activeAccountContext?.cacheScopeID) {
                options = nil
            }
    }
}

extension View {
    func assetOptionsSheet(_ options: Binding<AssetOptionsPresentation?>) -> some View {
        modifier(AssetOptionsPresenter(options: options))
    }
}

struct AssetOptionsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Bindable var presentation: AssetOptionsPresentation
    private var store: AssetOptionsStore { presentation.store }

    var body: some View {
        NavigationStack(path: $presentation.path) {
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
            .navigationDestination(for: AssetOptionsPresentation.Destination.self) { destination in
                switch destination {
                case .contract(let symbol):
                    OptionDetailView(
                        contractSymbol: symbol,
                        initialSnapshot: store.rows.first { $0.contractSymbol == symbol }?.snapshot,
                        presentTrade: { presentation.path.append(.trade($0)) }
                    )
                case .trade(let request):
                    OptionTradeView(presentedStore: request.store)
                }
            }
            .navigationTitle(L10n.AssetDetail.optionsTitle(symbol: store.symbol, locale: app.appLanguage.locale))
            .navigationBarTitleDisplayMode(.inline)
            .verticalBarsDisabled()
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
            VStack(alignment: .leading, spacing: 3) {
                AdaptiveLabelValue {
                    Text(verbatim: store.symbol)
                        .font(.headline.monospaced().weight(.bold))
                        .foregroundStyle(.primary)
                } value: {
                    Label(L10n.AssetDetail.optionsDelayedQuotes, systemImage: "clock.badge.exclamationmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 24)
                        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                        .accessibilityLabel(L10n.AssetDetail.optionsDelayedQuotesAccessibility)
                }

                if !store.displayName.isEmpty, store.displayName != AppFormatter.placeholder {
                    Text(verbatim: store.displayName)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
        .pagePadding()
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var expirationFilterRow: some View {
        let quick = [AssetOptionExpirationFilter.all] + store.quickExpirationOptions.map(AssetOptionExpirationFilter.exact)
        let selected = store.selectedExpiration
        return ViewThatFits(in: .horizontal) {
            ForEach((1...quick.count).reversed(), id: \.self) { count in
                let prefix = quick.prefix(count)
                let visible = prefix.contains(selected) ? Array(prefix) : Array(prefix.dropLast()) + [selected]
                HStack(spacing: 8) {
                    ForEach(visible) { expiration in
                        AssetOptionExpirationChip(
                            title: quick.contains(expiration) ? expiration.title : Text(verbatim: expiration.id),
                            isSelected: selected == expiration
                        ) {
                            store.selectExpiration(expiration)
                        }
                    }

                    Spacer(minLength: 0)

                    if store.isLoadingExpirations {
                        ProgressView()
                            .controlSize(.small)
                    }

                    if store.shouldShowMoreExpirations || count < quick.count || !visible.contains(.all) {
                        moreExpirationMenu
                            .fixedSize()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            .frame(minHeight: 32)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AssetOptionExpirationChip: View {
    let title: Text
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            title
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(isSelected ? Color(.systemBackground) : Color.primary)
                .padding(.horizontal, 9)
                .frame(minWidth: 44, minHeight: 32)
                .background(isSelected ? Color.primary : Color(.tertiarySystemFill), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            if store.awaitsFirstPage {
                OptionsChainSkeleton()
            } else if let message = store.firstPageError {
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
                    NavigationLink(value: AssetOptionsPresentation.Destination.contract(row.contractSymbol)) {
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
