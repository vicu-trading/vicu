import SwiftUI
import WidgetKit

struct HotThemesEntry: TimelineEntry {
    let date: Date
    let snapshot: HotThemesSnapshot?
    let market: MarketColorMode

    static func current(snapshot: HotThemesSnapshot?, at date: Date = .now) -> HotThemesEntry {
        HotThemesEntry(date: date, snapshot: snapshot, market: .shared(in: MarketColorMode.sharedDefaults))
    }

    static var sample: HotThemesEntry {
        current(snapshot: HotThemesSnapshot(items: HotThemeWidgetItem.samples, fetchedAt: .now))
    }
}

private enum HotThemesStore {
    private static let key = "hot_themes.snapshot"

    static func load() -> HotThemesSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HotThemesSnapshot.self, from: data)
    }

    static func save(_ snapshot: HotThemesSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

struct HotThemesProvider: TimelineProvider {
    private static let endpoint = URL(string: "https://api.vicu.trading/vicu.app.v1.ThemeService/ListThemes")
    private static let itemLimit = 4

    func placeholder(in context: Context) -> HotThemesEntry {
        .sample
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (HotThemesEntry) -> Void) {
        if context.isPreview {
            completion(.sample)
            return
        }
        Self.loadSnapshot { completion(.current(snapshot: $0)) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<HotThemesEntry>) -> Void) {
        Self.loadSnapshot { snapshot in
            let now = Date.now
            let nextRefresh = snapshot.flatMap { $0.isFresh(at: now) ? $0.nextRefresh : nil }
                ?? now.addingTimeInterval(HotThemesSnapshot.refreshInterval)
            completion(Timeline(
                entries: [.current(snapshot: snapshot, at: now)],
                policy: .after(nextRefresh)
            ))
        }
    }

    private static func loadSnapshot(completion: @escaping @Sendable (HotThemesSnapshot?) -> Void) {
        let cached = HotThemesStore.load()
        if let cached, cached.isFresh(at: .now) {
            completion(cached)
            return
        }
        guard let endpoint else {
            completion(cached)
            return
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        request.timeoutInterval = 10

        URLSession.shared.dataTask(with: request) { data, response, _ in
            guard let data,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let items = items(from: data),
                  !items.isEmpty else {
                completion(cached)
                return
            }
            let snapshot = HotThemesSnapshot(items: items, fetchedAt: .now)
            HotThemesStore.save(snapshot)
            completion(snapshot)
        }.resume()
    }

    private static func items(from data: Data) -> [HotThemeWidgetItem]? {
        guard let response = try? JSONDecoder().decode(WidgetListThemesResponse.self, from: data) else {
            return nil
        }
        let ranked = (response.themes ?? []).enumerated().sorted { lhs, rhs in
            let lhsRank = lhs.element.heat?.rank ?? .max
            let rhsRank = rhs.element.heat?.rank ?? .max
            return lhsRank == rhsRank ? lhs.offset < rhs.offset : lhsRank < rhsRank
        }
        return ranked.prefix(itemLimit).map { _, theme in
            HotThemeWidgetItem(
                slug: theme.slug,
                name: theme.name ?? "",
                nameZh: theme.nameZh ?? "",
                changePercent: theme.quote.map { $0.changePercent ?? 0 },
                advancers: theme.quote?.advancers ?? 0,
                decliners: theme.quote?.decliners ?? 0,
                unchanged: theme.quote?.unchanged ?? 0,
                rank: theme.heat?.rank
            )
        }
    }
}

private struct WidgetListThemesResponse: Decodable {
    let themes: [WidgetTheme]?
}

private struct WidgetTheme: Decodable {
    let slug: String
    let name: String?
    let nameZh: String?
    let quote: WidgetThemeQuote?
    let heat: WidgetThemeHeat?
}

private struct WidgetThemeQuote: Decodable {
    let changePercent: Double?
    let advancers: Int?
    let decliners: Int?
    let unchanged: Int?
}

private struct WidgetThemeHeat: Decodable {
    let rank: Int?
}

struct HotThemesWidget: Widget {
    let kind = MarketColorMode.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HotThemesProvider()) { entry in
            HotThemesWidgetView(entry: entry)
                .containerBackground(HotThemesPalette.background, for: .widget)
        }
        .configurationDisplayName("widget.hot_themes.title")
        .description("widget.hot_themes.description")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct HotThemesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.locale) private var locale
    let entry: HotThemesEntry

    private var items: [HotThemeWidgetItem] {
        entry.snapshot?.items ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if let leader = items.first {
                if family == .systemSmall {
                    leaderPanel(leader)
                } else {
                    ranking
                }
            } else {
                Text("widget.hot_themes.unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .widgetURL(family == .systemSmall ? items.first.flatMap { VicuDeepLink.theme(slug: $0.slug) } : nil)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("widget.hot_themes.title")
                .lineLimit(1)
            Spacer(minLength: 4)
            if let fetchedAt = entry.snapshot?.fetchedAt {
                Text(updatedText(fetchedAt))
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .font(.system(.caption2, design: .rounded))
        .foregroundStyle(.secondary)
    }

    private func updatedText(_ date: Date) -> String {
        let style: Date.FormatStyle = Calendar.current.isDate(date, inSameDayAs: entry.date)
            ? .dateTime.hour().minute()
            : .dateTime.month(.abbreviated).day()
        return date.formatted(style.locale(locale))
    }

    private func leaderPanel(_ item: HotThemeWidgetItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 4)
            Text(verbatim: item.localizedName(locale: locale))
                .font(.system(.subheadline, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(verbatim: item.formattedChange)
                .font(.system(size: 28, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(HotThemesPalette.text(for: item.direction, market: entry.market))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 6)
            HotThemeMemberTicks(market: entry.market, item: item, lineWidth: 6, pitch: 12)
                .frame(height: 34)
        }
        .accessibilityElement(children: .combine)
    }

    private var ranking: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if let url = VicuDeepLink.theme(slug: item.slug) {
                    Link(destination: url) { row(item) }
                } else {
                    row(item)
                }
            }
        }
        .padding(.top, 6)
    }

    private func row(_ item: HotThemeWidgetItem) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: item.localizedName(locale: locale))
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(Color(.label))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: 100, alignment: .leading)
            HotThemeMemberTicks(market: entry.market, item: item, lineWidth: 4.5, pitch: 9)
                .frame(height: 18)
            Text(verbatim: item.formattedChange)
                .font(.system(.subheadline, design: .rounded).weight(.medium).monospacedDigit())
                .foregroundStyle(HotThemesPalette.text(for: item.direction, market: entry.market))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 66, alignment: .trailing)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct HotThemeMemberTicks: View {
    let market: MarketColorMode
    let item: HotThemeWidgetItem
    let lineWidth: CGFloat
    let pitch: CGFloat

    private static let minimumPitch: CGFloat = 2.4

    private var groups: [(direction: MarketDirection, count: Int)] {
        [
            (MarketDirection.rising, item.advancers),
            (MarketDirection.flat, item.unchanged),
            (MarketDirection.falling, item.decliners)
        ].filter { $0.1 > 0 }
    }

    var body: some View {
        Canvas { context, size in
            let groups = groups
            let total = groups.reduce(0) { $0 + $1.count }
            guard total > 0 else { return }

            let lean = size.height * 0.28
            let groupGap = lineWidth
            let available = size.width - lean - lineWidth - groupGap * CGFloat(groups.count - 1)
            guard available > 0 else { return }

            let capacity = Int(available / Self.minimumPitch) + 1
            let ratio = min(1, Double(capacity - groups.count) / Double(total))
            let counts = groups.map { max(1, Int((Double($0.count) * ratio).rounded(.down))) }
            let drawn = counts.reduce(0, +)
            let step = min(pitch, available / CGFloat(max(drawn - 1, 1)))
            let stroke = min(lineWidth, step * 0.6)

            var x = lineWidth / 2
            for (group, count) in zip(groups, counts) {
                var path = Path()
                for _ in 0..<count {
                    let top: CGFloat
                    let bottom: CGFloat
                    switch group.direction {
                    case .rising: (top, bottom) = (x + lean, x)
                    case .falling: (top, bottom) = (x, x + lean)
                    case .flat: (top, bottom) = (x + lean / 2, x + lean / 2)
                    }
                    path.move(to: CGPoint(x: bottom, y: size.height - stroke / 2))
                    path.addLine(to: CGPoint(x: top, y: stroke / 2))
                    x += step
                }
                context.stroke(
                    path,
                    with: .color(HotThemesPalette.mark(for: group.direction, market: market)),
                    style: StrokeStyle(lineWidth: stroke, lineCap: .round)
                )
                x += groupGap
            }
        }
        .accessibilityHidden(true)
    }
}
