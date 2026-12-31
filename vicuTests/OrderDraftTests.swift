import SwiftUI
import XCTest
@testable import vicu

final class OrderDraftTests: XCTestCase {

    func testValidMarketBuyWithQuantity() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .market
        draft.timeInForce = .day
        draft.quantityText = "10"

        let payload = try draft.requestPayload()

        XCTAssertEqual(payload.symbol, "AAPL")
        XCTAssertEqual(payload.qty, "10")
        XCTAssertNil(payload.notional)
        XCTAssertEqual(payload.side, "buy")
        XCTAssertEqual(payload.type, "market")
        XCTAssertEqual(payload.time_in_force, "day")
        XCTAssertNil(payload.limit_price)
        XCTAssertNil(payload.extended_hours)
    }

    func testValidMarketSellWithNotionalDayOnly() throws {
        var draft = OrderDraft()
        draft.symbol = "MSFT"
        draft.side = .sell
        draft.orderType = .market
        draft.timeInForce = .day
        draft.notionalText = "500.00"

        let payload = try draft.requestPayload()

        XCTAssertEqual(payload.symbol, "MSFT")
        XCTAssertNil(payload.qty)
        XCTAssertEqual(payload.notional, "500")
        XCTAssertEqual(payload.side, "sell")
    }

    func testValidLimitOrderWithQuantityAndLimitPrice() throws {
        var draft = OrderDraft()
        draft.symbol = "GOOG"
        draft.orderType = .limit
        draft.timeInForce = .gtc
        draft.quantityText = "5"
        draft.limitPriceText = "150.50"

        let payload = try draft.requestPayload()

        XCTAssertEqual(payload.type, "limit")
        XCTAssertEqual(payload.qty, "5")
        XCTAssertEqual(payload.limit_price, "150.5")
        XCTAssertEqual(payload.time_in_force, "gtc")
        XCTAssertNil(payload.order_class)
        XCTAssertNil(payload.take_profit)
        XCTAssertNil(payload.stop_loss)
    }

    func testValidLimitBuyBracketOrderPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .limit
        draft.timeInForce = .gtc
        draft.quantityText = "10"
        draft.limitPriceText = "200.00"
        draft.takeProfitStopLossEnabled = true
        draft.takeProfitPriceText = "220.00"
        draft.stopLossPriceText = "190.00"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "bracket")
        XCTAssertEqual(payload.take_profit, AlpacaTakeProfitRequest(limit_price: "220"))
        XCTAssertEqual(payload.stop_loss, AlpacaStopLossRequest(stop_price: "190", limit_price: nil))
        XCTAssertNil(payload.extended_hours)
    }

    func testValidLimitBuyOTOTakeProfitOnlyPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "5"
        draft.limitPriceText = "200"
        draft.takeProfitStopLossEnabled = true
        draft.takeProfitPriceText = "215.50"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "oto")
        XCTAssertEqual(payload.take_profit, AlpacaTakeProfitRequest(limit_price: "215.5"))
        XCTAssertNil(payload.stop_loss)
    }

    func testValidLimitBuyOTOStopLossOnlyPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "5"
        draft.limitPriceText = "200"
        draft.takeProfitStopLossEnabled = true
        draft.stopLossPriceText = "192.25"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "oto")
        XCTAssertNil(payload.take_profit)
        XCTAssertEqual(payload.stop_loss, AlpacaStopLossRequest(stop_price: "192.25", limit_price: nil))
    }

    func testValidLimitShortSellBracketOrderPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "NVDA"
        draft.side = .sell
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "120"
        draft.takeProfitStopLossEnabled = true
        draft.takeProfitPriceText = "108"
        draft.stopLossPriceText = "126"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "bracket")
        XCTAssertEqual(payload.take_profit, AlpacaTakeProfitRequest(limit_price: "108"))
        XCTAssertEqual(payload.stop_loss, AlpacaStopLossRequest(stop_price: "126", limit_price: nil))
    }

    func testLimitTakeProfitStopLossValidationErrors() {
        var base = OrderDraft()
        base.symbol = "AAPL"
        base.side = .buy
        base.orderType = .limit
        base.timeInForce = .day
        base.quantityText = "10"
        base.limitPriceText = "200"
        base.takeProfitStopLossEnabled = true

        XCTAssertThrowsError(try base.requestPayload()) { error in
            guard case OrderDraftError.missingTakeProfitOrStopLoss = error else {
                return XCTFail("Expected missingTakeProfitOrStopLoss, got \(error)")
            }
        }

        var badBuyTP = base
        badBuyTP.takeProfitPriceText = "200"
        XCTAssertThrowsError(try badBuyTP.requestPayload()) { error in
            guard case OrderDraftError.takeProfitMustBeAboveLimitPrice = error else {
                return XCTFail("Expected takeProfitMustBeAboveLimitPrice, got \(error)")
            }
        }

        var badBuySL = base
        badBuySL.stopLossPriceText = "205"
        XCTAssertThrowsError(try badBuySL.requestPayload()) { error in
            guard case OrderDraftError.stopLossMustBeBelowLimitPrice = error else {
                return XCTFail("Expected stopLossMustBeBelowLimitPrice, got \(error)")
            }
        }

        var extendedDraft = base
        extendedDraft.extendedHours = true
        extendedDraft.takeProfitPriceText = "210"
        XCTAssertThrowsError(try extendedDraft.requestPayload()) { error in
            guard case OrderDraftError.takeProfitStopLossIncompatibleWithExtendedHours = error else {
                return XCTFail("Expected takeProfitStopLossIncompatibleWithExtendedHours, got \(error)")
            }
        }

        var fractionalDraft = base
        fractionalDraft.quantityText = "2.5"
        fractionalDraft.takeProfitPriceText = "210"
        XCTAssertThrowsError(try fractionalDraft.requestPayload()) { error in
            guard case OrderDraftError.takeProfitStopLossRequiresWholeShares = error else {
                return XCTFail("Expected takeProfitStopLossRequiresWholeShares, got \(error)")
            }
        }
    }

    func testExtendedHoursRequiresLimitOrder() throws {
        var draft = OrderDraft()
        draft.symbol = "TSLA"
        draft.orderType = .market
        draft.timeInForce = .day
        draft.quantityText = "3"
        draft.extendedHours = true

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.extendedHoursRequiresLimitDayOrGTC = error else {
                XCTFail("Expected extendedHoursRequiresLimitDayOrGTC, got \(error)")
                return
            }
        }
    }

    func testExtendedHoursWithLimitDayIsValid() throws {
        var draft = OrderDraft()
        draft.symbol = "TSLA"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "3"
        draft.limitPriceText = "200"
        draft.extendedHours = true

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.extended_hours, true)
    }

    func testMissingSymbolThrows() {
        var draft = OrderDraft()
        draft.symbol = "   "
        draft.quantityText = "10"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingSymbol = error else {
                XCTFail("Expected missingSymbol, got \(error)")
                return
            }
        }
    }

    func testMissingSizeThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = ""
        draft.notionalText = ""

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingSize = error else {
                XCTFail("Expected missingSize, got \(error)")
                return
            }
        }
    }

    func testConflictingSizeThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10"
        draft.notionalText = "500"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.conflictingSize = error else {
                XCTFail("Expected conflictingSize, got \(error)")
                return
            }
        }
    }

    func testZeroQuantityIsTreatedAsMissing() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "0"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingSize = error else {
                XCTFail("Expected missingSize for zero quantity, got \(error)")
                return
            }
        }
    }

    func testNegativeQuantityThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "-5"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidQuantity = error else {
                XCTFail("Expected invalidQuantity, got \(error)")
                return
            }
        }
    }

    func testQuantityWithMoreThanConfiguredDecimalPlacesThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "1.12345"

        XCTAssertThrowsError(try draft.requestPayload(precision: .alpacaDefault)) { error in
            guard case OrderDraftError.invalidQuantityFormat = error else {
                XCTFail("Expected invalidQuantityFormat, got \(error)")
                return
            }
        }

        draft.quantityText = "1.5"
        XCTAssertThrowsError(try draft.requestPayload(precision: .longbridgeDefault)) { error in
            guard case OrderDraftError.invalidQuantityFormat = error else {
                XCTFail("Expected invalidQuantityFormat for whole-share broker, got \(error)")
                return
            }
        }
    }

    func testNotionalWithGTCThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .market
        draft.timeInForce = .gtc
        draft.notionalText = "1000"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.notionalRequiresDay = error else {
                XCTFail("Expected notionalRequiresDay, got \(error)")
                return
            }
        }
    }

    func testLimitOrderWithoutLimitPriceThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = ""

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingLimitPrice = error else {
                XCTFail("Expected missingLimitPrice, got \(error)")
                return
            }
        }
    }

    func testNegativeLimitPriceThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "-50"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidLimitPrice = error else {
                XCTFail("Expected invalidLimitPrice, got \(error)")
                return
            }
        }
    }

    func testLimitPriceOverOneDollarWithMoreThanTwoDecimalsThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "150.123"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidLimitPriceIncrement = error else {
                XCTFail("Expected invalidLimitPriceIncrement, got \(error)")
                return
            }
        }
    }

    func testLimitPriceUnderOneDollarAllowsFourDecimals() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "0.1234"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.limit_price, "0.1234")
    }

    func testLimitPriceUnderOneDollarWithFiveDecimalsThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "0.12345"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidLimitPriceIncrement = error else {
                XCTFail("Expected invalidLimitPriceIncrement, got \(error)")
                return
            }
        }
    }

    func testSymbolNormalizationUppercasesAndTrims() throws {
        var draft = OrderDraft()
        draft.symbol = "  aapl  "
        draft.quantityText = "10"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.symbol, "AAPL")
    }

    func testQuantityTrailingZerosAreTrimmed() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10.0000"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.qty, "10")
    }

    func testClientOrderIDIsPropagatedWhenProvided() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10"

        let payload = try draft.requestPayload(clientOrderID: "abc-123")
        XCTAssertEqual(payload.client_order_id, "abc-123")
    }

    func testClientOrderIDNilWhenNotProvided() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10"

        let payload = try draft.requestPayload()
        XCTAssertNil(payload.client_order_id)
    }

    func testPositionIntentIsPropagated() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.quantityText = "10"
        draft.positionIntent = .buyToOpen

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.position_intent, "buy_to_open")
    }

    func testNormalizedSizeTextTrimsTrailingZeros() {
        XCTAssertEqual(OrderDraft.normalizedSizeText("10.000"), "10")
        XCTAssertEqual(OrderDraft.normalizedSizeText("0.0"), "")
        XCTAssertEqual(OrderDraft.normalizedSizeText("1.50"), "1.5")
        XCTAssertEqual(OrderDraft.normalizedSizeText("100"), "100")
    }

    func testOrderTypeRequiresLimitPrice() {
        XCTAssertTrue(OrderType.limit.requiresLimitPrice)
        XCTAssertFalse(OrderType.market.requiresLimitPrice)
    }

    func testOrderPositionIntentSideMapping() {
        XCTAssertEqual(OrderPositionIntent.buyToOpen.side, .buy)
        XCTAssertEqual(OrderPositionIntent.buyToClose.side, .buy)
        XCTAssertEqual(OrderPositionIntent.sellToOpen.side, .sell)
        XCTAssertEqual(OrderPositionIntent.sellToClose.side, .sell)
    }
}

@MainActor
final class TradeStoreEstimationTests: XCTestCase {

