import SafariServices
import SwiftUI

struct AssetNewsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss

    let symbol: String
    let displayName: String

    private let lookbackStart: Date

    @State private var rows: [AssetNewsRowModel] = []
    @State private var nextPageToken: String?
    @State private var loading = PageLoadState()
    @State private var context: MarketContext?
    @State private var hasLoaded = false
    @State private var loadErrorMessage: String?
    @State private var selectedWebPage: AssetNewsWebPage?

    init(symbol: String, displayName: String) {
        self.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.displayName = displayName
        self.lookbackStart = Self.defaultLookbackStart()
    }

    var body: some View {
        NavigationStack {
            content
                .vicuRefreshable(isLoading: loading.isLoading) {
                    await loadNews(reset: true, forceReload: true)
                }
                .background(Color(.systemBackground))
                .navigationTitle(L10n.AssetDetail.newsTitle(symbol: symbol, locale: app.appLanguage.locale))
                .navigationBarTitleDisplayMode(.inline)
                .verticalBarsDisabled()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        AppSheetCloseButton()
                    }
                }
        }
        .background {
            AssetNewsSafariPresenter(
                page: $selectedWebPage,
                detentFraction: Self.webSheetCompactFraction
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }
        .task(id: app.marketContext) {
            if context != app.marketContext {
                context = app.marketContext
                loading = PageLoadState()
                rows = []
                nextPageToken = nil
                hasLoaded = false
                loadErrorMessage = nil
            }
            if !hasLoaded { await loadNews(reset: true) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !app.canBrowseMarkets {
            ContentUnavailableView(
                L10n.PortfolioEmpty.connectAlpaca,
                systemImage: AppIcon.More.alpaca,
                description: Text(L10n.PortfolioEmpty.connectDescription)
            )
        } else {
            newsList
        }
    }

    private var newsList: some View {
        AppInfiniteScrollView(
            alignment: .leading,
            spacing: 0,
            contentMargins: EdgeInsets(
                top: 10,
                leading: AppTheme.Spacing.pageHorizontal,
                bottom: AppTheme.Spacing.pageBottom,
                trailing: AppTheme.Spacing.pageHorizontal
            ),
            canLoadMore: nextPageToken != nil && !loading.hasLoadMoreError && !loading.isLoading,
            isLoadingMore: loading.isLoadingMore,
            loadMoreTrigger: AssetNewsLoadMoreTrigger(pageToken: nextPageToken, count: rows.count),
            loadMore: {
                await loadNews(reset: false)
            }
        ) {
            if !hasLoaded, loading.isLoading || loadErrorMessage == nil {
                VicuLoadingView(L10n.AssetDetail.newsLoading)
                    .frame(maxWidth: .infinity, minHeight: 360)
            } else if !hasLoaded, let loadErrorMessage {
                ContentUnavailableView {
                    Label(L10n.Markets.dataUnavailable, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(verbatim: loadErrorMessage)
                } actions: {
                    Button(L10n.Common.retry) {
                        Task { await loadNews(reset: true, forceReload: true) }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 360)
            } else if rows.isEmpty {
                ContentUnavailableView(
                    L10n.AssetDetailEmpty.newsTitle,
                    systemImage: "newspaper",
                    description: Text(L10n.AssetDetailEmpty.newsDescription(symbol: symbol, locale: app.appLanguage.locale))
                )
                .frame(maxWidth: .infinity, minHeight: 360)
            } else {
                AssetNewsSymbolHeader(symbol: symbol, displayName: displayName, count: rows.count)

                ForEach(rows) { row in
                    AssetNewsRow(row: row) { url in
                        selectedWebPage = AssetNewsWebPage(url: url)
                    }

                    if row.id != rows.last?.id {
                        Divider()
                    }
                }
            }

            if loading.hasLoadMoreError {
                LoadMoreRetryButton { Task { await loadNews(reset: false, forceReload: true) } }
            }
        }
    }

    @MainActor
    private func loadNews(reset: Bool, forceReload: Bool = false) async {
        guard context == app.marketContext, app.canBrowseMarkets, reset || nextPageToken != nil,
              let id = loading.begin(reset: reset) else { return }
        defer { loading.finish(id) }
        let pageToken = reset ? nil : nextPageToken
        do {
            let page = try await app.fetchAssetNews(
                symbol: symbol,
                start: lookbackStart,
                limit: Self.pageSize,
                pageToken: pageToken,
                forceReload: forceReload
            )

            guard loading.isCurrent(id), context == app.marketContext else {
                return
            }

            let articles = page.articles
            let pageRows = await Task.detached(priority: .userInitiated) {
                articles.map(AssetNewsRowModel.init(article:))
            }.value

            guard loading.isCurrent(id), context == app.marketContext else {
                return
            }

            nextPageToken = page.nextPageToken

            if reset {
                rows = pageRows
                hasLoaded = true
                loadErrorMessage = nil
            } else {
                appendUnique(pageRows)
            }
        } catch {
            guard loading.isCurrent(id), context == app.marketContext else { return }
            loading.finish(id, failed: true)
            if reset {
                loadErrorMessage = APIErrorDisplayMessage.message(for: error, locale: app.appLanguage.locale)
            }
            if !reset || hasLoaded { toastCenter.showError(error, locale: app.appLanguage.locale) }
        }
    }

    private func appendUnique(_ newRows: [AssetNewsRowModel]) {
        var seen = Set(rows.map(\.id))
        rows.append(contentsOf: newRows.filter { seen.insert($0.id).inserted })
    }

    private static let pageSize = 50
    private static let webSheetCompactFraction = 0.67

    private static func defaultLookbackStart() -> Date {
        Date().addingTimeInterval(-30 * 24 * 60 * 60)
    }
}

private struct AssetNewsWebPage: Identifiable {
    let url: URL

    var id: String {
        url.absoluteString
    }
}

private struct AssetNewsLoadMoreTrigger: Equatable {
    let pageToken: String?
    let count: Int
}

private struct AssetNewsRowModel: Identifiable, Equatable, Sendable {
    let id: String
    let headline: String
    let summary: String?
    let sourceText: String
    let timeText: String
    let symbolsText: String?
    let destinationURL: URL?

    init(article: AlpacaNewsArticle) {
        let date = AlpacaDateParser.date(article.updatedAt ?? article.createdAt)
        let summary = Self.clean(article.summary)
        let headline = Self.clean(article.headline) ?? "Untitled news"
        let symbols = article.symbols
            .prefix(4)
            .map { $0.uppercased() }
            .joined(separator: "  ")

        self.id = article.id
        self.headline = headline
        self.summary = summary == headline ? nil : summary
        self.sourceText = Self.sourceText(article.source)
        self.timeText = Self.timeText(date)
        self.symbolsText = symbols.isEmpty ? nil : symbols
        self.destinationURL = Self.destinationURL(article.url)
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        var normalized = value.replacingOccurrences(of: "\n", with: " ")
        if normalized.contains("<") {
            normalized = normalized
                .replacingOccurrences(of: "<[^<>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
        }
        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : AssetNewsHTMLDecoder.decode(normalized)
    }

    private static func sourceText(_ value: String?) -> String {
        guard let value = clean(value) else {
            return "News"
        }

        return value.localizedCapitalized
    }

    private static func timeText(_ date: Date?) -> String {
        guard let date else {
            return AppFormatter.placeholder
        }

        let age = abs(date.timeIntervalSinceNow)
        if age < 7 * 24 * 60 * 60 {
            return AssetNewsRelativeTimeFormatter.shared.string(for: date)
        }

        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private static func destinationURL(_ value: String?) -> URL? {
        guard let value = clean(value) else {
            return nil
        }

        return URL(string: value)
    }
}

enum AssetNewsHTMLDecoder {
    private static let namedEntities: [Substring: Character] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": " ",
        "ndash": "–",
        "mdash": "—",
        "hellip": "…",
        "lsquo": "‘",
        "rsquo": "’",
        "ldquo": "“",
        "rdquo": "”"
    ]

    static func decode(_ text: String) -> String {
        guard text.contains("&") else {
            return text
        }

        var result = String()
        result.reserveCapacity(text.count)
        var index = text.startIndex

        while index < text.endIndex {
            if text[index] == "&",
               let semicolon = text[index...].firstIndex(of: ";"),
               text.distance(from: index, to: semicolon) <= 12 {
                let entityStart = text.index(after: index)
                let entity = text[entityStart..<semicolon]
                if let decoded = decodeEntity(entity) {
                    result.append(decoded)
                    index = text.index(after: semicolon)
                    continue
                }
            }

            result.append(text[index])
            index = text.index(after: index)
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntity(_ entity: Substring) -> Character? {
        if entity.hasPrefix("#") {
            let numeric = entity.dropFirst()
            let scalarValue: UInt32?
            if numeric.hasPrefix("x") || numeric.hasPrefix("X") {
                scalarValue = UInt32(numeric.dropFirst(), radix: 16)
            } else {
                scalarValue = UInt32(numeric, radix: 10)
            }
            if let scalarValue, let scalar = UnicodeScalar(scalarValue) {
                return Character(scalar)
            }
            return nil
        }

        return namedEntities[entity]
    }
}

private final class AssetNewsRelativeTimeFormatter: @unchecked Sendable {
    static let shared = AssetNewsRelativeTimeFormatter()

    private let lock = NSLock()
    private let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    func string(for date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct AssetNewsSymbolHeader: View {
    let symbol: String
    let displayName: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(symbol)
                    .font(.title3.weight(.bold))
                    .monospaced()
                    .foregroundStyle(.primary)

                if !displayName.isEmpty, displayName != AppFormatter.placeholder {
                    Text(displayName)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 12)

            Text(verbatim: "\(count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
        }
        .padding(.bottom, 6)
    }
}

private struct AssetNewsRow: View {
    let row: AssetNewsRowModel
    let openURL: (URL) -> Void

    var body: some View {
        Group {
            if let destinationURL = row.destinationURL {
                Button {
                    openURL(destinationURL)
                } label: {
                    rowContent
                }
                .buttonStyle(.plain)
            } else {
                rowContent
            }
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(row.sourceText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Circle()
                    .fill(Color(.tertiaryLabel))
                    .frame(width: 3, height: 3)
                    .accessibilityHidden(true)

                Text(row.timeText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if row.destinationURL != nil {
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(.tertiaryLabel))
                        .accessibilityHidden(true)
                }
            }

            Text(row.headline)
                .font(AppTypography.rowTitle.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            if let summary = row.summary {
                Text(summary)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let symbolsText = row.symbolsText {
                Text(symbolsText)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}

@MainActor
private struct AssetNewsSafariPresenter: UIViewControllerRepresentable {
    @Binding var page: AssetNewsWebPage?
    let detentFraction: CGFloat

    func makeUIViewController(context: Context) -> AssetNewsSafariHostViewController {
        AssetNewsSafariHostViewController()
    }

    func updateUIViewController(_ host: AssetNewsSafariHostViewController, context: Context) {
        context.coordinator.page = $page
        context.coordinator.detentFraction = detentFraction

        guard let page else {
            context.coordinator.dismissIfNeeded(from: host)
            return
        }

        context.coordinator.present(page, from: host)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(page: $page, detentFraction: detentFraction)
    }

    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var page: Binding<AssetNewsWebPage?>
        var detentFraction: CGFloat
        private var presentedPageID: String?
        private static let compactDetentIdentifier = UISheetPresentationController.Detent.Identifier("assetNewsWebCompact")

        init(page: Binding<AssetNewsWebPage?>, detentFraction: CGFloat) {
            self.page = page
            self.detentFraction = detentFraction
        }

        func present(_ page: AssetNewsWebPage, from host: UIViewController) {
            guard host.view.window != nil, presentedPageID != page.id else {
                return
            }

            let presentAction = { [weak self, weak host] in
                guard let self, let host, host.view.window != nil else {
                    return
                }

                let safari = SFSafariViewController(url: page.url)
                safari.dismissButtonStyle = .close
                safari.modalPresentationStyle = .pageSheet
                safari.presentationController?.delegate = self

                if let sheet = safari.sheetPresentationController {
                    let compactIdentifier = Self.compactDetentIdentifier
                    sheet.detents = [
                        .custom(identifier: compactIdentifier) { context in
                            context.maximumDetentValue * self.detentFraction
                        },
                        .large()
                    ]
                    sheet.selectedDetentIdentifier = compactIdentifier
                    sheet.prefersGrabberVisible = true
                    sheet.prefersScrollingExpandsWhenScrolledToEdge = true
                }

                host.present(safari, animated: true)
                self.presentedPageID = page.id
            }

            if host.presentedViewController != nil {
                host.dismiss(animated: false, completion: presentAction)
            } else {
                presentAction()
            }
        }

        func dismissIfNeeded(from host: UIViewController) {
            guard presentedPageID != nil else {
                return
            }

            presentedPageID = nil
            host.dismiss(animated: true)
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            presentedPageID = nil
            page.wrappedValue = nil
        }
    }
}

@MainActor
private final class AssetNewsSafariHostViewController: UIViewController {
    override func loadView() {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        self.view = view
    }
}
