import SwiftUI

struct AccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(BrokerRuntime.self) private var brokerRuntime
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private var store: AccountStore { app.accountStore }

    var body: some View {
        ZStack {
            if let account = store.account {
                accountList(account)
            } else if store.loadFailed {
                ContentUnavailableView {
                    Label(L10n.AccountDetail.loadFailedTitle, systemImage: "exclamationmark.triangle")
                } actions: {
                    Button(L10n.Common.retry) {
                        Task {
                            async let core: Void = reload()
                            async let slot: Void = brokerRuntime.loadIfNeeded(.accountDetail)
                            _ = await (core, slot)
                        }
                    }
                    .buttonStyle(.bordered)
                    if let connection = app.currentBrokerConnection {
                        connectionLink(connection)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            } else if app.activeAccountContext == nil {
                ContentUnavailableView(
                    LocalizedStringKey("credentials.not_connected"),
                    systemImage: AppIcon.Account.profile,
                    description: Text(L10n.Credentials.notConnectedDescription(locale: locale))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            } else {
                accountList(.placeholder(provider: app.activeAccountContext?.brokerProvider), isPlaceholder: true)
            }
        }
        .globalNotice()
        .navigationTitle(L10n.AccountDetail.title)
        .adaptiveDetailTitle()
        .task(id: app.activeAccountContext?.identityID) {
            async let core: Void = reload()
            async let slot: Void = brokerRuntime.loadIfNeeded(.accountDetail)
            _ = await (core, slot)
        }
    }

    private func connectionLink(_ connection: VicuLinkedIdentity) -> some View {
        NavigationLink("acct.connectionDetail") {
            BrokerConnectionDetailView(snapshot: connection) { dismiss() }
        }
    }

    private func accountList(_ account: BrokerageAccount, isPlaceholder: Bool = false) -> some View {
        AdaptiveFormColumns(content: .detailed) {
            accountOverview(account)
                .redacted(reason: isPlaceholder ? .placeholder : [])
                .disabled(isPlaceholder)
                .accessibilityHidden(isPlaceholder)
        } secondary: {
            accountFunds(account)
                .redacted(reason: isPlaceholder ? .placeholder : [])
                .disabled(isPlaceholder)
                .accessibilityHidden(isPlaceholder)

            if !isPlaceholder {
                BrokerSlotView(.accountDetail)
            }

            if let connection = app.currentBrokerConnection {
                Section {
                    connectionLink(connection)
                        .formEndMarker()
                }
            }
        } refresh: {
            let core = Task { await loadCore() }
            var slotError: Error?
            do {
                try await brokerRuntime.session?.refresh(.accountDetail)
            } catch where error.isRequestCancellation {
            } catch {
                slotError = error
            }
            if let error = await core.value ?? slotError {
                toastCenter.showError(error, locale: locale)
            }
        }
    }

    @ViewBuilder
    private func accountOverview(_ account: BrokerageAccount) -> some View {
        Section {
            AccountHeader(account: account)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }

        AccountSummarySection(account: account)

        if app.isBrokerFeatureEnabled(.accountActivities) {
            Section {
                NavigationLink {
                    AccountActivityView()
                } label: {
                    AppSettingsRow(
                        title: L10n.AccountActivity.title,
                        systemImage: AppIcon.Account.activity,
                        badgeColor: .blue
                    )
                }
                .accessibilityHint(L10n.AccountActivity.entryHint)
            }
        }
    }

    @ViewBuilder
    private func accountFunds(_ account: BrokerageAccount) -> some View {
        Section(L10n.AccountDetail.funds) {
            BrokerValueRow(
                L10n.Account.cash, value: money(account.cash, account),
                systemImage: AccountRowIcon.cash
            )
            BrokerValueRow(
                L10n.Account.buyingPower, value: money(account.buyingPower, account),
                systemImage: AccountRowIcon.buyingPower
            )
            .formPositionMarker("buyingPower")
            BrokerValueRow(
                L10n.Account.longMarketValue, value: money(account.longMarketValue, account),
                systemImage: AccountRowIcon.longMarketValue
            )
            BrokerValueRow(
                L10n.Account.shortMarketValue, value: money(account.shortMarketValue, account),
                systemImage: AccountRowIcon.shortMarketValue
            )
            .formPositionMarker("shortMarketValue")
        }

        if account.hasMargin {
            Section(L10n.AccountDetail.margin) {
                BrokerValueRow(
                    L10n.AccountDetail.initialMargin, value: money(account.initialMargin, account),
                    systemImage: AccountRowIcon.initialMargin
                )
                BrokerValueRow(
                    L10n.AccountDetail.maintenanceMargin, value: money(account.maintenanceMargin, account),
                    systemImage: AccountRowIcon.maintenanceMargin
                )
                .formPositionMarker("maintenanceMargin")
            }
        }
    }

    private func money(_ value: Decimal?, _ account: BrokerageAccount) -> String {
        AppFormatter.money(value, currencyCode: account.currency)
    }

    private func reload() async {
        if let error = await loadCore() {
            toastCenter.showError(error, locale: locale)
        }
    }

    private func loadCore() async -> Error? {
        guard let context = app.activeAccountContext else { return nil }
        return await store.load(context: context, service: app.services.brokerage)
    }
}

private struct AccountHeader: View {
    @Environment(\.locale) private var locale
    let account: BrokerageAccount

    private var subtitle: String? {
        guard let provider = account.provider else { return nil }
        let brokerName = L10n.Broker.name(provider, locale: locale)
        guard provider.environments.count > 1, let environment = account.environment else { return brokerName }
        return "\(brokerName) · \(environment.titleText(locale: locale))"
    }

    var body: some View {
        VStack(spacing: 6) {
            if let provider = account.provider {
                BrokerMark(provider: provider, size: 52)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
            }

            if account.accountNumber.isEmpty {
                Text(verbatim: AppFormatter.placeholder)
                    .font(.title3.weight(.semibold))
            } else {
                AppCopyableIdentifier(
                    value: account.accountNumber,
                    displayValue: account.accountNumber,
                    accessibilityLabel: L10n.AccountDetail.accountNumber,
                    font: .title3.weight(.semibold).monospacedDigit(),
                    foregroundColor: .primary
                )
            }

            if let subtitle {
                Text(subtitle)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

private struct AccountSummarySection: View {
    @Environment(\.marketColors) private var market
    @Environment(\.locale) private var locale
    let account: BrokerageAccount

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.AccountDetail.netAssetsTitle(currency: account.currency, locale: locale))
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                Text(AppFormatter.money(account.netAssets, currencyCode: account.currency))
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)

            BrokerValueRow(
                L10n.AccountDetail.dayProfitLoss,
                value: AccountMoney.signed(account.dayProfitLoss, currency: account.currency),
                tint: market.money(account.dayProfitLoss),
                systemImage: AccountRowIcon.dayProfitLoss
            )
            BrokerValueRow(
                L10n.AccountDetail.unrealizedProfitLoss,
                value: AccountMoney.signed(account.unrealizedProfitLoss, currency: account.currency),
                tint: market.money(account.unrealizedProfitLoss),
                systemImage: AccountRowIcon.unrealizedProfitLoss
            )

            if !account.canTrade {
                Label(L10n.AccountDetail.cannotTrade, systemImage: "exclamationmark.triangle.fill")
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(AppTheme.ColorToken.warning)
            }
        }
    }
}

private enum AccountRowIcon {
    static let cash = "dollarsign.circle"
    static let buyingPower = "creditcard"
    static let longMarketValue = "arrow.up.right.circle"
    static let shortMarketValue = "arrow.down.right.circle"
    static let initialMargin = "building.columns"
    static let maintenanceMargin = "gauge.with.dots.needle.33percent"
    static let dayProfitLoss = "calendar"
    static let unrealizedProfitLoss = "chart.line.uptrend.xyaxis"
}

enum AccountMoney {
    static func signed(_ value: Decimal?, currency: String) -> String {
        guard let value else { return AppFormatter.placeholder }
        let truncated = AppPrecision.truncateMoney(value)
        let magnitude = AppFormatter.money(abs(truncated), currencyCode: currency)
        if truncated > 0 { return "+\(magnitude)" }
        if truncated < 0 { return "\u{2212}\(magnitude)" }
        return magnitude
    }
}

private extension BrokerageAccount {
    static func placeholder(provider: BrokerProvider?) -> BrokerageAccount {
        BrokerageAccount(
        identityID: "",
        provider: provider,
        environment: nil,
        accountNumber: "XXXXXXXXXXXX",
        currency: "USD",
        netAssets: 100_000,
        cash: 10_000,
        buyingPower: 10_000,
        longMarketValue: 10_000,
        shortMarketValue: 0,
        dayProfitLoss: 0,
        unrealizedProfitLoss: 0,
        initialMargin: 0,
        maintenanceMargin: 0,
        canTrade: true
        )
    }
}

#Preview {
    let app = AppModel()
    NavigationStack {
        AccountView()
            .environment(app)
            .environment(app.brokerRuntime)
            .environment(AppToastCenter())
    }
}