    private func makeAccount(
        buyingPower: String = "1000.00",
        cash: String? = nil,
        nonMarginableBuyingPower: String? = nil,
        optionsBuyingPower: String? = nil,
        shortingEnabled: Bool = true
    ) -> AlpacaAccount {
        let resolvedCash = cash ?? buyingPower
        let resolvedNonMarginable = nonMarginableBuyingPower ?? resolvedCash
        return AlpacaAccount(
            id: "acct-1",
            accountNumber: "123456",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: buyingPower,
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: nil,
            nonMarginableBuyingPower: resolvedNonMarginable,
            optionsBuyingPower: optionsBuyingPower,
            bodDtbp: nil,
            cash: resolvedCash,
            accruedFees: nil,
            portfolioValue: buyingPower,
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "2",
            shortingEnabled: shortingEnabled,
            equity: buyingPower,
            lastEquity: buyingPower,
            longMarketValue: nil,
            shortMarketValue: nil,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: nil,
            optionsTradingLevel: nil,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
    }

    private func makeAsset(
        symbol: String = "AAPL",
        fractionable: Bool = true,
        marginable: Bool = true,
        shortable: Bool = true
    ) -> AlpacaAsset {
        AlpacaAsset(
            id: "asset-1",
            assetClass: "us_equity",
            exchange: "NASDAQ",
            symbol: symbol,
            name: "\(symbol) Inc.",
            status: "active",
            tradable: true,
            marginable: marginable,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: shortable,
            easyToBorrow: true,
            borrowStatus: nil,
            fractionable: fractionable,
            attributes: nil
        )
    }

    private func makePosition(
        symbol: String = "AAPL",
        quantity: String,
        quantityAvailable: String? = nil,
        marketValue: String = "1500.00",
        currentPrice: String? = "150.00",
        side: String = "long"
    ) -> Holding {
        Holding(
            assetID: "asset-1",
            symbol: symbol,
            exchange: "NASDAQ",
            assetClass: "us_equity",
            assetMarginable: true,
            quantity: quantity,
            quantityAvailable: quantityAvailable,
            averageEntryPrice: "140.00",
            side: side,
            marketValue: marketValue,
            costBasis: "1400.00",
            unrealizedPL: "100.00",
            unrealizedPLPC: "0.07",
            unrealizedIntradayPL: "10.00",
            unrealizedIntradayPLPC: "0.01",
            currentPrice: currentPrice,
            lastDayPrice: "149.00",
            changeToday: "0.01"
        )
    }

    private func makeQuote(bid: Double?, ask: Double?) -> AlpacaRealtimeQuote {
        AlpacaRealtimeQuote(
            symbol: "AAPL",
            askExchange: "V",
            askPrice: ask,
            askSize: 100,
            bidExchange: "V",
            bidPrice: bid,
            bidSize: 100,
            conditions: nil,
            timestamp: nil,
            tape: "C"
        )
    }

    private func makeTrade(price: Double) -> AlpacaRealtimeTrade {
        AlpacaRealtimeTrade(
            symbol: "AAPL",
            price: price,
            size: 10,
            exchange: "V",
            timestamp: nil,
            conditions: nil,
            tape: "C"
        )
    }

    func testZeroAndStubAskQuoteFallsBackToLastTradePrice() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(),
            latestQuote: makeQuote(bid: 0.0, ask: 0.0),
            latestTrade: makeTrade(price: 225.40)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "225.4"))
        XCTAssertEqual(store.estimatedExecutionPriceSource, .last)

        store.realtimeQuote = makeQuote(bid: 0.01, ask: 199999.99)
        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "225.4"))
        XCTAssertEqual(store.estimatedExecutionPriceSource, .last)
    }

    func testOptionContractPastePreservesLastValidQuantity() throws {
        let store = OptionTradeStore(contractSymbol: "NVDA261218C00140000", initialIntent: .buyToOpen, initialSnapshotModel: nil)
        store.setLimitPriceText("4")
        store.setContractsText("1.5")
        XCTAssertThrowsError(try store.draft.requestPayload())
        store.setContractsText("2")
        for invalid in ["1.5", "-3", "2e4", "1,000", "12345678901234567890"] {
            store.setContractsText(invalid)
            XCTAssertEqual(try store.draft.requestPayload().qty, "2")
        }
        store.setContractsText("")
        XCTAssertThrowsError(try store.draft.requestPayload())
    }

    func testPayoffPreviewIsOnlyShownForOpeningIntents() {
        for intent in [OrderPositionIntent.buyToOpen, .sellToOpen, .buyToClose, .sellToClose] {
            let store = OptionTradeStore(contractSymbol: "NVDA261218C00140000", initialIntent: intent, initialSnapshotModel: nil)
            store.setLimitPriceText("4")
            XCTAssertEqual(store.payoffSpec != nil, intent == .buyToOpen || intent == .sellToOpen)
        }
    }

    func testExtendedHoursPreserveFractionalDayLimitQuantity() throws {
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit,
                               seed: TradeSeedContext(account: makeAccount(), asset: makeAsset()))
        store.setLimitPriceText("100")
        store.setLimitQuantityText("1.9")
        store.setExtendedHours(true)
        XCTAssertEqual(try store.draft.requestPayload().qty, "1.9")
        store.setLimitQuantityText("0.25")
        XCTAssertEqual(try store.draft.requestPayload().qty, "0.25")
    }

    func testCoherentQuoteAfterOpeningGapSizesMarketBuyAtAsk() throws {
        let seed = TradeSeedContext(account: makeAccount(buyingPower: "1000"), asset: makeAsset(),
                                    latestQuote: makeQuote(bid: 119.99, ask: 120.01), latestTrade: makeTrade(price: 100))
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, seed: seed)
        store.fillQuantity(percent: 1)
        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "120.01"))
        let quantity = try XCTUnwrap(Decimal(string: store.draft.quantityText))
        let collaredCost = quantity * Decimal(string: "120.01")! * TradeStore.marketBuySharesCollar
        XCTAssertGreaterThan(quantity, 8)
        XCTAssertLessThanOrEqual(collaredCost, 1000)
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testExactDecimalConversionAvoidsBinaryDoubleDrift() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "10000.00"),
            asset: makeAsset(),
            latestQuote: makeQuote(bid: 729.73, ask: 729.78),
            latestTrade: makeTrade(price: 729.75)
        )
        let store = TradeStore(symbol: "QQQ", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)

        XCTAssertEqual(store.askPrice, Decimal(string: "729.78"))
        XCTAssertEqual(store.bidPrice, Decimal(string: "729.73"))
        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "729.78"))
        XCTAssertEqual(store.estimatedExecutionPriceSource, .ask)
    }

    func testQuickFillMaxInSharesFloorsDownAndNeverExceedsBuyingPower() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "100.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 1.49, ask: 1.50),
            latestTrade: makeTrade(price: 1.50)
        )
        let limitStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        limitStore.setLimitPriceText("1.50")

        limitStore.fillQuickAmount(percent: Decimal(1))

        XCTAssertEqual(limitStore.draft.quantityText, "66.6666")
        XCTAssertTrue(limitStore.validation.canSubmit, "Limit Max quick-fill must never trigger buyExceedsBuyingPower: \(limitStore.validation.errors)")
        XCTAssertLessThanOrEqual(limitStore.estimatedNotional ?? 0, Decimal(100))

        let regularMarketStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertFalse(regularMarketStore.draft.extendedHours)
        XCTAssertNil(regularMarketStore.marketExtendedHoursLimitPrice)

        let marketStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, extendedHours: true, sizingMode: .shares, seed: seed)
        XCTAssertTrue(marketStore.draft.extendedHours)
        XCTAssertEqual(marketStore.marketExtendedHoursLimitPrice, Decimal(string: "1.55"))
        marketStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(marketStore.draft.quantityText, "64.5161")
        let wirePayload = try? marketStore.resolvedSubmissionDraft(for: marketStore.draft).requestPayload()
        XCTAssertEqual(wirePayload?.type, "limit")
        XCTAssertEqual(wirePayload?.limit_price, "1.55")
        XCTAssertEqual(wirePayload?.extended_hours, true)
        XCTAssertEqual(wirePayload?.time_in_force, "day")
        XCTAssertEqual(wirePayload?.qty, "64.5161")
        XCTAssertNil(wirePayload?.notional)
        XCTAssertLessThanOrEqual((Decimal(string: marketStore.draft.quantityText) ?? 0) * Decimal(string: "1.55")!, Decimal(100))
        XCTAssertTrue(marketStore.validation.canSubmit)
    }

    func testMarketExtendedHoursNotionalAndSellRouteAsMarketableLimitOrders() throws {
        let position = makePosition(
            quantity: "10",
            quantityAvailable: "10",
            marketValue: "1000.00",
            currentPrice: "100.00"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            position: position,
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )

        let buyStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)
        XCTAssertFalse(buyStore.draft.extendedHours)
        buyStore.setExtendedHours(true)
        XCTAssertTrue(buyStore.draft.extendedHours)
        buyStore.setSimpleInputText("500")
        XCTAssertTrue(buyStore.validation.canSubmit)
        let buyWire = try buyStore.resolvedSubmissionDraft(for: buyStore.draft).requestPayload()
        XCTAssertEqual(buyWire.type, "limit")
        XCTAssertEqual(buyWire.limit_price, "103")
        XCTAssertEqual(buyWire.extended_hours, true)
        XCTAssertNil(buyWire.notional)
        XCTAssertEqual(buyWire.qty, "4.8543")

        let sellStore = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, extendedHours: true, sizingMode: .shares, seed: seed)
        XCTAssertTrue(sellStore.draft.extendedHours)
        sellStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertTrue(sellStore.validation.canSubmit)
        let sellWire = try sellStore.resolvedSubmissionDraft(for: sellStore.draft).requestPayload()
        XCTAssertEqual(sellWire.type, "limit")
        XCTAssertEqual(sellWire.limit_price, "96.9")
        XCTAssertEqual(sellWire.extended_hours, true)
        XCTAssertEqual(sellWire.qty, "10")

        sellStore.setExtendedHours(false)
        let regularWire = try sellStore.resolvedSubmissionDraft(for: sellStore.draft).requestPayload()
        XCTAssertEqual(regularWire.type, "market")
        XCTAssertNil(regularWire.limit_price)
        XCTAssertNil(regularWire.extended_hours)
    }

    func testStockSellIntentIsSentOnlyToBrokersThatNeedIt() throws {
        func payload(position: Holding?, sendsIntent: Bool, extendedHours: Bool = false) throws -> AlpacaOrderRequest {
            let store = TradeStore(
                symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares,
                seed: TradeSeedContext(
                    account: makeAccount(), asset: makeAsset(), position: position,
                    latestQuote: makeQuote(bid: 99.90, ask: 100.00), latestTrade: makeTrade(price: 100.00)
                )
            )
            store.setSendsStockSellIntent(sendsIntent)
            store.setMarginEnabled(position == nil)
            store.setExtendedHours(extendedHours)
            store.setSimpleInputText("1")
            return try store.resolvedSubmissionDraft(for: store.draft).requestPayload()
        }
        let held = makePosition(quantity: "10", quantityAvailable: "10")
        XCTAssertEqual(try payload(position: held, sendsIntent: true).position_intent, "sell_to_close")
        XCTAssertEqual(try payload(position: held, sendsIntent: true, extendedHours: true).position_intent, "sell_to_close")
        XCTAssertEqual(try payload(position: nil, sendsIntent: true).position_intent, "sell_to_open")
        XCTAssertNil(try payload(position: held, sendsIntent: false).position_intent)
        XCTAssertNil(try payload(position: nil, sendsIntent: false).position_intent)
    }

    func testExplicitStockBuysCarryOnlyTheConfirmedClosingPositionKey() throws {
        func store(_ position: Holding?) -> TradeStore {
            let store = TradeStore(symbol: "AAPL", side: .buy, seed: TradeSeedContext(
                account: makeAccount(), asset: makeAsset(), position: position,
                latestQuote: makeQuote(bid: 99.90, ask: 100.00), latestTrade: makeTrade(price: 100.00)
            ))
            store.setSendsStockSellIntent(true)
            store.setSimpleInputText("1")
            return store
        }
        let opening = store(nil)
        let buy = opening.resolvedSubmissionDraft(for: opening.draft)
        XCTAssertEqual(buy.positionIntent, .buyToOpen)
        XCTAssertNil(buy.positionKey)
        var short = makePosition(quantity: "-3", quantityAvailable: "-2", side: "short")
        short.positionKey = "lot-a"
        let closing = store(short)
        let cover = closing.resolvedSubmissionDraft(for: closing.draft)
        let request = try PlaceOrderRequestDTO(
            target: VicuAccountTargetDTO(provider: .webull, environment: .paper, identityID: "a"),
            payload: cover.requestPayload(), positionKey: cover.positionKey
        )
        XCTAssertEqual(request.positionIntent, "POSITION_INTENT_BUY_TO_CLOSE")
        XCTAssertEqual(request.positionKey, "lot-a")
        var unsignedShort = makePosition(quantity: "3", quantityAvailable: "2", side: "short")
        unsignedShort.positionKey = "lot-a"
        let unsigned = store(unsignedShort)
        XCTAssertEqual(unsigned.resolvedSubmissionDraft(for: unsigned.draft).positionIntent, .buyToClose)
        short.closeRestricted = true
        XCTAssertFalse(store(short).validation.canSubmit)
    }

    func testFractionalOrderLimitsEnforceWholeSharesAndMinimumMarketSize() throws {
        let seed = TradeSeedContext(
            account: makeAccount(), asset: makeAsset(), position: makePosition(quantity: "2.5", quantityAvailable: "2.5"),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00), latestTrade: makeTrade(price: 100.00)
        )
        let locale = Locale(identifier: "en")
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)
        store.updateLocale(locale)
        store.setLimitsFractionalOrders(true)
        store.fillQuickAmount(percent: 1)
        XCTAssertEqual(try store.resolvedSubmissionDraft(for: store.draft).requestPayload().qty, "2.5")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertTrue(store.validation.errors.contains(L10n.Trade.fractionalAboveOneShare(locale: locale)))

        store.prepareLimitOrder()
        store.setLimitPriceText("100")
        XCTAssertEqual(store.draft.quantityText, "2")
        store.fillQuickAmount(percent: 1)
        XCTAssertEqual(try store.resolvedSubmissionDraft(for: store.draft).requestPayload().qty, "2")

        store.draft.quantityText = "0.5"
        XCTAssertFalse(store.validation.canSubmit)

        let buy = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)
        buy.updateLocale(locale)
        buy.setLimitsFractionalOrders(true)
        buy.setSimpleInputText("0.01")
        XCTAssertFalse(buy.validation.canSubmit)
        XCTAssertTrue(buy.validation.errors.contains(L10n.Trade.fractionalBuyBelowMinimum(locale: locale)))
        buy.setSimpleInputText("0.5")
        XCTAssertTrue(buy.validation.warnings.isEmpty)
    }

    func testPositionThatCannotBeTradedBySymbolBlocksSelling() {
        let position = makePosition(quantity: "10", quantityAvailable: "10", side: Holding.unknownSide)
        let store = TradeStore(
            symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares,
            seed: TradeSeedContext(
                account: makeAccount(), asset: makeAsset(), position: position,
                latestQuote: makeQuote(bid: 99.90, ask: 100.00), latestTrade: makeTrade(price: 100.00)
            )
        )
        store.setMarginEnabled(true)
        store.setSimpleInputText("1")
        XCTAssertFalse(store.canOpenShortPosition)
        XCTAssertFalse(store.isShortSellModeActive)
        XCTAssertFalse(store.validation.canSubmit)
    }

    func testTradeStoreDisablesExtendedHoursWhenUnsupported() throws {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )

        let initDisabledStore = TradeStore(
            symbol: "AAPL",
            side: .buy,
            orderType: .market,
            extendedHours: true,
            sizingMode: .shares,
            supportsExtendedHoursTrading: false,
            seed: seed
        )
        XCTAssertFalse(initDisabledStore.supportsExtendedHoursTrading)
        XCTAssertFalse(initDisabledStore.draft.extendedHours)
        XCTAssertFalse(initDisabledStore.usesMarketExtendedHoursExecution)

        initDisabledStore.setExtendedHours(true)
        XCTAssertFalse(initDisabledStore.draft.extendedHours)

        let toggledStore = TradeStore(
            symbol: "AAPL",
            side: .buy,
            orderType: .market,
            extendedHours: true,
            sizingMode: .shares,
            seed: seed
        )
        XCTAssertTrue(toggledStore.draft.extendedHours)
        toggledStore.setSimpleInputText("2")
        toggledStore.setSupportsExtendedHoursTrading(false)
        XCTAssertFalse(toggledStore.draft.extendedHours)
        XCTAssertFalse(toggledStore.usesMarketExtendedHoursExecution)

        var staleExtendedDraft = toggledStore.draft
        staleExtendedDraft.extendedHours = true
        let wire = try toggledStore.resolvedSubmissionDraft(for: staleExtendedDraft).requestPayload()
        XCTAssertEqual(wire.type, "market")
        XCTAssertNil(wire.limit_price)
        XCTAssertNil(wire.extended_hours)
    }

    func testOrderSessionKindDistinguishesPreMarketAfterHoursAndOvernight() throws {
        let preMarketDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-26T10:30:00Z"))
        XCTAssertEqual(OrderSessionKind.resolve(at: preMarketDate, isFilled: true), .preMarket)
        XCTAssertEqual(OrderSessionKind.resolve(at: preMarketDate, isFilled: false), .preMarket)

        let regularDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-26T16:00:00Z"))
        XCTAssertNil(OrderSessionKind.resolve(at: regularDate, isFilled: true))
        XCTAssertEqual(OrderSessionKind.resolve(at: regularDate, isFilled: false), .extended)

        let afterHoursDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-26T22:30:00Z"))
        XCTAssertEqual(OrderSessionKind.resolve(at: afterHoursDate, isFilled: true), .afterHours)

        let overnightDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-27T03:55:35Z"))
        XCTAssertEqual(OrderSessionKind.resolve(at: overnightDate, isFilled: true), .overnight)
    }

    func testOrderPerformanceSnapshotCalculatesFilledPLAndOpenPriceGap() {
        func makeOrder(
            side: String,
            status: String,
            qty: String = "10",
            filledQty: String = "0",
            filledAvg: String? = nil,
            limitPrice: String? = nil
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: "ord-1",
                clientOrderID: nil,
                createdAt: nil,
                updatedAt: nil,
                submittedAt: nil,
                filledAt: nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "QQQ",
                assetClass: "us_equity",
                quantity: qty,
                filledQuantity: filledQty,
                filledAveragePrice: filledAvg,
                notional: nil,
                orderClass: nil,
                orderType: limitPrice == nil ? "market" : "limit",
                side: side,
                type: limitPrice == nil ? "market" : "limit",
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: limitPrice,
                stopPrice: nil,
                status: status,
                extendedHours: true,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        let filledBuy = makeOrder(side: "buy", status: "filled", filledQty: "10", filledAvg: "100")
        if case let .unrealized(metrics) = OrderPerformanceSnapshot.resolve(order: filledBuy, currentPrice: 110) {
            XCTAssertFalse(metrics.isShort)
            XCTAssertEqual(metrics.pnlAmount, Decimal(100))
            XCTAssertEqual(metrics.pnlPercent, 0.10, accuracy: 0.0001)
            XCTAssertEqual(metrics.marketValue, Decimal(1100))
        } else {
            XCTFail("Expected unrealized P&L for open filled buy order")
        }

        let filledSell = makeOrder(side: "sell", status: "filled", filledQty: "10", filledAvg: "100")
        XCTAssertNil(OrderPerformanceSnapshot.resolve(order: filledSell, currentPrice: 95))

        let openLimit = makeOrder(side: "buy", status: "accepted", limitPrice: "100")
        if case let .openPriceGap(isLimit, target, current, gap) = OrderPerformanceSnapshot.resolve(order: openLimit, currentPrice: 102) {
            XCTAssertTrue(isLimit)
            XCTAssertEqual(target, Decimal(100))
            XCTAssertEqual(current, Decimal(102))
            XCTAssertEqual(gap, 0.02, accuracy: 0.0001)
        } else {
            XCTFail("Expected openPriceGap for open limit order")
        }

        let canceled = makeOrder(side: "buy", status: "canceled", limitPrice: "100")
        XCTAssertNil(OrderPerformanceSnapshot.resolve(order: canceled, currentPrice: 102))
    }

    func testNonFractionableAssetQuickFillFloorsToWholeShares() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "100.00"),
            asset: makeAsset(fractionable: false),
            latestQuote: makeQuote(bid: 14.95, ask: 15.00),
            latestTrade: makeTrade(price: 15.00)
        )
        let limitStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        limitStore.setLimitPriceText("15.00")

        limitStore.fillQuickAmount(percent: Decimal(1))

        XCTAssertEqual(limitStore.draft.quantityText, "6")
        XCTAssertEqual(limitStore.estimatedNotional, Decimal(90))
        XCTAssertTrue(limitStore.validation.canSubmit, "Whole-share floor should pass validation: \(limitStore.validation.errors)")
    }

    func testSellUsesAvailableQuantityWhenSharesReservedByOpenOrders() {
        let position = makePosition(
            quantity: "273.721435",
            quantityAvailable: "133.860717",
            marketValue: "200000.00",
            currentPrice: "730.00"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "50000.00"),
            asset: makeAsset(fractionable: true),
            position: position,
            latestQuote: makeQuote(bid: 730.00, ask: 730.10),
            latestTrade: makeTrade(price: 730.05)
        )
        let store = TradeStore(symbol: "QQQ", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)

        XCTAssertEqual(store.availableSellQuantity, Decimal(string: "133.8607"))

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "133.8607")
        XCTAssertTrue(store.validation.canSubmit, "Max sell of available shares should be valid: \(store.validation.errors)")

        store.setSimpleInputText("200")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .sellExceedsPosition)
    }

    func testLongbridgeMarginAccountInDebtBuysOnlyWithMarginAndCanShort() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "11361.84", cash: "5058.31", nonMarginableBuyingPower: "0", shortingEnabled: true),
            asset: makeAsset(symbol: "TSLA", fractionable: false, marginable: true, shortable: true),
            latestQuote: makeQuote(bid: 357.20, ask: 357.50),
            latestTrade: makeTrade(price: 357.40)
        )
        let buy = TradeStore(symbol: "TSLA", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertEqual(buy.cashBuyingPower, 0)
        XCTAssertTrue(buy.canToggleMarginMode)
        buy.setSimpleInputText("1")
        XCTAssertEqual(buy.validation.firstIssue?.kind, .buyExceedsBuyingPower)
        buy.setMarginEnabled(true)
        XCTAssertTrue(buy.validation.canSubmit, "\(buy.validation.errors)")

        let sell = TradeStore(symbol: "TSLA", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertTrue(sell.canToggleMarginMode)
    }

    func testUnreportedShortingHidesTheShortSwitch() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: false),
            asset: makeAsset(fractionable: false, shortable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertFalse(store.canToggleMarginMode)
        XCTAssertNil(store.orderLimitsRequest)
    }

    func testShortSaleUsesBrokerShortLimitWhenGiven() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: false, shortable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)
        store.setMarginEnabled(true)
        let request = store.orderLimitsRequest
        XCTAssertEqual(request?.symbol, "AAPL")
        XCTAssertEqual(request?.side, .sell)
        XCTAssertEqual(request?.price, 103)

        store.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 50), for: request)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "50")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")

        store.setSimpleInputText("60")
        XCTAssertEqual(store.validation.firstIssue?.kind, .shortExceedsBuyingPower)

        store.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 5), for: TradeOrderLimitsRequest(symbol: "MSFT", side: .sell, price: 100))
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "194")
    }

    func testBuyIsCappedByBrokerLimitForTheFundingMode() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.draft.limitPriceText = "100"
        let request = store.orderLimitsRequest
        XCTAssertEqual(request?.price, 100)
        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 40, maxMarginBuyQuantity: 150), for: request)

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "40")
        store.setSimpleInputText("41")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)

        store.setMarginEnabled(true)
        store.setSimpleInputText("150")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")
        store.setSimpleInputText("151")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)
    }

    func testOrderLimitPricesAreRoundedToThreeSignificantDigits() {
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "357.46")!, 3), 358)
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "25.137")!, 3), Decimal(string: "25.2"))
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "1234.5")!, 3), 1240)
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "0.04567")!, 3), Decimal(string: "0.0457"))
        XCTAssertEqual(TradeStore.significantDigits(Decimal(100), 3), 100)
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "25.1")!, 3), Decimal(string: "25.1"))
    }

    func testRaisingLimitPriceInvalidatesStaleOrderLimitsAndKeepsBuyingPowerCheck() {
        let sellSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: false, shortable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let sellStore = TradeStore(symbol: "AAPL", side: .sell, orderType: .limit, sizingMode: .shares, seed: sellSeed)
        sellStore.draft.limitPriceText = "100"
        sellStore.setMarginEnabled(true)
        sellStore.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 200), for: sellStore.orderLimitsRequest)
        XCTAssertNotNil(sellStore.activeOrderLimits)

        sellStore.draft.limitPriceText = "500"
        XCTAssertNil(sellStore.activeOrderLimits)
        sellStore.setSimpleInputText("200")
        XCTAssertEqual(sellStore.validation.firstIssue?.kind, .shortExceedsBuyingPower)
        sellStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(sellStore.draft.quantityText, "40")

        sellStore.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 200), for: sellStore.orderLimitsRequest)
        sellStore.setSimpleInputText("50")
        XCTAssertEqual(sellStore.validation.firstIssue?.kind, .shortExceedsBuyingPower)

        let buySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let buyStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: buySeed)
        buyStore.draft.limitPriceText = "100"
        buyStore.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 80, maxMarginBuyQuantity: 150), for: buyStore.orderLimitsRequest)
        XCTAssertNotNil(buyStore.activeOrderLimits)

        buyStore.draft.limitPriceText = "200"
        XCTAssertNil(buyStore.activeOrderLimits)
        buyStore.setSimpleInputText("60")
        XCTAssertEqual(buyStore.validation.firstIssue?.kind, .buyExceedsBuyingPower)
    }

    func testBuyQuickFillPercentagesScaleWithBrokerLimitAndZeroDisablesQuickFill() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.draft.limitPriceText = "100"
        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 40, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)

        store.fillQuickAmount(percent: Decimal(string: "0.25")!)
        XCTAssertEqual(store.draft.quantityText, "10")
        store.fillQuickAmount(percent: Decimal(string: "0.5")!)
        XCTAssertEqual(store.draft.quantityText, "20")
        store.fillQuickAmount(percent: Decimal(string: "0.75")!)
        XCTAssertEqual(store.draft.quantityText, "30")
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "40")

        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 0, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)
        XCTAssertFalse(store.quickFillAvailable)
    }

    func testNotionalBuyRespectsBrokerOrderLimits() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)
        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 40, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)

        XCTAssertTrue(store.quickFillAvailable)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "4000")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")

        store.setSimpleInputText("5000")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)
        store.setSimpleInputText("3500")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")

        store.setExtendedHours(true)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "4120")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")
        store.setExtendedHours(false)

        let wholeStore = TradeStore(
            symbol: "AAPL",
            side: .buy,
            orderType: .market,
            sizingMode: .notional,
            allowsFractionalShares: false,
            seed: seed
        )
        wholeStore.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 40, maxMarginBuyQuantity: 150), for: wholeStore.orderLimitsRequest)
        wholeStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(wholeStore.draft.notionalText, "4120")
        XCTAssertTrue(wholeStore.validation.canSubmit, "\(wholeStore.validation.errors)")

        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 0, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)
        XCTAssertFalse(store.quickFillAvailable)
        store.setSimpleInputText("100")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)
    }

    func testSizingModeSwitchPreservesOversizedInputAndExpiresStaleConversion() {
        let buySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "3566.19", cash: "3566.19", nonMarginableBuyingPower: "3566.19"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 135.30, ask: 135.34),
            latestTrade: makeTrade(price: 135.34)
        )
        let buyStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .shares, seed: buySeed)
        buyStore.setSimpleInputText("5555")
        XCTAssertTrue(buyStore.validation.exceedsAvailableSize)

        buyStore.toggleSizingMode()
        XCTAssertEqual(buyStore.sizingMode, .notional)
        XCTAssertEqual(buyStore.draft.notionalText, "751813.7")
        XCTAssertTrue(buyStore.validation.exceedsAvailableSize)

        buyStore.toggleSizingMode()
        XCTAssertEqual(buyStore.sizingMode, .shares)
        XCTAssertEqual(buyStore.draft.quantityText, "5555")

        buyStore.toggleSizingMode()
        XCTAssertEqual(buyStore.sizingMode, .notional)
        buyStore.prepareLimitOrder()
        XCTAssertEqual(buyStore.draft.orderType, .limit)
        XCTAssertEqual(buyStore.sizingMode, .shares)
        XCTAssertEqual(buyStore.draft.quantityText, "5555")
        XCTAssertTrue(buyStore.validation.exceedsAvailableSize)

        buyStore.setTakeProfitStopLossEnabled(true)
        XCTAssertEqual(buyStore.validation.firstIssue?.kind, .missingTakeProfitOrStopLoss)
        XCTAssertTrue(buyStore.validation.exceedsAvailableSize)
        XCTAssertTrue(buyStore.showsSizeError(canUseAPI: true))

        buyStore.prepareMarketOrder()
        buyStore.setSimpleInputText("2")
        buyStore.toggleSizingMode()
        XCTAssertEqual(buyStore.sizingMode, .notional)
        buyStore.setSimpleInputText("270.68")
        buyStore.realtimeQuote = makeQuote(bid: 200.00, ask: 200.00)
        buyStore.toggleSizingMode()
        XCTAssertEqual(buyStore.draft.quantityText, "1.3534")

        let quickFillStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .shares, seed: buySeed)
        quickFillStore.setSimpleInputText("10")
        quickFillStore.toggleSizingMode()
        quickFillStore.fillQuickAmount(percent: Decimal(1))
        quickFillStore.realtimeQuote = makeQuote(bid: 200.00, ask: 200.00)
        quickFillStore.toggleSizingMode()
        XCTAssertEqual(quickFillStore.draft.quantityText, "17.8309")

        let wholeBuySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let wholeBuyStore = TradeStore(
            symbol: "AAPL",
            side: .buy,
            orderType: .market,
            sizingMode: .shares,
            allowsFractionalShares: false,
            seed: wholeBuySeed
        )
        wholeBuyStore.setSimpleInputText("1")
        wholeBuyStore.toggleSizingMode()
        XCTAssertEqual(wholeBuyStore.estimatedQuantity, Decimal(0))
        wholeBuyStore.toggleSizingMode()
        XCTAssertEqual(wholeBuyStore.draft.quantityText, "1")

        let fractionalHoldingSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            position: makePosition(quantity: "0.5", quantityAvailable: "0.5", marketValue: "50.00", currentPrice: "100.00"),
            latestQuote: makeQuote(bid: 100.00, ask: 100.05),
            latestTrade: makeTrade(price: 100.00)
        )
        let wholeSellStore = TradeStore(
            symbol: "AAPL",
            side: .sell,
            orderType: .market,
            sizingMode: .notional,
            allowsFractionalShares: false,
            seed: fractionalHoldingSeed
        )
        wholeSellStore.setSimpleInputText("100")
        XCTAssertEqual(wholeSellStore.validation.firstIssue?.kind, .sellExceedsPosition)

        let ehSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let ehStore = TradeStore(
            symbol: "AAPL",
            side: .buy,
            orderType: .market,
            extendedHours: true,
            sizingMode: .notional,
            seed: ehSeed
        )
        ehStore.setSimpleInputText("1000")
        let ehWire = ehStore.resolvedSubmissionDraft(for: ehStore.draft)
        XCTAssertEqual(ehStore.estimatedQuantity, Decimal(string: ehWire.quantityText))
        ehStore.toggleSizingMode()
        XCTAssertTrue(ehStore.validation.canSubmit, "\(ehStore.validation.errors)")

        let sellDropSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            position: makePosition(quantity: "10", quantityAvailable: "10", marketValue: "1000.00", currentPrice: "100.00"),
            latestQuote: makeQuote(bid: 100.00, ask: 100.05),
            latestTrade: makeTrade(price: 100.00)
        )
        let sellDropStore = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: sellDropSeed)
        sellDropStore.setSimpleInputText("10")
        sellDropStore.toggleSizingMode()
        XCTAssertEqual(sellDropStore.sizingMode, .notional)
        XCTAssertEqual(sellDropStore.draft.notionalText, "1000")
        XCTAssertTrue(sellDropStore.validation.canSubmit, "\(sellDropStore.validation.errors)")

        sellDropStore.realtimeQuote = makeQuote(bid: 95.00, ask: 95.05)
        XCTAssertEqual(sellDropStore.estimatedQuantity, Decimal(string: "10.5263"))
        XCTAssertEqual(sellDropStore.validation.firstIssue?.kind, .sellExceedsPosition)
        XCTAssertFalse(sellDropStore.validation.canSubmit)
        XCTAssertTrue(sellDropStore.validation.exceedsAvailableSize)

        sellDropStore.toggleSizingMode()
        XCTAssertEqual(sellDropStore.sizingMode, .shares)
        XCTAssertEqual(sellDropStore.draft.quantityText, "10")
        XCTAssertTrue(sellDropStore.validation.canSubmit, "\(sellDropStore.validation.errors)")
    }

    func testShortCoverBuyAndLockedLongPositionBehavior() {
        let shortCoverSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            position: makePosition(quantity: "-10", quantityAvailable: "-10", side: "short"),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let coverStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: shortCoverSeed)
        coverStore.draft.limitPriceText = "100"
        coverStore.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 2, maxMarginBuyQuantity: 5), for: coverStore.orderLimitsRequest)

        coverStore.setSimpleInputText("5")
        XCTAssertTrue(coverStore.isClosingShortPosition)
        XCTAssertTrue(coverStore.validation.canSubmit, "\(coverStore.validation.errors)")

        coverStore.setSimpleInputText("10")
        XCTAssertTrue(coverStore.isClosingShortPosition)
        XCTAssertTrue(coverStore.validation.canSubmit, "\(coverStore.validation.errors)")

        coverStore.setSimpleInputText("12")
        XCTAssertFalse(coverStore.isClosingShortPosition)
        XCTAssertEqual(coverStore.validation.firstIssue?.kind, .buyExceedsBuyingPower)

        coverStore.setSimpleInputText("5")
        coverStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(coverStore.draft.quantityText, "10")

        let lockedLongSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: false, shortable: true),
            position: makePosition(quantity: "10", quantityAvailable: "0"),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let lockedStore = TradeStore(symbol: "AAPL", side: .sell, orderType: .limit, sizingMode: .shares, seed: lockedLongSeed)
        lockedStore.draft.limitPriceText = "100"
        XCTAssertNil(lockedStore.orderLimitsRequest)
    }

    func testLoadOrderLimitsHandlesCancellationOutOfOrderAccountSwitchAndErrors() async throws {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.draft.limitPriceText = "100"
        let req100 = try XCTUnwrap(store.orderLimitsRequest)

        let session = ScriptedOrderLimitsSession()
        var currentAccount = "acct-lb-1"

        session.setResponse(BrokerOrderLimits(maxCashBuyQuantity: 11, maxMarginBuyQuantity: 22), forPrice: 100, gated: true)

        let firstTask = Task {
            await store.loadOrderLimits(
                for: req100,
                accountID: currentAccount,
                isEnabled: true,
                session: session,
                debounce: .zero,
                currentAccountID: { currentAccount }
            )
        }
        try await Task.sleep(for: .milliseconds(20))
        session.setResponse(BrokerOrderLimits(maxCashBuyQuantity: 33, maxMarginBuyQuantity: 44), forPrice: 100, gated: false)
        await store.loadOrderLimits(
            for: req100,
            accountID: currentAccount,
            isEnabled: true,
            session: session,
            debounce: .zero,
            currentAccountID: { currentAccount }
        )
        XCTAssertEqual(store.activeOrderLimits?.maxCashBuyQuantity, 33)

        session.releaseGate()
        await firstTask.value
        XCTAssertEqual(store.activeOrderLimits?.maxCashBuyQuantity, 33)

        store.setActiveAccountID("acct-lb-2")
        currentAccount = "acct-lb-2"
        XCTAssertNil(store.activeOrderLimits)

        await store.loadOrderLimits(
            for: req100,
            accountID: currentAccount,
            isEnabled: true,
            session: session,
            debounce: .zero,
            currentAccountID: { currentAccount }
        )
        XCTAssertNotNil(store.activeOrderLimits)
        session.setFailure(APIClientError.emptyResponse)
        await store.loadOrderLimits(
            for: req100,
            accountID: currentAccount,
            isEnabled: true,
            session: session,
            debounce: .zero,
            currentAccountID: { currentAccount }
        )
        XCTAssertNil(store.activeOrderLimits)

        session.setFailure(nil)
        let callsBefore = session.callCount
        let cancelledTask = Task {
            await store.loadOrderLimits(
                for: req100,
                accountID: currentAccount,
                isEnabled: true,
                session: session,
                debounce: .milliseconds(300),
                currentAccountID: { currentAccount }
            )
        }
        try await Task.sleep(for: .milliseconds(20))
        cancelledTask.cancel()
        await cancelledTask.value
        XCTAssertEqual(session.callCount, callsBefore)
    }

    func testLongbridgeOrderLimitsWireFormat() throws {
        let request = EstimateLongbridgeOrderLimitsRequestDTO(identityID: "id-1", symbol: "TSLA", side: .sell, price: Decimal(string: "357.5")!)
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: String]
        XCTAssertEqual(body, ["identityId": "id-1", "symbol": "TSLA", "side": "ORDER_SIDE_SELL", "price": "357.5"])

        let json = #"{"limits":{"maxCashBuyQty":"0","maxMarginBuyQty":"105"}}"#
        let response = try JSONDecoder().decode(EstimateLongbridgeOrderLimitsResponseDTO.self, from: Data(json.utf8))
        XCTAssertEqual(response.toModel(), BrokerOrderLimits(maxCashBuyQuantity: 0, maxMarginBuyQuantity: 105, maxShortQuantity: nil))
    }

    func testSpotSellQuickFillDoesNotOpenShortPositionWhenHoldingZeroShares() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: true, shortable: true),
            position: nil,
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)

        XCTAssertFalse(store.isMarginEnabled)
        XCTAssertTrue(store.canToggleMarginMode)
        XCTAssertFalse(store.quickFillAvailable)
        XCTAssertNil(store.sellQuickFillQuantityBase)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "")
        XCTAssertNil(store.activeQuickFillPercent)

        store.setSimpleInputText("5")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .sellExceedsPosition)

        store.setMarginEnabled(true)
        XCTAssertTrue(store.isShortSellModeActive)
        XCTAssertTrue(store.quickFillAvailable)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "194")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testBuyQuickFillUsesCashBuyingPowerWithoutMarginAndToggleUnlocksMargin() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "8000.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        XCTAssertFalse(store.isMarginEnabled)
        XCTAssertTrue(store.canToggleMarginMode)
        XCTAssertEqual(store.cashBuyingPower, Decimal(8000))
        XCTAssertEqual(store.buyingPower, Decimal(8000))
        XCTAssertEqual(store.accountBuyingPower, Decimal(20000))

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "8000")
        XCTAssertTrue(store.validation.canSubmit)

        store.setSimpleInputText("12000")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)

        store.setMarginEnabled(true)
        XCTAssertEqual(store.buyingPower, Decimal(20000))
        XCTAssertTrue(store.validation.canSubmit)
        let snapshot = TradeOrderConfirmationSnapshot(store: store, environment: .paper)
        XCTAssertTrue(snapshot.usesMarginBuyingPower)

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "20000")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testShortCoverBuyIsAllowedEvenWhenCashBuyingPowerIsInsufficient() {
        let shortPosition = makePosition(
            quantity: "-10",
            quantityAvailable: "-10",
            marketValue: "-1000.00",
            currentPrice: "100.00",
            side: "short"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00", cash: "200.00", nonMarginableBuyingPower: "200.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            position: shortPosition,
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)

        store.setSimpleInputText("10")
        XCTAssertFalse(store.isMarginEnabled)
        XCTAssertTrue(store.validation.canSubmit, "Covering an existing short position must never be blocked by cash-only guard")
    }

    func testNotionalBelowOneDollarIsRejectedAndZeroQuickFillDoesNotHighlightPercent() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "2.00", cash: "2.00", nonMarginableBuyingPower: "2.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        store.setSimpleInputText("0.50")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .notionalBelowMinimum)

        store.setSimpleInputText("1.50")
        store.fillQuickAmount(percent: Decimal(string: "0.25")!)
        XCTAssertNil(store.activeQuickFillPercent)
        XCTAssertEqual(store.draft.notionalText, "1.50")
    }

    func testSwitchingMarketMaxNotionalToLimitClampsAgainstResolvedLimitPrice() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 100.00, ask: 102.00),
            latestTrade: makeTrade(price: 101.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "1000")

        store.prepareLimitOrder()
        XCTAssertEqual(store.draft.orderType, .limit)
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertLessThanOrEqual(store.estimatedNotional ?? 0, Decimal(1000))
        XCTAssertTrue(store.validation.canSubmit)

        store.setLimitPriceText("")
        XCTAssertFalse(store.quickFillAvailable)
    }

    func testOptionBuyToCloseUsesClosingBuyingPowerWhenStockMarginCashIsNegative() {
        let store = OptionTradeStore(
            contractSymbol: "NVDA261218C00140000",
            initialIntent: .buyToClose,
            initialSnapshotModel: nil
        )
        let account = AlpacaAccount(
            id: "acct-opt",
            accountNumber: "123456",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: "15000.00",
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: nil,
            nonMarginableBuyingPower: "0.00",
            optionsBuyingPower: "2000.00",
            bodDtbp: nil,
            cash: "-500.00",
            accruedFees: nil,
            portfolioValue: "10000.00",
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "2",
            shortingEnabled: true,
            equity: "10000.00",
            lastEquity: "10000.00",
            longMarketValue: nil,
            shortMarketValue: nil,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: 2,
            optionsTradingLevel: 2,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
        let shortOpt = Holding(
            assetID: "opt-1",
            symbol: "NVDA261218C00140000",
            exchange: "OPRA",
            assetClass: "us_option",
            assetMarginable: false,
            quantity: "-2",
            quantityAvailable: "-2",
            averageEntryPrice: "4.00",
            side: "short",
            marketValue: "-800.00",
            costBasis: "-800.00",
            unrealizedPL: "0.00",
            unrealizedPLPC: "0.00",
            unrealizedIntradayPL: "0.00",
            unrealizedIntradayPLPC: "0.00",
            currentPrice: "4.00",
            lastDayPrice: "4.00",
            changeToday: "0.00"
        )

        store.configureForTesting(account: account, position: shortOpt)
        store.setLimitPriceText("4.00")
        XCTAssertEqual(store.optionsBuyingPower, Decimal(2000))
        XCTAssertEqual(store.maxContractsAvailable, 2)

        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "2")
        XCTAssertTrue(store.validation.canSubmit)

        store.intent = .buyToOpen
        XCTAssertEqual(store.optionsBuyingPower, Decimal(0))
        XCTAssertEqual(store.maxContractsAvailable, 0)
    }

    func testNegativeCashAccountDisablesBuyQuickFillInsteadOfBorrowingMargin() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "45000.00", cash: "-2500.00", nonMarginableBuyingPower: "0.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        XCTAssertEqual(store.cashBuyingPower, Decimal(0))
        XCTAssertFalse(store.quickFillAvailable)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "")
    }

    func testSellMaxInNotionalModeLiquidatesExactAvailableShares() {
        let position = makePosition(
            quantity: "64.5",
            quantityAvailable: "64.5",
            marketValue: "6450.00",
            currentPrice: "100.00"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: true),
            position: position,
            latestQuote: makeQuote(bid: 100.00, ask: 100.05),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .notional, seed: seed)

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertEqual(store.draft.quantityText, "64.5")
        XCTAssertEqual(store.draft.notionalText, "")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testBidirectionalNotionalAndSharesEstimationAndToggle() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.90, ask: 200.00),
            latestTrade: makeTrade(price: 199.95)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        store.setSimpleInputText("500")
        XCTAssertEqual(store.estimatedNotional, Decimal(500))
        XCTAssertEqual(store.estimatedQuantity, Decimal(string: "2.5"))

        store.toggleSizingMode()
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertEqual(store.draft.quantityText, "2.5")
        XCTAssertEqual(store.draft.notionalText, "")
        XCTAssertEqual(store.estimatedNotional, Decimal(500))

        store.toggleSizingMode()
        XCTAssertEqual(store.sizingMode, .notional)
        XCTAssertEqual(store.draft.notionalText, "500")
        XCTAssertEqual(store.draft.quantityText, "")
    }

    func testTradeInputFormatSanitizeDropsFractionForWholeNumberFields() {
        XCTAssertEqual(TradeInputFormat.sanitize("10.5", maxFractionDigits: 0), "10")
        XCTAssertEqual(TradeInputFormat.sanitize("1,5", maxFractionDigits: 0), "1")
        XCTAssertEqual(TradeInputFormat.sanitize("12.", maxFractionDigits: 0), "12")
        XCTAssertEqual(TradeInputFormat.sanitize("10.5", maxFractionDigits: 6), "10.5")
        XCTAssertEqual(TradeInputFormat.sanitizePrice("12.345"), "12.34")
        XCTAssertEqual(TradeInputFormat.sanitizePrice("0,12345"), "0.1234")
    }

    func testTradeInputFormatKeyApplicationAndDisplayGrouping() {
        var text = ""
        text = TradeInputFormat.applyKey(.digit("1"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("2"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("3"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("4"), to: text, maxFractionDigits: 2)
        XCTAssertEqual(text, "1234")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(text), "1,234")

        text = TradeInputFormat.applyKey(.decimal, to: text, maxFractionDigits: 2)
        XCTAssertEqual(text, "1234.")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(text), "1,234.")

        XCTAssertEqual(TradeInputFormat.applyKey(.decimal, to: text, maxFractionDigits: 2), "1234.")

        text = TradeInputFormat.applyKey(.digit("5"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("6"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("7"), to: text, maxFractionDigits: 2)
        XCTAssertEqual(text, "1234.56")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(text), "1,234.56")

        XCTAssertEqual(TradeInputFormat.applyKey(.decimal, to: "5", maxFractionDigits: 0), "5")

        XCTAssertEqual(TradeInputFormat.applyKey(.decimal, to: "", maxFractionDigits: 2), "0.")

        XCTAssertEqual(TradeInputFormat.applyKey(.clear, to: text, maxFractionDigits: 2), "")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(""), "0")

        let maxedNotional = TradeInputFormat.applyKey(
            .digit("9"),
            to: "99999999",
            maxIntegerDigits: TradeInputLimit.notionalMaxIntegerDigits,
            maxFractionDigits: 2,
            maxTotalDigits: TradeInputLimit.notionalMaxTotalDigits
        )
        XCTAssertEqual(maxedNotional, "99999999")

        let maxedPrice = TradeInputFormat.applyKey(
            .digit("5"),
            to: "999999",
            maxIntegerDigits: TradeInputLimit.priceMaxIntegerDigits,
            maxFractionDigits: 2,
            maxTotalDigits: TradeInputLimit.priceMaxTotalDigits
        )
        XCTAssertEqual(maxedPrice, "999999")

        let maxedShares = TradeInputFormat.applyKey(
            .digit("9"),
            to: "1234.567891",
            maxIntegerDigits: TradeInputLimit.sharesMaxIntegerDigits,
            maxFractionDigits: 6,
            maxTotalDigits: TradeInputLimit.sharesMaxTotalDigits
        )
        XCTAssertEqual(maxedShares, "1234.567891")
    }

    func testAssetDetailTradeBarScrollVisibilityBehavior() {
        let tracker = AssetDetailTradeBarScrollTracker()
        XCTAssertTrue(tracker.isVisible)

        XCTAssertNil(tracker.update(offsetY: 0, maxOffsetY: 600, isUserDriven: true))
        XCTAssertTrue(tracker.isVisible)

        XCTAssertNil(tracker.update(offsetY: 18, maxOffsetY: 600, isUserDriven: true))
        XCTAssertTrue(tracker.isVisible)

        XCTAssertEqual(tracker.update(offsetY: 50, maxOffsetY: 600, isUserDriven: true), false)
        XCTAssertFalse(tracker.isVisible)

        XCTAssertNil(tracker.update(offsetY: 600, maxOffsetY: 600, isUserDriven: true))
        XCTAssertNil(tracker.update(offsetY: 640, maxOffsetY: 600, isUserDriven: true))
        XCTAssertNil(tracker.update(offsetY: 605, maxOffsetY: 600, isUserDriven: true))
        XCTAssertFalse(tracker.isVisible)

        XCTAssertEqual(tracker.update(offsetY: 580, maxOffsetY: 600, isUserDriven: true), true)
        XCTAssertTrue(tracker.isVisible)

        XCTAssertNil(tracker.update(offsetY: -45, maxOffsetY: 600, isUserDriven: true))
        XCTAssertTrue(tracker.isVisible)

        XCTAssertNil(tracker.update(offsetY: 20, maxOffsetY: 600, isUserDriven: true))
        XCTAssertEqual(tracker.update(offsetY: 80, maxOffsetY: 600, isUserDriven: true), false)
        XCTAssertEqual(tracker.update(offsetY: 0, maxOffsetY: 600, isUserDriven: false), true)
        XCTAssertTrue(tracker.isVisible)
    }

    func testLimitOrderPriceSteppingAndTimeInForceRules() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.02),
            latestTrade: makeTrade(price: 200.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        store.prepareLimitOrder()
        XCTAssertEqual(store.draft.orderType, .limit)
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertEqual(store.draft.limitPriceText, "200")
        XCTAssertEqual(store.limitPriceDeltaFraction ?? 1, 0, accuracy: 0.0001)

        store.stepLimitPrice(steps: 1)
        XCTAssertEqual(store.draft.limitPriceText, "200.01")
        store.stepLimitPrice(steps: -2)
        XCTAssertEqual(store.draft.limitPriceText, "199.99")

        store.setLimitPriceText("0.50")
        store.stepLimitPrice(steps: 1)
        XCTAssertEqual(store.draft.limitPriceText, "0.5001")

        store.setLimitPriceText("200")
        store.setLimitQuantityText("2.75")
        store.setTimeInForce(.gtc)
        XCTAssertEqual(store.draft.timeInForce, .gtc)
        XCTAssertEqual(store.draft.quantityText, "2")
        XCTAssertEqual(store.maxShareInputScale, 0)
        XCTAssertTrue(store.validation.canSubmit, "GTC whole-share limit order must be valid: \(store.validation.errors)")

        store.setExtendedHours(true)
        XCTAssertTrue(store.draft.extendedHours)
        XCTAssertTrue(store.validation.canSubmit, "Extended hours limit order must be valid: \(store.validation.errors)")

        store.prepareMarketOrder()
        XCTAssertEqual(store.draft.orderType, .market)
        XCTAssertTrue(store.draft.extendedHours)
        XCTAssertEqual(store.draft.limitPriceText, "")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testLimitOrderTakeProfitStopLossStoreWorkflow() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.02),
            latestTrade: makeTrade(price: 200.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.setLimitPriceText("200")
        store.setLimitQuantityText("3.5")
        store.setExtendedHours(true)

        XCTAssertTrue(store.canUseTakeProfitStopLoss)

        store.setTakeProfitStopLossEnabled(true)
        XCTAssertTrue(store.draft.takeProfitStopLossEnabled)
        XCTAssertFalse(store.draft.extendedHours)
        XCTAssertEqual(store.draft.quantityText, "3")
        XCTAssertEqual(store.maxShareInputScale, 0)
        XCTAssertEqual(store.validation.firstIssue?.kind, .missingTakeProfitOrStopLoss)

        store.setExtendedHours(true)
        XCTAssertFalse(store.draft.extendedHours)

        store.applyTakeProfitPreset(percent: Decimal(string: "0.10")!)
        store.applyStopLossPreset(percent: Decimal(string: "0.05")!)
        XCTAssertEqual(store.draft.takeProfitPriceText, "220")
        XCTAssertEqual(store.draft.stopLossPriceText, "190")
        XCTAssertTrue(store.isTakeProfitPresetSelected(Decimal(string: "0.10")!))
        XCTAssertTrue(store.isStopLossPresetSelected(Decimal(string: "0.05")!))
        XCTAssertEqual(store.estimatedTakeProfitPnL, Decimal(60))
        XCTAssertEqual(store.estimatedStopLossPnL, Decimal(-30))
        XCTAssertEqual(store.takeProfitStopLossRiskRewardRatio, Decimal(2))
        XCTAssertTrue(store.validation.canSubmit, "Bracket limit order should be valid: \(store.validation.errors)")

        store.stepTakeProfitPrice(steps: 1)
        XCTAssertEqual(store.draft.takeProfitPriceText, "220.01")
        store.stepStopLossPrice(steps: -1)
        XCTAssertEqual(store.draft.stopLossPriceText, "189.99")

        store.prepareMarketOrder()
        XCTAssertFalse(store.draft.takeProfitStopLossEnabled)
    }

    func testWholeSharePreferenceFloorsQuickFillAndAllowsSellMaxDustLiquidation() {
        let buySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.00),
            latestTrade: makeTrade(price: 200.00)
        )
        let buyStore = TradeStore(
            symbol: "AAPL",
            side: .buy,
            orderType: .limit,
            sizingMode: .shares,
            allowsFractionalShares: false,
            seed: buySeed
        )
        buyStore.setLimitPriceText("200")
        XCTAssertEqual(buyStore.maxShareInputScale, 0)
        XCTAssertFalse(buyStore.canUseNotionalSizing)

        buyStore.fillQuickAmount(percent: Decimal(string: "0.50")!)
        XCTAssertEqual(buyStore.draft.quantityText, "2")
        XCTAssertTrue(buyStore.validation.canSubmit)

        buyStore.prepareMarketOrder()
        XCTAssertTrue(buyStore.canUseNotionalSizing)
        XCTAssertEqual(buyStore.maxShareInputScale, 0)
        buyStore.fillQuickAmount(percent: Decimal(string: "0.50")!)
        XCTAssertEqual(buyStore.draft.quantityText, "2")
        buyStore.toggleSizingMode()
        XCTAssertEqual(buyStore.sizingMode, .notional)

        buyStore.setSimpleInputText("550")
        XCTAssertEqual(buyStore.estimatedQuantity, Decimal(2))
        let wireWhole = buyStore.resolvedSubmissionDraft(for: buyStore.draft)
        XCTAssertEqual(wireWhole.quantityText, "2")
        XCTAssertEqual(wireWhole.notionalText, "")
        XCTAssertTrue(buyStore.validation.canSubmit)

        buyStore.setSimpleInputText("1000")
        XCTAssertEqual(buyStore.estimatedQuantity, Decimal(4))
        XCTAssertEqual(buyStore.resolvedSubmissionDraft(for: buyStore.draft).quantityText, "4")

        buyStore.setSimpleInputText("100")
        XCTAssertEqual(buyStore.estimatedQuantity, Decimal(0))
        XCTAssertEqual(buyStore.validation.firstIssue?.kind, .notionalBelowOneShare)
        XCTAssertFalse(buyStore.validation.canSubmit)

        let sellSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            position: makePosition(quantity: "10.3542", quantityAvailable: "10.3542", currentPrice: "200.00"),
            latestQuote: makeQuote(bid: 200.00, ask: 200.02),
            latestTrade: makeTrade(price: 200.00)
        )
        let sellStore = TradeStore(
            symbol: "AAPL",
            side: .sell,
            orderType: .market,
            sizingMode: .shares,
            allowsFractionalShares: false,
            seed: sellSeed
        )
        XCTAssertTrue(sellStore.canLiquidateFractionalPositionOnSellMax)

        sellStore.fillQuickAmount(percent: Decimal(string: "0.50")!)
        XCTAssertEqual(sellStore.draft.quantityText, "5")

        sellStore.fillQuickAmount(percent: Decimal(string: "1.0")!)
        XCTAssertEqual(sellStore.draft.quantityText, "10.3542")
        XCTAssertTrue(sellStore.validation.canSubmit)
    }

    func testTypedDecimalCanOptIntoFractionalShares() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.00),
            latestTrade: makeTrade(price: 200.00)
        )
        let store = TradeStore(symbol: "AAPL", sizingMode: .shares, allowsFractionalShares: false, seed: seed)
        XCTAssertEqual(store.maxShareInputScale, 0)
        XCTAssertEqual(store.manualShareInputScale, 4)
        XCTAssertTrue(store.canEnableFractionalSharesByInput)

        store.setAllowsFractionalShares(true)
        store.setSimpleInputText("1.5")
        XCTAssertEqual(store.maxShareInputScale, 4)
        XCTAssertFalse(store.canEnableFractionalSharesByInput)
        XCTAssertTrue(store.validation.canSubmit)

        let wholeOnlySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: false)
        )
        let wholeOnly = TradeStore(symbol: "AAPL", allowsFractionalShares: false, seed: wholeOnlySeed)
        XCTAssertEqual(wholeOnly.manualShareInputScale, 0)
        XCTAssertFalse(wholeOnly.canEnableFractionalSharesByInput)

        let gtc = TradeStore(symbol: "AAPL", orderType: .limit, allowsFractionalShares: false, seed: seed)
        gtc.draft.timeInForce = .gtc
        XCTAssertFalse(gtc.canEnableFractionalSharesByInput)
    }

    func testOptionTradeStorePrecisionSteppingAndContractQuickFill() throws {
        let descriptor = OptionContractDescriptor(symbol: "NVDA261218C00140000")
        let payloadData = Data(#"{"latestQuote":{"bp":4.20,"ap":4.30,"bs":15,"as":20}}"#.utf8)
        let payload = try JSONDecoder().decode(AlpacaOptionSnapshotPayload.self, from: payloadData)
        let snapshot = AlpacaOptionSnapshot(contractSymbol: descriptor.symbol, payload: payload)
        let snapshotModel = OptionDetailSnapshotModel(descriptor: descriptor, snapshot: snapshot)
        let store = OptionTradeStore(
            contractSymbol: "NVDA261218C00140000",
            initialIntent: .buyToOpen,
            initialSnapshotModel: snapshotModel
        )

        let account = AlpacaAccount(
            id: "acct-opt",
            accountNumber: "123456",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: "1500.00",
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: nil,
            nonMarginableBuyingPower: nil,
            optionsBuyingPower: "1500.00",
            bodDtbp: nil,
            cash: "1500.00",
            accruedFees: nil,
            portfolioValue: "1500.00",
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "2",
            shortingEnabled: true,
            equity: "1500.00",
            lastEquity: "1500.00",
            longMarketValue: nil,
            shortMarketValue: nil,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: 2,
            optionsTradingLevel: 2,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
        store.configureForTesting(
            account: account,
            position: makePosition(symbol: "NVDA261218C00140000", quantity: "5", quantityAvailable: "4"),
            underlyingPosition: makePosition(symbol: "NVDA", quantity: "250", quantityAvailable: "250")
        )

        store.configureForTesting(account: account, requiresCashBuyingPower: true)
        XCTAssertEqual(store.optionsBuyingPower, 1_500)
        store.configureForTesting(
            account: account,
            position: makePosition(symbol: "NVDA261218C00140000", quantity: "5", quantityAvailable: "4"),
            underlyingPosition: makePosition(symbol: "NVDA", quantity: "250", quantityAvailable: "250")
        )

        XCTAssertEqual(store.midPrice, Decimal(string: "4.25"))
        XCTAssertEqual(store.draft.limitPriceText, "4.25")
        XCTAssertEqual(store.limitPriceDeltaFraction ?? 1, 0, accuracy: 0.0001)

        store.stepLimitPrice(steps: 5)
        XCTAssertEqual(store.draft.limitPriceText, "4.3")
        XCTAssertGreaterThan(store.limitPriceDeltaFraction ?? 0, 0)

        XCTAssertEqual(store.maxContractsAvailable, 3)
        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "3")
        XCTAssertEqual(store.estimatedNotional, Decimal(1290))
        XCTAssertTrue(store.validation.canSubmit, "Buy to Open Max should pass: \(store.validation.errors)")

        store.intent = .sellToClose
        XCTAssertEqual(store.maxContractsAvailable, 4)
        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "4")
        XCTAssertTrue(store.validation.canSubmit, "Sell to Close Max should pass: \(store.validation.errors)")

        store.intent = .sellToOpen
        XCTAssertEqual(store.maxContractsAvailable, 2)
        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "2")
        XCTAssertTrue(store.validation.canSubmit, "Covered Call Max should pass: \(store.validation.errors)")
    }

    func testOptionPayoffEngineStandardUSOptionCurves() {
        let longCall = OptionPayoffSpec(
            contractType: .call,
            side: .long,
            strike: 200,
            premium: 10,
            contracts: 2,
            underlyingPrice: 205
        )
        let lcMetrics = OptionPayoffEngine.computeMetrics(for: longCall)
        XCTAssertEqual(lcMetrics.breakeven ?? 0, 210, accuracy: 0.0001)
        XCTAssertEqual(lcMetrics.maxProfit, .unlimited)
        XCTAssertEqual(lcMetrics.maxLoss, .finite(-2000))
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: longCall, at: 180), -2000, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: longCall, at: 210), 0, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: longCall, at: 225), 3000, accuracy: 0.001)

        let shortPut = OptionPayoffSpec(
            contractType: .put,
            side: .short,
            strike: 100,
            premium: 4,
            contracts: 1,
            underlyingPrice: 102
        )
        let spMetrics = OptionPayoffEngine.computeMetrics(for: shortPut)
        XCTAssertEqual(spMetrics.breakeven ?? 0, 96, accuracy: 0.0001)
        XCTAssertEqual(spMetrics.maxProfit, .finite(400))
        XCTAssertEqual(spMetrics.maxLoss, .finite(-9600))
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: shortPut, at: 110), 400, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: shortPut, at: 96), 0, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: shortPut, at: 0), -9600, accuracy: 0.001)

        let longPut = OptionPayoffSpec(contractType: .put, side: .long, strike: 50, premium: 3, contracts: 1)
        let lpMetrics = OptionPayoffEngine.computeMetrics(for: longPut)
        XCTAssertEqual(lpMetrics.breakeven ?? 0, 47, accuracy: 0.0001)
        XCTAssertEqual(lpMetrics.maxProfit, .finite(4700))
        XCTAssertEqual(lpMetrics.maxLoss, .finite(-300))

        let shortCall = OptionPayoffSpec(contractType: .call, side: .short, strike: 150, premium: 5, contracts: 1)
        let scMetrics = OptionPayoffEngine.computeMetrics(for: shortCall)
        XCTAssertEqual(scMetrics.breakeven ?? 0, 155, accuracy: 0.0001)
        XCTAssertEqual(scMetrics.maxProfit, .finite(500))
        XCTAssertEqual(scMetrics.maxLoss, .unlimited)

        let vertices = OptionPayoffEngine.exactVertices(spec: longCall, metrics: lcMetrics)
        XCTAssertTrue(vertices.contains { abs($0.price - 210) < 1e-4 && abs($0.pnl) < 1e-4 })
        XCTAssertTrue(vertices.contains { abs($0.price - 200) < 1e-4 })
    }
}

