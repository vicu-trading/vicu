import SwiftUI

extension BrokerFeature {
    static let longbridgeFunds = BrokerFeature("longbridge.funds")
}

struct LongbridgeModule: BrokerModule {
    let provider = BrokerProvider.longbridge

    let brand = BrokerBrand(imageName: "BrokerLongbridge", roundsCorners: true)

    let features: Set<BrokerFeature> = [
        .longbridgeFunds,
        .orderLimits,
        .watchlistImport,
        .extendedHoursTrading,
        .extendedHoursFractionalShares,
        .dollarSizing,
        .timeInForceReplacement,
        .idempotentSubmission,
        .optionTradingLevels,
        .completeOrderHistory,
        .reauthorizationWhileConnected,
    ]

    let environments: [TradeEnvironment] = [.live, .paper]

    func features(for environment: TradeEnvironment) -> Set<BrokerFeature> {
        switch environment {
        case .live:
            features
        case .paper:
            features.subtracting([.extendedHoursTrading])
        }
    }

    func displayName(locale: Locale) -> String {
        L10n.Broker.name(.longbridge, locale: locale)
    }

    func disclosureGrant(locale: Locale) -> String {
        L10n.Broker.disclosureGrant(.longbridge, locale: locale)
    }

    func disclosureDisclaimer(locale: Locale) -> String {
        L10n.Broker.disclosureDisclaimer(.longbridge, locale: locale)
    }

    @MainActor
    func makeSession(for context: ActiveAccountContext, core: BrokerCoreServices) -> any BrokerSession {
        LongbridgeBrokerSession(context: context, core: core)
    }
}

@MainActor
final class LongbridgeBrokerSession: BrokerSession {
    let context: ActiveAccountContext
    let funds: BrokerSectionStore<LongbridgeFunds>
    private let rpc: any BrokerRPCPosting

    init(context: ActiveAccountContext, core: BrokerCoreServices) {
        self.context = context
        let rpc = core.rpc
        self.rpc = rpc
        funds = BrokerSectionStore {
            let response: GetLongbridgeFundsResponseDTO = try await rpc.post(
                path: LongbridgeAPIPaths.getFunds,
                body: GetLongbridgeFundsRequestDTO(identityId: context.identityID),
                context: context,
                retryOnStaleConnection: true
            )
            guard let funds = response.funds else { throw APIClientError.invalidResponse }
            return funds.toModel()
        }
    }

    func content(for slot: BrokerSlot, isEnabled: (BrokerFeature) -> Bool) -> AnyView? {
        switch slot {
        case .accountDetail:
            isEnabled(.longbridgeFunds) ? AnyView(LongbridgeFundsSlot(store: funds)) : nil
        }
    }

    func loadIfNeeded(_ slot: BrokerSlot) async {
        switch slot {
        case .accountDetail:
            await funds.loadIfNeeded()
        }
    }

    func refresh(_ slot: BrokerSlot) async throws {
        switch slot {
        case .accountDetail:
            if let error = await funds.load() { throw error }
        }
    }

    func orderLimits(symbol: String, side: OrderSide, price: Decimal) async throws -> BrokerOrderLimits {
        let response: EstimateLongbridgeOrderLimitsResponseDTO = try await rpc.post(
            path: LongbridgeAPIPaths.estimateOrderLimits,
            body: EstimateLongbridgeOrderLimitsRequestDTO(
                identityID: context.identityID,
                symbol: symbol,
                side: side,
                price: price
            ),
            context: context,
            retryOnStaleConnection: true
        )
        return response.toModel()
    }

    func cancel() {
        funds.cancel()
    }
}

private struct LongbridgeFundsSlot: View {
    @Environment(\.locale) private var locale
    let store: BrokerSectionStore<LongbridgeFunds>

    var body: some View {
        BrokerSectionContent(
            store: store,
            placeholder: .placeholder,
            header: L10n.Broker.name(.longbridge, locale: locale),
            failureTitle: LongbridgeStrings.loadFailed(locale)
        ) { funds in
            LongbridgeFundsSection(funds: funds)
        }
    }
}
