import Foundation

enum TechnicalPatternText {
    static func title(_ kind: TechnicalPatternKind, locale: Locale) -> String {
        L10n.Technicals.text("pattern.\(kind.rawValue)", locale: locale)
    }

    static func stage(_ pattern: TechnicalPattern, locale: Locale) -> String {
        let key = switch pattern.stage {
        case .forming where pattern.kind.isChannel: "stage.active"
        case .forming where pattern.kind == .bollingerSqueeze: "stage.squeezing"
        case .forming: "stage.forming"
        case .brokeUp: "stage.broke_up"
        case .brokeDown: "stage.broke_down"
        case .crossed: "stage.crossed"
        }
        return L10n.Technicals.text(key, locale: locale)
    }

    static func level(_ kind: TechnicalPatternLevel.Kind, of pattern: TechnicalPattern, locale: Locale) -> String {
        let key = switch (kind, pattern.kind) {
        case (.resistance, .doubleBottom), (.resistance, .inverseHeadShoulders),
             (.support, .doubleTop), (.support, .headShoulders): "level.neckline"
        case (.resistance, .bollingerSqueeze): "level.upper_band"
        case (.support, .bollingerSqueeze): "level.lower_band"
        default: "level.\(kind.rawValue)"
        }
        return L10n.Technicals.text(key, locale: locale)
    }

    static func price(_ value: Double) -> String {
        AppFormatter.price(value, category: .stock)
    }

    static func date(_ date: Date, locale: Locale) -> String {
        SignalStyle.date(SignalDateParser.day(of: date), locale: locale)
    }

    static func shortDate(_ date: Date, locale: Locale) -> String {
        SignalStyle.shortDate(SignalDateParser.day(of: date), locale: locale)
    }

    static func dateRange(_ figure: TechnicalPatternFigure, locale: Locale) -> String {
        guard let startDate = figure.startDate, let endDate = figure.endDate else { return "" }
        return SignalStyle.dateRange(
            from: SignalDateParser.day(of: startDate),
            to: SignalDateParser.day(of: endDate),
            locale: locale
        )
    }
}