final class OrderPerformanceLedgerTests: XCTestCase {
    private func makeOrder(
        id: String,
        symbol: String = "AAPL",
        assetClass: String = "us_equity",
        side: String,
        positionIntent: String? = nil,
        status: String = "filled",
        quantity: String? = nil,
        filledQuantity: String,
        filledAveragePrice: String?,
        limitPrice: String? = nil,
        filledAt: String?
    ) -> AlpacaOrder {
        AlpacaOrder(
            id: id,
            clientOrderID: nil,
            createdAt: filledAt,
            updatedAt: filledAt,
            submittedAt: filledAt,
            filledAt: filledAt,
            expiredAt: nil,
            canceledAt: nil,
            failedAt: nil,
            replacedAt: nil,
            replacedBy: nil,
            replaces: nil,
            assetID: nil,
            symbol: symbol,
            assetClass: assetClass,
            quantity: quantity ?? filledQuantity,
            filledQuantity: filledQuantity,
            filledAveragePrice: filledAveragePrice,
            notional: nil,
            orderClass: nil,
            orderType: limitPrice == nil ? "market" : "limit",
            side: side,
            type: limitPrice == nil ? "market" : "limit",
            positionIntent: positionIntent,
            timeInForce: "day",
            limitPrice: limitPrice,
            stopPrice: nil,
            status: status,
            extendedHours: false,
            legs: nil,
            trailPercent: nil,
            trailPrice: nil,
            highWaterMark: nil,
            subtag: nil,
            source: nil,
            expiresAt: nil
        )
    }

