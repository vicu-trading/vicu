import SwiftUI

extension BrokerFeature {
    static let alpacaAccountDetails = BrokerFeature("alpaca.account_details")
}

struct AlpacaModule: BrokerModule {
    let provider = BrokerProvider.alpaca

    let brand = BrokerBrand(imageName: "BrokerAlpaca", roundsCorners: false)

    let features: Set<BrokerFeature> = [
        .intradayPortfolioHistory,
        .watchlistImport,
        .oauthDashboardRetryHint,
        .alpacaAccountDetails,
        .extendedHoursTrading,
        .extendedHoursFractionalShares,
        .dollarSizing,
        .timeInForceReplacement,
        .optionTradingLevels,
        .completeOrderHistory,
    ]

    let environments: [TradeEnvironment] = [.live, .paper]

    func displayName(locale: Locale) -> String {
        L10n.Broker.name(.alpaca, locale: locale)
    }

    func disclosureGrant(locale: Locale) -> String {
        L10n.Broker.disclosureGrant(.alpaca, locale: locale)
    }

    func disclosureDisclaimer(locale: Locale) -> String {
        L10n.Broker.disclosureDisclaimer(.alpaca, locale: locale)
    }

    @MainActor
    func makeSession(for context: ActiveAccountContext, core: BrokerCoreServices) -> any BrokerSession {
        AlpacaBrokerSession(context: context, core: core)
    }
}

@MainActor
final class AlpacaBrokerSession: BrokerSession {
    let context: ActiveAccountContext
    let accountDetails: BrokerSectionStore<AlpacaAccountDetails>

    init(context: ActiveAccountContext, core: BrokerCoreServices) {
        self.context = context
        let trading = core.trading
        let target = VicuAccountTargetDTO(
            provider: context.brokerProvider,
            environment: context.environment,
            identityID: context.identityID
        )
        accountDetails = BrokerSectionStore {
            AlpacaAccountDetails(try await trading.getAccount(target: target))
        }
    }

    func content(for slot: BrokerSlot, isEnabled: (BrokerFeature) -> Bool) -> AnyView? {
        switch slot {
        case .accountDetail:
            isEnabled(.alpacaAccountDetails) ? AnyView(AlpacaAccountSlot(store: accountDetails)) : nil
        }
    }

    func loadIfNeeded(_ slot: BrokerSlot) async {
        switch slot {
        case .accountDetail:
            await accountDetails.loadIfNeeded()
        }
    }

    func refresh(_ slot: BrokerSlot) async throws {
        switch slot {
        case .accountDetail:
            if let error = await accountDetails.load() { throw error }
        }
    }

    func cancel() {
        accountDetails.cancel()
    }
}

private struct AlpacaAccountSlot: View {
    @Environment(\.locale) private var locale
    let store: BrokerSectionStore<AlpacaAccountDetails>

    var body: some View {
        BrokerSectionContent(
            store: store,
            placeholder: .placeholder,
            header: L10n.Broker.name(.alpaca, locale: locale),
            failureTitle: AlpacaStrings.loadFailed(locale)
        ) { details in
            AlpacaAccountSection(details: details)
        }
    }
}
