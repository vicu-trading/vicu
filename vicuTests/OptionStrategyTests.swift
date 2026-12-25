import SwiftUI
import XCTest
@testable import vicu

final class OptionStrategyTests: XCTestCase {
    private func leg(
        _ right: OptionRight,
        _ strike: Decimal,
        on underlying: String = "AAPL",
        exp: Int = 20270115,
        qty: Decimal,
        cost: Decimal? = 1,
        price: Decimal? = 1
    ) -> OptionStrategyLegInput {
        OptionStrategyLegInput(
            symbol: "\(underlying)-\(exp)-\(right.rawValue)-\(strike)",
            underlying: underlying,
            right: right,
            strike: strike,
            expiration: exp,
            quantity: qty,
            averageCost: cost,
            price: price
        )
    }

    private func assertBound(
        _ bound: OptionPayoffBound,
        _ expected: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .finite(let value) = bound else {
            return XCTFail("Expected a finite bound", file: file, line: line)
        }
        XCTAssertEqual(value, expected, accuracy: 0.001, file: file, line: line)
    }

    private func kinds(_ inputs: [OptionStrategyLegInput]) -> [OptionStrategyKind] {
        OptionStrategyMatcher.groups(for: inputs).map(\.kind)
    }

    func testParsesOCCSymbol() throws {
        let contract = try XCTUnwrap(OCCOptionSymbol(" aapl270115c00200000 "))
        XCTAssertEqual(contract.symbol, "AAPL270115C00200000")
        XCTAssertEqual(contract.underlying, "AAPL")
        XCTAssertEqual(contract.right, .call)
        XCTAssertEqual(contract.strike, 200)
        XCTAssertEqual(contract.expiration, 20270115)

        let fractional = try XCTUnwrap(OCCOptionSymbol("BRK.B261218P00187500"))
        XCTAssertEqual(fractional.underlying, "BRK.B")
        XCTAssertEqual(fractional.right, .put)
        XCTAssertEqual(fractional.strike, Decimal(string: "187.5"))
    }

    func testRejectsMalformedSymbols() {
        XCTAssertNil(OCCOptionSymbol("AAPL"))
        XCTAssertNil(OCCOptionSymbol("AAPL270115X00200000"))
        XCTAssertNil(OCCOptionSymbol("AAPL271315C00200000"))
        XCTAssertNil(OCCOptionSymbol("270115C00200000"))
    }

    func testSingleLegs() {
        XCTAssertEqual(kinds([leg(.call, 200, qty: 1)]), [.longCall])
        XCTAssertEqual(kinds([leg(.call, 200, qty: -1)]), [.shortCall])
        XCTAssertEqual(kinds([leg(.put, 200, qty: 3)]), [.longPut])
        XCTAssertEqual(kinds([leg(.put, 200, qty: -3)]), [.shortPut])
    }

    func testVerticalSpreads() {
        XCTAssertEqual(kinds([leg(.call, 140, qty: 3), leg(.call, 150, qty: -3)]), [.bullCallSpread])
        XCTAssertEqual(kinds([leg(.call, 140, qty: -1), leg(.call, 150, qty: 1)]), [.bearCallSpread])
        XCTAssertEqual(kinds([leg(.put, 190, qty: 1), leg(.put, 180, qty: -1)]), [.bearPutSpread])
        XCTAssertEqual(kinds([leg(.put, 190, qty: -1), leg(.put, 180, qty: 1)]), [.bullPutSpread])
    }