    func testSharesBackingOtherCallsAndSalesCannotCoverAnotherCall() throws {
        let call = "AAPL261218C00300000"
        func holding(_ json: String) throws -> Holding {
            try JSONDecoder().decode(Holding.self, from: Data(json.utf8))
        }
        func sell(_ symbol: String, _ quantity: String?, filled: String = "0", intent: String? = nil) -> AlpacaOrder {
            makeOrder(
                id: UUID().uuidString, symbol: symbol, assetClass: symbol == "AAPL" ? "us_equity" : "us_option", side: "sell",
                positionIntent: intent, status: "new", quantity: quantity, filledQuantity: filled, filledAveragePrice: nil, filledAt: nil
            )
        }
        func shares(_ positions: [Holding], _ orders: [AlpacaOrder] = []) -> Decimal? {
            OrderPositionEffect.uncommittedShares(of: "AAPL", held: 500, positions: positions, openOrders: orders)
        }
        let stock = try holding(#"{"symbol":"AAPL","qty":"500","side":"long"}"#)
        let shortCall = try holding(#"{"symbol":"\#(call)","qty":"-1","side":"short"}"#)
        let longCall = try holding(#"{"symbol":"\#(call)","qty":"1","side":"long"}"#)
        let combinedStock = try holding(#"{"symbol":"AAPL","qty_available":"100","side":"unknown","close_restricted":true}"#)
        let combinedCall = try holding(#"{"symbol":"\#(call)","qty_available":"1","side":"unknown","close_restricted":true}"#)
        let unreadable = try holding(#"{"symbol":"AAPL","side":"unknown","close_restricted":true}"#)

        XCTAssertEqual(shares([stock]), 500)
        XCTAssertEqual(shares([stock, shortCall]), 400)
        XCTAssertEqual(shares([stock, combinedStock, combinedCall]), 500)
        XCTAssertEqual(shares([stock, combinedCall]), 400)
        XCTAssertNil(shares([stock, unreadable]))
        XCTAssertEqual(shares([stock], [sell("AAPL", "150", filled: "50"), sell(call, "2", intent: "sell_to_open")]), 200)
        XCTAssertEqual(shares([stock, longCall], [sell(call, "1", intent: "sell_to_close")]), 500)
        XCTAssertEqual(shares([stock, longCall], [sell(call, "1"), sell(call, "1")]), 400)
        XCTAssertEqual(shares([stock], [sell("MSFT", "100"), sell("AAPL261218P00300000", "1")]), 500)
        XCTAssertNil(shares([stock], [sell("AAPL", "0")]))
        var adjusted = sell("AAPL", "1", intent: "sell_to_open")
        adjusted.nonstandard = true
        XCTAssertNil(shares([stock], [adjusted]))
    }

    func testFIFORealizedPLAcrossMultipleBuyLotsIgnoresLivePrice() {
        let buy1 = makeOrder(
            id: "buy-1",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "5",
            filledAveragePrice: "180.00",
            filledAt: "2026-10-01T14:30:00Z"
        )
        let buy2 = makeOrder(
            id: "buy-2",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "5",
            filledAveragePrice: "190.00",
            filledAt: "2026-10-02T14:30:00Z"
        )
        let sell = makeOrder(
            id: "sell-1",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "8",
            filledAveragePrice: "200.00",
            filledAt: "2026-10-05T15:00:00Z"
        )
        let history = [sell, buy2, buy1]

        let sellSnap = OrderPerformanceSnapshot.resolve(
            order: sell,
            symbolOrders: history,
            currentPrice: Decimal(999),
            currentPositionQuantity: Decimal(2)
        )
        guard case .realized(let sellMetrics) = sellSnap else {
            return XCTFail("Expected .realized for closing sell, got \(String(describing: sellSnap))")
        }
        XCTAssertFalse(sellMetrics.isShort)
        XCTAssertEqual(sellMetrics.matchedQuantity, Decimal(8))
        XCTAssertEqual(sellMetrics.avgEntryPrice, Decimal(string: "183.75"))
        XCTAssertEqual(sellMetrics.avgExitPrice, Decimal(200))
        XCTAssertEqual(sellMetrics.pnlAmount, Decimal(130))
        XCTAssertEqual(sellMetrics.pnlPercent, 130.0 / 1470.0, accuracy: 0.0001)

        let buy1Snap = OrderPerformanceSnapshot.resolve(
            order: buy1,
            symbolOrders: history,
            currentPrice: Decimal(999),
            currentPositionQuantity: Decimal(2)
        )
        guard case .realized(let buy1Metrics) = buy1Snap else {
            return XCTFail("Expected .realized for fully-closed buy, got \(String(describing: buy1Snap))")
        }
        XCTAssertEqual(buy1Metrics.avgEntryPrice, Decimal(180))
        XCTAssertEqual(buy1Metrics.avgExitPrice, Decimal(200))
        XCTAssertEqual(buy1Metrics.pnlAmount, Decimal(100))
        XCTAssertEqual(buy1Metrics.pnlPercent, 100.0 / 900.0, accuracy: 0.0001)

        let buy2Snap = OrderPerformanceSnapshot.resolve(
            order: buy2,
            symbolOrders: history,
            currentPrice: Decimal(205),
            currentPositionQuantity: Decimal(2)
        )
        guard case let .mixed(realized, unrealized) = buy2Snap else {
            return XCTFail("Expected .mixed for partially-closed buy, got \(String(describing: buy2Snap))")
        }
        XCTAssertEqual(realized.matchedQuantity, Decimal(3))
        XCTAssertEqual(realized.pnlAmount, Decimal(30))
        XCTAssertEqual(unrealized?.openQuantity, Decimal(2))
        XCTAssertEqual(unrealized?.pnlAmount, Decimal(30))
        XCTAssertEqual(unrealized?.marketValue, Decimal(410))
    }

    func testOpenBuyOrderShowsUnrealizedPL() {
        let buy = makeOrder(
            id: "buy-open",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "10",
            filledAveragePrice: "100.00",
            filledAt: "2026-10-10T15:00:00Z"
        )
        let snap = OrderPerformanceSnapshot.resolve(
            order: buy,
            symbolOrders: [buy],
            currentPrice: Decimal(112),
            currentPositionQuantity: Decimal(10)
        )
        guard case .unrealized(let metrics) = snap else {
            return XCTFail("Expected .unrealized for open buy, got \(String(describing: snap))")
        }
        XCTAssertFalse(metrics.isShort)
        XCTAssertEqual(metrics.openQuantity, Decimal(10))
        XCTAssertEqual(metrics.entryPrice, Decimal(100))
        XCTAssertEqual(metrics.currentPrice, Decimal(112))
        XCTAssertEqual(metrics.pnlAmount, Decimal(120))
        XCTAssertEqual(metrics.pnlPercent, 0.12, accuracy: 0.0001)
        XCTAssertEqual(metrics.marketValue, Decimal(1120))
    }

    func testShortOpenAndBuyToCoverRealizedPL() {
        let shortOpen = makeOrder(
            id: "short-1",
            side: "sell",
            positionIntent: "sell_to_open",
            filledQuantity: "10",
            filledAveragePrice: "100.00",
            filledAt: "2026-10-01T15:00:00Z"
        )

        let openShortSnap = OrderPerformanceSnapshot.resolve(
            order: shortOpen,
            symbolOrders: [shortOpen],
            currentPrice: Decimal(92),
            currentPositionQuantity: Decimal(-10)
        )
        guard case .unrealized(let openMetrics) = openShortSnap else {
            return XCTFail("Expected .unrealized for open short")
        }
        XCTAssertTrue(openMetrics.isShort)
        XCTAssertEqual(openMetrics.pnlAmount, Decimal(80))

        let cover = makeOrder(
            id: "cover-1",
            side: "buy",
            positionIntent: "buy_to_close",
            filledQuantity: "10",
            filledAveragePrice: "90.00",
            filledAt: "2026-10-02T15:00:00Z"
        )
        let coverSnap = OrderPerformanceSnapshot.resolve(
            order: cover,
            symbolOrders: [shortOpen, cover],
            currentPrice: Decimal(150),
            currentPositionQuantity: Decimal(0)
        )
        guard case .realized(let coverMetrics) = coverSnap else {
            return XCTFail("Expected .realized for short cover")
        }
        XCTAssertTrue(coverMetrics.isShort)
        XCTAssertEqual(coverMetrics.avgEntryPrice, Decimal(100))
        XCTAssertEqual(coverMetrics.avgExitPrice, Decimal(90))
        XCTAssertEqual(coverMetrics.pnlAmount, Decimal(100))
        XCTAssertEqual(coverMetrics.pnlPercent, 0.10, accuracy: 0.0001)
    }

    func testPositionIntentIsInferredWhenBrokerReportsOnlySide() {
        let open = makeOrder(id: "open", side: "sell", filledQuantity: "100", filledAveragePrice: "159.34", filledAt: "2026-10-01T15:00:00Z")
        let cover = makeOrder(id: "cover", side: "buy", filledQuantity: "100", filledAveragePrice: "150.00", filledAt: "2026-10-02T15:00:00Z")
        let buy = makeOrder(id: "buy", side: "buy", filledQuantity: "100", filledAveragePrice: "150.00", filledAt: "2026-09-01T15:00:00Z")

        XCTAssertEqual(OrderPositionEffect.intents(in: [open], held: ["AAPL": -100]), ["open": .sellToOpen])
        XCTAssertEqual(OrderPositionEffect.intents(in: [open], held: [:]), ["open": .sellToClose])
        XCTAssertEqual(OrderPositionEffect.intents(in: [cover, open], held: [:]), ["open": .sellToOpen, "cover": .buyToClose])
        XCTAssertEqual(OrderPositionEffect.intents(in: [open, buy], held: [:]), ["buy": .buyToOpen, "open": .sellToClose])
        XCTAssertEqual(OrderPositionEffect.intents(in: [cover], held: [:]), [:])
        XCTAssertEqual(OrderPositionEffect.intents(in: [open], held: nil), [:])

        let snapshot = OrderPerformanceSnapshot.resolve(
            order: cover,
            symbolOrders: [open, cover],
            currentPrice: Decimal(200),
            currentPositionQuantity: 0
        )
        guard case .realized(let metrics) = snapshot else {
            return XCTFail("Expected .realized for inferred short cover")
        }
        XCTAssertTrue(metrics.isShort)
        XCTAssertEqual(metrics.pnlAmount, Decimal(934))
    }

    func testReportedPositionIntentWinsAndWorkingOrdersUseHoldings() {
        let reported = makeOrder(id: "reported", side: "sell", positionIntent: "sell_to_open", filledQuantity: "10", filledAveragePrice: "100.00", filledAt: "2026-10-01T15:00:00Z")
        XCTAssertEqual(OrderPositionEffect.intents(in: [reported], held: ["AAPL": 50]), ["reported": .sellToOpen])

        let sell = makeOrder(id: "sell", side: "sell", status: "new", quantity: "10", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "100", filledAt: nil)
        let entry = makeOrder(id: "entry", side: "buy", status: "new", quantity: "10", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "90", filledAt: nil)
        XCTAssertEqual(OrderPositionEffect.intents(in: [sell], held: [:]), ["sell": .sellToOpen])
        XCTAssertEqual(OrderPositionEffect.intents(in: [sell], held: ["AAPL": 10]), ["sell": .sellToClose])
        XCTAssertEqual(OrderPositionEffect.intents(in: [sell], held: ["AAPL": 5]), [:])
        XCTAssertNil(OrderPositionEffect.intents(in: [sell, entry], held: [:])["sell"])
    }

    func testAmbiguousSameTimestampAndOpenOrderExposuresReturnNil() {
        let sameBuy = makeOrder(id: "b1", side: "buy", filledQuantity: "100", filledAveragePrice: "100", filledAt: "2026-10-01T15:00:00Z")
        let sameSell = makeOrder(id: "s1", side: "sell", filledQuantity: "100", filledAveragePrice: "101", filledAt: "2026-10-01T15:00:00Z")
        XCTAssertEqual(OrderPositionEffect.intents(in: [sameBuy, sameSell], held: [:]), [:])

        let crossBuy1 = makeOrder(id: "cb1", side: "buy", filledQuantity: "50", filledAveragePrice: "100", filledAt: "2026-10-01T15:00:00Z")
        let crossBuy2 = makeOrder(id: "cb2", side: "buy", filledQuantity: "50", filledAveragePrice: "101", filledAt: "2026-10-01T15:00:00Z")
        XCTAssertEqual(OrderPositionEffect.intents(in: [crossBuy1, crossBuy2], held: ["AAPL": 20]), [:])

        let sell80A = makeOrder(id: "s80a", side: "sell", status: "new", quantity: "80", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "110", filledAt: nil)
        let sell80B = makeOrder(id: "s80b", side: "sell", status: "new", quantity: "80", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "115", filledAt: nil)
        XCTAssertEqual(OrderPositionEffect.intents(in: [sell80A, sell80B], held: ["AAPL": 100]), [:])

        let sell40 = makeOrder(id: "s40", side: "sell", status: "new", quantity: "40", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "110", filledAt: nil)
        let sell60 = makeOrder(id: "s60", side: "sell", status: "new", quantity: "60", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "115", filledAt: nil)
        XCTAssertEqual(OrderPositionEffect.intents(in: [sell40, sell60], held: ["AAPL": 100]), ["s40": .sellToClose, "s60": .sellToClose])

        let sell150 = makeOrder(id: "s150", side: "sell", status: "new", quantity: "150", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "110", filledAt: nil)
        let buy50 = makeOrder(id: "b50", side: "buy", status: "new", quantity: "50", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "95", filledAt: nil)
        XCTAssertEqual(OrderPositionEffect.intents(in: [sell150, buy50], held: ["AAPL": 100]), [:])

        let notionalSell = AlpacaOrder(
            id: "nsell", clientOrderID: nil, createdAt: nil, updatedAt: nil, submittedAt: nil, filledAt: nil,
            expiredAt: nil, canceledAt: nil, failedAt: nil, replacedAt: nil, replacedBy: nil, replaces: nil,
            assetID: nil, symbol: "AAPL", assetClass: "us_equity", quantity: nil, filledQuantity: "0",
            filledAveragePrice: nil, notional: "5000", orderClass: nil, orderType: "market", side: "sell",
            type: "market", positionIntent: nil, timeInForce: "day", limitPrice: nil, stopPrice: nil,
            status: "new", extendedHours: false, legs: nil, trailPercent: nil, trailPrice: nil,
            highWaterMark: nil, subtag: nil, source: nil, expiresAt: nil
        )
        XCTAssertEqual(OrderPositionEffect.intents(in: [notionalSell], held: ["AAPL": 10]), [:])

        let partialFlip = makeOrder(id: "pf1", side: "sell", status: "partially_filled", quantity: "100", filledQuantity: "50", filledAveragePrice: "100", filledAt: "2026-10-01T15:00:00Z")
        XCTAssertEqual(OrderPositionEffect.intents(in: [partialFlip], held: ["AAPL": 30]), [:])

        let partialClose = makeOrder(id: "pc1", side: "sell", status: "partially_filled", quantity: "80", filledQuantity: "50", filledAveragePrice: "100", filledAt: "2026-10-01T15:00:00Z")
        XCTAssertEqual(OrderPositionEffect.intents(in: [partialClose], held: ["AAPL": 30]), ["pc1": .sellToClose])

        let contradictingReported = makeOrder(id: "cr", side: "sell", positionIntent: "sell_to_open", filledQuantity: "10", filledAveragePrice: "100", filledAt: "2026-10-01T15:00:00Z")
        let unresolvedAfterSplit = makeOrder(id: "us", side: "buy", filledQuantity: "10", filledAveragePrice: "100", filledAt: "2026-10-02T15:00:00Z")
        XCTAssertEqual(OrderPositionEffect.intents(in: [contradictingReported, unresolvedAfterSplit], held: ["AAPL": 100]), ["cr": .sellToOpen])

        let unfilledReplaced = makeOrder(id: "ur", side: "sell", status: "replaced", quantity: "10", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "100", filledAt: nil)
        let partialReplaced = makeOrder(id: "pr", side: "sell", status: "replaced", quantity: "10", filledQuantity: "4", filledAveragePrice: "100", filledAt: "2026-10-01T15:00:00Z")
        let replacementWorking = makeOrder(id: "rw", side: "sell", status: "new", quantity: "6", filledQuantity: "0", filledAveragePrice: nil, limitPrice: "101", filledAt: nil)
        XCTAssertEqual(
            OrderPositionEffect.intents(in: [unfilledReplaced, partialReplaced, replacementWorking], held: ["AAPL": 6]),
            ["pr": .sellToClose, "rw": .sellToClose]
        )

        let callLeg = AlpacaOrder(
            id: "leg-1", clientOrderID: nil, createdAt: "2026-10-01T15:00:00Z", updatedAt: "2026-10-01T15:00:00Z",
            submittedAt: "2026-10-01T15:00:00Z", filledAt: "2026-10-01T15:00:00Z",
            expiredAt: nil, canceledAt: nil, failedAt: nil, replacedAt: nil, replacedBy: nil, replaces: nil,
            assetID: nil, symbol: "AAPL261218C00200000", assetClass: "us_option", quantity: "2", filledQuantity: nil,
            filledAveragePrice: nil, notional: nil, orderClass: nil, orderType: "limit", side: "buy",
            type: "limit", positionIntent: nil, timeInForce: "day", limitPrice: nil, stopPrice: nil,
            status: "partially_filled", extendedHours: false, legs: nil, trailPercent: nil, trailPrice: nil,
            highWaterMark: nil, subtag: nil, source: nil, expiresAt: nil
        )
        let putLeg = AlpacaOrder(
            id: "leg-2", clientOrderID: nil, createdAt: "2026-10-01T15:00:00Z", updatedAt: "2026-10-01T15:00:00Z",
            submittedAt: "2026-10-01T15:00:00Z", filledAt: "2026-10-01T15:00:00Z",
            expiredAt: nil, canceledAt: nil, failedAt: nil, replacedAt: nil, replacedBy: nil, replaces: nil,
            assetID: nil, symbol: "AAPL261218C00210000", assetClass: "us_option", quantity: "2", filledQuantity: nil,
            filledAveragePrice: nil, notional: nil, orderClass: nil, orderType: "limit", side: "sell",
            type: "limit", positionIntent: nil, timeInForce: "day", limitPrice: nil, stopPrice: nil,
            status: "partially_filled", extendedHours: false, legs: nil, trailPercent: nil, trailPrice: nil,
            highWaterMark: nil, subtag: nil, source: nil, expiresAt: nil
        )
        let mleg = AlpacaOrder(
            id: "mleg-1", clientOrderID: nil, createdAt: "2026-10-01T15:00:00Z", updatedAt: "2026-10-01T15:00:00Z",
            submittedAt: "2026-10-01T15:00:00Z", filledAt: "2026-10-01T15:00:00Z",
            expiredAt: nil, canceledAt: nil, failedAt: nil, replacedAt: nil, replacedBy: nil, replaces: nil,
            assetID: nil, symbol: "AAPL", assetClass: "us_option", quantity: "2", filledQuantity: "1",
            filledAveragePrice: "1.50", notional: nil, orderClass: "mleg", orderType: "limit", side: "buy",
            type: "limit", positionIntent: nil, timeInForce: "day", limitPrice: "1.50", stopPrice: nil,
            status: "partially_filled", extendedHours: false, legs: [callLeg, putLeg], trailPercent: nil, trailPrice: nil,
            highWaterMark: nil, subtag: nil, source: nil, expiresAt: nil
        )
        let singleCall = makeOrder(
            id: "single-call",
            symbol: "AAPL261218C00200000",
            assetClass: "us_option",
            side: "sell",
            filledQuantity: "1",
            filledAveragePrice: "3.00",
            filledAt: "2026-10-02T15:00:00Z"
        )
        XCTAssertEqual(
            OrderPositionEffect.intents(in: [mleg, singleCall], held: [:]),
            ["single-call": .sellToClose]
        )
    }

    func testOptionContractMultiplierAppliedToRealizedPL() {
        let buyOpt = makeOrder(
            id: "opt-buy",
            symbol: "NVDA261218C00140000",
            assetClass: "us_option",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "2",
            filledAveragePrice: "4.00",
            filledAt: "2026-10-01T15:00:00Z"
        )
        let sellOpt = makeOrder(
            id: "opt-sell",
            symbol: "NVDA261218C00140000",
            assetClass: "us_option",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "2",
            filledAveragePrice: "5.50",
            filledAt: "2026-10-03T15:00:00Z"
        )

        let snap = OrderPerformanceSnapshot.resolve(
            order: sellOpt,
            symbolOrders: [buyOpt, sellOpt],
            currentPrice: Decimal(2),
            currentPositionQuantity: Decimal(0)
        )
        guard case .realized(let metrics) = snap else {
            return XCTFail("Expected .realized for closed option trade")
        }
        XCTAssertEqual(metrics.pnlAmount, Decimal(300))
        XCTAssertEqual(metrics.pnlPercent, 0.375, accuracy: 0.0001)
        XCTAssertEqual(metrics.filledNotional, Decimal(1100))
    }

    func testTruncatedHistorySeedsUnknownLotSoEarlySellsDoNotMatchLaterBuys() {
        let windowBuy = makeOrder(
            id: "window-buy",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "5",
            filledAveragePrice: "200.00",
            filledAt: "2026-10-01T15:00:00Z"
        )
        let windowSell = makeOrder(
            id: "window-sell",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "12",
            filledAveragePrice: "210.00",
            filledAt: "2026-10-02T15:00:00Z"
        )
        let history = [windowBuy, windowSell]

        let sellSnap = OrderPerformanceSnapshot.resolve(
            order: windowSell,
            symbolOrders: history,
            currentPrice: Decimal(220),
            currentPositionQuantity: Decimal(3),
            historyMayBeTruncated: true
        )
        guard case .realized(let sellMetrics) = sellSnap else {
            return XCTFail("Expected .realized for sell, got \(String(describing: sellSnap))")
        }
        XCTAssertEqual(sellMetrics.matchedQuantity, Decimal(2))
        XCTAssertEqual(sellMetrics.pnlAmount, Decimal(20))
        XCTAssertEqual(sellMetrics.avgEntryPrice, Decimal(200))

        let buySnap = OrderPerformanceSnapshot.resolve(
            order: windowBuy,
            symbolOrders: history,
            currentPrice: Decimal(220),
            currentPositionQuantity: Decimal(3),
            historyMayBeTruncated: true
        )
        guard case .mixed(let realized, let unrealized) = buySnap else {
            return XCTFail("Expected .mixed for buy, got \(String(describing: buySnap))")
        }
        XCTAssertEqual(realized.matchedQuantity, Decimal(2))
        XCTAssertEqual(realized.pnlAmount, Decimal(20))
        XCTAssertEqual(unrealized?.openQuantity, Decimal(3))
        XCTAssertEqual(unrealized?.pnlAmount, Decimal(60))

        XCTAssertNil(OrderPerformanceSnapshot.resolve(
            order: windowSell,
            symbolOrders: history,
            currentPrice: Decimal(220),
            currentPositionQuantity: nil,
            historyMayBeTruncated: true
        ))
    }

    func testTruncatedHistoryUnmatchedSellDoesNotFabricatePLOrCorruptLaterBuy() {
        let orphanSell = makeOrder(
            id: "old-sell",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "10",
            filledAveragePrice: "150.00",
            filledAt: "2026-09-01T15:00:00Z"
        )
        let laterBuy = makeOrder(
            id: "new-buy",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "10",
            filledAveragePrice: "200.00",
            filledAt: "2026-10-01T15:00:00Z"
        )

        let sellSnap = OrderPerformanceSnapshot.resolve(
            order: orphanSell,
            symbolOrders: [orphanSell, laterBuy],
            currentPrice: Decimal(210),
            currentPositionQuantity: Decimal(10)
        )
        XCTAssertNil(sellSnap)

        let buySnap = OrderPerformanceSnapshot.resolve(
            order: laterBuy,
            symbolOrders: [orphanSell, laterBuy],
            currentPrice: Decimal(210),
            currentPositionQuantity: Decimal(10)
        )
        guard case .unrealized(let buyMetrics) = buySnap else {
            return XCTFail("Expected .unrealized for later buy, got \(String(describing: buySnap))")
        }
        XCTAssertFalse(buyMetrics.isShort)
        XCTAssertEqual(buyMetrics.pnlAmount, Decimal(100))
    }

    func testOldBuyWithZeroLivePositionDoesNotShowPhantomUnrealizedPL() {
        let oldBuy = makeOrder(
            id: "stale-buy",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "10",
            filledAveragePrice: "100.00",
            filledAt: "2025-01-10T15:00:00Z"
        )
        let snap = OrderPerformanceSnapshot.resolve(
            order: oldBuy,
            symbolOrders: [oldBuy],
            currentPrice: Decimal(150),
            currentPositionQuantity: Decimal(0)
        )
        XCTAssertNil(snap)
    }

    func testWorkingLimitOrderShowsOpenPriceGap() {
        let limitBuy = makeOrder(
            id: "open-limit",
            side: "buy",
            status: "accepted",
            quantity: "5",
            filledQuantity: "0",
            filledAveragePrice: nil,
            limitPrice: "100.00",
            filledAt: nil
        )
        let snap = OrderPerformanceSnapshot.resolve(
            order: limitBuy,
            symbolOrders: [limitBuy],
            currentPrice: Decimal(105)
        )
        guard case let .openPriceGap(isLimit, targetPrice, currentPrice, gapPercent) = snap else {
            return XCTFail("Expected .openPriceGap")
        }
        XCTAssertTrue(isLimit)
        XCTAssertEqual(targetPrice, Decimal(100))
        XCTAssertEqual(currentPrice, Decimal(105))
        XCTAssertEqual(gapPercent, 0.05, accuracy: 0.0001)
    }

    func testOrderDisplayLocalizesHeldAndExtendedStatusesAndOrderClass() {
        let zh = Locale(identifier: "zh-Hans")
        let en = Locale(identifier: "en")

        XCTAssertEqual(OrderDisplay.statusText("held", locale: zh), "待触发")
        XCTAssertEqual(OrderDisplay.statusText("held", locale: en), "Held")
        XCTAssertEqual(OrderDisplay.statusText("pending_cancel", locale: zh), "撤单中")
        XCTAssertEqual(OrderDisplay.statusText("pending_replace", locale: zh), "改单中")
        XCTAssertEqual(OrderDisplay.statusText("replaced", locale: zh), "已改单")
        XCTAssertEqual(OrderDisplay.statusText("stopped", locale: zh), "已挂起")
        XCTAssertEqual(OrderDisplay.statusText("suspended", locale: zh), "已暂停")
        XCTAssertEqual(OrderDisplay.statusText("accepted_for_bidding", locale: zh), "已受理")
        XCTAssertEqual(OrderDisplay.statusText("calculated", locale: zh), "已受理")

        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("bracket", locale: zh), "止盈止损单")
        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("oco", locale: en), "OCO")
        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("oto", locale: en), "OTO")
        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("simple", locale: en), "Simple")
    }

    func testOrderBracketRoleResolvesNestedFlattenedOCOAndSimpleOrders() {
        func makeBracketOrder(
            id: String,
            side: String,
            type: String,
            status: String,
            orderClass: String?,
            positionIntent: String? = nil,
            quantity: String = "71",
            createdAt: String = "2026-11-28T16:51:00Z",
            legs: [AlpacaOrder]? = nil
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: id,
                clientOrderID: nil,
                createdAt: createdAt,
                updatedAt: createdAt,
                submittedAt: createdAt,
                filledAt: status == "filled" ? createdAt : nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "NVDA",
                assetClass: "us_equity",
                quantity: quantity,
                filledQuantity: status == "filled" ? quantity : "0",
                filledAveragePrice: status == "filled" ? "149.22" : nil,
                notional: nil,
                orderClass: orderClass,
                orderType: type,
                side: side,
                type: type,
                positionIntent: positionIntent,
                timeInForce: "gtc",
                limitPrice: type == "limit" ? "156.71" : nil,
                stopPrice: type == "stop" ? "141.77" : nil,
                status: status,
                extendedHours: false,
                legs: legs,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        let entry = makeBracketOrder(
            id: "entry-1",
            side: "buy",
            type: "limit",
            status: "filled",
            orderClass: "bracket",
            positionIntent: "buy_to_open"
        )
        let takeProfit = makeBracketOrder(
            id: "tp-1",
            side: "sell",
            type: "limit",
            status: "accepted",
            orderClass: "",
            positionIntent: "sell_to_close"
        )
        let stopLoss = makeBracketOrder(
            id: "sl-1",
            side: "sell",
            type: "stop",
            status: "held",
            orderClass: "",
            positionIntent: "sell_to_close"
        )
        let flattened = [takeProfit, entry, stopLoss]
        XCTAssertEqual(OrderBracketRole.resolve(for: entry, in: flattened), .bracketEntry)
        XCTAssertEqual(OrderBracketRole.resolve(for: takeProfit, in: flattened), .takeProfit)
        XCTAssertEqual(OrderBracketRole.resolve(for: stopLoss, in: flattened), .stopLoss)

        let entryNoIntent = makeBracketOrder(id: "e2", side: "buy", type: "limit", status: "filled", orderClass: "bracket")
        let tpNoIntent = makeBracketOrder(id: "tp2", side: "sell", type: "limit", status: "accepted", orderClass: "bracket")
        let slNoIntent = makeBracketOrder(id: "sl2", side: "sell", type: "stop", status: "held", orderClass: "bracket")
        let noIntentGroup = [tpNoIntent, entryNoIntent, slNoIntent]
        XCTAssertEqual(OrderBracketRole.resolve(for: entryNoIntent, in: noIntentGroup), .bracketEntry)
        XCTAssertEqual(OrderBracketRole.resolve(for: tpNoIntent, in: noIntentGroup), .takeProfit)
        XCTAssertEqual(OrderBracketRole.resolve(for: slNoIntent, in: noIntentGroup), .stopLoss)

        let nestedParent = makeBracketOrder(
            id: "parent-nested",
            side: "buy",
            type: "limit",
            status: "filled",
            orderClass: "bracket",
            positionIntent: "buy_to_open",
            legs: [takeProfit, stopLoss]
        )
        XCTAssertEqual(OrderBracketRole.resolve(for: nestedParent, in: []), .bracketEntry)

        let ocoTP = makeBracketOrder(id: "oco-tp", side: "sell", type: "limit", status: "accepted", orderClass: "oco")
        let ocoSL = makeBracketOrder(id: "oco-sl", side: "sell", type: "stop", status: "held", orderClass: "oco")
        XCTAssertEqual(OrderBracketRole.resolve(for: ocoTP, in: [ocoTP, ocoSL]), .takeProfit)
        XCTAssertEqual(OrderBracketRole.resolve(for: ocoSL, in: [ocoTP, ocoSL]), .stopLoss)

        let plainBuy = makeBracketOrder(
            id: "plain-buy",
            side: "buy",
            type: "limit",
            status: "filled",
            orderClass: "simple",
            positionIntent: "buy_to_open",
            createdAt: "2026-11-28T17:10:00Z"
        )
        let plainSell = makeBracketOrder(
            id: "plain-sell",
            side: "sell",
            type: "limit",
            status: "accepted",
            orderClass: "simple",
            positionIntent: "sell_to_close",
            createdAt: "2026-11-28T17:10:03Z"
        )
        XCTAssertNil(OrderBracketRole.resolve(for: plainBuy, in: [plainBuy, plainSell]))
        XCTAssertNil(OrderBracketRole.resolve(for: plainSell, in: [plainBuy, plainSell]))
    }

    func testOrderActionEligibilityBlocksReplacedAndTerminalStatuses() {
        func makeOrder(
            id: String = "ord-1",
            type: String = "limit",
            status: String? = "new",
            limitPrice: String? = "105.50",
            stopPrice: String? = nil,
            notional: String? = nil,
            replacedAt: String? = nil,
            replacedBy: String? = nil,
            replaces: String? = nil
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: id,
                clientOrderID: nil,
                createdAt: "2026-12-04T19:18:00Z",
                updatedAt: "2026-12-04T19:19:00Z",
                submittedAt: "2026-12-04T19:18:00Z",
                filledAt: nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: replacedAt,
                replacedBy: replacedBy,
                replaces: replaces,
                assetID: nil,
                symbol: "SNDK",
                assetClass: "us_equity",
                quantity: notional == nil ? "200" : nil,
                filledQuantity: "0",
                filledAveragePrice: nil,
                notional: notional,
                orderClass: "simple",
                orderType: type,
                side: "buy",
                type: type,
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: limitPrice,
                stopPrice: stopPrice,
                status: status,
                extendedHours: false,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        for status in ["new", "partially_filled", "held"] {
            let order = makeOrder(status: status)
            XCTAssertFalse(order.isReplaced, "status \(status) should not be marked replaced")
            XCTAssertTrue(order.supportsPriceReplacement, "status \(status) should allow price replacement")
            XCTAssertTrue(order.supportsCancellation, "status \(status) should allow cancellation")
        }

        for status in [
            "replaced",
            "filled",
            "canceled",
            "cancelled",
            "expired",
            "rejected",
            "failed",
            "done_for_day",
            "pending_cancel",
            "pending_replace",
            "some_future_status"
        ] {
            let order = makeOrder(status: status)
            XCTAssertFalse(order.supportsPriceReplacement, "status \(status) must not allow price replacement")
            XCTAssertFalse(order.supportsCancellation, "status \(status) must not allow cancellation")
        }
        XCTAssertTrue(makeOrder(status: "replaced").isReplaced)

        for status in ["accepted", "pending_new", "accepted_for_bidding", "stopped", "suspended", "calculated"] {
            let order = makeOrder(status: status)
            XCTAssertFalse(order.supportsPriceReplacement, "status \(status) must not allow price replacement")
            XCTAssertTrue(order.supportsCancellation, "status \(status) should allow cancellation")
        }

        let supersededByID = makeOrder(status: "new", replacedBy: "ord-2")
        XCTAssertTrue(supersededByID.isReplaced)
        XCTAssertFalse(supersededByID.supportsPriceReplacement)
        XCTAssertFalse(supersededByID.supportsCancellation)

        let supersededByTime = makeOrder(status: "new", replacedAt: "2026-12-04T19:19:00Z")
        XCTAssertTrue(supersededByTime.isReplaced)
        XCTAssertFalse(supersededByTime.supportsPriceReplacement)
        XCTAssertFalse(supersededByTime.supportsCancellation)

        let replacementOrder = makeOrder(id: "ord-2", status: "new", limitPrice: "105.55", replaces: "ord-1")
        XCTAssertFalse(replacementOrder.isReplaced)
        XCTAssertTrue(replacementOrder.supportsPriceReplacement)
        XCTAssertTrue(replacementOrder.supportsCancellation)

        let marketOrder = makeOrder(type: "market", status: "new", limitPrice: nil)
        XCTAssertFalse(marketOrder.supportsPriceReplacement)

        let notionalOrder = makeOrder(type: "limit", status: "new", notional: "1000")
        XCTAssertFalse(notionalOrder.supportsPriceReplacement)
    }

    func testOrderPriceSteppingAndModificationDraft() {
        func makeOrder(
            symbol: String = "SNDK",
            assetClass: String = "us_equity",
            type: String = "limit",
            orderClass: String? = "simple",
            quantity: String? = "200",
            filledQuantity: String = "0",
            limitPrice: String? = "105.50",
            stopPrice: String? = nil,
            trailPrice: String? = nil,
            trailPercent: String? = nil,
            timeInForce: String? = "day",
            extendedHours: Bool = false,
            positionIntent: String? = nil
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: "ord-mod-1",
                clientOrderID: nil,
                createdAt: "2026-12-04T19:18:00Z",
                updatedAt: "2026-12-04T19:18:00Z",
                submittedAt: "2026-12-04T19:18:00Z",
                filledAt: nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: symbol,
                assetClass: assetClass,
                quantity: quantity,
                filledQuantity: filledQuantity,
                filledAveragePrice: nil,
                notional: nil,
                orderClass: orderClass,
                orderType: type,
                side: "buy",
                type: type,
                positionIntent: positionIntent,
                timeInForce: timeInForce,
                limitPrice: limitPrice,
                stopPrice: stopPrice,
                status: "new",
                extendedHours: extendedHours,
                legs: nil,
                trailPercent: trailPercent,
                trailPrice: trailPrice,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "105.50", fallbackReference: nil, steps: 1, precision: .equity),
            "105.51"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "1", fallbackReference: nil, steps: -1, precision: .equity),
            "0.99"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.5000", fallbackReference: nil, steps: 1, precision: .equity),
            "0.5001"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.01", fallbackReference: nil, steps: -1, precision: .option),
            "0.01"
        )

        XCTAssertEqual(OrderPricePrecision.option.apiPriceText(Decimal(string: "0.425")!), "0.42")
        XCTAssertEqual(OrderPricePrecision.option.sanitize("0.4251"), "0.42")
        XCTAssertEqual(OrderPricePrecision.option.sanitize("12345"), "1234")
        XCTAssertEqual(OptionTradeStore.sanitizeLimitPriceText("12345.678"), "1234.67")
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.42", fallbackReference: nil, steps: 1, precision: .option),
            "0.43"
        )
        XCTAssertEqual(OrderPricePrecision.crypto.sanitize("0,0000123456789"), "0.000012345")
        XCTAssertEqual(OrderPricePrecision.crypto.apiPriceText(Decimal(string: "0.00001234")!), "0.00001234")
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.00001234", fallbackReference: nil, steps: 1, precision: .crypto),
            "0.000012341"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "100000", fallbackReference: nil, steps: -1, precision: .crypto),
            "99990"
        )

