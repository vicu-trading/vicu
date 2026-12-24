import Foundation
import SwiftUI

enum AssetOptionTypeFilter: String, CaseIterable, Identifiable {
    case all
    case calls
    case puts

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .all:
            L10n.AssetDetail.optionsFilterAll
        case .calls:
            L10n.AssetDetail.optionsFilterCalls
        case .puts:
            L10n.AssetDetail.optionsFilterPuts
        }
    }

    var contractType: AlpacaOptionContractType? {
        switch self {
        case .all:
            nil
        case .calls:
            .call
        case .puts:
            .put
        }
    }
}

enum AssetOptionExpirationFilter: Hashable, Identifiable {
    case all
    case exact(AssetOptionExpiration)

    var id: String {
        switch self {
        case .all:
            "all"
        case .exact(let expiration):
            expiration.id
        }
    }

    var title: Text {
        switch self {
        case .all:
            Text(L10n.AssetDetail.optionsFilterAll)
        case .exact(let expiration):
            Text(verbatim: expiration.title)
        }
    }

    var apiValue: String? {
        switch self {
        case .all:
            nil
        case .exact(let expiration):
            expiration.id
        }
    }
}

struct AssetOptionExpiration: Hashable, Identifiable {
    let id: String
    let year: Int
    let month: Int
    let day: Int
    let title: String
    let sortKey: Int

    init?(apiDate: String) {
        let parts = apiDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else {
            return nil
        }

        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    init(year: Int, month: Int, day: Int) {
        id = String(format: "%04d-%02d-%02d", year, month, day)
        self.year = year
        self.month = month
        self.day = day
        title = "\(month)/\(day)"
        sortKey = year * 10_000 + month * 100 + day
    }

    func dateText(locale: Locale) -> String {
        OptionValueText.expiration(year: year, month: month, day: day, locale: locale)
    }
}

struct AssetOptionExpirationGroup: Identifiable {
    let year: Int
    let expirations: [AssetOptionExpiration]

    var id: Int { year }
    var title: String { String(year) }
}

struct AssetOptionsLoadMoreTrigger: Equatable {
    let filter: AssetOptionTypeFilter
    let expiration: AssetOptionExpirationFilter
    let pageToken: String?
    let count: Int
}

struct OptionContractDescriptor: Equatable, Hashable, Sendable {
    let symbol: String
    let underlyingSymbol: String
    let expiration: AssetOptionExpiration?
    let expirationSortKey: Int
    let type: AlpacaOptionContractType?
    let strike: Double?
    let strikeText: String

    init(symbol: String) {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.symbol = normalized

        guard normalized.count >= 15 else {
            underlyingSymbol = normalized
            expiration = nil
            expirationSortKey = Int.max
            type = nil
            strike = nil
            strikeText = AppFormatter.placeholder
            return
        }

        let suffix = normalized.suffix(15)
        let root = normalized.dropLast(15)
        let dateText = suffix.prefix(6)
        let typeText = suffix.dropFirst(6).prefix(1)
        let strikeText = suffix.suffix(8)
        let yearText = dateText.prefix(2)
        let monthText = dateText.dropFirst(2).prefix(2)
        let dayText = dateText.suffix(2)
        let year = Int(String(yearText)).map { 2000 + $0 }
        let month = Int(String(monthText))
        let day = Int(String(dayText))

        underlyingSymbol = root.isEmpty ? normalized : String(root)

        if let year, let month, let day {
            let expiration = AssetOptionExpiration(year: year, month: month, day: day)
            self.expiration = expiration
            expirationSortKey = expiration.sortKey
        } else {
            expiration = nil
            expirationSortKey = Int.max
        }

        switch typeText {
        case "C":
            type = .call
        case "P":
            type = .put
        default:
            type = nil
        }

        if let rawStrike = Double(String(strikeText)) {
            strike = rawStrike / 1000
            self.strikeText = OptionValueText.strike(rawStrike / 1000)
        } else {
            strike = nil
            self.strikeText = AppFormatter.placeholder
        }
    }

    var isPut: Bool {
        type == .put
    }

    func typeText(locale: Locale) -> String {
        L10n.AssetDetail.optionType(type, locale: locale)
    }

    func expirationText(locale: Locale) -> String {
        expiration?.dateText(locale: locale) ?? AppFormatter.placeholder
    }

    var expirationDate: Date? {
        guard let expiration else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return calendar.date(from: DateComponents(year: expiration.year, month: expiration.month, day: expiration.day))
    }

