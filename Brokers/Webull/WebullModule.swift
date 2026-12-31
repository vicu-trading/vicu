import SwiftUI

struct WebullModule: BrokerModule {
    let provider = BrokerProvider.webull

    let brand = BrokerBrand(imageName: "BrokerWebull", roundsCorners: true)

    let features: Set<BrokerFeature> = [
        .extendedHoursTrading,
        .multiAccountAuthorization,
        .reauthorizationWhileConnected,
        .replacementReadback,
        .guardedPositionClose,
        .idempotentSubmission,
        .requiresCashBuyingPower,
        .optionLimitClose,
        .stockSellIntent,
        .fractionalOrderLimits,
    ]

    let environments: [TradeEnvironment] = [.live, .paper]

    func displayName(locale: Locale) -> String {
        L10n.Broker.name(.webull, locale: locale)
    }

    func disclosureGrant(locale: Locale) -> String {
        L10n.Broker.disclosureGrant(.webull, locale: locale)
    }

    func disclosureDisclaimer(locale: Locale) -> String {
        L10n.Broker.disclosureDisclaimer(.webull, locale: locale)
    }

    @MainActor
    func makeSession(for context: ActiveAccountContext, core: BrokerCoreServices) -> any BrokerSession {
        WebullBrokerSession(context: context)
    }
}

@MainActor
final class WebullBrokerSession: BrokerSession {
    let context: ActiveAccountContext

    init(context: ActiveAccountContext) {
        self.context = context
    }
}