        let equityDraft = OrderModificationDraft(order: makeOrder(), field: .limitPrice)
        XCTAssertFalse(equityDraft.hasChanges(priceText: "105.5", quantityText: "200.0", timeInForce: .day))
        XCTAssertNil(equityDraft.makeReplaceRequest(priceText: "105.5", quantityText: "200", timeInForce: .day))

        let priceOnly = equityDraft.makeReplaceRequest(priceText: "106.00", quantityText: "200", timeInForce: .day)
        XCTAssertEqual(priceOnly?.limit_price, "106")
        XCTAssertNil(priceOnly?.qty)
        XCTAssertNil(priceOnly?.time_in_force)

        let qtyOnly = equityDraft.makeReplaceRequest(priceText: "105.50", quantityText: "250", timeInForce: .day)
        XCTAssertNil(qtyOnly?.limit_price)
        XCTAssertEqual(qtyOnly?.qty, "250")
        XCTAssertNil(qtyOnly?.time_in_force)

        let tifOnly = equityDraft.makeReplaceRequest(priceText: "105.50", quantityText: "200", timeInForce: .gtc)
        XCTAssertNil(tifOnly?.limit_price)
        XCTAssertNil(tifOnly?.qty)
        XCTAssertEqual(tifOnly?.time_in_force, "gtc")

