import Foundation

struct FeedbackPreferences: Codable, Equatable, Sendable {
    static let key = AppConfigurationKey(namespace: "feedback", name: "preferences", defaultValue: Self())

    var sounds = true
    var haptics = true
    var keypadSounds = true
    var chartHaptics = true
    var orderSounds = true
    var strength: HapticStrength = .light
}

extension FeedbackPreferences {
    func silences(_ event: FeedbackEvent) -> Bool {
        FeedbackCatalog.pattern(for: event).applying(self).isSilent
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        sounds = try values.decodeIfPresent(Bool.self, forKey: .sounds) ?? sounds
        haptics = try values.decodeIfPresent(Bool.self, forKey: .haptics) ?? haptics
        keypadSounds = try values.decodeIfPresent(Bool.self, forKey: .keypadSounds) ?? keypadSounds
        chartHaptics = try values.decodeIfPresent(Bool.self, forKey: .chartHaptics) ?? chartHaptics
        orderSounds = try values.decodeIfPresent(Bool.self, forKey: .orderSounds) ?? orderSounds
        if let raw = try values.decodeIfPresent(String.self, forKey: .strength),
           let stored = HapticStrength(rawValue: raw) {
            strength = stored
        }
    }
}

enum HapticStrength: String, Codable, CaseIterable, Sendable {
    case light, medium, strong
}

struct HapticImpact: Equatable, Sendable {
    enum Weight: Int, Sendable {
        case light, medium, heavy
    }

    var weight: Weight
    var intensity: CGFloat
    var body: TimeInterval = 0
}

enum FeedbackEvent: CaseIterable, Sendable {
    case selection, copied, favoriteAdded, favoriteRemoved, watchlistSaved, saved, accountChanged
    case authenticated, messageSent, answerCompleted, completed, warning, error, pullRefresh
    case chartStart, chartTick, chartDay, chartSnap
    case keypadTap, keypadDelete, keypadClear, priceStep, review, confirm
    case orderSubmitted, orderPartial, orderFilled, orderCanceled, orderReplaced, orderRejected, orderUnknown
}

enum FeedbackSound: String, CaseIterable, Sendable {
    case tick = "Tick"
    case latch = "Latch"
    case glass = "Glass"
    case knock = "Knock"

    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "wav") }
}

enum FeedbackHaptic: Sendable {
    case selection, micro, scrub, tick, light, firm, success, warning, error

    func sequence(at strength: HapticStrength) -> (pulses: [Self], interval: TimeInterval)? {
        switch (self, strength) {
        case (_, .light): nil
        case (.firm, _): ([.firm], 0)
        case (.success, _): ([.tick, .firm], 0.115)
        case (.warning, _): ([.firm, .tick], 0.14)
        case (.error, _): ([.firm, .tick, .firm], 0.085)
        default: nil
        }
    }

    func impact(at strength: HapticStrength) -> HapticImpact {
        switch (self, strength) {
        case (.micro, .light), (.scrub, .light): .init(weight: .light, intensity: 0.46)
        case (.micro, .medium), (.scrub, .medium): .init(weight: .medium, intensity: 0.66)
        case (.micro, .strong), (.scrub, .strong): .init(weight: .medium, intensity: 0.88)
        case (.tick, .light): .init(weight: .medium, intensity: 0.72)
        case (.tick, .medium): .init(weight: .heavy, intensity: 0.66)
        case (.tick, .strong): .init(weight: .heavy, intensity: 0.86)
        case (.selection, .light): .init(weight: .medium, intensity: 0.80)
        case (.selection, .medium): .init(weight: .heavy, intensity: 0.76)
        case (.selection, .strong): .init(weight: .heavy, intensity: 0.94)
        case (.light, .light): .init(weight: .medium, intensity: 0.90)
        case (.light, .medium): .init(weight: .heavy, intensity: 0.86)
        case (.light, .strong): .init(weight: .heavy, intensity: 1)
        case (_, .light): .init(weight: .heavy, intensity: 1)
        case (_, .medium): .init(weight: .heavy, intensity: 1, body: 0.045)
        case (_, .strong): .init(weight: .heavy, intensity: 1, body: 0.09)
        }
    }
}

struct FeedbackPattern: Equatable, Sendable {
    var haptic: FeedbackHaptic?
    var strength: HapticStrength = .light
    var sound: FeedbackSound?
    var volume: Float
    var group: Group
    var interval: TimeInterval

    enum Group: Sendable {
        case choice, action, chart, keypad, step, order, alert
    }

    init(_ haptic: FeedbackHaptic?, _ sound: FeedbackSound? = nil, _ volume: Float = 0,
         group: Group = .action, interval: TimeInterval = 0.12) {
        self.haptic = haptic
        self.sound = sound
        self.volume = volume
        self.group = group
        self.interval = interval
    }

    var isSilent: Bool { haptic == nil && sound == nil }

    func applying(_ preferences: FeedbackPreferences) -> Self {
        var result = self
        result.strength = preferences.strength
        if !preferences.sounds || (group == .keypad && !preferences.keypadSounds)
            || (group == .order && !preferences.orderSounds) {
            result.sound = nil
        }
        if !preferences.haptics || (group == .chart && !preferences.chartHaptics) {
            result.haptic = nil
        }
        return result
    }
}

enum FeedbackCatalog {
    static func pattern(for event: FeedbackEvent) -> FeedbackPattern {
        switch event {
        case .selection: .init(.selection, group: .choice, interval: 0.06)
        case .pullRefresh: .init(nil, .tick, 0.45)
        case .copied, .favoriteAdded, .messageSent: .init(.light, .tick, 0.58)
        case .favoriteRemoved, .answerCompleted, .review, .confirm: .init(.light)
        case .watchlistSaved: .init(.success, .latch, 0.58)
        case .saved, .authenticated: .init(.success, .glass, 0.65)
        case .accountChanged: .init(.firm, .latch, 0.68)
        case .completed: .init(.success)
        case .warning: .init(.warning, group: .alert, interval: 0.4)
        case .error: .init(.error, group: .alert, interval: 0.4)
        case .chartStart, .chartSnap: .init(.light, group: .chart, interval: 0.05)
        case .chartTick: .init(.scrub, group: .chart, interval: 0.05)
        case .chartDay: .init(.tick, group: .chart, interval: 0.05)
        case .keypadTap: .init(.tick, .tick, 0.15, group: .keypad, interval: 0.035)
        case .keypadDelete: .init(.light, .tick, 0.14, group: .keypad, interval: 0.035)
        case .keypadClear: .init(.firm, .latch, 0.4, group: .keypad, interval: 0.08)
        case .priceStep: .init(.tick, group: .step, interval: 0.05)
        case .orderSubmitted: .init(.firm, .latch, 0.6, group: .order)
        case .orderPartial: .init(.light, group: .order, interval: 1)
        case .orderFilled: .init(.success, .glass, 0.78, group: .order)
        case .orderCanceled, .orderReplaced: .init(.success, .latch, 0.64, group: .order)
        case .orderRejected: .init(.error, .knock, 0.95, group: .order)
        case .orderUnknown: .init(.warning, group: .order)
        }
    }
}
