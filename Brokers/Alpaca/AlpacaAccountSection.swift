import SwiftUI

struct AlpacaAccountDetails: Sendable, Equatable {
    let accountID: String
    let status: String?
    let daytradeCount: Int?
    let patternDayTrader: Bool?
    let optionsTradingLevel: Int?
    let regtBuyingPower: Decimal?
    let daytradingBuyingPower: Decimal?
    let cryptoStatus: String?
    let createdAt: Date?
    let currency: String

    static let placeholder = AlpacaAccountDetails(
        accountID: "XXXXXXXX-XXXX",
        status: "ACTIVE",
        daytradeCount: 0,
        patternDayTrader: false,
        optionsTradingLevel: 0,
        regtBuyingPower: 10_000,
        daytradingBuyingPower: 10_000,
        cryptoStatus: "ACTIVE",
        createdAt: Date(timeIntervalSince1970: 0),
        currency: "USD"
    )
}

extension AlpacaAccountDetails {
    init(_ account: AlpacaAccount) {
        accountID = account.id
        status = account.status
        daytradeCount = account.daytradeCount
        patternDayTrader = account.patternDayTrader
        optionsTradingLevel = account.optionsTradingLevel
        regtBuyingPower = NumberParser.decimal(from: account.regtBuyingPower)
        daytradingBuyingPower = NumberParser.decimal(from: account.daytradingBuyingPower)
        cryptoStatus = account.cryptoStatus
        createdAt = AlpacaDateParser.date(account.createdAt)
        let normalizedCurrency = account.currency?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        currency = (normalizedCurrency?.isEmpty == false ? normalizedCurrency : nil) ?? "USD"
    }

}

struct AlpacaAccountSection: View {
    @Environment(\.locale) private var locale
    let details: AlpacaAccountDetails

    private enum Icon {
        static let status = "checkmark.seal"
        static let daytradeCount = "arrow.left.arrow.right"
        static let patternDayTrader = "flag"
        static let optionsLevel = "slider.horizontal.3"
        static let regtBuyingPower = "creditcard"
        static let daytradingBuyingPower = "bolt"
        static let crypto = "bitcoinsign"
        static let accountID = "number"
        static let createdAt = "calendar"
    }

    var body: some View {
        Section(L10n.Broker.name(.alpaca, locale: locale)) {
            BrokerValueRow(
                title: AlpacaStrings.status(locale),
                value: Self.statusText(details.status, activeText: AlpacaStrings.statusActive(locale)),
                tint: Self.statusTint(details.status),
                systemImage: Icon.status
            )
            BrokerValueRow(
                title: AlpacaStrings.daytradeCount(locale), value: Self.integer(details.daytradeCount),
                systemImage: Icon.daytradeCount
            )
            .formPositionMarker("daytradeCount")
            BrokerValueRow(
                title: AlpacaStrings.patternDayTrader(locale),
                value: Self.yesNo(details.patternDayTrader, locale: locale),
                tint: details.patternDayTrader == true ? AppTheme.ColorToken.warning : .secondary,
                systemImage: Icon.patternDayTrader
            )
            BrokerValueRow(
                title: AlpacaStrings.optionsLevel(locale), value: Self.integer(details.optionsTradingLevel),
                systemImage: Icon.optionsLevel
            )
            BrokerValueRow(
                title: AlpacaStrings.regtBuyingPower(locale),
                value: AppFormatter.money(details.regtBuyingPower, currencyCode: details.currency),
                systemImage: Icon.regtBuyingPower
            )
            .formPositionMarker("regtBuyingPower")
            BrokerValueRow(
                title: AlpacaStrings.daytradingBuyingPower(locale),
                value: AppFormatter.money(details.daytradingBuyingPower, currencyCode: details.currency),
                systemImage: Icon.daytradingBuyingPower
            )
            BrokerValueRow(
                title: AlpacaStrings.crypto(locale),
                value: Self.statusText(details.cryptoStatus, activeText: AlpacaStrings.cryptoActive(locale)),
                systemImage: Icon.crypto
            )
            .formPositionMarker("crypto")
            accountIDRow
            BrokerValueRow(
                title: AlpacaStrings.createdAt(locale),
                value: details.createdAt?.formatted(.dateTime.year().month().day().locale(locale)) ?? AppFormatter.placeholder,
                systemImage: Icon.createdAt
            )
        }
    }

    private var accountIDRow: some View {
        LabeledContent {
            if details.accountID.isEmpty {
                Text(verbatim: AppFormatter.placeholder)
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(.secondary)
            } else {
                AppCopyableIdentifier(
                    value: details.accountID,
                    displayValue: Self.shortID(details.accountID),
                    accessibilityLabel: LocalizedStringKey("alpaca_account.account_id")
                )
            }
        } label: {
            Label {
                Text(AlpacaStrings.accountID(locale))
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            } icon: {
                Image(systemName: Icon.accountID)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    static func shortID(_ id: String) -> String {
        guard id.count > 16 else { return id }
        return "\(id.prefix(8))…\(id.suffix(6))"
    }

    static func statusText(_ status: String?, activeText: String) -> String {
        guard let status = status?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty else {
            return AppFormatter.placeholder
        }
        return status.uppercased() == "ACTIVE" ? activeText : status
    }

    static func statusTint(_ status: String?) -> Color {
        guard let status = status?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty,
              status.uppercased() != "ACTIVE" else {
            return .secondary
        }
        return AppTheme.ColorToken.warning
    }

    static func integer(_ value: Int?) -> String {
        value.map { $0.formatted() } ?? AppFormatter.placeholder
    }

    static func yesNo(_ value: Bool?, locale: Locale) -> String {
        guard let value else { return AppFormatter.placeholder }
        return value ? AlpacaStrings.yes(locale) : AlpacaStrings.no(locale)
    }
}

enum AlpacaStrings {
    static func status(_ locale: Locale) -> String { L10n.string("alpaca_account.status", locale: locale) }
    static func statusActive(_ locale: Locale) -> String { L10n.string("alpaca_account.status_active", locale: locale) }
    static func daytradeCount(_ locale: Locale) -> String { L10n.string("alpaca_account.daytrade_count", locale: locale) }
    static func patternDayTrader(_ locale: Locale) -> String { L10n.string("alpaca_account.pattern_day_trader", locale: locale) }
    static func optionsLevel(_ locale: Locale) -> String { L10n.string("alpaca_account.options_level", locale: locale) }
    static func regtBuyingPower(_ locale: Locale) -> String { L10n.string("alpaca_account.regt_buying_power", locale: locale) }
    static func daytradingBuyingPower(_ locale: Locale) -> String { L10n.string("alpaca_account.daytrading_buying_power", locale: locale) }
    static func crypto(_ locale: Locale) -> String { L10n.string("alpaca_account.crypto", locale: locale) }
    static func cryptoActive(_ locale: Locale) -> String { L10n.string("alpaca_account.crypto_active", locale: locale) }
    static func accountID(_ locale: Locale) -> String { L10n.string("alpaca_account.account_id", locale: locale) }
    static func createdAt(_ locale: Locale) -> String { L10n.string("alpaca_account.created_at", locale: locale) }
    static func yes(_ locale: Locale) -> String { L10n.string("alpaca_account.yes", locale: locale) }
    static func no(_ locale: Locale) -> String { L10n.string("alpaca_account.no", locale: locale) }
    static func loadFailed(_ locale: Locale) -> String { L10n.string("alpaca_account.load_failed", locale: locale) }
}
