import SwiftUI
import WidgetKit

enum HotThemeDirection {
    case rising
    case flat
    case falling
}

struct HotThemeWidgetItem: Codable, Identifiable, Hashable, Sendable {
    let slug: String
    let name: String
    let nameZh: String
    let changePercent: Double?
    let advancers: Int
    let decliners: Int
    let unchanged: Int
    let rank: Int?

    var id: String { slug }

    func localizedName(locale: Locale) -> String {
        let isZh = locale.identifier.lowercased().hasPrefix("zh")
        if isZh, !nameZh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nameZh
        }
        return name.isEmpty ? slug : name
    }

    private var roundedChange: Double? {
        guard let changePercent, changePercent.isFinite else { return nil }
        return (changePercent * 100).rounded() / 100
    }

    var formattedChange: String {
        guard let roundedChange else { return "--" }
        if roundedChange == 0 { return "0.00%" }
        return String(format: "%@%.2f%%", roundedChange > 0 ? "+" : "-", abs(roundedChange))
    }

    var direction: HotThemeDirection {
        guard let roundedChange, roundedChange != 0 else { return .flat }
        return roundedChange > 0 ? .rising : .falling
    }

    static let samples: [HotThemeWidgetItem] = [
        HotThemeWidgetItem(slug: "magnificent-7", name: "Magnificent 7", nameZh: "美股七巨头", changePercent: 1.84, advancers: 6, decliners: 1, unchanged: 0, rank: 1),
        HotThemeWidgetItem(slug: "semiconductors", name: "Semiconductors", nameZh: "半导体", changePercent: 2.41, advancers: 14, decliners: 4, unchanged: 0, rank: 2),
        HotThemeWidgetItem(slug: "optical-modules", name: "Optical Modules", nameZh: "光模块", changePercent: -0.72, advancers: 3, decliners: 5, unchanged: 0, rank: 3),
        HotThemeWidgetItem(slug: "cybersecurity", name: "Cybersecurity", nameZh: "网络安全", changePercent: 0.96, advancers: 8, decliners: 4, unchanged: 0, rank: 4)
    ]
}

struct HotThemesSnapshot: Codable, Sendable {
    let items: [HotThemeWidgetItem]
    let fetchedAt: Date
}

struct HotThemesEntry: TimelineEntry {
    let date: Date
    let snapshot: HotThemesSnapshot?

    static var sample: HotThemesEntry {
        HotThemesEntry(date: .now, snapshot: HotThemesSnapshot(items: HotThemeWidgetItem.samples, fetchedAt: .now))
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
    private static let refreshInterval: TimeInterval = 15 * 60
    private static let itemLimit = 4

    func placeholder(in context: Context) -> HotThemesEntry {
        .sample
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (HotThemesEntry) -> Void) {
        if context.isPreview {
            completion(.sample)
            return
        }
        Self.loadSnapshot { completion(HotThemesEntry(date: .now, snapshot: $0)) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<HotThemesEntry>) -> Void) {
        Self.loadSnapshot { snapshot in
            let now = Date.now
            completion(Timeline(
                entries: [HotThemesEntry(date: now, snapshot: snapshot)],
                policy: .after(now.addingTimeInterval(Self.refreshInterval))
            ))
        }
    }

    private static func loadSnapshot(completion: @escaping @Sendable (HotThemesSnapshot?) -> Void) {
        guard let endpoint else {
            completion(HotThemesStore.load())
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
                completion(HotThemesStore.load())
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
    let kind = "HotThemesWidget"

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

private enum HotThemesPalette {
    static let background = dynamic(light: 0xFFFFFF, dark: 0x16181D)
    static let risingMark = dynamic(light: 0x059669, dark: 0x34D399)
    static let fallingMark = dynamic(light: 0xE11D48, dark: 0xFF453A)
    static let risingText = dynamic(light: 0x047857, dark: 0x34D399)
    static let fallingText = dynamic(light: 0xC81E3A, dark: 0xFF6B61)
    static let unchangedMark = Color(.systemGray3)

    static func text(for direction: HotThemeDirection) -> Color {
        switch direction {
        case .rising: risingText
        case .falling: fallingText
        case .flat: Color(.secondaryLabel)
        }
    }

    static func mark(for direction: HotThemeDirection) -> Color {
        switch direction {
        case .rising: risingMark
        case .falling: fallingMark
        case .flat: unchangedMark
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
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
                .foregroundStyle(HotThemesPalette.text(for: item.direction))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 6)
            HotThemeMemberTicks(item: item, lineWidth: 6, pitch: 12)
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
            HotThemeMemberTicks(item: item, lineWidth: 4.5, pitch: 9)
                .frame(height: 18)
            Text(verbatim: item.formattedChange)
                .font(.system(.subheadline, design: .rounded).weight(.medium).monospacedDigit())
                .foregroundStyle(HotThemesPalette.text(for: item.direction))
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
    let item: HotThemeWidgetItem
    let lineWidth: CGFloat
    let pitch: CGFloat

    private static let minimumPitch: CGFloat = 2.4

    private var groups: [(direction: HotThemeDirection, count: Int)] {
        [
            (HotThemeDirection.rising, item.advancers),
            (HotThemeDirection.flat, item.unchanged),
            (HotThemeDirection.falling, item.decliners)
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
                    with: .color(HotThemesPalette.mark(for: group.direction)),
                    style: StrokeStyle(lineWidth: stroke, lineCap: .round)
                )
                x += groupGap
            }
        }
        .accessibilityHidden(true)
    }
}
