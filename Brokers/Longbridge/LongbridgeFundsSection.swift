import SwiftUI

struct LongbridgeFundsSection: View {
    @Environment(\.locale) private var locale
    let funds: LongbridgeFunds

    private enum Icon {
        static let riskLevel = "gauge.with.dots.needle.67percent"
        static let marginCall = "bell"
        static let financingLimit = "banknote"
        static let available = "checkmark.circle"
        static let frozen = "lock"
        static let settling = "hourglass"
        static let withdrawable = "arrow.down.circle"
    }

    var body: some View {
        Section(L10n.Broker.name(.longbridge, locale: locale)) {
            BrokerValueRow(
                title: LongbridgeStrings.riskLevel(locale),
                value: riskText,
                tint: riskTint,
                systemImage: Icon.riskLevel
            )
            .formPositionMarker("riskLevel")
            BrokerValueRow(
                title: LongbridgeStrings.marginCall(locale),
                value: money(funds.marginCall, funds.currency),
                tint: (funds.marginCall ?? 0) > 0 ? AppTheme.ColorToken.negative : .secondary,
                systemImage: Icon.marginCall
            )
            if let limit = funds.financingLimit, limit > 0 {
                financingRow(limit: limit)
            }
        }

        ForEach(funds.cashBalances) { balance in
            Section(LongbridgeStrings.cashSection(currency: balance.currency, locale)) {
                BrokerValueRow(
                    title: LongbridgeStrings.available(locale), value: money(balance.available, balance.currency),
                    systemImage: Icon.available
                )
                BrokerValueRow(
                    title: LongbridgeStrings.frozen(locale), value: money(balance.frozen, balance.currency),
                    systemImage: Icon.frozen
                )
                .formPositionMarker("frozen-\(balance.currency)")
                BrokerValueRow(
                    title: LongbridgeStrings.settling(locale), value: money(balance.settling, balance.currency),
                    systemImage: Icon.settling
                )
                BrokerValueRow(
                    title: LongbridgeStrings.withdrawable(locale), value: money(balance.withdrawable, balance.currency),
                    systemImage: Icon.withdrawable
                )
                .formPositionMarker("withdrawable-\(balance.currency)")
            }
        }
    }

    private func financingRow(limit: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BrokerValueRow(
                title: LongbridgeStrings.financingLimit(locale), value: money(limit, funds.currency),
                systemImage: Icon.financingLimit
            )
            if let used = funds.financingUsed, let remaining = funds.financingRemaining {
                ProgressView(value: NSDecimalNumber(decimal: min(used, limit)).doubleValue,
                             total: NSDecimalNumber(decimal: limit).doubleValue)
                    .tint(.primary)
                    .accessibilityHidden(true)
                HStack {
                    Text(LongbridgeStrings.financingUsed(money(used, funds.currency), locale))
                    Spacer(minLength: 12)
                    Text(LongbridgeStrings.financingRemaining(money(remaining, funds.currency), locale))
                }
                .font(AppTypography.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var riskText: String {
        switch funds.riskLevel {
        case .safe: LongbridgeStrings.riskSafe(locale)
        case .medium: LongbridgeStrings.riskMedium(locale)
        case .warning: LongbridgeStrings.riskWarning(locale)
        case .danger: LongbridgeStrings.riskDanger(locale)
        case nil: AppFormatter.placeholder
        }
    }

    private var riskTint: Color {
        switch funds.riskLevel {
        case .safe, nil: .secondary
        case .medium: AppTheme.ColorToken.warning
        case .warning, .danger: AppTheme.ColorToken.negative
        }
    }

    private func money(_ value: Decimal?, _ currency: String) -> String {
        AppFormatter.money(value, currencyCode: currency)
    }
}

enum LongbridgeStrings {
    static func riskLevel(_ locale: Locale) -> String { L10n.string("longbridge.risk_level", locale: locale) }
    static func riskSafe(_ locale: Locale) -> String { L10n.string("longbridge.risk.safe", locale: locale) }
    static func riskMedium(_ locale: Locale) -> String { L10n.string("longbridge.risk.medium", locale: locale) }
    static func riskWarning(_ locale: Locale) -> String { L10n.string("longbridge.risk.warning", locale: locale) }
    static func riskDanger(_ locale: Locale) -> String { L10n.string("longbridge.risk.danger", locale: locale) }
    static func marginCall(_ locale: Locale) -> String { L10n.string("longbridge.margin_call", locale: locale) }
    static func financingLimit(_ locale: Locale) -> String { L10n.string("longbridge.financing_limit", locale: locale) }
    static func financingUsed(_ amount: String, _ locale: Locale) -> String {
        L10n.format("longbridge.financing_used_format", locale: locale, amount)
    }
    static func financingRemaining(_ amount: String, _ locale: Locale) -> String {
        L10n.format("longbridge.financing_remaining_format", locale: locale, amount)
    }
    static func cashSection(currency: String, _ locale: Locale) -> String {
        L10n.format("longbridge.cash_currency_format", locale: locale, L10n.Broker.name(.longbridge, locale: locale), currency)
    }
    static func available(_ locale: Locale) -> String { L10n.string("longbridge.cash.available", locale: locale) }
    static func frozen(_ locale: Locale) -> String { L10n.string("longbridge.cash.frozen", locale: locale) }
    static func settling(_ locale: Locale) -> String { L10n.string("longbridge.cash.settling", locale: locale) }
    static func withdrawable(_ locale: Locale) -> String { L10n.string("longbridge.cash.withdrawable", locale: locale) }
    static func loadFailed(_ locale: Locale) -> String { L10n.string("longbridge.load_failed", locale: locale) }
}
