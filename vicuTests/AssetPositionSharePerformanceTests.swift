import XCTest
@testable import vicu

final class AssetPositionSharePerformanceTests: XCTestCase {
    func testSharePerformanceUsesUnrealizedProfitLoss() {
        let position = makePosition(
            unrealizedPL: "120.00",
            unrealizedPLPC: "0.25",
            unrealizedIntradayPL: "5.00",
            unrealizedIntradayPLPC: "0.01"
        )

        let performance = AssetPositionSharePerformance.unrealized(position: position)

        XCTAssertEqual(performance.amount, Decimal(string: "120.00"))
        XCTAssertEqual(performance.percent, Decimal(string: "0.25"))
    }

    func testSharePerformanceDoesNotEstimateUnreportedProfitOrReturn() {
        let position = makePosition(
            marketValue: "1250.00",
            costBasis: "1000.00",
            unrealizedPL: nil,
            unrealizedPLPC: nil
        )

        let performance = AssetPositionSharePerformance.unrealized(position: position)

        XCTAssertNil(performance.amount)
        XCTAssertNil(performance.percent)
    }

    func testNearZeroNegativePerformanceHasNoDirection() {
        let position = makePosition(
            unrealizedPL: "-0.004",
            unrealizedPLPC: "-0.00004"
        )

        let performance = AssetPositionSharePerformance.unrealized(position: position)

        XCTAssertTrue(performance.hasData)
        XCTAssertEqual(MarketDirection.money(performance.amount), .flat)
        XCTAssertEqual(MarketDirection.percentRatio(performance.percent, fractionLength: 2), .flat)
    }

    func testMissingPerformanceReportsNoData() {
        let position = makePosition(
            marketValue: nil,
            costBasis: nil,
            unrealizedPL: nil,
            unrealizedPLPC: nil,
            currentPrice: nil,
            lastDayPrice: nil,
            changeToday: nil
        )

        let performance = AssetPositionSharePerformance.unrealized(position: position)

        XCTAssertFalse(performance.hasData)
    }

    func testDefaultScopeUsesPositionWhenIntradayIsZero() {
        let position = makePosition(
            unrealizedPL: "240.00",
            unrealizedPLPC: "0.24",
            unrealizedIntradayPL: "0.00",
            unrealizedIntradayPLPC: "0.00"
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .position)
    }

    func testDayProfitNeverComesFromMarketMovementEvenWithoutPositionKey() {
        var position = makePosition(unrealizedPL: "24.50")
        for key in [nil, "regular"] {
            position.positionKey = key
            XCTAssertFalse(AssetPositionSharePerformance.intraday(position: position).hasData)
            XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .position)
        }
        position.unrealizedIntradayPL = "-1.60"
        let amountOnly = AssetPositionSharePerformance.intraday(position: position)
        XCTAssertEqual(amountOnly.amount, Decimal(string: "-1.60"))
        XCTAssertNil(amountOnly.percent)
        position.unrealizedIntradayPL = nil
        position.unrealizedIntradayPLPC = "-0.007"
        let ratioOnly = AssetPositionSharePerformance.intraday(position: position)
        XCTAssertNil(ratioOnly.amount)
        XCTAssertEqual(ratioOnly.percent, Decimal(string: "-0.007"))
    }

    func testDefaultScopeUsesIntradayWhenIntradayHasMovement() {
        let position = makePosition(
            unrealizedPL: "240.00",
            unrealizedPLPC: "0.24",
            unrealizedIntradayPL: "12.50",
            unrealizedIntradayPLPC: "0.012"
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .intraday)
    }

    func testDefaultScopeUsesIntradayWhenOnlyPercentMoves() {
        let position = makePosition(
            unrealizedPL: "240.00",
            unrealizedPLPC: "0.24",
            unrealizedIntradayPL: "0.00",
            unrealizedIntradayPLPC: "0.0005"
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .intraday)
    }

    func testDefaultScopeFallsBackToIntradayWhenNoPerformanceIsAvailable() {
        let position = makePosition(
            marketValue: nil,
            costBasis: nil,
            currentPrice: nil,
            lastDayPrice: nil,
            changeToday: nil
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .intraday)
    }

    func testReportedShortPositionPerformancePreservesProfitLossSign() {
        let profitableShort = makePosition(
            quantity: "-10",
            side: "short",
            marketValue: "-800.00",
            costBasis: "-1000.00",
            unrealizedPL: "200",
            unrealizedPLPC: "0.2"
        )
        let gain = AssetPositionSharePerformance.unrealized(position: profitableShort)
        XCTAssertEqual(gain.amount, Decimal(string: "200.00"))
        XCTAssertEqual(gain.percent, Decimal(string: "0.20"))

        let losingShort = makePosition(
            quantity: "-10",
            side: "short",
            marketValue: "-1250.00",
            costBasis: "-1000.00",
            unrealizedPL: "-250",
            unrealizedPLPC: "-0.25"
        )
        let loss = AssetPositionSharePerformance.unrealized(position: losingShort)
        XCTAssertEqual(loss.amount, Decimal(string: "-250.00"))
        XCTAssertEqual(loss.percent, Decimal(string: "-0.25"))
    }

    private func makePosition(
        symbol: String = "AAPL",
        exchange: String? = "NASDAQ",
        assetClass: String? = "us_equity",
        quantity: String? = "10",
        averageEntryPrice: String? = "100.00",
        side: String? = "long",
        marketValue: String? = "1120.00",
        costBasis: String? = "1000.00",
        unrealizedPL: String? = nil,
        unrealizedPLPC: String? = nil,
        unrealizedIntradayPL: String? = nil,
        unrealizedIntradayPLPC: String? = nil,
        currentPrice: String? = "112.00",
        lastDayPrice: String? = "111.50",
        changeToday: String? = "0.0045"
    ) -> Holding {
        Holding(
            assetID: nil,
            symbol: symbol,
            exchange: exchange,
            assetClass: assetClass,
            assetMarginable: true,
            quantity: quantity,
            quantityAvailable: quantity,
            averageEntryPrice: averageEntryPrice,
            side: side,
            marketValue: marketValue,
            costBasis: costBasis,
            unrealizedPL: unrealizedPL,
            unrealizedPLPC: unrealizedPLPC,
            unrealizedIntradayPL: unrealizedIntradayPL,
            unrealizedIntradayPLPC: unrealizedIntradayPLPC,
            currentPrice: currentPrice,
            lastDayPrice: lastDayPrice,
            changeToday: changeToday
        )
    }
}
