import CoreGraphics
import XCTest
@testable import vicu

final class HomeHoldingsSegmentsTests: XCTestCase {
    private func position(_ symbol: String, marketValue: String, unrealizedPL: String? = "0") -> Holding {
        Holding(
            assetID: nil,
            symbol: symbol,
            exchange: "NASDAQ",
            assetClass: "us_equity",
            assetMarginable: true,
            quantity: "1",
            quantityAvailable: "1",
            averageEntryPrice: nil,
            side: "long",
            marketValue: marketValue,
            costBasis: nil,
            unrealizedPL: unrealizedPL,
            unrealizedPLPC: nil,
            unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil,
            currentPrice: nil,
            lastDayPrice: nil,
            changeToday: nil
        )
    }

    private func option(_ symbol: String, quantity: String, marketValue: String, unrealizedPL: String) -> Holding {
        Holding(
            assetID: nil,
            symbol: symbol,
            exchange: nil,
            assetClass: "us_option",
            assetMarginable: nil,
            quantity: quantity,
            quantityAvailable: quantity,
            averageEntryPrice: "1",
            side: quantity.hasPrefix("-") ? "short" : "long",
            marketValue: marketValue,
            costBasis: nil,
            unrealizedPL: unrealizedPL,
            unrealizedPLPC: nil,
            unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil,
            currentPrice: "1",
            lastDayPrice: nil,
            changeToday: nil
        )
    }