        let combined = equityDraft.makeReplaceRequest(priceText: "106.25", quantityText: "300", timeInForce: .gtc)
        XCTAssertEqual(combined?.limit_price, "106.25")
        XCTAssertEqual(combined?.qty, "300")
        XCTAssertEqual(combined?.time_in_force, "gtc")

        let partialOrder = makeOrder(quantity: "200", filledQuantity: "50")
        let partialDraft = OrderModificationDraft(order: partialOrder, field: .limitPrice)
        XCTAssertNotNil(
            partialDraft.validationError(
                priceText: "105.50",
                quantityText: "50",
                timeInForce: .day,
                locale: Locale(identifier: "en")
            )
        )
        XCTAssertNil(
            partialDraft.validationError(
                priceText: "105.50",
                quantityText: "51",
                timeInForce: .day,
                locale: Locale(identifier: "en")
            )
        )

        let optionOrder = makeOrder(
            symbol: "AAPL261218C00200000",
            assetClass: "us_option",
            quantity: "2",
            limitPrice: "4.20"
        )
        let optionDraft = OrderModificationDraft(order: optionOrder, field: .limitPrice)
        XCTAssertTrue(optionDraft.isOption)
        XCTAssertFalse(optionDraft.supportsTimeInForceEditing)
        XCTAssertEqual(optionDraft.maxQuantityFractionDigits(allowsFractionalShares: true, timeInForce: .day), 0)
        XCTAssertNotNil(
            optionDraft.validationError(
                priceText: "4.20",
                quantityText: "1.5",
                timeInForce: .day,
                locale: Locale(identifier: "en")
            )
        )