    func testIronCondorAndButterfly() {
        let condor = OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -2), leg(.put, 185, qty: 2),
            leg(.call, 210, qty: -2), leg(.call, 215, qty: 2)
        ])
        XCTAssertEqual(condor.map(\.kind), [.ironCondor])
        XCTAssertEqual(condor.first?.units, 2)
        XCTAssertEqual(condor.first?.legs.map(\.input.strike), [185, 190, 210, 215])

        XCTAssertEqual(
            kinds([leg(.put, 200, qty: -1), leg(.put, 190, qty: 1), leg(.call, 200, qty: -1), leg(.call, 210, qty: 1)]),
            [.ironButterfly]
        )
        XCTAssertEqual(
            kinds([leg(.put, 190, qty: 1), leg(.put, 185, qty: -1), leg(.call, 210, qty: 1), leg(.call, 215, qty: -1)]),
            [.reverseIronCondor]
        )
    }

    func testButterflyAndCondor() {
        XCTAssertEqual(
            kinds([leg(.call, 190, qty: 1), leg(.call, 200, qty: -2), leg(.call, 210, qty: 1)]),
            [.butterfly]
        )
        XCTAssertEqual(
            kinds([leg(.put, 180, qty: 1), leg(.put, 190, qty: -1), leg(.put, 200, qty: -1), leg(.put, 210, qty: 1)]),
            [.condor]
        )
    }

    func testCalendarAndDiagonal() {
        XCTAssertEqual(
            kinds([leg(.put, 400, exp: 20261218, qty: -1), leg(.put, 400, exp: 20270115, qty: 1)]),
            [.calendarSpread]
        )
        XCTAssertEqual(
            kinds([leg(.call, 410, exp: 20261218, qty: -1), leg(.call, 400, exp: 20270115, qty: 1)]),
            [.diagonalSpread]
        )
    }

    func testShortFarDatedLegIsNotGroupedAsCalendar() {
        XCTAssertEqual(
            Set(kinds([leg(.put, 400, exp: 20261218, qty: 1), leg(.put, 400, exp: 20270115, qty: -1)])),
            [.longPut, .shortPut]
        )
    }

    func testStraddleAndStrangle() {
        XCTAssertEqual(kinds([leg(.put, 200, qty: 1), leg(.call, 200, qty: 1)]), [.longStraddle])
        XCTAssertEqual(kinds([leg(.put, 200, qty: -1), leg(.call, 200, qty: -1)]), [.shortStraddle])
        XCTAssertEqual(kinds([leg(.put, 190, qty: 1), leg(.call, 210, qty: 1)]), [.longStrangle])
        XCTAssertEqual(kinds([leg(.put, 190, qty: -1), leg(.call, 210, qty: -1)]), [.shortStrangle])
    }

    func testUnevenQuantitiesLeaveARemainder() {
        let groups = OptionStrategyMatcher.groups(for: [leg(.call, 140, qty: 3), leg(.call, 150, qty: -2)])
        XCTAssertEqual(groups.count, 2)

        let spread = groups.first { $0.kind == .bullCallSpread }
        XCTAssertEqual(spread?.units, 2)
        XCTAssertEqual(spread?.legs.map(\.quantity), [2, -2])

        let single = groups.first { $0.kind == .longCall }
        XCTAssertEqual(single?.legs.map(\.quantity), [1])
    }

    func testRatioSpreadKeepsTheUncoveredShortVisible() {
        XCTAssertEqual(
            Set(kinds([leg(.call, 100, qty: 1), leg(.call, 110, qty: -2)])),
            [.bullCallSpread, .shortCall]
        )
    }

    func testDefinedRiskWinsOverStrangle() {
        XCTAssertEqual(
            Set(kinds([leg(.put, 190, qty: -1), leg(.call, 210, qty: -1), leg(.call, 215, qty: 1)])),
            [.bearCallSpread, .shortPut]
        )
    }

    func testUnderlyingsAndExpirationsNeverMix() {
        XCTAssertEqual(
            Set(kinds([leg(.call, 140, on: "AAPL", qty: 1), leg(.call, 150, on: "MSFT", qty: -1)])),
            [.longCall, .shortCall]
        )
        XCTAssertEqual(
            Set(kinds([leg(.put, 190, exp: 20261218, qty: 1), leg(.call, 210, exp: 20270115, qty: 1)])),
            [.longPut, .longCall]
        )
    }

    func testFractionalQuantityStaysSingle() {
        XCTAssertEqual(
            Set(kinds([leg(.call, 140, qty: Decimal(string: "1.5")!), leg(.call, 150, qty: -1)])),
            [.longCall, .shortCall]
        )
    }

    func testResultDoesNotDependOnInputOrder() {
        let inputs = [
            leg(.put, 190, qty: -2), leg(.put, 185, qty: 2), leg(.call, 210, qty: -2), leg(.call, 215, qty: 2),
            leg(.call, 140, on: "NVDA", qty: 3), leg(.call, 150, on: "NVDA", qty: -3),
            leg(.put, 400, on: "TSLA", exp: 20261218, qty: -1), leg(.put, 400, on: "TSLA", exp: 20270115, qty: 1)
        ]
        let forward = OptionStrategyMatcher.groups(for: inputs)
        let backward = OptionStrategyMatcher.groups(for: inputs.reversed())
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.map(\.kind), [.ironCondor, .bullCallSpread, .calendarSpread])
    }

    func testEveryContractIsAccountedForExactlyOnce() {
        let inputs = [
            leg(.put, 190, qty: -3), leg(.put, 185, qty: 2), leg(.call, 210, qty: -2), leg(.call, 215, qty: 5),
            leg(.call, 220, qty: -1), leg(.put, 200, exp: 20270219, qty: 4)
        ]
        var totals: [String: Decimal] = [:]
        for group in OptionStrategyMatcher.groups(for: inputs) {
            for leg in group.legs {
                totals[leg.input.symbol, default: 0] += leg.quantity
            }
        }
        for input in inputs {
            XCTAssertEqual(totals[input.symbol], input.quantity, input.symbol)
        }
    }

    func testIronCondorCreditAndProfitLoss() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -2, cost: Decimal(string: "2.10"), price: Decimal(string: "1.85")),
            leg(.put, 185, qty: 2, cost: Decimal(string: "1.05"), price: Decimal(string: "0.92")),
            leg(.call, 210, qty: -2, cost: Decimal(string: "2.05"), price: Decimal(string: "1.60")),
            leg(.call, 215, qty: 2, cost: Decimal(string: "1.13"), price: Decimal(string: "0.71"))
        ]).first)

        XCTAssertEqual(group.netCost, -394)
        XCTAssertEqual(group.marketValue, -364)
        XCTAssertEqual(group.unrealizedProfitLoss, 30)
        XCTAssertEqual(group.unrealizedProfitLossRatio, Decimal(30) / Decimal(394))
        XCTAssertEqual(group.legs.map(\.unrealizedProfitLoss), [-26, 50, 90, -84])
    }

    func testMissingCostLeavesProfitLossUnknown() throws {
        let missingCost = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.call, 140, qty: 1, cost: nil), leg(.call, 150, qty: -1)
        ]).first)
        XCTAssertNil(missingCost.netCost)
        XCTAssertNil(missingCost.unrealizedProfitLoss)
        XCTAssertNil(missingCost.unrealizedProfitLossRatio)
        XCTAssertNil(OptionStrategyDisplay.payoffSpec(missingCost, underlyingPrice: nil))

        let missingPrice = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.call, 140, qty: 1, cost: 2, price: nil), leg(.call, 150, qty: -1, cost: 1, price: 1)
        ]).first)
        XCTAssertEqual(missingPrice.netCost, 100)
        XCTAssertNil(missingPrice.marketValue)
        XCTAssertNil(missingPrice.unrealizedProfitLoss)
        XCTAssertNil(missingPrice.unrealizedProfitLossRatio)
    }

    func testIronCondorPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -2, cost: Decimal(string: "2.10")),
            leg(.put, 185, qty: 2, cost: Decimal(string: "1.05")),
            leg(.call, 210, qty: -2, cost: Decimal(string: "2.05")),
            leg(.call, 215, qty: 2, cost: Decimal(string: "1.13"))
        ]).first)
        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: 201.34))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)

        guard case .finite(let maxProfit) = metrics.maxProfit, case .finite(let maxLoss) = metrics.maxLoss else {
            return XCTFail("An iron condor has bounded profit and loss")
        }
        XCTAssertEqual(maxProfit, 394, accuracy: 0.001)
        XCTAssertEqual(maxLoss, -606, accuracy: 0.001)
        XCTAssertEqual(metrics.breakevens.count, 2)
        XCTAssertEqual(metrics.breakevens[0], 188.03, accuracy: 0.001)
        XCTAssertEqual(metrics.breakevens[1], 211.97, accuracy: 0.001)
        XCTAssertEqual(metrics.spotPnL ?? 0, 394, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: spec, at: 150), -606, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: spec, at: 260), -606, accuracy: 0.001)

        let vertices = OptionPayoffEngine.exactVertices(spec: spec, metrics: metrics)
        for strike in [185.0, 190, 210, 215] {
            XCTAssertTrue(vertices.contains { abs($0.price - strike) < 1e-6 }, "missing kink at \(strike)")
        }
    }

    func testDebitSpreadAndStraddlePayoffs() {
        let spread = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(contractType: .call, side: .long, strike: 140, premium: 6.20),
                OptionPayoffLeg(contractType: .call, side: .short, strike: 150, premium: 2.90)
            ],
            contracts: 3
        )
        let spreadMetrics = OptionPayoffEngine.computeMetrics(for: spread)
        assertBound(spreadMetrics.maxProfit, 2010)
        assertBound(spreadMetrics.maxLoss, -990)
        XCTAssertEqual(spreadMetrics.breakevens.count, 1)
        XCTAssertEqual(spreadMetrics.breakevens[0], 143.30, accuracy: 0.001)

        let straddle = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(contractType: .put, side: .long, strike: 100, premium: 3),
                OptionPayoffLeg(contractType: .call, side: .long, strike: 100, premium: 5)
            ],
            contracts: 1
        )
        let straddleMetrics = OptionPayoffEngine.computeMetrics(for: straddle)
        XCTAssertEqual(straddleMetrics.maxProfit, .unlimited)
        assertBound(straddleMetrics.maxLoss, -800)
        XCTAssertEqual(straddleMetrics.breakevens.count, 2)
        XCTAssertEqual(straddleMetrics.breakevens[0], 92, accuracy: 0.001)
        XCTAssertEqual(straddleMetrics.breakevens[1], 108, accuracy: 0.001)

        let butterfly = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(contractType: .call, side: .long, strike: 190, premium: 12),
                OptionPayoffLeg(contractType: .call, side: .short, strike: 200, premium: 6, ratio: 2),
                OptionPayoffLeg(contractType: .call, side: .long, strike: 210, premium: 2)
            ],
            contracts: 1
        )
        let butterflyMetrics = OptionPayoffEngine.computeMetrics(for: butterfly)
        assertBound(butterflyMetrics.maxProfit, 800)
        assertBound(butterflyMetrics.maxLoss, -200)
        XCTAssertEqual(butterflyMetrics.breakevens.count, 2)
        XCTAssertEqual(butterflyMetrics.breakevens[0], 192, accuracy: 0.001)
        XCTAssertEqual(butterflyMetrics.breakevens[1], 208, accuracy: 0.001)
    }

    func testCalendarHasNoExpirationPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 400, exp: 20261218, qty: -1), leg(.put, 400, exp: 20270115, qty: 1)
        ]).first)
        XCTAssertNil(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: 400))
    }

    private func shares(
        _ quantity: Decimal,
        on underlying: String = "AAPL",
        cost: Decimal? = 100,
        price: Decimal? = 100
    ) -> OptionStrategyStockInput {
        OptionStrategyStockInput(underlying: underlying, quantity: quantity, averageCost: cost, price: price)
    }

    private func kinds(_ inputs: [OptionStrategyLegInput], stocks: [OptionStrategyStockInput]) -> [OptionStrategyKind] {
        OptionStrategyMatcher.groups(for: inputs, stocks: stocks).map(\.kind)
    }

    func testSharesTurnSingleLegsIntoCoveredStrategies() {
        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(100)]), [.coveredCall])
        XCTAssertEqual(kinds([leg(.put, 190, qty: 1)], stocks: [shares(100)]), [.protectivePut])
        XCTAssertEqual(
            kinds([leg(.put, 190, qty: 2), leg(.call, 210, qty: -2)], stocks: [shares(200)]),
            [.collar]
        )
    }

    func testSharesCoverOnlyWholeLots() throws {
        let groups = OptionStrategyMatcher.groups(for: [leg(.call, 210, qty: -3)], stocks: [shares(250)])
        XCTAssertEqual(Set(groups.map(\.kind)), [.coveredCall, .shortCall])

        let covered = try XCTUnwrap(groups.first { $0.kind == .coveredCall })
        XCTAssertEqual(covered.units, 2)
        XCTAssertEqual(covered.stock?.shares, 200)
        XCTAssertEqual(covered.legs.map(\.quantity), [-2])
        XCTAssertEqual(groups.first { $0.kind == .shortCall }?.legs.map(\.quantity), [-1])

        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(99)]), [.shortCall])
    }

    func testOptionsCoverEachOtherBeforeSharesDo() {
        XCTAssertEqual(
            kinds([leg(.call, 210, qty: -1), leg(.call, 215, qty: 1)], stocks: [shares(100)]),
            [.bearCallSpread]
        )
        XCTAssertEqual(
            Set(kinds([leg(.put, 190, qty: -1), leg(.call, 210, qty: -1)], stocks: [shares(100)])),
            [.coveredCall, .shortPut]
        )
    }

    func testSharesOfAnotherUnderlyingOrShortSharesAreIgnored() {
        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(100, on: "MSFT")]), [.shortCall])
        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(-100)]), [.shortCall])
    }

    func testOneLotIsNeverPromisedTwice() {
        XCTAssertEqual(
            Set(kinds(
                [leg(.put, 190, qty: 1), leg(.call, 210, qty: -1), leg(.call, 220, qty: -1)],
                stocks: [shares(100)]
            )),
            [.collar, .shortCall]
        )
    }

    func testCoveredCallMoneyAndPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [leg(.call, 210, qty: -1, cost: Decimal(string: "2.05"), price: Decimal(string: "1.60"))],
            stocks: [shares(250, cost: Decimal(string: "189.20"), price: Decimal(string: "201.34"))]
        ).first)

        XCTAssertEqual(group.stock?.unrealizedProfitLoss, 1214)
        XCTAssertEqual(group.netCost, 18715)
        XCTAssertEqual(group.unrealizedProfitLoss, 1259)

        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: nil))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)
        assertBound(metrics.maxProfit, 2285)
        assertBound(metrics.maxLoss, -18715)
        XCTAssertEqual(metrics.breakevens.count, 1)
        XCTAssertEqual(metrics.breakevens[0], 187.15, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: spec, at: 300), 2285, accuracy: 0.001)
    }

    func testProtectivePutAndCollarPayoffs() throws {
        let put = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [leg(.put, 420, qty: 1, cost: Decimal(string: "9.80"))],
            stocks: [shares(100, cost: 432)]
        ).first)
        let putMetrics = OptionPayoffEngine.computeMetrics(
            for: try XCTUnwrap(OptionStrategyDisplay.payoffSpec(put, underlyingPrice: nil))
        )
        XCTAssertEqual(putMetrics.maxProfit, .unlimited)
        assertBound(putMetrics.maxLoss, -2180)
        XCTAssertEqual(putMetrics.breakevens.first ?? 0, 441.80, accuracy: 0.001)

        let collar = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [
                leg(.put, 130, qty: 2, cost: Decimal(string: "3.10")),
                leg(.call, 160, qty: -2, cost: Decimal(string: "2.80"))
            ],
            stocks: [shares(200, cost: 138)]
        ).first)
        XCTAssertEqual(collar.netCost, 27660)
        let collarMetrics = OptionPayoffEngine.computeMetrics(
            for: try XCTUnwrap(OptionStrategyDisplay.payoffSpec(collar, underlyingPrice: nil))
        )
        assertBound(collarMetrics.maxProfit, 4340)
        assertBound(collarMetrics.maxLoss, -1660)
        XCTAssertEqual(collarMetrics.breakevens.first ?? 0, 138.30, accuracy: 0.001)
    }

    func testListKeepsWholeSinglesAsPlainPositions() {
        func position(
            _ symbol: String,
            qty: String,
            side: String,
            avg: String = "1.00",
            cur: String = "1.20"
        ) -> Holding {
            Holding(
                assetID: nil, symbol: symbol, exchange: nil, assetClass: "us_option", assetMarginable: nil,
                quantity: qty, quantityAvailable: qty, averageEntryPrice: avg, side: side,
                marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
                unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: cur,
                lastDayPrice: nil, changeToday: nil
            )
        }

        let items = OptionPositionListItem.items(for: [
            position("NVDA270219C00140000", qty: "3", side: "long", avg: "1.00", cur: "1.60"),
            position("NVDA270219C00150000", qty: "-3", side: "short", avg: "0.60", cur: "0.90"),
            position("MSFT270319C00450000", qty: "1", side: "long"),
            position("NOT-AN-OPTION", qty: "1", side: "long")
        ])

        XCTAssertEqual(items.count, 3)
        guard case .position(let single) = items[0] else {
            return XCTFail("A lone contract stays a plain position")
        }
        XCTAssertEqual(single.symbol, "MSFT270319C00450000")
        guard case .strategy(let group, _) = items[1] else {
            return XCTFail("The two NVDA calls form a spread")
        }
        XCTAssertEqual(group.kind, .bullCallSpread)
        XCTAssertEqual(group.units, 3)
        XCTAssertEqual(group.unrealizedProfitLoss, 90)
        guard case .position(let unreadable) = items[2] else {
            return XCTFail("An unreadable symbol is still listed")
        }
        XCTAssertEqual(unreadable.symbol, "NOT-AN-OPTION")
    }

    func testReverseIronButterflyRecognitionAndPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -1, cost: Decimal(string: "1.50")),
            leg(.put, 200, qty: 1, cost: Decimal(string: "4.00")),
            leg(.call, 200, qty: 1, cost: Decimal(string: "4.50")),
            leg(.call, 210, qty: -1, cost: Decimal(string: "1.80"))
        ]).first)

        XCTAssertEqual(group.kind, .reverseIronButterfly)
        XCTAssertEqual(group.units, 1)
        XCTAssertEqual(group.legs.map(\.input.strike), [190, 200, 200, 210])
        XCTAssertEqual(group.netCost, 520)

        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: 200))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)
        assertBound(metrics.maxProfit, 480)
        assertBound(metrics.maxLoss, -520)
        XCTAssertEqual(metrics.breakevens.count, 2)
        XCTAssertEqual(metrics.breakevens[0], 194.80, accuracy: 0.001)
        XCTAssertEqual(metrics.breakevens[1], 205.20, accuracy: 0.001)
    }

    func testCalendarOrDiagonalLatestShortFirstPreventsNakedShort() {
        let groups = OptionStrategyMatcher.groups(for: [
            leg(.call, 200, exp: 20261120, qty: -1),
            leg(.call, 205, exp: 20261218, qty: 1),
            leg(.call, 210, exp: 20270115, qty: -1),
            leg(.call, 200, exp: 20270219, qty: 1)
        ])

        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(groups.allSatisfy { $0.kind == .diagonalSpread })
        XCTAssertFalse(groups.contains { $0.kind == .shortCall })
    }

    func testMixedMultipliersConserveSharesAndNeverMixAcrossLegs() throws {
        func multLeg(
            _ right: OptionRight,
            _ strike: Decimal,
            exp: Int,
            qty: Decimal,
            multiplier: Decimal
        ) -> OptionStrategyLegInput {
            OptionStrategyLegInput(
                symbol: "AAPL-\(exp)-\(right.rawValue)-\(strike)-\(multiplier)",
                underlying: "AAPL",
                right: right,
                strike: strike,
                expiration: exp,
                quantity: qty,
                averageCost: 1,
                price: 1,
                multiplier: multiplier
            )
        }

        let groups = OptionStrategyMatcher.groups(
            for: [
                multLeg(.call, 200, exp: 20261218, qty: 1, multiplier: 10),
                multLeg(.call, 210, exp: 20270115, qty: -5, multiplier: 100),
                multLeg(.call, 220, exp: 20270115, qty: 1, multiplier: 10)
            ],
            stocks: [shares(100)]
        )

        let totalAssignedShares = groups.compactMap(\.stock?.shares).reduce(Decimal.zero, +)
        XCTAssertLessThanOrEqual(totalAssignedShares, 100)
        let covered = try XCTUnwrap(groups.first { $0.kind == .coveredCall })
        XCTAssertEqual(covered.units, 1)
        XCTAssertEqual(covered.stock?.shares, 100)
        XCTAssertEqual(groups.first { $0.kind == .shortCall }?.legs.first?.quantity, -4)
        XCTAssertFalse(groups.contains { $0.kind == .bearCallSpread })
    }

    func testDuplicateContractAndStockInputsMergeDeterministicallyWithUniqueIDs() {
        let forwardInputs = [
            leg(.call, 190, qty: 1, cost: 10, price: 12),
            leg(.call, 200, qty: -1, cost: 5, price: 6),
            leg(.call, 200, qty: -1, cost: 7, price: 6),
            leg(.call, 210, qty: 1, cost: 2, price: 3)
        ]
        let forwardStocks = [shares(50, cost: 180, price: 195), shares(50, cost: 190, price: 195)]

        let forward = OptionStrategyMatcher.groups(for: forwardInputs, stocks: forwardStocks)
        let backward = OptionStrategyMatcher.groups(for: forwardInputs.reversed(), stocks: forwardStocks.reversed())

        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.map(\.kind), [.butterfly])
        XCTAssertEqual(forward[0].legs.count, 3)
        XCTAssertEqual(Set(forward[0].legs.map(\.id)).count, 3)
        XCTAssertEqual(forward[0].legs[1].input.averageCost, 6)
    }

    func testOCCSymbolStripsSpacesRejectsInvalidDatesAndExtractsBaseUnderlying() throws {
        let padded = try XCTUnwrap(OCCOptionSymbol("AAPL  270115C00200000"))
        XCTAssertEqual(padded.symbol, "AAPL270115C00200000")
        XCTAssertEqual(padded.underlying, "AAPL")
        XCTAssertEqual(OCCOptionSymbol.underlyingSymbol(for: "AAPL  270115C00200000", isOption: true), "AAPL")
        XCTAssertEqual(OCCOptionSymbol.baseUnderlying(from: "AAPL1"), "AAPL")
        XCTAssertEqual(OCCOptionSymbol.baseUnderlying(from: "BRK.B"), "BRK.B")

        XCTAssertNil(OCCOptionSymbol("AAPL270231C00200000"))
        XCTAssertNil(OCCOptionSymbol("AAPL270115C00000000"))
    }

    func testGuaranteedProfitCollarBoundTextAndScrubDenominator() throws {
        let collar = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [
                leg(.put, 140, qty: 1, cost: 2),
                leg(.call, 160, qty: -1, cost: 2)
            ],
            stocks: [shares(100, cost: 100)]
        ).first)

        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(collar, underlyingPrice: 150))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)
        assertBound(metrics.maxProfit, 6000)
        assertBound(metrics.maxLoss, 4000)
        XCTAssertTrue(metrics.breakevens.isEmpty)

        let en = Locale(identifier: "en")
        XCTAssertEqual(OptionStrategyDisplay.boundText(metrics.maxLossDecimal, locale: en), "+$4,000.00")
        XCTAssertEqual(OptionStrategyDisplay.boundText(metrics.maxProfitDecimal, locale: en), "+$6,000.00")

        let span = metrics.priceMax - metrics.priceMin
        let normX = CGFloat((150 - metrics.priceMin) / span)
        let sample = OptionPayoffEngine.scrubSample(spec: spec, metrics: metrics, normalizedX: normX)
        XCTAssertEqual(sample.expirationPnL, 5000, accuracy: 1)
        XCTAssertEqual(sample.returnFraction ?? 0, 0.5, accuracy: 0.01)
    }

    func testPayoffEngineBreakevenEdgeCasesAndExactDecimalPrecision() {
        let touchZero = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(190), premium: Decimal(12)),
                OptionPayoffLeg(right: .call, side: .short, strike: Decimal(200), premium: Decimal(2), ratio: 2),
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(210), premium: Decimal(2))
            ],
            contracts: 1
        )
        let touchMetrics = OptionPayoffEngine.computeMetrics(for: touchZero)
        XCTAssertEqual(touchMetrics.breakevensDecimal, [200])

        let zeroCostSpread = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(140), premium: Decimal(5)),
                OptionPayoffLeg(right: .call, side: .short, strike: Decimal(150), premium: Decimal(5))
            ],
            contracts: 1000
        )
        let zeroSpreadMetrics = OptionPayoffEngine.computeMetrics(for: zeroCostSpread)
        XCTAssertEqual(zeroSpreadMetrics.breakevensDecimal, [140])

        let largeZeroSpread = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(5000), premium: Decimal(string: "12.34")!),
                OptionPayoffLeg(right: .call, side: .short, strike: Decimal(5050), premium: Decimal(string: "12.34")!)
            ],
            contracts: 1000
        )
        XCTAssertEqual(OptionPayoffEngine.computeMetrics(for: largeZeroSpread).breakevensDecimal, [5000])

        let stockOnly = OptionPayoffSpec(
            legs: [],
            stock: OptionPayoffStock(costBasis: Decimal(100), ratio: Decimal(1)),
            contracts: 1
        )
        let stockMetrics = OptionPayoffEngine.computeMetrics(for: stockOnly)
        XCTAssertEqual(stockMetrics.breakevensDecimal, [100])
        XCTAssertGreaterThan(stockMetrics.priceMax, 110)

        let fractionalGroup = OptionStrategyMatcher.groups(for: [
            leg(.call, 200, qty: Decimal(string: "1.5")!, cost: 3)
        ]).first!
        XCTAssertNil(OptionStrategyDisplay.payoffSpec(fractionalGroup, underlyingPrice: 205))
    }

    func testLongExpirationRespectsAppLocaleAndUTCTimeZone() {
        let en = OptionStrategyDisplay.longExpiration(20270115, locale: Locale(identifier: "en_US"))
        let zh = OptionStrategyDisplay.longExpiration(20270115, locale: Locale(identifier: "zh-Hans"))

        XCTAssertTrue(en.contains("Jan") && en.contains("15") && en.contains("2027"), "Got \(en)")
        XCTAssertTrue(zh.contains("2027") && zh.contains("1") && zh.contains("15"), "Got \(zh)")
        XCTAssertNotEqual(en, zh)
    }

    func testLegInputPreservesNegativeDilutedCostAndHandlesUnsignedShort() throws {
        let negativeCostShort = Holding(
            assetID: nil, symbol: "AAPL270115C00200000", exchange: nil, assetClass: "us_option",
            assetMarginable: nil, quantity: "-2", quantityAvailable: "-2",
            averageEntryPrice: "-1.50", side: nil, marketValue: nil, costBasis: nil,
            unrealizedPL: nil, unrealizedPLPC: nil, unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil, currentPrice: "2.00", lastDayPrice: nil, changeToday: nil
        )
        let leg = try XCTUnwrap(OptionStrategyLegInput(position: negativeCostShort))
        XCTAssertEqual(leg.quantity, -2)
        XCTAssertEqual(leg.averageCost, Decimal(string: "-1.50"))
        XCTAssertEqual(leg.price, 2)
    }

    func testStrategyLookupAndPortfolioStateCacheTrackLiveUpdatesAndClose() throws {
        func option(_ symbol: String, qty: String, price: String) -> Holding {
            Holding(
                assetID: nil, symbol: symbol, exchange: nil, assetClass: "us_option", assetMarginable: nil,
                quantity: qty, quantityAvailable: qty, averageEntryPrice: "1.00", side: qty.hasPrefix("-") ? "short" : "long",
                marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
                unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: price,
                lastDayPrice: nil, changeToday: nil
            )
        }

        var state = PortfolioState()
        state.applyPositions([
            option("NVDA270219C00140000", qty: "1", price: "2.00"),
            option("NVDA270219C00150000", qty: "-1", price: "1.00")
        ])

        let spread = try XCTUnwrap(state.optionStrategies.first { $0.kind == .bullCallSpread })
        XCTAssertEqual(state.optionStrategy(id: spread.id)?.unrealizedProfitLoss, 100)

        state.applyPositions([
            option("NVDA270219C00140000", qty: "1", price: "3.00"),
            option("NVDA270219C00150000", qty: "-1", price: "1.00")
        ])
        XCTAssertEqual(state.optionStrategy(id: spread.id)?.unrealizedProfitLoss, 200)

        state.applyPositions([
            option("NVDA270219C00140000", qty: "1", price: "3.00")
        ])
        XCTAssertNil(state.optionStrategy(id: spread.id))
    }

    func testPositionsSharePayloadSortsAllocationByValueAndKeepsLeftoverSingleLegPositive() throws {
        func makeHolding(
            symbol: String,
            assetClass: String,
            qty: String,
            side: String,
            avgEntry: String,
            price: String,
            marketValue: String,
            unrealizedPL: String,
            currency: String? = "USD"
        ) -> Holding {
            Holding(
                assetID: symbol,
                symbol: symbol,
                exchange: nil,
                assetClass: assetClass,
                assetMarginable: nil,
                quantity: qty,
                quantityAvailable: qty,
                averageEntryPrice: avgEntry,
                side: side,
                marketValue: marketValue,
                costBasis: nil,
                unrealizedPL: unrealizedPL,
                unrealizedPLPC: nil,
                unrealizedIntradayPL: nil,
                unrealizedIntradayPLPC: nil,
                currentPrice: price,
                lastDayPrice: nil,
                changeToday: nil,
                currency: currency
            )
        }

        let account = try JSONDecoder().decode(
            AlpacaAccount.self,
            from: Data(#"{"id":"acct-1","currency":"usd"}"#.utf8)
        )

        let positions: [Holding] = [
            makeHolding(
                symbol: "BOXX", assetClass: "us_equity", qty: "1000", side: "long",
                avgEntry: "100.00", price: "100.05", marketValue: "100050", unrealizedPL: "50", currency: nil
            ),
            makeHolding(
                symbol: "AAPL", assetClass: "us_equity", qty: "5", side: "long",
                avgEntry: "180.00", price: "220.00", marketValue: "1100", unrealizedPL: "200"
            ),
            makeHolding(
                symbol: "MSFT", assetClass: "us_equity", qty: "2", side: "long",
                avgEntry: "400.00", price: "550.00", marketValue: "1100", unrealizedPL: "300"
            ),
            makeHolding(
                symbol: "NVDA270115P00120000", assetClass: "us_option", qty: "2", side: "long",
                avgEntry: "2.00", price: "1.00", marketValue: "200", unrealizedPL: "-200"
            ),
            makeHolding(
                symbol: "NVDA270115P00130000", assetClass: "us_option", qty: "-3", side: "short",
                avgEntry: "5.00", price: "3.00", marketValue: "-900", unrealizedPL: "600"
            ),
            makeHolding(
                symbol: "TSLA270115C00300000", assetClass: "us_option", qty: "1", side: "long",
                avgEntry: "10.00", price: "14.00", marketValue: "1400", unrealizedPL: "400"
            ),
            makeHolding(
                symbol: "0700.HK", assetClass: "us_equity", qty: "100", side: "long",
                avgEntry: "300.00", price: "350.00", marketValue: "35000", unrealizedPL: "5000", currency: "HKD"
            )
        ]

        let payload = PositionsSharePayload(positions: positions, account: account)
        let en = Locale(identifier: "en")

        XCTAssertEqual(payload.countedHoldings.count, 6)

        let slices = payload.allocationSlices(limit: 4, locale: en)
        XCTAssertEqual(slices.count, 4)
        XCTAssertEqual(slices.first?.title, "BOXX")
        XCTAssertEqual(slices.last?.id, "others")

        let rows = payload.visibleRows(limit: 5)
        XCTAssertEqual(rows.count, 5)

        let spread = try XCTUnwrap(payload.holdings.first { $0.title(locale: en) == "NVDA Bull put spread" })
        XCTAssertEqual(spread.entryPriceText, "-$3.00")
        XCTAssertEqual(spread.latestPriceText, "-$2.00")

        let leftoverShort = try XCTUnwrap(payload.holdings.first { $0.title(locale: en) == "NVDA Put 130" })
        XCTAssertEqual(leftoverShort.entryPriceText, "$5.00")
        XCTAssertEqual(leftoverShort.latestPriceText, "$3.00")
        XCTAssertEqual(leftoverShort.subtitle(locale: en), "01/15 · -1 contract")

        let singleContract = try XCTUnwrap(payload.holdings.first { $0.title(locale: en) == "TSLA Call 300" })
        XCTAssertEqual(singleContract.subtitle(locale: en), "01/15 · +1 contract")
    }

    @MainActor
    func testSharePostersRenderAcrossLocalesColorSchemesAndEdgeStrategies() throws {
        let single = OptionStrategyMatcher.groups(for: [
            leg(.call, 340, on: "MSFT", exp: 20270115, qty: 1, cost: Decimal(string: "5.25")!, price: Decimal(string: "7.80")!)
        ]).first!

        let ironButterfly = OptionStrategyMatcher.groups(for: [
            leg(.put, 190, on: "AAPL", exp: 20270115, qty: 2, cost: 1, price: Decimal(string: "0.80")!),
            leg(.put, 200, on: "AAPL", exp: 20270115, qty: -2, cost: 4, price: Decimal(string: "3.20")!),
            leg(.call, 200, on: "AAPL", exp: 20270115, qty: -2, cost: 4, price: Decimal(string: "3.30")!),
            leg(.call, 210, on: "AAPL", exp: 20270115, qty: 2, cost: 1, price: Decimal(string: "0.90")!)
        ]).first!

        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        func yyyymmdd(daysFromToday: Int) -> Int {
            let d = cal.date(byAdding: .day, value: daysFromToday, to: today)!
            let c = cal.dateComponents([.year, .month, .day], from: d)
            return c.year! * 10_000 + c.month! * 100 + c.day!
        }
        let calendarSpread = OptionStrategyMatcher.groups(for: [
            leg(.call, 200, on: "NVDA", exp: yyyymmdd(daysFromToday: 21), qty: -10, cost: Decimal(string: "4.125")!, price: Decimal(string: "3.800")!),
            leg(.call, 200, on: "NVDA", exp: yyyymmdd(daysFromToday: 30), qty: 10, cost: Decimal(string: "5.250")!, price: Decimal(string: "5.100")!)
        ]).first!

        let coveredCallMissingCost = OptionStrategyMatcher.groups(
            for: [leg(.call, 220, on: "AAPL", exp: 20270115, qty: -1, cost: nil, price: 2)],
            stocks: [OptionStrategyStockInput(underlying: "AAPL", quantity: 100, averageCost: 190, price: 210)]
        ).first!

        for group in [single, ironButterfly, calendarSpread, coveredCallMissingCost] {
            let payload = OptionStrategySharePayload(group: group, underlyingPrice: 200)
            for localeID in ["en", "zh-Hans"] {
                for scheme in [ColorScheme.light, ColorScheme.dark] {
                    for format in SharePosterFormat.allCases {
                        XCTAssertEqual(
                            SharePosterRenderer.image(
                                options: SharePosterOptions(format: format),
                                locale: Locale(identifier: localeID),
                                colorScheme: scheme, market: .greenUp
                            ) {
                                OptionStrategyShareCard(payload: payload)
                            }?.image.size,
                            format.renderSize
                        )
                    }
                }
            }
        }

        func optHolding(_ symbol: String, qty: String, side: String, mv: String, pl: String) -> Holding {
            Holding(
                assetID: symbol, symbol: symbol, exchange: nil, assetClass: "us_option",
                assetMarginable: nil, quantity: qty, quantityAvailable: qty,
                averageEntryPrice: "3.00", side: side, marketValue: mv, costBasis: nil,
                unrealizedPL: pl, unrealizedPLPC: nil, unrealizedIntradayPL: nil,
                unrealizedIntradayPLPC: nil, currentPrice: "4.00", lastDayPrice: nil, changeToday: nil
            )
        }
        let portfolioPayload = PositionsSharePayload(
            positions: [
                optHolding("AAPL270115C00200000", qty: "2", side: "long", mv: "800", pl: "200"),
                optHolding("AAPL270115C00210000", qty: "-2", side: "short", mv: "-400", pl: "150"),
                optHolding("MSFT270115P00470000", qty: "1", side: "long", mv: "400", pl: "100"),
                optHolding("NVDA270115C00140000", qty: "3", side: "long", mv: "1200", pl: "300"),
                optHolding("GOOGL270115C00200000", qty: "-1", side: "short", mv: "-400", pl: "-80"),
                optHolding("AMZN270115P00200000", qty: "2", side: "long", mv: "800", pl: "120")
            ],
            account: nil
        )
        for localeID in ["en", "zh-Hans"] {
            for format in SharePosterFormat.allCases {
                XCTAssertEqual(
                    SharePosterRenderer.image(
                        options: SharePosterOptions(format: format),
                        locale: Locale(identifier: localeID),
                        colorScheme: .dark, market: .greenUp
                    ) {
                        PositionsShareCard(payload: portfolioPayload)
                    }?.image.size,
                    format.renderSize
                )
            }
        }
    }

    private func order(
        id: String = "combo",
        symbol: String = "AAPL",
        assetClass: String? = "us_option",
        side: String?,
        orderClass: String? = "mleg",
        orderType: String = "limit",
        quantity: String? = "10",
        filledQuantity: String? = "0",
        filledAveragePrice: String? = nil,
        limitPrice: String? = nil,
        stopPrice: String? = nil,
        status: String = "new",
        submittedAt: String? = "2026-12-09T15:52:00Z",
        filledAt: String? = nil,
        positionIntent: String? = nil,
        legs: [AlpacaOrder]? = nil
    ) -> AlpacaOrder {
        AlpacaOrder(
            id: id,
            clientOrderID: nil,
            createdAt: submittedAt,
            updatedAt: nil,
            submittedAt: submittedAt,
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
            quantity: quantity,
            filledQuantity: filledQuantity,
            filledAveragePrice: filledAveragePrice,
            notional: nil,
            orderClass: orderClass,
            orderType: orderType,
            side: side,
            type: orderType,
            positionIntent: positionIntent,
            timeInForce: "day",
            limitPrice: limitPrice,
            stopPrice: stopPrice,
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

    private func orderLeg(
        _ symbol: String,
        _ side: String,
        assetClass: String? = "us_option",
        qty: String? = "10",
        filledQty: String? = "0",
        filledAveragePrice: String? = nil,
        positionIntent: String? = nil,
        id: String = ""
    ) -> AlpacaOrder {
        order(
            id: id,
            symbol: symbol,
            assetClass: assetClass,
            side: side,
            quantity: qty,
            filledQuantity: filledQty,
            filledAveragePrice: filledAveragePrice,
            positionIntent: positionIntent,
            legs: nil
        )
    }

    private func holdingPosition(
        symbol: String,
        assetClass: String,
        quantity: String,
        side: String
    ) -> Holding {
        Holding(
            assetID: symbol,
            symbol: symbol,
            exchange: "NASDAQ",
            assetClass: assetClass,
            assetMarginable: true,
            quantity: quantity,
            quantityAvailable: quantity,
            averageEntryPrice: "10",
            side: side,
            marketValue: "100",
            costBasis: "100",
            unrealizedPL: "0",
            unrealizedPLPC: "0",
            unrealizedIntradayPL: "0",
            unrealizedIntradayPLPC: "0",
            currentPrice: "10",
            lastDayPrice: "10",
            changeToday: "0"
        )
    }

    func testCombinationOrderIsRecognizedAsItsStrategy() throws {
        let spread = order(
            side: "sell",
            limitPrice: "0.48",
            legs: [orderLeg("AAPL270115P00195000", "buy"), orderLeg("AAPL270115P00200000", "sell")]
        )

        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(spread))
        XCTAssertEqual(strategy.kind, .bullPutSpread)
        XCTAssertEqual(strategy.underlying, "AAPL")
        XCTAssertEqual(strategy.combinations, 10)
        XCTAssertEqual(strategy.netPrice, Decimal(string: "0.48"))
        XCTAssertTrue(strategy.isCredit)
        XCTAssertEqual(strategy.legs.map(\.quantity), [10, -10])
        XCTAssertEqual(OrderStrategyDisplay.contractSummary(strategy), "01/15 195/200P")
    }

    func testIronCondorOrderSummarizesBothSides() throws {
        let condor = order(
            side: "sell",
            quantity: "2",
            limitPrice: "1.15",
            legs: [
                orderLeg("SPY270115P00590000", "buy", qty: "2"),
                orderLeg("SPY270115P00600000", "sell", qty: "2"),
                orderLeg("SPY270115C00640000", "sell", qty: "2"),
                orderLeg("SPY270115C00650000", "buy", qty: "2")
            ]
        )

        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(condor))
        XCTAssertEqual(strategy.kind, .ironCondor)
        XCTAssertEqual(OrderStrategyDisplay.contractSummary(strategy), "01/15 590/600P 640/650C")
    }

    func testUnmatchedCombinationIsACustomCombo() throws {
        let combo = order(
            side: "buy",
            limitPrice: "2.10",
            legs: [orderLeg("AAPL270115C00200000", "buy"), orderLeg("AAPL270115P00190000", "sell")]
        )

        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(combo))
        XCTAssertNil(strategy.kind)
        XCTAssertEqual(strategy.legs.count, 2)
        XCTAssertFalse(strategy.isCredit)
        XCTAssertEqual(OrderStrategyDisplay.name(strategy, locale: Locale(identifier: "en")), "Custom combo")
    }

    func testOnlyCombinationOrdersWithReadableLegsResolve() {
        XCTAssertNil(OrderOptionStrategy.resolve(order(side: "sell", legs: nil)))
        XCTAssertNil(OrderOptionStrategy.resolve(order(
            side: "buy",
            orderClass: "bracket",
            legs: [orderLeg("AAPL270115P00195000", "sell")]
        )))
        XCTAssertNil(OrderOptionStrategy.resolve(order(
            side: "sell",
            legs: [orderLeg("AAPL270115P00195000", "buy"), orderLeg("NOT-A-CONTRACT", "sell")]
        )))
    }

    func testCreditSpreadPayoffUsesTheNetPrice() throws {
        let spread = order(
            side: "sell",
            limitPrice: "0.48",
            legs: [orderLeg("AAPL270115P00195000", "buy"), orderLeg("AAPL270115P00200000", "sell")]
        )
        let spec = try XCTUnwrap(OrderOptionStrategy.resolve(spread)?.payoffSpec(underlyingPrice: 230))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)

        assertBound(metrics.maxProfit, 480)
        assertBound(metrics.maxLoss, -4520)
        XCTAssertEqual(metrics.breakevensDecimal, [Decimal(string: "199.52")!])
    }

    func testCombinationOrdersStayOutOfStockFIFO() {
        let stockBuy = order(
            id: "stock",
            assetClass: "us_equity",
            side: "buy",
            orderClass: "simple",
            quantity: "10",
            filledQuantity: "10",
            filledAveragePrice: "200"
        )
        let combo = order(
            side: "sell",
            filledQuantity: "10",
            filledAveragePrice: "0.48",
            limitPrice: "0.48",
            legs: [orderLeg("AAPL270115P00195000", "buy"), orderLeg("AAPL270115P00200000", "sell")]
        )

        XCTAssertNil(OrderPerformanceSnapshot.resolve(order: combo, symbolOrders: [stockBuy, combo], currentPrice: 230))
        XCTAssertNil(OrderBracketRole.resolve(for: combo, in: [stockBuy, combo]))

        let stockSnapshot = OrderPerformanceSnapshot.resolve(
            order: stockBuy,
            symbolOrders: [stockBuy, combo],
            currentPrice: 230,
            currentPositionQuantity: 10
        )
        guard case .unrealized(let metrics) = stockSnapshot else {
            return XCTFail("Expected unrealized stock metrics unaffected by combo order")
        }
        XCTAssertEqual(metrics.openQuantity, 10)
        XCTAssertEqual(metrics.pnlAmount, 300)
    }

    func testAlpacaMultiLegShapeResolvesWithEmptySymbolNilSideAndLegFillPrices() throws {
        let openCredit = order(
            symbol: "",
            assetClass: nil,
            side: nil,
            quantity: "4",
            limitPrice: "-0.48",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "4"),
                orderLeg("AAPL270115P00200000", "sell", qty: "4")
            ]
        )
        let openStrategy = try XCTUnwrap(OrderOptionStrategy.resolve(openCredit))
        XCTAssertEqual(openStrategy.underlying, "AAPL")
        XCTAssertEqual(openStrategy.kind, .bullPutSpread)
        XCTAssertTrue(openStrategy.isCredit)
        XCTAssertEqual(openStrategy.netPrice, Decimal(string: "0.48"))

        let filledFromLegs = order(
            symbol: "",
            assetClass: nil,
            side: nil,
            quantity: "2",
            filledQuantity: "2",
            filledAveragePrice: nil,
            limitPrice: "-0.50",
            status: "filled",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "2", filledQty: "2", filledAveragePrice: "1.10"),
                orderLeg("AAPL270115P00200000", "sell", qty: "2", filledQty: "2", filledAveragePrice: "1.65")
            ]
        )
        let filledStrategy = try XCTUnwrap(OrderOptionStrategy.resolve(filledFromLegs))
        XCTAssertTrue(filledStrategy.isCredit)
        XCTAssertEqual(filledStrategy.netPrice, Decimal(string: "0.55"))
    }

    func testPartialFillZeroPriceAndFractionalDisplay() throws {
        let partial = order(
            side: "sell",
            quantity: "10",
            filledQuantity: "3",
            filledAveragePrice: "0",
            limitPrice: "0.50",
            status: "partially_filled",
            legs: [orderLeg("AAPL270115P00195000", "buy"), orderLeg("AAPL270115P00200000", "sell")]
        )
        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(partial))
        XCTAssertEqual(strategy.filledCombinations, 3)
        XCTAssertEqual(strategy.netPrice, 0)
        XCTAssertEqual(OrderStrategyDisplay.combinationsText(strategy, locale: Locale(identifier: "en")), "3/10 sets")
        XCTAssertEqual(OrderStrategyDisplay.combinationsText(strategy, locale: Locale(identifier: "zh-Hans")), "3/10 组")
        XCTAssertEqual(OrderStrategyDisplay.netPriceWithDirectionText(strategy, locale: Locale(identifier: "en")), "$0.00")

        XCTAssertEqual(
            OrderStrategyDisplay.unitCountText(Decimal(string: "1.5")!, locale: Locale(identifier: "zh-Hans")),
            "1.5"
        )
    }

    func testRatioSpreadsButterflyAndExactNonDivisibleRatioPayoff() throws {
        let butterfly = order(
            side: "buy",
            quantity: "2",
            limitPrice: "1.20",
            legs: [
                orderLeg("AAPL270115C00190000", "buy", qty: "2"),
                orderLeg("AAPL270115C00200000", "sell", qty: "4"),
                orderLeg("AAPL270115C00210000", "buy", qty: "2")
            ]
        )
        let butterflyStrategy = try XCTUnwrap(OrderOptionStrategy.resolve(butterfly))
        XCTAssertEqual(butterflyStrategy.kind, .butterfly)
        let butterflySpec = try XCTUnwrap(butterflyStrategy.payoffSpec(underlyingPrice: 200))
        let butterflyMetrics = OptionPayoffEngine.computeMetrics(for: butterflySpec)
        assertBound(butterflyMetrics.maxProfit, 1760)
        assertBound(butterflyMetrics.maxLoss, -240)

        let ratioCall = order(
            side: "sell",
            quantity: "1",
            limitPrice: "1.00",
            legs: [
                orderLeg("AAPL270115C00200000", "buy", qty: "1"),
                orderLeg("AAPL270115C00210000", "sell", qty: "3")
            ]
        )
        let ratioStrategy = try XCTUnwrap(OrderOptionStrategy.resolve(ratioCall))
        let ratioSpec = try XCTUnwrap(ratioStrategy.payoffSpec(underlyingPrice: 205))
        let ratioMetrics = OptionPayoffEngine.computeMetrics(for: ratioSpec)
        assertBound(ratioMetrics.maxProfit, 1100)
        XCTAssertEqual(ratioMetrics.maxLoss, .unlimited)
        XCTAssertEqual(ratioMetrics.breakevensDecimal, [Decimal(string: "215.5")!])
    }

    func testCalendarSpreadHasNoPayoffSpec() throws {
        let calendar = order(
            side: "buy",
            quantity: "1",
            limitPrice: "1.50",
            legs: [
                orderLeg("AAPL270115C00200000", "sell", qty: "1"),
                orderLeg("AAPL270219C00200000", "buy", qty: "1")
            ]
        )
        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(calendar))
        XCTAssertEqual(strategy.kind, .calendarSpread)
        XCTAssertFalse(strategy.hasSingleExpiration)
        XCTAssertFalse(strategy.supportsPayoffChart)
        XCTAssertNil(strategy.payoffSpec(underlyingPrice: 200))
    }

    func testZeroNetPriceAndSingleLegPayoffRules() throws {
        let zeroSpread = order(
            side: "buy",
            quantity: "1",
            limitPrice: "0",
            legs: [
                orderLeg("AAPL270115C00200000", "buy", qty: "1"),
                orderLeg("AAPL270115C00210000", "sell", qty: "1")
            ]
        )
        let zeroSpec = try XCTUnwrap(OrderOptionStrategy.resolve(zeroSpread)?.payoffSpec(underlyingPrice: 205))
        XCTAssertEqual(zeroSpec.netPremiumPerShareDecimal, 0)

        let zeroSingle = order(
            side: "buy",
            quantity: "1",
            limitPrice: "0",
            legs: [orderLeg("AAPL270115C00200000", "buy", qty: "1")]
        )
        XCTAssertNil(OrderOptionStrategy.resolve(zeroSingle)?.payoffSpec(underlyingPrice: 205))

        let pricedSingle = order(
            side: "buy",
            quantity: "1",
            limitPrice: "3.50",
            legs: [orderLeg("AAPL270115C00200000", "buy", qty: "1")]
        )
        let singleSpec = try XCTUnwrap(OrderOptionStrategy.resolve(pricedSingle)?.payoffSpec(underlyingPrice: 205))
        assertBound(OptionPayoffEngine.computeMetrics(for: singleSpec).maxLoss, -350)
    }

    func testTradeMarkersExcludeMultiLegAndPreserveEmptyIDPlainOrders() {
        let stockOne = order(
            id: "",
            assetClass: "us_equity",
            side: "buy",
            orderClass: "simple",
            quantity: "5",
            filledQuantity: "5",
            filledAveragePrice: "200",
            status: "filled",
            filledAt: "2026-12-09T15:52:00Z"
        )
        let stockTwo = order(
            id: "",
            assetClass: "us_equity",
            side: "sell",
            orderClass: "simple",
            quantity: "2",
            filledQuantity: "2",
            filledAveragePrice: "210",
            status: "filled",
            filledAt: "2026-12-09T16:52:00Z"
        )
        let combo = order(
            id: "combo-1",
            side: "sell",
            filledQuantity: "1",
            filledAveragePrice: "0.48",
            status: "filled",
            filledAt: "2026-12-09T17:52:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "1", filledQty: "1", filledAveragePrice: "1.00", id: ""),
                orderLeg("AAPL270115P00200000", "sell", qty: "1", filledQty: "1", filledAveragePrice: "1.48", id: "")
            ]
        )

        let executions = AssetTradeMarkerMapper.executions(from: [stockOne, stockTwo, combo], symbol: "AAPL")
        XCTAssertEqual(executions.count, 2)
        XCTAssertEqual(executions.map(\.side), [.buy, .sell])
    }

    func testBracketRoleAndActionCapabilitiesAndFilterAndExpiration() {
        let entry = order(
            id: "entry",
            assetClass: "us_equity",
            side: "buy",
            orderClass: "bracket",
            quantity: "10",
            limitPrice: "200"
        )
        let tp = order(
            id: "tp",
            assetClass: "us_equity",
            side: "sell",
            orderClass: "oco",
            quantity: "10",
            limitPrice: "220",
            status: "held"
        )
        let sl = order(
            id: "sl",
            assetClass: "us_equity",
            side: "sell",
            orderClass: "oco",
            orderType: "stop",
            quantity: "10",
            stopPrice: "190",
            status: "held"
        )
        let combo = order(
            id: "combo",
            symbol: "",
            assetClass: nil,
            side: nil,
            quantity: "1",
            limitPrice: "-0.48",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "1"),
                orderLeg("AAPL270115P00200000", "sell", qty: "1")
            ]
        )

        let all = [entry, tp, sl, combo]
        XCTAssertEqual(OrderBracketRole.resolve(for: entry, in: all), .bracketEntry)
        XCTAssertEqual(OrderBracketRole.resolve(for: tp, in: all), .takeProfit)
        XCTAssertEqual(OrderBracketRole.resolve(for: sl, in: all), .stopLoss)

        XCTAssertFalse(combo.supportsPriceReplacement)
        XCTAssertTrue(combo.supportsCancellation)

        let filtered = OrdersFilterCriteria(timeRange: .all, symbols: ["AAPL"]).filteredOrders(from: [combo])
        XCTAssertEqual(filtered.map(\.id), ["combo"])

        let strategy = OrderOptionStrategy.resolve(combo)!
        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = TimeZone(identifier: "America/New_York")!
        let beforeExpiry = nyCalendar.date(from: DateComponents(year: 2027, month: 1, day: 15))!
        let afterExpiry = nyCalendar.date(from: DateComponents(year: 2027, month: 1, day: 16))!
        XCTAssertFalse(strategy.isExpired(now: beforeExpiry))
        XCTAssertTrue(strategy.isExpired(now: afterExpiry))
    }

    func testStockOptionCombosResolveAndComputeExactPayoff() throws {
        let coveredCallOrder = order(
            symbol: "F",
            side: "buy",
            quantity: "1",
            limitPrice: "11.20",
            legs: [
                orderLeg("F", "buy", assetClass: "us_equity", qty: "100"),
                orderLeg("F260618C00021000", "sell", qty: "1")
            ]
        )
        let coveredCall = try XCTUnwrap(OrderOptionStrategy.resolve(coveredCallOrder))
        XCTAssertEqual(coveredCall.underlying, "F")
        XCTAssertEqual(coveredCall.kind, .coveredCall)
        XCTAssertEqual(coveredCall.stock?.shares, 100)
        XCTAssertEqual(OrderStrategyDisplay.contractSummary(coveredCall), "06/18 21C")
        let coveredCallSpec = try XCTUnwrap(coveredCall.payoffSpec(underlyingPrice: Decimal(string: "11.52")))
        let coveredCallMetrics = OptionPayoffEngine.computeMetrics(for: coveredCallSpec)
        assertBound(coveredCallMetrics.maxProfit, 980)
        assertBound(coveredCallMetrics.maxLoss, -1120)
        XCTAssertEqual(coveredCallMetrics.breakevens.count, 1)
        XCTAssertEqual(coveredCallMetrics.breakevens[0], 11.20, accuracy: 0.001)

        let coveredPutOrder = order(
            symbol: "F",
            side: "buy",
            quantity: "1",
            limitPrice: "12.00",
            legs: [
                orderLeg("F", "buy", assetClass: "us_equity", qty: "100"),
                orderLeg("F260618P00007000", "buy", qty: "1")
            ]
        )
        let coveredPut = try XCTUnwrap(OrderOptionStrategy.resolve(coveredPutOrder))
        XCTAssertEqual(coveredPut.kind, .protectivePut)
        XCTAssertEqual(coveredPut.stock?.shares, 100)
        let coveredPutSpec = try XCTUnwrap(coveredPut.payoffSpec(underlyingPrice: Decimal(string: "11.52")))
        let coveredPutMetrics = OptionPayoffEngine.computeMetrics(for: coveredPutSpec)
        XCTAssertEqual(coveredPutMetrics.maxProfit, .unlimited)
        assertBound(coveredPutMetrics.maxLoss, -500)
        XCTAssertEqual(coveredPutMetrics.breakevensDecimal, [Decimal(string: "12.00")!])

        let collarOrder = order(
            symbol: "F",
            side: "buy",
            quantity: "1",
            limitPrice: "11.50",
            legs: [
                orderLeg("F", "buy", assetClass: "us_equity", qty: "100"),
                orderLeg("F260618P00007000", "buy", qty: "1"),
                orderLeg("F260618C00021000", "sell", qty: "1")
            ]
        )
        let collar = try XCTUnwrap(OrderOptionStrategy.resolve(collarOrder))
        XCTAssertEqual(collar.kind, .collar)
        XCTAssertEqual(collar.stock?.shares, 100)
        let collarSpec = try XCTUnwrap(collar.payoffSpec(underlyingPrice: Decimal(string: "11.52")))
        let collarMetrics = OptionPayoffEngine.computeMetrics(for: collarSpec)
        assertBound(collarMetrics.maxProfit, 950)
        assertBound(collarMetrics.maxLoss, -450)
        XCTAssertEqual(collarMetrics.breakevens.count, 1)
        XCTAssertEqual(collarMetrics.breakevens[0], 11.50, accuracy: 0.001)

        let shortCoveredCallOrder = order(
            symbol: "F",
            side: "sell",
            quantity: "1",
            limitPrice: "11.20",
            legs: [
                orderLeg("F", "sell", assetClass: "us_equity", qty: "100"),
                orderLeg("F260618C00021000", "buy", qty: "1")
            ]
        )
        let shortCoveredCall = try XCTUnwrap(OrderOptionStrategy.resolve(shortCoveredCallOrder))
        XCTAssertNil(shortCoveredCall.kind)
        let shortStock = try XCTUnwrap(shortCoveredCall.stock)
        XCTAssertEqual(shortStock.shares, -100)
        XCTAssertFalse(shortCoveredCall.supportsPayoffChart)
        XCTAssertNil(shortCoveredCall.payoffSpec(underlyingPrice: Decimal(string: "11.52")))
        XCTAssertTrue(OrderStrategyDisplay.stockQuantityText(shortStock, locale: Locale(identifier: "en")).hasPrefix("−100"))

        XCTAssertNil(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "buy",
            quantity: "1",
            legs: [
                orderLeg("MSFT", "buy", assetClass: "us_equity", qty: "100"),
                orderLeg("F260618C00021000", "sell", qty: "1")
            ]
        )))
        XCTAssertNil(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "buy",
            quantity: "1",
            legs: [
                orderLeg("F", "buy", assetClass: "us_equity", qty: "100")
            ]
        )))
    }

    func testStraddleStrangleAndSellCalendarResolve() throws {
        let longStraddle = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "buy",
            quantity: "1",
            limitPrice: "1.20",
            legs: [
                orderLeg("F261231C00013500", "buy", qty: "1"),
                orderLeg("F261231P00013500", "buy", qty: "1")
            ]
        )))
        XCTAssertEqual(longStraddle.kind, .longStraddle)

        let shortStraddle = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "sell",
            quantity: "1",
            limitPrice: "1.20",
            legs: [
                orderLeg("F261231C00013500", "sell", qty: "1"),
                orderLeg("F261231P00013500", "sell", qty: "1")
            ]
        )))
        XCTAssertEqual(shortStraddle.kind, .shortStraddle)

        let longStrangle = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "buy",
            quantity: "1",
            limitPrice: "0.80",
            legs: [
                orderLeg("F261231P00007000", "buy", qty: "1"),
                orderLeg("F261231C00021000", "buy", qty: "1")
            ]
        )))
        XCTAssertEqual(longStrangle.kind, .longStrangle)

        let shortStrangle = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "sell",
            quantity: "1",
            limitPrice: "0.80",
            legs: [
                orderLeg("F261231P00007000", "sell", qty: "1"),
                orderLeg("F261231C00021000", "sell", qty: "1")
            ]
        )))
        XCTAssertEqual(shortStrangle.kind, .shortStrangle)

        let sellCalendarCall = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "sell",
            quantity: "1",
            limitPrice: "0.40",
            legs: [
                orderLeg("F260618C00021000", "buy", qty: "1"),
                orderLeg("F260918C00021000", "sell", qty: "1")
            ]
        )))
        XCTAssertNil(sellCalendarCall.kind)
        XCTAssertEqual(sellCalendarCall.closing(true).kind, .calendarSpread)
        XCTAssertFalse(sellCalendarCall.hasSingleExpiration)
        XCTAssertFalse(sellCalendarCall.supportsPayoffChart)
        XCTAssertNil(sellCalendarCall.payoffSpec(underlyingPrice: Decimal(string: "11.52")))

        let sellCalendarPut = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "sell",
            quantity: "1",
            limitPrice: "0.35",
            legs: [
                orderLeg("F260618P00007000", "buy", qty: "1"),
                orderLeg("F260918P00007000", "sell", qty: "1")
            ]
        )))
        XCTAssertNil(sellCalendarPut.kind)
        XCTAssertEqual(sellCalendarPut.closing(true).kind, .calendarSpread)
        XCTAssertFalse(sellCalendarPut.supportsPayoffChart)
        XCTAssertNil(sellCalendarPut.payoffSpec(underlyingPrice: Decimal(string: "11.52")))

        let sellDiagonal = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "sell",
            quantity: "1",
            limitPrice: "0.60",
            legs: [
                orderLeg("F260618C00021000", "buy", qty: "1"),
                orderLeg("F260918C00020000", "sell", qty: "1")
            ]
        )))
        XCTAssertNil(sellDiagonal.kind)
        XCTAssertEqual(sellDiagonal.closing(true).kind, .diagonalSpread)
        XCTAssertFalse(sellDiagonal.supportsPayoffChart)
        XCTAssertNil(sellDiagonal.payoffSpec(underlyingPrice: Decimal(string: "11.52")))
    }

    func testClosingCombinationIsNamedAfterThePositionItCloses() throws {
        let opening = order(
            id: "open",
            side: "sell",
            quantity: "10",
            filledQuantity: "10",
            filledAveragePrice: "0.48",
            limitPrice: "0.48",
            status: "filled",
            submittedAt: "2026-12-01T15:00:00Z",
            filledAt: "2026-12-01T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", filledQty: "10"),
                orderLeg("AAPL270115P00200000", "sell", filledQty: "10")
            ]
        )
        let closing = order(
            id: "close",
            side: "buy",
            quantity: "10",
            filledQuantity: "10",
            filledAveragePrice: "0.03",
            limitPrice: "0.03",
            status: "filled",
            submittedAt: "2026-12-08T15:00:00Z",
            filledAt: "2026-12-08T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", filledQty: "10"),
                orderLeg("AAPL270115P00200000", "buy", filledQty: "10")
            ]
        )
        let reopening = order(
            id: "reopen",
            side: "sell",
            quantity: "5",
            limitPrice: "0.50",
            submittedAt: "2026-12-09T15:00:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "5"),
                orderLeg("AAPL270115P00200000", "sell", qty: "5")
            ]
        )

        let ids = OrderPositionEffect.closingCombinationIDs(
            in: [reopening, closing, opening],
            heldContracts: [:]
        )
        XCTAssertEqual(ids, ["close"])

        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(closing)).closing(ids.contains("close"))
        XCTAssertTrue(strategy.closesPosition)
        XCTAssertEqual(strategy.kind, .bullPutSpread)
        XCTAssertNil(strategy.payoffSpec(underlyingPrice: Decimal(200)))
        XCTAssertEqual(
            OrderStrategyDisplay.name(strategy, locale: Locale(identifier: "zh-Hans")),
            "平仓 · 牛市看跌价差"
        )

        let unknownHistory = try XCTUnwrap(OrderOptionStrategy.resolve(closing))
        XCTAssertFalse(unknownHistory.closesPosition)
        XCTAssertEqual(unknownHistory.kind, .bearPutSpread)
    }

    func testOpenCombinationClosesAgainstCurrentPositions() {
        let pending = order(
            id: "pending",
            side: "buy",
            quantity: "2",
            limitPrice: "0.10",
            legs: [
                orderLeg("AAPL270115C00205000", "sell", qty: "2"),
                orderLeg("AAPL270115C00200000", "buy", qty: "2")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(
                in: [pending],
                heldContracts: ["AAPL270115C00205000": 2, "AAPL270115C00200000": -2]
            ),
            ["pending"]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(
                in: [pending],
                heldContracts: ["AAPL270115C00205000": 2]
            ),
            []
        )
    }

    func testLegIntentsDecideOverHistory() throws {
        let closing = order(
            side: "buy",
            limitPrice: "0.03",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", positionIntent: "sell_to_close"),
                orderLeg("AAPL270115P00200000", "buy", positionIntent: "buy_to_close")
            ]
        )
        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(closing))
        XCTAssertTrue(strategy.closesPosition)
        XCTAssertTrue(strategy.closing(false).closesPosition)
        XCTAssertEqual(strategy.kind, .bullPutSpread)

        let opening = order(
            side: "sell",
            limitPrice: "0.48",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", positionIntent: "buy_to_open"),
                orderLeg("AAPL270115P00200000", "sell", positionIntent: "sell_to_open")
            ]
        )
        XCTAssertFalse(try XCTUnwrap(OrderOptionStrategy.resolve(opening)).closing(true).closesPosition)
    }

    func testDetailPriceReadsAsNetPerSet() {
        let zh = Locale(identifier: "zh-Hans")
        let credit = OrderStrategyDisplay.signedPriceText("0.48", orderSide: "sell", locale: zh) ?? ""
        XCTAssertEqual(L10n.OptionStrategy.perSet(credit, locale: zh), "净收入 $0.48 / 组")
        let debit = OrderStrategyDisplay.signedPriceText("0.03", orderSide: "buy", locale: zh) ?? ""
        XCTAssertEqual(L10n.OptionStrategy.perSet(debit, locale: zh), "净支出 $0.03 / 组")
    }

    func testPartialFillWithoutFillPricesDoesNotLeakLimitPriceAsFillPrice() throws {
        let partial = order(
            symbol: "",
            assetClass: nil,
            side: nil,
            quantity: "5",
            filledQuantity: "2",
            filledAveragePrice: nil,
            limitPrice: "-0.50",
            status: "partially_filled",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "5", filledQty: "2"),
                orderLeg("AAPL270115P00200000", "sell", qty: "5", filledQty: "2")
            ]
        )
        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(partial))
        XCTAssertNil(strategy.filledNetPrice)
        XCTAssertEqual(strategy.limitNetPrice, OrderOptionStrategy.NetPrice(amount: Decimal(string: "0.50")!, isCredit: true))
        XCTAssertEqual(strategy.netPrice, Decimal(string: "0.50"))
        XCTAssertTrue(strategy.isCredit)
    }

    func testLegFillPriceIgnoresZeroOrMissingLegFilledQtyOnPartialFill() throws {
        let zeroLegFilled = order(
            symbol: "",
            assetClass: nil,
            side: nil,
            quantity: "5",
            filledQuantity: "2",
            filledAveragePrice: nil,
            limitPrice: "-0.50",
            status: "partially_filled",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "5", filledQty: "0", filledAveragePrice: "1.10"),
                orderLeg("AAPL270115P00200000", "sell", qty: "5", filledQty: "2", filledAveragePrice: "1.65")
            ]
        )
        let strategyWithZero = try XCTUnwrap(OrderOptionStrategy.resolve(zeroLegFilled))
        XCTAssertNil(strategyWithZero.filledNetPrice)

        let nilLegFilled = order(
            symbol: "",
            assetClass: nil,
            side: nil,
            quantity: "5",
            filledQuantity: "2",
            filledAveragePrice: nil,
            limitPrice: "-0.50",
            status: "partially_filled",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "5", filledQty: nil, filledAveragePrice: "1.10"),
                orderLeg("AAPL270115P00200000", "sell", qty: "5", filledQty: "2", filledAveragePrice: "1.65")
            ]
        )
        let strategyWithNil = try XCTUnwrap(OrderOptionStrategy.resolve(nilLegFilled))
        XCTAssertNil(strategyWithNil.filledNetPrice)
    }

    func testMissingLegQuantityScalesFromPartialFill() throws {
        let partialRatio = order(
            side: "sell",
            quantity: "10",
            filledQuantity: "3",
            limitPrice: "1.00",
            status: "partially_filled",
            legs: [
                orderLeg("AAPL270115C00200000", "buy", qty: nil, filledQty: "3"),
                orderLeg("AAPL270115C00210000", "sell", qty: nil, filledQty: "6")
            ]
        )
        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(partialRatio))
        XCTAssertEqual(strategy.legs.map(\.quantity), [10, -20])
    }

    func testClosingDetectionHandlesStockOptionCombosAndPreventsNakedOptionFalsePositive() {
        let held = OrderPositionEffect.heldQuantities(in: [
            holdingPosition(symbol: "F", assetClass: "us_equity", quantity: "100", side: "long"),
            holdingPosition(symbol: "F260618C00021000", assetClass: "us_option", quantity: "1", side: "short")
        ])
        XCTAssertEqual(held["F"], 100)
        XCTAssertEqual(held["F260618C00021000"], -1)

        let openCloseCoveredCall = order(
            id: "open-close-cc",
            symbol: "F",
            side: "sell",
            quantity: "1",
            status: "new",
            legs: [
                orderLeg("F", "sell", assetClass: "us_equity", qty: "100"),
                orderLeg("F260618C00021000", "buy", qty: "1")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(in: [openCloseCoveredCall], heldContracts: held),
            ["open-close-cc"]
        )

        let openCoveredCall = order(
            id: "open-cc",
            symbol: "F",
            side: "buy",
            quantity: "1",
            filledQuantity: "1",
            status: "filled",
            submittedAt: "2026-12-01T15:00:00Z",
            filledAt: "2026-12-01T15:01:00Z",
            legs: [
                orderLeg("F", "buy", assetClass: "us_equity", qty: "100", filledQty: "100"),
                orderLeg("F260618C00021000", "sell", qty: "1", filledQty: "1")
            ]
        )
        let filledCloseCoveredCall = order(
            id: "close-cc",
            symbol: "F",
            side: "sell",
            quantity: "1",
            filledQuantity: "1",
            status: "filled",
            submittedAt: "2026-12-02T15:00:00Z",
            filledAt: "2026-12-02T15:01:00Z",
            legs: [
                orderLeg("F", "sell", assetClass: "us_equity", qty: "100", filledQty: "100"),
                orderLeg("F260618C00021000", "buy", qty: "1", filledQty: "1")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(in: [filledCloseCoveredCall, openCoveredCall], heldContracts: [:]),
            ["close-cc"]
        )

        let heldNakedCall = OrderPositionEffect.heldQuantities(in: [
            holdingPosition(symbol: "F260618C00021000", assetClass: "us_option", quantity: "1", side: "long")
        ])
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(
                in: [order(
                    id: "open-cc-against-naked-call",
                    symbol: "F",
                    side: "buy",
                    quantity: "1",
                    status: "new",
                    legs: [
                        orderLeg("F", "buy", assetClass: "us_equity", qty: "100"),
                        orderLeg("F260618C00021000", "sell", qty: "1")
                    ]
                )],
                heldContracts: heldNakedCall
            ),
            []
        )
    }

    func testReversalOrderLargerThanHeldPositionIsNotClosing() {
        let openReversal = order(
            id: "open-rev",
            side: "buy",
            quantity: "10",
            status: "new",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", qty: "10"),
                orderLeg("AAPL270115P00200000", "buy", qty: "10")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(
                in: [openReversal],
                heldContracts: ["AAPL270115P00195000": 1, "AAPL270115P00200000": -1]
            ),
            []
        )

        let smallOpen = order(
            id: "small-open",
            side: "sell",
            quantity: "1",
            filledQuantity: "1",
            status: "filled",
            submittedAt: "2026-12-01T15:00:00Z",
            filledAt: "2026-12-01T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "1", filledQty: "1"),
                orderLeg("AAPL270115P00200000", "sell", qty: "1", filledQty: "1")
            ]
        )
        let bigReversal = order(
            id: "big-rev",
            side: "buy",
            quantity: "10",
            filledQuantity: "10",
            status: "filled",
            submittedAt: "2026-12-02T15:00:00Z",
            filledAt: "2026-12-02T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", qty: "10", filledQty: "10"),
                orderLeg("AAPL270115P00200000", "buy", qty: "10", filledQty: "10")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(in: [bigReversal, smallOpen], heldContracts: [:]),
            []
        )
    }

    func testPartiallyFilledOpenClosingOrderUsesRemainingQuantity() {
        let partialClose = order(
            id: "partial-close",
            side: "buy",
            quantity: "10",
            filledQuantity: "3",
            status: "partially_filled",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", qty: "10", filledQty: "3"),
                orderLeg("AAPL270115P00200000", "buy", qty: "10", filledQty: "3")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(
                in: [partialClose],
                heldContracts: ["AAPL270115P00195000": 7, "AAPL270115P00200000": -7]
            ),
            ["partial-close"]
        )
    }

    func testPreWindowOpenWithCloseAndReopenUsesHeldAnchorToPreventFalsePositive() {
        let closePreWindow = order(
            id: "close-pre",
            side: "buy",
            quantity: "10",
            filledQuantity: "10",
            status: "filled",
            submittedAt: "2026-12-05T15:00:00Z",
            filledAt: "2026-12-05T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", qty: "10", filledQty: "10"),
                orderLeg("AAPL270115P00200000", "buy", qty: "10", filledQty: "10")
            ]
        )
        let reopenInWindow = order(
            id: "reopen-in",
            side: "sell",
            quantity: "10",
            filledQuantity: "10",
            status: "filled",
            submittedAt: "2026-12-06T15:00:00Z",
            filledAt: "2026-12-06T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "10", filledQty: "10"),
                orderLeg("AAPL270115P00200000", "sell", qty: "10", filledQty: "10")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(
                in: [reopenInWindow, closePreWindow],
                heldContracts: ["AAPL270115P00195000": 10, "AAPL270115P00200000": -10]
            ),
            ["close-pre"]
        )

        let expiredSpread = order(
            id: "expired-open",
            side: "sell",
            quantity: "10",
            filledQuantity: "10",
            status: "filled",
            submittedAt: "2026-12-01T15:00:00Z",
            filledAt: "2026-12-01T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "10", filledQty: "10"),
                orderLeg("AAPL270115P00200000", "sell", qty: "10", filledQty: "10")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(in: [expiredSpread], heldContracts: [:]),
            []
        )
    }

    func testExplicitCloseIntentClampsReplayPositionAtZero() {
        let explicitClose = order(
            id: "explicit-close",
            side: "buy",
            quantity: "10",
            filledQuantity: "10",
            status: "filled",
            submittedAt: "2026-12-05T15:00:00Z",
            filledAt: "2026-12-05T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", qty: "10", filledQty: "10", positionIntent: "sell_to_close"),
                orderLeg("AAPL270115P00200000", "buy", qty: "10", filledQty: "10", positionIntent: "buy_to_close")
            ]
        )
        let laterReopen = order(
            id: "later-reopen",
            side: "sell",
            quantity: "10",
            filledQuantity: "10",
            status: "filled",
            submittedAt: "2026-12-06T15:00:00Z",
            filledAt: "2026-12-06T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "10", filledQty: "10"),
                orderLeg("AAPL270115P00200000", "sell", qty: "10", filledQty: "10")
            ]
        )
        XCTAssertEqual(
            OrderPositionEffect.closingCombinationIDs(
                in: [laterReopen, explicitClose],
                heldContracts: ["AAPL270115P00195000": 10, "AAPL270115P00200000": -10]
            ),
            ["explicit-close"]
        )
    }

    func testSameTimestampOrderingAndClockSkew() {
        let firstLegSingle = order(
            id: "single-open",
            symbol: "AAPL270115P00195000",
            side: "buy",
            orderClass: "simple",
            quantity: "5",
            filledQuantity: "5",
            status: "filled",
            submittedAt: "2026-12-01T15:00:00Z",
            filledAt: "2026-12-01T15:00:00Z"
        )
        let secondLegReplaced = order(
            id: "single-replaced",
            symbol: "AAPL270115P00200000",
            side: "sell",
            orderClass: "simple",
            quantity: "10",
            filledQuantity: "3",
            status: "canceled",
            submittedAt: "2026-12-01T15:00:00Z",
            filledAt: "2026-12-01T15:01:00Z"
        )
        let secondLegRemainder = order(
            id: "single-remainder",
            symbol: "AAPL270115P00200000",
            side: "sell",
            orderClass: "simple",
            quantity: "2",
            filledQuantity: "2",
            status: "filled",
            submittedAt: "2026-12-01T15:01:00Z",
            filledAt: "2026-12-01T15:02:00Z"
        )
        let sameTimestampClose = order(
            id: "combo-close-at-fill",
            side: "buy",
            quantity: "5",
            filledQuantity: "5",
            status: "filled",
            submittedAt: "2026-12-01T15:02:00Z",
            filledAt: "2026-12-01T15:01:00Z",
            legs: [
                orderLeg("AAPL270115P00195000", "sell", qty: "5", filledQty: "5"),
                orderLeg("AAPL270115P00200000", "buy", qty: "5", filledQty: "5")
            ]
        )
        let pendingWithoutDate = order(
            id: "pending-no-date",
            side: "buy",
            quantity: "2",
            status: "new",
            submittedAt: nil,
            legs: [
                orderLeg("AAPL270115P00195000", "sell", qty: "2"),
                orderLeg("AAPL270115P00200000", "buy", qty: "2")
            ]
        )

        let ids = OrderPositionEffect.closingCombinationIDs(
            in: [pendingWithoutDate, sameTimestampClose, secondLegRemainder, secondLegReplaced, firstLegSingle],
            heldContracts: ["AAPL270115P00195000": 2, "AAPL270115P00200000": -2]
        )
        XCTAssertEqual(ids, ["combo-close-at-fill", "pending-no-date"])
    }

    func testUnderlyingSymbolFastPathMatchesResolveAndPerSetFormatting() throws {
        let alpacaCombo = order(
            symbol: "",
            assetClass: nil,
            side: nil,
            quantity: "2",
            limitPrice: "-0.48",
            legs: [
                orderLeg("AAPL270115P00195000", "buy", qty: "2"),
                orderLeg("AAPL270115P00200000", "sell", qty: "2")
            ]
        )
        let strategy = try XCTUnwrap(OrderOptionStrategy.resolve(alpacaCombo))
        XCTAssertEqual(OrderOptionStrategy.underlyingSymbol(of: alpacaCombo), strategy.underlying)

        let en = Locale(identifier: "en")
        let zh = Locale(identifier: "zh-Hans")
        let enNet = try XCTUnwrap(OrderStrategyDisplay.netPriceWithDirectionText(strategy, locale: en))
        let zhNet = try XCTUnwrap(OrderStrategyDisplay.netPriceWithDirectionText(strategy, locale: zh))
        XCTAssertEqual(enNet, "$0.48 credit")
        XCTAssertEqual(zhNet, "净收入 $0.48")
        XCTAssertEqual(L10n.OptionStrategy.perSet(enNet, locale: en), "$0.48 credit / set")
        XCTAssertEqual(L10n.OptionStrategy.perSet(zhNet, locale: zh), "净收入 $0.48 / 组")
        XCTAssertEqual(OrderStrategyDisplay.name(strategy.closing(true), locale: en), "Close · Bear put spread")
        XCTAssertEqual(OrderStrategyDisplay.name(strategy.closing(true), locale: zh), "平仓 · 熊市看跌价差")
    }

    func testStockAndOptionCombosQuotePerShare() throws {
        let coveredCall = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            symbol: "F",
            side: "buy",
            quantity: "2",
            limitPrice: "11.20",
            legs: [
                orderLeg("F", "buy", assetClass: "us_equity", qty: "200"),
                orderLeg("F261231C00021000", "sell", qty: "2")
            ]
        )))
        let zh = Locale(identifier: "zh-Hans")
        let price = try XCTUnwrap(OrderStrategyDisplay.netPriceWithDirectionText(coveredCall, locale: zh))
        XCTAssertEqual(OrderStrategyDisplay.unitPriceText(price, strategy: coveredCall, locale: zh), "净支出 $11.20 / 股")

        let spread = try XCTUnwrap(OrderOptionStrategy.resolve(order(
            side: "sell",
            limitPrice: "0.48",
            legs: [orderLeg("AAPL270115P00195000", "buy"), orderLeg("AAPL270115P00200000", "sell")]
        )))
        let spreadPrice = try XCTUnwrap(OrderStrategyDisplay.netPriceWithDirectionText(spread, locale: zh))
        XCTAssertEqual(OrderStrategyDisplay.unitPriceText(spreadPrice, strategy: spread, locale: zh), "净收入 $0.48 / 组")
    }
}