    func daysToExpirationText(locale: Locale) -> String {
        guard let expirationDate else {
            return AppFormatter.placeholder
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let todayStart = calendar.startOfDay(for: Date())
        let expirationStart = calendar.startOfDay(for: expirationDate)
        guard let days = calendar.dateComponents([.day], from: todayStart, to: expirationStart).day else {
            return AppFormatter.placeholder
        }

        return L10n.format("option_strategy.days_format", locale: locale, max(days, 0))
    }
}

struct AssetOptionRowModel: Equatable, Identifiable {
    let id: String
    let snapshot: AlpacaOptionSnapshot
    let contractSymbol: String
    let contract: OptionContractDescriptor
    let typeTint: Color
    let bidText: String
    let askText: String
    let midText: String
    let lastText: String
    let ivText: String
    let deltaText: String
    let thetaText: String
    let volumeText: String
    let updatedAt: Date?
    let expirationSortKey: Int
    let strikeSortKey: Double
    let typeSortKey: Int

    init(snapshot: AlpacaOptionSnapshot) {
        let contract = OptionContractDescriptor(symbol: snapshot.contractSymbol)
        let quote = snapshot.latestQuote
        let trade = snapshot.latestTrade
        let greeks = snapshot.greeks

        id = snapshot.contractSymbol
        self.snapshot = snapshot
        contractSymbol = snapshot.contractSymbol
        self.contract = contract
        typeTint = contract.type == .put ? AppTheme.ColorToken.negative : AppTheme.ColorToken.positive
        bidText = OptionValueText.money(quote?.bidPrice)
        askText = OptionValueText.money(quote?.askPrice)
        midText = OptionValueText.money(quote?.midpoint)
        lastText = OptionValueText.money(trade?.price)
        ivText = OptionValueText.percent(snapshot.impliedVolatility)
        deltaText = OptionValueText.decimal(greeks?.delta)
        thetaText = OptionValueText.decimal(greeks?.theta)
        volumeText = OptionValueText.size(trade?.size)
        updatedAt = AlpacaDateParser.date(quote?.timestamp) ?? AlpacaDateParser.date(trade?.timestamp)
        expirationSortKey = contract.expirationSortKey
        strikeSortKey = contract.strike ?? .greatestFiniteMagnitude
        typeSortKey = contract.type == .put ? 1 : 0
    }

    var expiration: AssetOptionExpiration? {
        contract.expiration
    }

    func summaryText(locale: Locale) -> String {
        let parts = [contract.expirationText(locale: locale), contract.strikeText]
            .filter { !$0.isEmpty && $0 != AppFormatter.placeholder }
        return parts.isEmpty ? AppFormatter.placeholder : parts.joined(separator: "  ")
    }

    static func == (lhs: AssetOptionRowModel, rhs: AssetOptionRowModel) -> Bool {
        lhs.id == rhs.id
            && lhs.contractSymbol == rhs.contractSymbol
            && lhs.contract == rhs.contract
            && lhs.bidText == rhs.bidText
            && lhs.askText == rhs.askText
            && lhs.midText == rhs.midText
            && lhs.lastText == rhs.lastText
            && lhs.ivText == rhs.ivText
            && lhs.deltaText == rhs.deltaText
            && lhs.thetaText == rhs.thetaText
            && lhs.volumeText == rhs.volumeText
            && lhs.updatedAt == rhs.updatedAt
            && lhs.expirationSortKey == rhs.expirationSortKey
            && lhs.strikeSortKey == rhs.strikeSortKey
            && lhs.typeSortKey == rhs.typeSortKey
    }
}

enum OptionValueText {
    static func money(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else {
            return AppFormatter.placeholder
        }

        return AppFormatter.price(value, category: .option)
    }

    static func strike(_ value: Double?) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return AppFormatter.placeholder
        }

        let isWhole = AppPrecision.truncate(decimal, scale: 0) == decimal
        return AppFormatter.money(decimal, fractionLength: isWhole ? 0 : 2)
    }

    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else {
            return AppFormatter.placeholder
        }

        return AppFormatter.percent(value)
    }

    static func decimal(_ value: Double?) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return AppFormatter.placeholder
        }

        return AppPrecision.plainDecimalString(decimal, scale: 4)
    }

    static func size(_ value: Double?) -> String {
        guard let value, value.isFinite, value > 0 else {
            return AppFormatter.placeholder
        }

        return value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }

    static func time(_ date: Date?, locale: Locale = AppLocale.current) -> String {
        guard let date else {
            return AppFormatter.placeholder
        }

        if abs(date.timeIntervalSinceNow) < 24 * 60 * 60 {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
        }

        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }

    static func expiration(year: Int, month: Int, day: Int, locale: Locale = AppLocale.current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return AppFormatter.placeholder
        }

        var style = Date.FormatStyle.dateTime.year().month(.abbreviated).day().locale(locale)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}
