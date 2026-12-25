import SwiftUI

enum MarketDirection: String, Codable, Sendable {
    case rising
    case flat
    case falling

    init<T: SignedNumeric & Comparable>(_ value: T) {
        self = value > 0 ? .rising : value < 0 ? .falling : .flat
    }

    var symbolName: String {
        switch self {
        case .rising: "arrow.up.right"
        case .flat: "arrow.right"
        case .falling: "arrow.down.right"
        }
    }
}

enum MarketColorMode: String, Codable, CaseIterable, Sendable {
    case greenUp
    case redUp

    static let storageKey = "settings.marketColorMode"
    static let widgetKind = "HotThemesWidget"
    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: "group.com.starriv.vicu")
    }

    static func shared(in defaults: UserDefaults?) -> Self {
        defaults?.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? .greenUp
    }

    func share(in defaults: UserDefaults?) -> Bool {
        guard let defaults, Self.shared(in: defaults) != self else { return false }
        defaults.set(rawValue, forKey: Self.storageKey)
        return true
    }

    func rising<T>(green: T, red: T) -> T {
        self == .greenUp ? green : red
    }

    func falling<T>(green: T, red: T) -> T {
        self == .greenUp ? red : green
    }

    var up: Color { rising(green: .green, red: .red) }
    var down: Color { falling(green: .green, red: .red) }

    func color(for direction: MarketDirection, neutral: Color = .secondary) -> Color {
        switch direction {
        case .rising: up
        case .flat: neutral
        case .falling: down
        }
    }
}

extension EnvironmentValues {
    @Entry var marketColors: MarketColorMode = .greenUp
}