    func testOptionLegsNetIntoOneSegmentPerUnderlying() throws {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("BOXX", marketValue: "8500", unrealizedPL: "20"),
                option("MSFT261211C00470000", quantity: "10", marketValue: "9000", unrealizedPL: "4950"),
                option("MSFT261211C00475000", quantity: "-10", marketValue: "-7500", unrealizedPL: "-6450")
            ],
            cashBalance: 0
        )

        XCTAssertEqual(titles(segments), ["BOXX", "underlying-MSFT"])
        XCTAssertEqual(segments[1].value, 1500, accuracy: 1e-9)
        XCTAssertEqual(segments[1].weight, 0.15, accuracy: 1e-9)
        XCTAssertEqual(segments[1].unrealizedPL ?? 0, -1500, accuracy: 1e-9)

        guard case .underlying(let holding) = segments[1].kind else {
            return XCTFail("Options are held on their underlying")
        }
        XCTAssertNil(holding.stock)
        XCTAssertEqual(holding.soleStrategy?.kind, .bullCallSpread)
        XCTAssertEqual(
            HomeHoldingsRingCard.subtitle(for: holding, locale: Locale(identifier: "en")),
            "Bull call spread · 10×"
        )
    }

    func testSharesAndOptionsOnOneUnderlyingShareASegment() throws {
        var shares = position("AAPL", marketValue: "20000", unrealizedPL: "300")
        shares = Holding(
            assetID: nil, symbol: "AAPL", exchange: "NASDAQ", assetClass: "us_equity", assetMarginable: true,
            quantity: "100", quantityAvailable: "100", averageEntryPrice: nil, side: "long",
            marketValue: shares.marketValue, costBasis: nil, unrealizedPL: shares.unrealizedPL, unrealizedPLPC: nil,
            unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: nil, lastDayPrice: nil, changeToday: nil
        )
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                shares,
                option("AAPL270115C00210000", quantity: "-1", marketValue: "400", unrealizedPL: "50"),
                option("AAPL270115P00190000", quantity: "-1", marketValue: "-300", unrealizedPL: "25")
            ],
            cashBalance: 0
        )

        XCTAssertEqual(titles(segments), ["underlying-AAPL"])
        XCTAssertEqual(segments[0].value, 19300, accuracy: 1e-9)
        XCTAssertEqual(segments[0].unrealizedPL ?? 0, 375, accuracy: 1e-9)

        guard case .underlying(let holding) = segments[0].kind else {
            return XCTFail("Shares and options share one segment")
        }
        XCTAssertEqual(holding.stock?.symbol, "AAPL")
        XCTAssertNil(holding.soleStrategy)
        XCTAssertEqual(Set(holding.strategies.map(\.kind)), [.coveredCall, .shortPut])
        XCTAssertEqual(
            HomeHoldingsRingCard.subtitle(for: holding, locale: Locale(identifier: "en")),
            "100 shares · 2 option strategies"
        )
    }

    func testLegsThatNetToNothingStayOnTheRing() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("BOXX", marketValue: "1000"),
                option("NVDA270219C00140000", quantity: "1", marketValue: "500", unrealizedPL: "0"),
                option("NVDA270219C00150000", quantity: "-1", marketValue: "-500", unrealizedPL: "0")
            ],
            cashBalance: 0
        )

        XCTAssertEqual(titles(segments), ["BOXX", "underlying-NVDA"])
        XCTAssertEqual(segments[1].weight, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(segments[1].displayWeight, 0)
    }

    private func titles(_ segments: [HomeHoldingsSegment]) -> [String] {
        segments.map { segment in
            switch segment.kind {
            case .position(let position): position.symbol
            case .underlying(let holding): "underlying-\(holding.symbol)"
            case .category(let category): category.rawValue
            case .others(let count): "others-\(count)"
            case .cash: "cash"
            }
        }
    }

    func testHoldingsAreSortedByValueWithCashLastAndWeightsSumToOne() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("AAPL", marketValue: "1500"),
                position("NVDA", marketValue: "2500", unrealizedPL: "120.5"),
                position("TSLA", marketValue: "-1000", unrealizedPL: "-40")
            ],
            cashBalance: 5000
        )

        XCTAssertEqual(titles(segments), ["NVDA", "AAPL", "TSLA", "cash"])
        XCTAssertEqual(segments.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
        XCTAssertEqual(segments[0].weight, 0.25, accuracy: 1e-9)
        XCTAssertEqual(segments[2].value, 1000, accuracy: 1e-9)
        XCTAssertEqual(segments[0].unrealizedPL ?? 0, 120.5, accuracy: 1e-9)
        XCTAssertNil(segments[3].unrealizedPL)
    }

    func testSmallestHoldingsMergeIntoOthersBeyondTheLimit() {
        let positions = (1...9).map { position("S\($0)", marketValue: "\($0 * 100)", unrealizedPL: "\($0)") }

        let segments = HomeHoldingsSegments.byHolding(positions: positions, cashBalance: 0)

        XCTAssertEqual(titles(segments), ["S9", "S8", "S7", "S6", "S5", "S4", "others-3"])
        XCTAssertEqual(segments.last?.value ?? 0, 600, accuracy: 1e-9)
        XCTAssertEqual(segments.last?.unrealizedPL ?? 0, 6, accuracy: 1e-9)
        XCTAssertEqual(segments.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
    }

    func testSevenHoldingsStayIndividual() {
        let positions = (1...7).map { position("S\($0)", marketValue: "\($0 * 100)") }

        let segments = HomeHoldingsSegments.byHolding(positions: positions, cashBalance: 0)

        XCTAssertEqual(segments.count, 7)
        XCTAssertFalse(titles(segments).contains { $0.hasPrefix("others") })
    }

    func testNegativeCashAndEmptyPositionsProduceNoCashSegment() {
        XCTAssertTrue(HomeHoldingsSegments.byHolding(positions: [], cashBalance: -200).isEmpty)

        let segments = HomeHoldingsSegments.byHolding(
            positions: [position("NVDA", marketValue: "1000")],
            cashBalance: -200
        )
        XCTAssertEqual(titles(segments), ["NVDA"])
        XCTAssertEqual(segments[0].weight, 1, accuracy: 1e-9)
    }

    func testCategorySegmentsRenormaliseAndMapCash() {
        let allocation = PortfolioAllocationBreakdown(
            segments: [
                PortfolioAllocationSegment(category: .stock, value: 600, weight: 0.3, count: 2, unrealizedPL: 50),
                PortfolioAllocationSegment(category: .etf, value: 0, weight: 0, count: 0, unrealizedPL: 0),
                PortfolioAllocationSegment(category: .cash, value: 200, weight: 0.1, count: 0, unrealizedPL: 0)
            ],
            totalGrossValue: 800,
            netEquity: 800,
            cashBalance: 200,
            buyingPower: 200,
            longMarketValue: 600,
            shortMarketValue: 0,
            leverageRatio: 1,
            currencyCode: "USD"
        )

        let segments = HomeHoldingsSegments.byCategory(allocation: allocation)

        XCTAssertEqual(titles(segments), ["stock", "cash"])
        XCTAssertEqual(segments[0].weight, 0.75, accuracy: 1e-9)
        XCTAssertEqual(segments[0].unrealizedPL ?? 0, 50, accuracy: 1e-9)
        XCTAssertNil(segments[1].unrealizedPL)
    }

    func testTapFractionRunsClockwiseFromTwelveOClock() throws {
        let size = CGSize(width: 200, height: 200)

        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 100, y: 10), in: size)), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 190, y: 100), in: size)), 0.25, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 100, y: 190), in: size)), 0.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 10, y: 100), in: size)), 0.75, accuracy: 1e-6)
    }

    func testTapsInTheHoleOrOutsideTheRingAreIgnored() {
        let size = CGSize(width: 200, height: 200)

        XCTAssertNil(HomeHoldingsSegments.fraction(at: CGPoint(x: 100, y: 100), in: size))
        XCTAssertNil(HomeHoldingsSegments.fraction(at: CGPoint(x: 120, y: 110), in: size))
        XCTAssertNil(HomeHoldingsSegments.fraction(at: CGPoint(x: 0, y: 0), in: size))
    }

    func testFractionMapsToTheSegmentItFallsIn() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [position("NVDA", marketValue: "500"), position("AAPL", marketValue: "300")],
            cashBalance: 200
        )

        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0, in: segments), 0)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.49, in: segments), 0)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.5, in: segments), 1)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.95, in: segments), 2)
        XCTAssertNil(HomeHoldingsSegments.index(atFraction: 1, in: segments))
        XCTAssertNil(HomeHoldingsSegments.index(atFraction: 0.2, in: []))
    }

    func testOthersSegmentReturnsNilUnrealizedPLWhenAllRemainderPLsAreNil() {
        let positions = (1...8).map {
            position("S\($0)", marketValue: "\($0 * 100)", unrealizedPL: $0 <= 2 ? nil : "\($0)")
        }

        let segments = HomeHoldingsSegments.byHolding(positions: positions, cashBalance: 0)
        let others = segments.last { if case .others = $0.kind { return true }; return false }
        XCTAssertNil(others?.unrealizedPL)
    }

    func testDecimalSummationPreservesPrecisionWithoutFloatingDrift() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("A", marketValue: "0.1", unrealizedPL: "0.1"),
                position("B", marketValue: "0.2", unrealizedPL: "0.2"),
                position("C", marketValue: "100", unrealizedPL: "1"),
                position("D", marketValue: "100", unrealizedPL: "1"),
                position("E", marketValue: "100", unrealizedPL: "1"),
                position("F", marketValue: "100", unrealizedPL: "1"),
                position("G", marketValue: "100", unrealizedPL: "1"),
                position("H", marketValue: "100", unrealizedPL: "1")
            ],
            cashBalance: 0
        )

        let others = segments.last { if case .others = $0.kind { return true }; return false }
        XCTAssertEqual(others?.value ?? 0, 0.3, accuracy: 1e-12)
        XCTAssertEqual(others?.unrealizedPL ?? 0, 0.3, accuracy: 1e-12)
    }

    @MainActor
    func testBrandSymbolForOptionsAndStocks() {
        XCTAssertEqual(
            HomeHoldingsRingCard.brandSymbol(for: position("NVDA260619C00150000", marketValue: "100")),
            "NVDA"
        )
        XCTAssertEqual(
            HomeHoldingsRingCard.brandSymbol(for: position("AAPL  260619C00200000", marketValue: "100")),
            "AAPL"
        )
        XCTAssertEqual(
            HomeHoldingsRingCard.brandSymbol(for: position("AAPL1260619C00150000", marketValue: "100")),
            "AAPL"
        )

        let nonOCCOption = Holding(
            assetID: nil,
            symbol: "CUSTOM_OPTION_SYMBOL",
            exchange: nil,
            assetClass: "us_option",
            assetMarginable: false,
            quantity: "1",
            quantityAvailable: "1",
            averageEntryPrice: nil,
            side: "long",
            marketValue: "100",
            costBasis: nil,
            unrealizedPL: nil,
            unrealizedPLPC: nil,
            unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil,
            currentPrice: nil,
            lastDayPrice: nil,
            changeToday: nil
        )
        XCTAssertEqual(HomeHoldingsRingCard.brandSymbol(for: nonOCCOption), "CUSTOM_OPTION_SYMBOL")
        XCTAssertEqual(HomeHoldingsRingCard.brandSymbol(for: position(" msft ", marketValue: "100")), "MSFT")
    }

    func testDisplayWeightsLeaveVisibleSegmentsUntouched() {
        let weights = HomeHoldingsSegments.displayWeights(for: [0.5, 0.3, 0.2])

        XCTAssertEqual(weights[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(weights[1], 0.3, accuracy: 1e-9)
        XCTAssertEqual(weights[2], 0.2, accuracy: 1e-9)
    }

    func testDisplayWeightsLiftSmallSegmentsAndKeepProportionsOfTheRest() {
        let weights = HomeHoldingsSegments.displayWeights(for: [0.6, 0.39, 0.006, 0.004], minimum: 0.025)

        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertEqual(weights[2], 0.025, accuracy: 1e-9)
        XCTAssertEqual(weights[3], 0.025, accuracy: 1e-9)
        XCTAssertEqual(weights[0] / weights[1], 0.6 / 0.39, accuracy: 1e-9)
        XCTAssertEqual(weights[0] + weights[1], 0.95, accuracy: 1e-9)
    }

    func testDisplayWeightsLiftSegmentsPushedBelowTheMinimumByTheRescale() {
        let weights = HomeHoldingsSegments.displayWeights(for: [0.9, 0.0545, 0.0255, 0.01, 0.01], minimum: 0.025)

        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(weights.allSatisfy { $0 >= 0.025 - 1e-9 })
        XCTAssertEqual(weights[2], 0.025, accuracy: 1e-9)
        XCTAssertEqual(weights[0], 0.9 * 0.925 / 0.9545, accuracy: 1e-9)
        XCTAssertEqual(weights[0] / weights[1], 0.9 / 0.0545, accuracy: 1e-9)
    }

    func testDisplayWeightsFallBackToEqualSharesWhenTheMinimumCannotFit() {
        let weights = HomeHoldingsSegments.displayWeights(for: [0.97, 0.01, 0.01, 0.01], minimum: 0.4)

        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(weights.allSatisfy { abs($0 - 0.25) < 1e-9 })
        XCTAssertTrue(HomeHoldingsSegments.displayWeights(for: []).isEmpty)
        XCTAssertEqual(HomeHoldingsSegments.displayWeights(for: [3]), [1])
    }

    func testTinyHoldingKeepsItsTrueWeightButGetsAVisibleSweepAndTapTarget() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [position("NVDA", marketValue: "9950"), position("KO", marketValue: "50")],
            cashBalance: 0
        )

        XCTAssertEqual(segments[1].weight, 0.005, accuracy: 1e-9)
        XCTAssertEqual(segments[1].displayWeight, 0.025, accuracy: 1e-9)
        XCTAssertEqual(segments[0].displayWeight, 0.975, accuracy: 1e-9)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.98, in: segments), 1)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.97, in: segments), 0)
    }

    func testPartiallyUnpricedSpreadIsListedWithoutValueOrWeight() {
        let unpricedShort = Holding(
            assetID: nil, symbol: "MSFT261211C00475000", exchange: nil, assetClass: "us_option",
            assetMarginable: nil, quantity: "-10", quantityAvailable: "-10", averageEntryPrice: "1",
            side: "short", marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
            unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: nil,
            lastDayPrice: nil, changeToday: nil
        )
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("BOXX", marketValue: "8500", unrealizedPL: "20"),
                option("MSFT261211C00470000", quantity: "10", marketValue: "9000", unrealizedPL: "4950"),
                unpricedShort
            ],
            cashBalance: 0
        )

        XCTAssertEqual(titles(segments), ["BOXX", "underlying-MSFT"])
        XCTAssertEqual(segments[0].weight, 1, accuracy: 1e-9)
        XCTAssertEqual(segments[0].displayWeight, 1, accuracy: 1e-9)
        XCTAssertFalse(segments[0].isUnpriced)
        XCTAssertTrue(segments[1].isUnpriced)
        XCTAssertEqual(segments[1].unpricedCount, 1)
        XCTAssertEqual(segments[1].displayWeight, 0)
        XCTAssertNil(segments[1].unrealizedPL)
    }

    func testCategoriesWithoutAPriceAreListedOffTheRing() {
        let allocation = PortfolioAllocationBreakdown(
            segments: [
                PortfolioAllocationSegment(category: .stock, value: 600, weight: 0.75, count: 2, unrealizedPL: 50, unpricedCount: 1),
                PortfolioAllocationSegment(category: .cash, value: 200, weight: 0.25, count: 0, unrealizedPL: 0),
                PortfolioAllocationSegment(category: .option, value: 0, weight: 0, count: 2, unrealizedPL: 0, unpricedCount: 2)
            ],
            totalGrossValue: 800, netEquity: 800, cashBalance: 200, buyingPower: 200,
            longMarketValue: 600, shortMarketValue: 0, leverageRatio: 1, currencyCode: "USD"
        )
        let segments = HomeHoldingsSegments.byCategory(allocation: allocation)

        XCTAssertEqual(segments.map(\.kind), [.category(.stock), .cash, .category(.option)])
        XCTAssertEqual(segments.map(\.isUnpriced), [false, false, true])
        XCTAssertEqual(segments[0].unpricedCount, 1)
        XCTAssertNil(segments[0].unrealizedPL)
        XCTAssertEqual(segments[2].unpricedCount, 2)
        XCTAssertEqual(segments[2].displayWeight, 0)
    }

    func testSharesKeepAHoldingOnTheRingWhenAnOptionLegIsUnpriced() {
        let unpricedCall = Holding(
            assetID: nil, symbol: "AAPL270115C00210000", exchange: nil, assetClass: "us_option",
            assetMarginable: nil, quantity: "-1", quantityAvailable: "-1", averageEntryPrice: "2",
            side: "short", marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
            unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: nil,
            lastDayPrice: nil, changeToday: nil
        )
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("BOXX", marketValue: "5000", unrealizedPL: "20"),
                position("AAPL", marketValue: "20000", unrealizedPL: "300"),
                unpricedCall
            ],
            cashBalance: 0
        )

        XCTAssertEqual(titles(segments), ["underlying-AAPL", "BOXX"])
        XCTAssertEqual(segments[0].value, 20000, accuracy: 1e-9)
        XCTAssertNil(segments[0].unrealizedPL)
        XCTAssertEqual(segments[0].unpricedCount, 1)
        XCTAssertFalse(segments[0].isUnpriced)
    }

    func testUnsignedShortOptionIsTreatedAsLiability() {
        let unsignedShort = Holding(
            assetID: nil, symbol: "AAPL270115C00210000", exchange: nil, assetClass: "us_option",
            assetMarginable: nil, quantity: "-1", quantityAvailable: "-1", averageEntryPrice: "1",
            side: nil, marketValue: "400", costBasis: nil, unrealizedPL: "50", unrealizedPLPC: nil,
            unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: "4",
            lastDayPrice: nil, changeToday: nil
        )
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("AAPL", marketValue: "2000", unrealizedPL: "100"),
                unsignedShort
            ],
            cashBalance: 0
        )

        XCTAssertEqual(segments.first?.value ?? 0, 1600, accuracy: 1e-9)
        XCTAssertEqual(segments.first?.unrealizedPL ?? 0, 150, accuracy: 1e-9)
    }

    func testMalformedNegativeMarketValueOnLongStockStillNetsPositive() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("AAPL", marketValue: "-2000", unrealizedPL: "100"),
                option("AAPL270115C00210000", quantity: "1", marketValue: "300", unrealizedPL: "50")
            ],
            cashBalance: 0
        )

        XCTAssertEqual(segments.first?.value ?? 0, 2300, accuracy: 1e-9)
    }

    func testWorthlessZeroValueOptionWithNonZeroPLStaysOnRing() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("BOXX", marketValue: "1000", unrealizedPL: "10"),
                option("AAPL270115C00999000", quantity: "1", marketValue: "0", unrealizedPL: "-500")
            ],
            cashBalance: 0
        )

        XCTAssertEqual(titles(segments), ["BOXX", "underlying-AAPL"])
        XCTAssertEqual(segments[1].value, 0, accuracy: 1e-9)
        XCTAssertEqual(segments[1].unrealizedPL ?? 0, -500, accuracy: 1e-9)
    }

    func testSoleStrategyIsNilWhenUnreadableOptionSharesUnderlying() {
        let unreadable = option("AAPL-CUSTOM-OPTION", quantity: "1", marketValue: "100", unrealizedPL: "0")
        let validSpreadA = option("AAPL270115C00200000", quantity: "1", marketValue: "500", unrealizedPL: "20")
        let validSpreadB = option("AAPL270115C00210000", quantity: "-1", marketValue: "-200", unrealizedPL: "-10")
        let holding = HomeUnderlyingHolding(
            symbol: "AAPL",
            positions: [validSpreadA, validSpreadB, unreadable],
            stock: nil,
            strategies: OptionPositionListItem.strategies(for: [validSpreadA, validSpreadB, unreadable])
        )
        XCTAssertNil(holding.soleStrategy)
    }

    func testUnderlyingSymbolHandlesPaddedOCCSymbols() {
        let padded = option("AAPL  260619C00200000", quantity: "1", marketValue: "500", unrealizedPL: "0")
        XCTAssertEqual(HomeHoldingsSegments.underlyingSymbol(for: padded), "AAPL")
    }

    func testAllUnpricedHoldingsWithZeroCashStayVisibleWithoutPartialPL() {
        let unpricedCall = Holding(
            assetID: nil, symbol: "AAPL270115C00210000", exchange: nil, assetClass: "us_option",
            assetMarginable: nil, quantity: "1", quantityAvailable: "1", averageEntryPrice: "2",
            side: "long", marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
            unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: nil,
            lastDayPrice: nil, changeToday: nil
        )
        let byHolding = HomeHoldingsSegments.byHolding(positions: [unpricedCall], cashBalance: 0)
        XCTAssertEqual(titles(byHolding), ["underlying-AAPL"])
        XCTAssertTrue(byHolding[0].isUnpriced)
        XCTAssertNil(byHolding[0].unrealizedPL)
        XCTAssertEqual(byHolding[0].unpricedCount, 1)

        let partialSpread = HomeHoldingsSegments.byHolding(
            positions: [
                option("MSFT261211C00470000", quantity: "1", marketValue: "120", unrealizedPL: "50"),
                Holding(
                    assetID: nil, symbol: "MSFT261211C00475000", exchange: nil, assetClass: "us_option",
                    assetMarginable: nil, quantity: "-1", quantityAvailable: "-1", averageEntryPrice: "1",
                    side: "short", marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
                    unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: nil,
                    lastDayPrice: nil, changeToday: nil
                )
            ],
            cashBalance: 0
        )
        XCTAssertEqual(titles(partialSpread), ["underlying-MSFT"])
        XCTAssertTrue(partialSpread[0].isUnpriced)
        XCTAssertNil(partialSpread[0].unrealizedPL)
        XCTAssertEqual(partialSpread[0].unpricedCount, 1)

        let shortOffsetStock = Holding(
            assetID: nil, symbol: "AAPL", exchange: nil, assetClass: "us_equity",
            assetMarginable: true, quantity: "-1", quantityAvailable: "-1", averageEntryPrice: "100",
            side: "short", marketValue: "100", costBasis: nil, unrealizedPL: "0", unrealizedPLPC: nil,
            unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: "100",
            lastDayPrice: nil, changeToday: nil
        )
        let offsettingWithCash = HomeHoldingsSegments.byHolding(
            positions: [
                position("AAPL", marketValue: "100", unrealizedPL: "10"),
                shortOffsetStock,
                unpricedCall
            ],
            cashBalance: 500
        )
        XCTAssertEqual(titles(offsettingWithCash), ["cash", "underlying-AAPL"])
        XCTAssertEqual(offsettingWithCash[0].weight, 1, accuracy: 1e-9)
        XCTAssertTrue(offsettingWithCash[1].isUnpriced)
        XCTAssertNil(offsettingWithCash[1].unrealizedPL)
    }
}
