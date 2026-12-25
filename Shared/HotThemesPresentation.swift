import SwiftUI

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

    var direction: MarketDirection {
        MarketDirection(roundedChange ?? 0)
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

    static let refreshInterval: TimeInterval = 15 * 60

    var nextRefresh: Date {
        fetchedAt.addingTimeInterval(Self.refreshInterval)
    }

    func isFresh(at date: Date) -> Bool {
        fetchedAt <= date && date < nextRefresh
    }
}

enum HotThemesPalette {
    static let background = dynamic(light: 0xFFFFFF, dark: 0x16181D)
    static let greenMark = dynamic(light: 0x059669, dark: 0x34D399)
    static let redMark = dynamic(light: 0xE11D48, dark: 0xFF453A)
    static let greenText = dynamic(light: 0x047857, dark: 0x34D399)
    static let redText = dynamic(light: 0xC81E3A, dark: 0xFF6B61)
    static let unchangedMark = Color(.systemGray3)

    static func text(for direction: MarketDirection, market: MarketColorMode) -> Color {
        switch direction {
        case .rising: market.rising(green: greenText, red: redText)
        case .falling: market.falling(green: greenText, red: redText)
        case .flat: Color(.secondaryLabel)
        }
    }

    static func mark(for direction: MarketDirection, market: MarketColorMode) -> Color {
        switch direction {
        case .rising: market.rising(green: greenMark, red: redMark)
        case .falling: market.falling(green: greenMark, red: redMark)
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