        let extendedOrder = makeOrder(extendedHours: true)
        let extendedDraft = OrderModificationDraft(order: extendedOrder, field: .limitPrice)
        XCTAssertFalse(extendedDraft.supportsTimeInForceEditing)

        let fractionalOrder = makeOrder(quantity: "1.5")
        let fractionalDraft = OrderModificationDraft(order: fractionalOrder, field: .limitPrice)
        XCTAssertNotNil(
            fractionalDraft.validationError(
                priceText: "105.50",
                quantityText: "1.5",
                timeInForce: .gtc,
                locale: Locale(identifier: "en")
            )
        )

        let closing = OrderModificationDraft(
            order: makeOrder(quantity: "2", positionIntent: "buy_to_close"),
            field: .limitPrice, restrictClosingQuantity: true
        )
        XCTAssertNil(closing.makeReplaceRequest(priceText: "105.50", quantityText: "3", timeInForce: .day))
        XCTAssertEqual(closing.makeReplaceRequest(priceText: "105.50", quantityText: "1", timeInForce: .day)?.qty, "1")
        let opening = OrderModificationDraft(
            order: makeOrder(quantity: "2", positionIntent: "buy_to_open"),
            field: .limitPrice, restrictClosingQuantity: true
        )
        XCTAssertEqual(opening.makeReplaceRequest(priceText: "105.50", quantityText: "3", timeInForce: .day)?.qty, "3")
        let wholeShareDraft = OrderModificationDraft(order: fractionalOrder, field: .limitPrice, allowsFractionalQuantity: false)
        XCTAssertEqual(wholeShareDraft.maxQuantityFractionDigits(allowsFractionalShares: true, timeInForce: .day), 0)

        let cryptoOrder = makeOrder(
            symbol: "SHIB/USD",
            assetClass: "crypto",
            quantity: "50000000",
            limitPrice: "0.00001234",
            timeInForce: "gtc"
        )
        let cryptoDraft = OrderModificationDraft(order: cryptoOrder, field: .limitPrice)
        XCTAssertTrue(cryptoDraft.isCrypto)
        XCTAssertEqual(cryptoDraft.pricePrecision, .crypto)
        XCTAssertFalse(cryptoDraft.supportsTimeInForceEditing)
        XCTAssertEqual(cryptoDraft.maxQuantityFractionDigits(allowsFractionalShares: false, timeInForce: .gtc), 9)
        XCTAssertGreaterThanOrEqual(cryptoDraft.maxQuantityIntegerDigits, 8)
        let cryptoPrice = cryptoDraft.makeReplaceRequest(
            priceText: "0.00001300",
            quantityText: "50000000",
            timeInForce: .day
        )
        XCTAssertEqual(cryptoPrice?.limit_price, "0.000013")
        XCTAssertNil(cryptoPrice?.time_in_force, "Crypto orders must never be switched to DAY")

        for orderClass in ["bracket", "oco", "oto"] {
            let legDraft = OrderModificationDraft(order: makeOrder(orderClass: orderClass), field: .limitPrice)
            XCTAssertTrue(legDraft.isMultiLegOrder)
            XCTAssertFalse(legDraft.supportsQuantityEditing, "\(orderClass) legs must not edit qty")
            XCTAssertNil(legDraft.makeReplaceRequest(priceText: "105.50", quantityText: "100", timeInForce: .day))
            XCTAssertEqual(
                legDraft.makeReplaceRequest(priceText: "106", quantityText: "100", timeInForce: .day)?.qty,
                nil
            )
        }

        let trailOrder = makeOrder(
            type: "trailing_stop",
            limitPrice: nil,
            trailPercent: "2.5",
            timeInForce: "gtc"
        )
        let trailDraft = OrderModificationDraft(order: trailOrder, field: .trail)
        XCTAssertTrue(trailDraft.isTrailingPercent)
        XCTAssertFalse(trailDraft.showsBookChips)
    }
}

@MainActor
private final class ScriptedOrderLimitsSession: BrokerSession {
    private(set) var callCount = 0
    private var responses: [Decimal: BrokerOrderLimits] = [:]
    private var gatedPrices: Set<Decimal> = []
    private var gateContinuations: [CheckedContinuation<Void, Never>] = []
    private var failure: Error?

