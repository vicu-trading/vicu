import SwiftUI

struct AccountActivityView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @State private var activityRows: [AccountActivityRowModel] = []
    @State private var nextPageToken: String?
    @State private var hasLoaded = false
    @State private var loading = PageLoadState()
    @State private var context: ActiveAccountContext?
    @State private var loadErrorMessage: String?

    private let pageSize = 100

    var body: some View {
        BasicLayout(L10n.AccountActivity.title, titleDisplayMode: .inline, style: .list) {
            AppInfiniteScrollView(
                spacing: 18,
                canLoadMore: nextPageToken != nil && !loading.hasLoadMoreError && !loading.isLoading,
                isLoadingMore: loading.isLoadingMore,
                loadMoreTrigger: nextPageToken,
                loadMore: loadMoreActivities
            ) {
                content
                if loading.hasLoadMoreError {
                    LoadMoreRetryButton { Task { await loadMoreActivities() } }
                }
            }
        }
        .task(id: app.activeAccountContext) {
            if context != app.activeAccountContext {
                context = app.activeAccountContext
                loading = PageLoadState()
                activityRows = []
                nextPageToken = nil
                hasLoaded = false
                loadErrorMessage = nil
            }
            if !hasLoaded { await loadActivities(reset: true) }
        }
        .vicuRefreshable(isLoading: loading.isLoading) {
            await loadActivities(reset: true)
        }
        .toolbar(.hidden, for: .tabBar)
    }

    @ViewBuilder
    private var content: some View {
        if !hasLoaded, loading.isLoading || loadErrorMessage == nil {
            VicuLoadingView(L10n.AccountActivity.loading)
                .frame(maxWidth: .infinity, minHeight: 320)
        } else if !hasLoaded, let loadErrorMessage {
            ContentUnavailableView {
                Label(L10n.AccountActivity.errorTitle, systemImage: "exclamationmark.triangle")
            } description: {
                Text(loadErrorMessage)
            } actions: {
                Button(L10n.Markets.retry) {
                    Task { await loadActivities(reset: true) }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
        } else if activityRows.isEmpty {
            emptyState
        } else {
            AccountActivityList(
                rows: activityRows
            )
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            L10n.AccountActivity.emptyTitle,
            systemImage: AppIcon.Account.activity,
            description: Text(L10n.AccountActivity.emptyDescription)
        )
        .frame(maxWidth: .infinity, minHeight: 320)
    }

    private func loadActivities(reset: Bool) async {
        guard context == app.activeAccountContext, reset || nextPageToken != nil,
              let id = loading.begin(reset: reset) else { return }
        defer { loading.finish(id) }
        let pageToken = reset ? nil : nextPageToken
        do {
            let page = try await app.fetchAccountActivities(
                pageSize: pageSize,
                pageToken: pageToken
            )
            guard loading.isCurrent(id), context == app.activeAccountContext else {
                return
            }

            if reset {
                activityRows = page.activities.map { AccountActivityRowModel(activity: $0, locale: locale) }
            } else {
                appendActivities(page.activities.map { AccountActivityRowModel(activity: $0, locale: locale) })
            }
            hasLoaded = true
            loadErrorMessage = nil
            nextPageToken = page.nextPageToken
        } catch {
            guard loading.isCurrent(id), context == app.activeAccountContext else { return }
            loading.finish(id, failed: true)
            if !hasLoaded {
                loadErrorMessage = APIErrorDisplayMessage.message(for: error, locale: locale)
            } else {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    @MainActor
    private func loadMoreActivities() async {
        await loadActivities(reset: false)
    }

    private func appendActivities(_ newRows: [AccountActivityRowModel]) {
        var knownIDs = Set(activityRows.map(\.id))
        activityRows.append(contentsOf: newRows.filter { knownIDs.insert($0.id).inserted })
    }
}

private struct AccountActivityList: View {
    let rows: [AccountActivityRowModel]

    var body: some View {
        let lastRowID = rows.last?.id

        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.AccountActivity.recentSection)
                .font(AppTypography.sectionHeader)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    AccountActivityRow(row: row)

                    if row.id != lastRowID {
                        Divider()
                            .padding(.leading, 54)
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
        }
    }
}

private struct AccountActivityRowModel: Identifiable, Equatable {
    let id: String
    let kind: AccountActivityKind
    let title: String
    let timestampText: String
    let summaryText: String
    let tags: [String]

    init(activity: AlpacaAccountActivity, locale: Locale) {
        let kind = AccountActivityKind(activityType: activity.activityType)

        self.id = activity.id
        self.kind = kind
        self.title = kind.title(locale: locale)
        self.timestampText = Self.timestampText(activity: activity)
        self.summaryText = Self.summaryText(activity: activity)
        self.tags = [
            Self.normalized(activity.symbol),
            Self.normalized(activity.side)?.uppercased(),
            Self.normalized(activity.type)?.uppercased()
        ].compactMap { $0 }
    }

    private static func timestampText(activity: AlpacaAccountActivity) -> String {
        if let occurredAt = activity.occurredAt {
            return occurredAt.formatted(
                date: .abbreviated,
                time: activity.transactionTime == nil ? .omitted : .shortened
            )
        }

        return normalized(activity.transactionTime)
            ?? normalized(activity.date)
            ?? AppFormatter.placeholder
    }

    private static func summaryText(activity: AlpacaAccountActivity) -> String {
        if activity.activityType == "FILL" {
            return fillSummaryText(activity: activity)
        }

        if let netAmount = moneyText(activity.netAmount) {
            return netAmount
        }

        if let quantity = numberText(activity.quantity, symbol: activity.symbol),
           let perShareAmount = priceText(activity.perShareAmount, symbol: activity.symbol) {
            return "\(quantity) x \(perShareAmount)"
        }

        return normalized(activity.description)
            ?? normalized(activity.cusip)
            ?? activity.id
    }

    private static func fillSummaryText(activity: AlpacaAccountActivity) -> String {
        let side = normalized(activity.side)?.uppercased()
        let quantity = numberText(activity.quantity, symbol: activity.symbol)
        let symbol = normalized(activity.symbol)
        let price = priceText(activity.price, symbol: activity.symbol)

        return [side, quantity, symbol]
            .compactMap { $0 }
            .joined(separator: " ")
            .appending(price.map { " @ \($0)" } ?? "")
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        let normalizedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedValue.isEmpty ? nil : normalizedValue
    }

    private static func numberText(_ value: String?, symbol: String? = nil) -> String? {
        let category = PositionAssetCategory(symbol: symbol ?? "")
        let text = AppFormatter.quantity(value, category: category)
        return text == AppFormatter.placeholder ? nil : text
    }

    private static func priceText(_ value: String?, symbol: String? = nil) -> String? {
        guard let decimal = NumberParser.decimal(from: value) else {
            return nil
        }

        let category = PositionAssetCategory(symbol: symbol ?? "")
        return AppFormatter.compactPrice(decimal, category: category)
    }

    private static func moneyText(_ value: String?) -> String? {
        guard NumberParser.decimal(from: value) != nil else {
            return nil
        }

        return AppFormatter.compactMoney(value)
    }
}

private struct AccountActivityRow: View, Equatable {
    let row: AccountActivityRowModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: row.kind.systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(row.kind.tint)
                .frame(width: 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.title)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    Text(row.timestampText)
                        .font(AppTypography.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                Text(row.summaryText)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)

                tagRow
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var tagRow: some View {
        if !row.tags.isEmpty {
            HStack(spacing: 7) {
                ForEach(row.tags, id: \.self) { tag in
                    Text(tag)
                        .font(AppTypography.badge.monospaced())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }
        }
    }
}

private enum AccountActivityKind: Equatable {
    case fill
    case transfer
    case dividend
    case fee
    case option
    case corporateAction
    case other(String)

    init(activityType: String) {
        switch activityType.uppercased() {
        case "FILL":
            self = .fill
        case "TRANS", "CSD", "CSW", "ACATC", "ACATS", "FOPT", "JNL", "JNLC", "JNLS":
            self = .transfer
        case "DIV", "DIVCGL", "DIVCGS", "DIVFT", "DIVNRA", "DIVROC", "DIVTW", "DIVTXEX", "CGD":
            self = .dividend
        case "CFEE", "FEE", "DIVFEE", "PTC":
            self = .fee
        case "OPASN", "OPEXP", "OPXRC":
            self = .option
        case "MA", "NC", "PTR", "REORG", "SC", "SSO", "SSP":
            self = .corporateAction
        default:
            self = .other(activityType)
        }
    }

    var systemImage: String {
        switch self {
        case .fill:
            AppIcon.Account.activityFill
        case .transfer:
            AppIcon.Account.activityTransfer
        case .dividend:
            AppIcon.Account.activityDividend
        case .fee:
            AppIcon.Account.activityFee
        case .option:
            AppIcon.Account.activityOption
        case .corporateAction:
            AppIcon.Account.activityCorporateAction
        case .other:
            AppIcon.Account.activity
        }
    }

    var tint: Color {
        switch self {
        case .fill, .dividend:
            AppTheme.ColorToken.positive
        case .fee:
            AppTheme.ColorToken.negative
        case .transfer, .option, .corporateAction, .other:
            AppTheme.ColorToken.icon
        }
    }

    func title(locale: Locale) -> String {
        switch self {
        case .fill:
            L10n.AccountActivity.tradeFill(locale: locale)
        case .transfer:
            L10n.AccountActivity.transfer(locale: locale)
        case .dividend:
            L10n.AccountActivity.dividend(locale: locale)
        case .fee:
            L10n.AccountActivity.fee(locale: locale)
        case .option:
            L10n.AccountActivity.optionEvent(locale: locale)
        case .corporateAction:
            L10n.AccountActivity.corporateAction(locale: locale)
        case .other(let activityType):
            activityType
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }
}

#Preview {
    NavigationStack {
        AccountActivityView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