    func setResponse(_ limits: BrokerOrderLimits, forPrice price: Decimal, gated: Bool) {
        responses[price] = limits
        if gated {
            gatedPrices.insert(price)
        } else {
            gatedPrices.remove(price)
        }
    }

    func setFailure(_ error: Error?) {
        failure = error
    }

    func releaseGate() {
        let pending = gateContinuations
        gateContinuations.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }

    func orderLimits(symbol: String, side: OrderSide, price: Decimal) async throws -> BrokerOrderLimits {
        callCount += 1
        let capturedResponse = responses[price] ?? BrokerOrderLimits()
        if gatedPrices.remove(price) != nil {
            await withCheckedContinuation { continuation in
                gateContinuations.append(continuation)
            }
        }
        if let failure {
            throw failure
        }
        return capturedResponse
    }
}

@MainActor
final class BrokerPrecisionTruncationTests: XCTestCase {
    func testSubDollarPriceInputKeepsLeadingZerosWhileTyping() {
        let alpaca = BrokerPrecision.alpacaDefault
        XCTAssertEqual(OrderPricePrecision.equity.maxFractionDigits(for: Decimal.zero, brokerPrecision: alpaca), 4)
        XCTAssertEqual(OrderPricePrecision.equity.sanitize("0.000", brokerPrecision: alpaca), "0.000")
        XCTAssertEqual(OrderPricePrecision.equity.sanitize("0.0001", brokerPrecision: alpaca), "0.0001")
        XCTAssertEqual(OrderPricePrecision.equity.sanitize("0.00012", brokerPrecision: alpaca), "0.0001")
        XCTAssertEqual(OrderPricePrecision.equity.sanitize("1.005", brokerPrecision: alpaca), "1.00")
        XCTAssertEqual(OrderPricePrecision.equity.sanitize("0.9999", brokerPrecision: alpaca), "0.9999")
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(
                currentText: "1",
                fallbackReference: nil,
                steps: -1,
                precision: .equity,
                brokerPrecision: alpaca
            ),
            "0.99"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(
                currentText: "0.9999",
                fallbackReference: nil,
                steps: 1,
                precision: .equity,
                brokerPrecision: alpaca
            ),
            "1"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(
                currentText: "0.0001",
                fallbackReference: nil,
                steps: -5,
                precision: .equity,
                brokerPrecision: alpaca
            ),
            "0.0001"
        )
    }

    func testProfitLossTintFollowsTruncatedDisplaySign() {
        let alpaca = BrokerPrecision.alpacaDefault
        let neutral = Color.secondary
        let negative = AppTheme.ColorToken.negative

        XCTAssertEqual(AppFormatter.signedMoney("-0.004", precision: alpaca), "+$0.00")
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: "-0.004", precision: alpaca), neutral)
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: "-0.01", precision: alpaca), negative)
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: Decimal(string: "-0.0099"), precision: alpaca), neutral)
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: -0.004 as Double?, precision: alpaca), neutral)

        XCTAssertEqual(AppFormatter.signedPercent("-0.00009", precision: alpaca), "+0.00%")
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: "-0.00009", as: .percentRatio, precision: alpaca), neutral)
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: "-0.0001", as: .percentRatio, precision: alpaca), negative)
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: "-0.004", as: .percentRatio, precision: alpaca), negative)
        XCTAssertEqual(PositionDisplay.tint(.greenUp, for: nil as String?, precision: alpaca), Color.secondary)

        XCTAssertEqual(MarketColorMode.greenUp.money(Decimal(string: "-0.004")), neutral)
        XCTAssertEqual(MarketColorMode.greenUp.money(Decimal(string: "-0.02")), negative)
        XCTAssertEqual(PositionDisplay.tint(.redUp, for: "0.01", precision: alpaca), .red)
        XCTAssertEqual(PositionDisplay.tint(.redUp, for: "-0.01", precision: alpaca), .green)
        XCTAssertEqual(PositionDisplay.tint(.redUp, for: "-0.004", precision: alpaca), neutral)
        XCTAssertEqual(MarketColorMode.redUp.money(Decimal(-1)), .green)
    }

    func testNonFiniteDoublesFormatAsPlaceholder() {
        XCTAssertEqual(AppFormatter.percent(Double.nan), AppFormatter.placeholder)
        XCTAssertEqual(AppFormatter.percent(Double.infinity), AppFormatter.placeholder)
        XCTAssertEqual(AppFormatter.signedPercent(Double.nan), AppFormatter.placeholder)
        XCTAssertEqual(AppFormatter.money(Double.nan), AppFormatter.placeholder)
        XCTAssertEqual(AppFormatter.price(-Double.infinity), AppFormatter.placeholder)
        XCTAssertNil(AppPrecision.decimal(from: Double.nan))
        XCTAssertEqual(AppPrecision.decimal(from: 0.1 + 0.2), Decimal(string: "0.3"))
        XCTAssertEqual(AppPrecision.truncate(Decimal(string: "-0.00009")!, scale: 4), 0)
    }

    func testDustTruncationEliminatesUltraLongDecimalsForLongAndShortPositions() {
        let zhLocale = Locale(identifier: "zh-Hans")
        let enLocale = Locale(identifier: "en_US")

        XCTAssertEqual(
            PositionDisplay.quantityText(
                "96.00000037",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: zhLocale,
                precision: .alpacaDefault
            ),
            "96 股"
        )
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "96.00000037",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: zhLocale,
                precision: .longbridgeDefault
            ),
            "96 股"
        )
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "1.00000037",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: enLocale,
                precision: .alpacaDefault
            ),
            "1 share"
        )
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "96.123499",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: zhLocale,
                precision: .alpacaDefault
            ),
            "96.1234 股"
        )
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "96.123499",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: zhLocale,
                precision: .longbridgeDefault
            ),
            "96 股"
        )
        XCTAssertEqual(
            AppPrecision.truncate(Decimal(string: "-96.00000037")!, scale: 0),
            Decimal(-96)
        )
        XCTAssertEqual(
            AppPrecision.truncate(Decimal(string: "-96.987654")!, scale: 4),
            Decimal(string: "-96.9876")
        )
    }

    func testMoneyPriceAndPercentUseUnifiedTruncationTowardZero() {
        let alpaca = BrokerPrecision.alpacaDefault
        XCTAssertEqual(AppFormatter.money("99.999", precision: alpaca), "$99.99")
        XCTAssertEqual(AppFormatter.signedMoney("-12.349", precision: alpaca), "-$12.34")
        XCTAssertEqual(AppFormatter.signedMoney("-0.004", precision: alpaca), "+$0.00")
        XCTAssertEqual(AppFormatter.price("119.359", category: .stock, precision: alpaca), "$119.35")
        XCTAssertEqual(AppFormatter.price("0.12349", category: .stock, precision: alpaca), "$0.1234")
        XCTAssertEqual(AppFormatter.price("3.459", category: .option, precision: alpaca), "$3.45")
        XCTAssertEqual(AppFormatter.signedPercent("0.00059", precision: alpaca), "+0.05%")
        XCTAssertEqual(AppFormatter.signedPercent("-0.00059", precision: alpaca), "-0.05%")
        XCTAssertEqual(AppFormatter.signedPercent("-0.00009", precision: alpaca), "+0.00%")
    }

    func testTradeStoreAndCustomConsolePrecisionTruncateHoldingsAndSizingUniformly() throws {
        let dustPosition = Holding(
            assetID: "asset-1",
            symbol: "AAPL",
            exchange: "NASDAQ",
            assetClass: "us_equity",
            assetMarginable: true,
            quantity: "96.00000037",
            quantityAvailable: "96.00000037",
            averageEntryPrice: "119.35",
            side: "long",
            marketValue: "11462.40",
            costBasis: "11457.80",
            unrealizedPL: "4.60",
            unrealizedPLPC: "0.0004",
            unrealizedIntradayPL: "5.76",
            unrealizedIntradayPLPC: "0.0005",
            currentPrice: "119.40",
            lastDayPrice: "119.34",
            changeToday: "0.0005"
        )
        let account = AlpacaAccount(
            id: "acct-1",
            accountNumber: "PA1",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: "10000.00",
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: nil,
            nonMarginableBuyingPower: "10000.00",
            optionsBuyingPower: nil,
            bodDtbp: nil,
            cash: "10000.00",
            accruedFees: nil,
            portfolioValue: "21462.40",
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "1",
            shortingEnabled: false,
            equity: "21462.40",
            lastEquity: "21456.64",
            longMarketValue: nil,
            shortMarketValue: nil,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: nil,
            optionsTradingLevel: nil,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
        let asset = AlpacaAsset(
            id: "asset-1",
            assetClass: "us_equity",
            exchange: "NASDAQ",
            symbol: "AAPL",
            name: "Apple Inc.",
            status: "active",
            tradable: true,
            marginable: true,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: true,
            easyToBorrow: true,
            borrowStatus: nil,
            fractionable: true,
            attributes: nil
        )
        let seed = TradeSeedContext(account: account, asset: asset, position: dustPosition)
        let store = TradeStore(
            symbol: "AAPL",
            side: .sell,
            orderType: .market,
            sizingMode: .shares,
            precision: .alpacaDefault,
            seed: seed
        )
        XCTAssertEqual(store.positionQuantity, Decimal(96))
        XCTAssertEqual(store.availableSellQuantity, Decimal(96))
        XCTAssertEqual(store.ledgerAvailableSellQuantity, Decimal(string: "96.00000037"))
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "96")
        XCTAssertTrue(store.validation.canSubmit)
        let sweptPayload = try store.resolvedSubmissionDraft(for: store.draft).requestPayload(precision: .alpacaDefault)
        XCTAssertEqual(sweptPayload.qty, "96.00000037")

        store.setSimpleInputText("96")
        let manualPayload = try store.resolvedSubmissionDraft(for: store.draft).requestPayload(precision: .alpacaDefault)
        XCTAssertEqual(manualPayload.qty, "96")

        let zhLocale = Locale(identifier: "zh-Hans")
        let enLocale = Locale(identifier: "en_US")
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "0.00000037",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: zhLocale,
                precision: .alpacaDefault
            ),
            "<0.0001 股"
        )
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "0.00000037",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: enLocale,
                precision: .alpacaDefault
            ),
            "<0.0001 shares"
        )
        XCTAssertEqual(
            AppFormatter.price("0.00004", category: .stock, precision: .alpacaDefault),
            "$0.00"
        )

        let binaryPriceDelta: Double = 101.13 - 100.0
        let binaryPercentDelta: Double = (101.13 - 100.0) / 100.0
        XCTAssertEqual(AppFormatter.signedMoney(binaryPriceDelta, precision: .alpacaDefault), "+$1.13")
        XCTAssertEqual(AppFormatter.signedPercent(binaryPercentDelta, precision: .alpacaDefault), "+1.13%")
        XCTAssertEqual(AppFormatter.money(Double(99.999), precision: .alpacaDefault), "$99.99")
        XCTAssertEqual(AppFormatter.signedPercent(Double(0.00059), precision: .alpacaDefault), "+0.05%")

        var customConsoleRule = BrokerPrecision.alpacaDefault
        customConsoleRule.shareQuantityDecimals = 2
        store.setSimpleInputText("12.3456")
        store.setPrecision(customConsoleRule)
        XCTAssertEqual(store.draft.quantityText, "12.34")

        let protoJSON = Data("""
        {
          "precisions": [
            {
              "provider": "BROKER_PROVIDER_ALPACA",
              "precision": {
                "shareQuantityDecimals": 0
              }
            },
            {
              "provider": "BROKER_PROVIDER_LONGBRIDGE",
              "precision": {}
            }
          ]
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(GetBrokerPrecisionsResponseDTO.self, from: protoJSON)
        let entries = Dictionary(uniqueKeysWithValues: (decoded.precisions ?? []).compactMap { $0.toEntry() })
        XCTAssertEqual(entries[.alpaca]?.shareQuantityDecimals, 0)
        XCTAssertEqual(entries[.alpaca]?.equityPriceDecimals, 2)
        XCTAssertEqual(entries[.alpaca]?.subDollarPriceDecimals, 4)
        XCTAssertEqual(entries[.longbridge]?.shareQuantityDecimals, 0)
        XCTAssertEqual(entries[.longbridge]?.equityPriceDecimals, 2)
        XCTAssertEqual(entries[.longbridge]?.moneyDecimals, 2)
    }

    func testOrderModificationAllowsPriceEditOnPartiallyFilledDustOrderAndEnforcesRawFilledFloor() {
        let partialDustOrder = AlpacaOrder(
            id: "ord-dust-partial",
            clientOrderID: nil,
            createdAt: nil,
            updatedAt: nil,
            submittedAt: nil,
            filledAt: nil,
            expiredAt: nil,
            canceledAt: nil,
            failedAt: nil,
            replacedAt: nil,
            replacedBy: nil,
            replaces: nil,
            assetID: nil,
            symbol: "AAPL",
            assetClass: "us_equity",
            quantity: "96.00000037",
            filledQuantity: "96.00000010",
            filledAveragePrice: "200.00",
            notional: nil,
            orderClass: "simple",
            orderType: "limit",
            side: "sell",
            type: "limit",
            positionIntent: nil,
            timeInForce: "day",
            limitPrice: "201.00",
            stopPrice: nil,
            status: "partially_filled",
            extendedHours: false,
            legs: nil,
            trailPercent: nil,
            trailPrice: nil,
            highWaterMark: nil,
            subtag: nil,
            source: nil,
            expiresAt: nil
        )
        let partialDraft = OrderModificationDraft(order: partialDustOrder, field: .limitPrice)
        XCTAssertEqual(partialDraft.initialQuantityText, "96")
        XCTAssertNil(
            partialDraft.validationError(
                priceText: "202.00",
                quantityText: partialDraft.initialQuantityText,
                timeInForce: .day,
                locale: Locale(identifier: "en_US")
            )
        )
        let priceOnlyReplace = partialDraft.makeReplaceRequest(
            priceText: "202.00",
            quantityText: partialDraft.initialQuantityText,
            timeInForce: .day
        )
        XCTAssertEqual(priceOnlyReplace?.limit_price, "202")
        XCTAssertNil(priceOnlyReplace?.qty)
        XCTAssertNotNil(
            partialDraft.validationError(
                priceText: "202.00",
                quantityText: "95",
                timeInForce: .day,
                locale: Locale(identifier: "en_US")
            )
        )

        let pureDustOrder = AlpacaOrder(
            id: "ord-dust-only",
            clientOrderID: nil,
            createdAt: nil,
            updatedAt: nil,
            submittedAt: nil,
            filledAt: nil,
            expiredAt: nil,
            canceledAt: nil,
            failedAt: nil,
            replacedAt: nil,
            replacedBy: nil,
            replaces: nil,
            assetID: nil,
            symbol: "AAPL",
            assetClass: "us_equity",
            quantity: "0.000037",
            filledQuantity: "0",
            filledAveragePrice: nil,
            notional: nil,
            orderClass: "simple",
            orderType: "limit",
            side: "sell",
            type: "limit",
            positionIntent: nil,
            timeInForce: "day",
            limitPrice: "201.00",
            stopPrice: nil,
            status: "new",
            extendedHours: false,
            legs: nil,
            trailPercent: nil,
            trailPrice: nil,
            highWaterMark: nil,
            subtag: nil,
            source: nil,
            expiresAt: nil
        )
        let dustDraft = OrderModificationDraft(order: pureDustOrder, field: .limitPrice)
        XCTAssertEqual(dustDraft.initialQuantityText, "0.000037")
        XCTAssertNil(
            dustDraft.validationError(
                priceText: "202.00",
                quantityText: dustDraft.initialQuantityText,
                timeInForce: .day,
                locale: Locale(identifier: "en_US")
            )
        )
    }

    func testSubUnitWholeShareQuantityDeltaDisplayAndSetPrecisionPriceClamping() {
        let zhLocale = Locale(identifier: "zh-Hans")
        let enLocale = Locale(identifier: "en_US")
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "0.5",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: zhLocale,
                precision: .longbridgeDefault
            ),
            "<1 股"
        )
        XCTAssertEqual(
            PositionDisplay.quantityText(
                "0.5",
                assetClass: "us_equity",
                symbol: "AAPL",
                locale: enLocale,
                precision: .longbridgeDefault
            ),
            "<1 shares"
        )

        var oneDecimalPercent = BrokerPrecision.alpacaDefault
        oneDecimalPercent.percentDecimals = 1
        XCTAssertNil(
            OrderPriceStepping.deltaDisplay(
                market: .greenUp,
                priceText: "99.98",
                referencePrice: Decimal(100),
                locale: enLocale,
                brokerPrecision: oneDecimalPercent
            )
        )

        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares)
        store.draft.limitPriceText = "100.1234"
        store.draft.takeProfitPriceText = "110.5678"
        store.draft.stopLossPriceText = "90.9876"
        store.draft.notionalText = "50.123"
        var tightened = BrokerPrecision.alpacaDefault
        tightened.equityPriceDecimals = 1
        tightened.moneyDecimals = 1
        store.setPrecision(tightened)
        XCTAssertEqual(store.draft.limitPriceText, "100.1")
        XCTAssertEqual(store.draft.takeProfitPriceText, "110.5")
        XCTAssertEqual(store.draft.stopLossPriceText, "90.9")
        XCTAssertEqual(store.draft.notionalText, "50.1")
    }
}
