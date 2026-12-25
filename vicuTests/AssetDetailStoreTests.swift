import RxSwift
import XCTest
@testable import vicu

@MainActor
final class AssetDetailStoreTests: XCTestCase {
    func testBarSeriesNormalizesSortsMergesAndCapsChronologically() {
        let bar1 = makeBar(timestamp: "2026-06-17T14:00:00Z", close: 100)
        let bar2 = makeBar(timestamp: "2026-06-17T14:02:00Z", close: 102)
        let bar3 = makeBar(timestamp: "2026-06-17T14:01:00Z", close: 101)

        var series = AssetDetailBarSeries.normalized(from: [bar2, bar3, bar1], maxCount: 3)
        XCTAssertEqual(series.entries.map(\.bar.timestamp), [
            "2026-06-17T14:00:00Z",
            "2026-06-17T14:01:00Z",
            "2026-06-17T14:02:00Z"
        ])

        XCTAssertFalse(series.merge(bar2, maxCount: 3))

        let updatedBar2 = makeBar(timestamp: "2026-06-17T14:02:00Z", close: 102.5)
        XCTAssertTrue(series.merge(updatedBar2, maxCount: 3))
        XCTAssertEqual(series.latestClose, 102.5)

        let bar4 = makeBar(timestamp: "2026-06-17T14:03:00Z", close: 104)
        XCTAssertTrue(series.merge(bar4, maxCount: 3))
        XCTAssertEqual(series.entries.map(\.bar.timestamp), [
            "2026-06-17T14:01:00Z",
            "2026-06-17T14:02:00Z",
            "2026-06-17T14:03:00Z"
        ])

        let midBar = makeBar(timestamp: "2026-06-17T14:01:30Z", close: 101.5)
        XCTAssertTrue(series.merge(midBar, maxCount: 5))
        XCTAssertEqual(series.entries.map(\.bar.timestamp), [
            "2026-06-17T14:01:00Z",
            "2026-06-17T14:01:30Z",
            "2026-06-17T14:02:00Z",
            "2026-06-17T14:03:00Z"
        ])
    }

    func testBarSeriesMergePriceMatchesNonZeroSecondsInSameMinute() {
        var series = AssetDetailBarSeries()
        let initial = makeBar(timestamp: "2026-06-17T14:00:15Z", close: 100)
        XCTAssertTrue(series.merge(initial))

        let sameMinuteLater = Date(timeIntervalSince1970: 1_781_704_845)
        XCTAssertTrue(series.merge(price: 102, at: sameMinuteLater, symbol: "AAPL"))
        XCTAssertEqual(series.entries.count, 1)
        XCTAssertEqual(series.entries[0].bar.close, 102)
        XCTAssertEqual(series.entries[0].bar.high, 102)

        let nextMinute = sameMinuteLater.addingTimeInterval(20)
        XCTAssertTrue(series.merge(price: 103, at: nextMinute, symbol: "AAPL"))
        XCTAssertEqual(series.entries.count, 2)
        XCTAssertEqual(series.entries[1].bar.close, 103)
    }

    func testBarSeriesOvernightSupplementDeduplicatesByMinuteAndKeepsNewest() {
        var series = AssetDetailBarSeries()
        let first = makeBar(timestamp: "2026-06-17T02:05:10Z", close: 200)
        let newerSameMinute = makeBar(timestamp: "2026-06-17T02:05:45Z", close: 201)
        let olderSameMinute = makeBar(timestamp: "2026-06-17T02:05:20Z", close: 199)
        let nextMinute = makeBar(timestamp: "2026-06-17T02:06:00Z", close: 202)

        XCTAssertTrue(series.mergeOvernightSupplementBar(first))
        XCTAssertTrue(series.mergeOvernightSupplementBar(newerSameMinute))
        XCTAssertFalse(series.mergeOvernightSupplementBar(olderSameMinute))
        XCTAssertTrue(series.mergeOvernightSupplementBar(nextMinute))

        XCTAssertEqual(series.overnightSupplementEntries.count, 2)
        XCTAssertEqual(series.overnightSupplementEntries[0].bar.close, 201)
        XCTAssertEqual(series.overnightSupplementEntries[1].bar.close, 202)
    }

    func testRealtimeBatchPreservesArrivalOrderForBars() {
        let events: [AssetRealtimeEvent] = [
            .minuteBar(AlpacaRealtimeBar(symbol: "AAPL", open: 100, high: 101, low: 99, close: 100, volume: 10, vwap: 100, tradeCount: 1, timestamp: "2026-06-17T14:00:00Z")),
            .minuteBar(AlpacaRealtimeBar(symbol: "AAPL", open: 101, high: 102, low: 100, close: 101, volume: 10, vwap: 101, tradeCount: 1, timestamp: "2026-06-17T14:01:00Z")),
            .minuteBar(AlpacaRealtimeBar(symbol: "AAPL", open: 102, high: 103, low: 101, close: 102, volume: 10, vwap: 102, tradeCount: 1, timestamp: "2026-06-17T14:02:00Z")),
            .updatedBar(AlpacaRealtimeBar(symbol: "AAPL", open: 101, high: 103, low: 100, close: 102.5, volume: 20, vwap: 101.5, tradeCount: 2, timestamp: "2026-06-17T14:01:00Z"))
        ]

        let batch = AssetRealtimeBatch(events: events, symbol: "AAPL")
        XCTAssertEqual(batch?.bars.map(\.timestamp), [
            "2026-06-17T14:00:00Z",
            "2026-06-17T14:01:00Z",
            "2026-06-17T14:02:00Z"
        ])
        XCTAssertEqual(batch?.bars[1].close, 102.5)
    }

    func testSelectCachedRangeCancelsInFlightRangeAndNeverOverwrites() async {
        let service = MockAssetDetailService()
        service.detailSnapshots[.oneDay] = makeSnapshot(range: .oneDay, closePrices: [100, 101])
        service.detailSnapshots[.oneWeek] = makeSnapshot(range: .oneWeek, closePrices: [90, 95, 100])
        service.detailSnapshots[.oneMonth] = makeSnapshot(range: .oneMonth, closePrices: [80, 85, 100])

        let store = AssetDetailStore(symbol: "AAPL")
        store.start(service: service)
        await waitUntil { !store.isLoading && !store.isLoadingChart }

        store.selectRange(.oneWeek)
        await waitUntil { store.selectedRange == .oneWeek && !store.isLoadingChart && store.chartRenderModels.line.points.count == 3 }

        service.delayedRanges[.oneMonth] = 150_000_000
        store.selectRange(.oneMonth)
        XCTAssertEqual(store.selectedRange, .oneMonth)
        XCTAssertTrue(store.isLoadingChart)

        store.selectRange(.oneWeek)
        XCTAssertEqual(store.selectedRange, .oneWeek)
        XCTAssertFalse(store.isLoadingChart)
        XCTAssertEqual(store.chartRenderModels.line.points.count, 3)

        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(store.selectedRange, .oneWeek)
        XCTAssertEqual(store.chartRenderModels.line.points.first?.close, 90)

        store.stop()
    }

    func testStartHonorsPreferredRangeOnFirstLoadAndWhenReturning() async {
        let service = MockAssetDetailService()
        service.detailSnapshots[.oneWeek] = makeSnapshot(range: .oneWeek, closePrices: [90, 95, 100])
        service.detailSnapshots[.oneMonth] = makeSnapshot(range: .oneMonth, closePrices: [80, 85, 90, 100])

        let store = AssetDetailStore(symbol: "AAPL")
        store.start(service: service, range: .oneWeek)
        await waitUntil { !store.isLoading && !store.isLoadingChart }
        XCTAssertEqual(store.selectedRange, .oneWeek)
        XCTAssertEqual(store.chartRenderModels.line.points.count, 3)
        XCTAssertEqual(service.detailFetchCount, 1)

        store.stop()
        store.start(service: service, range: .oneMonth)
        await waitUntil { !store.isLoadingChart && store.chartRenderModels.line.points.count == 4 }
        XCTAssertEqual(store.selectedRange, .oneMonth)
        XCTAssertEqual(store.chartRenderModels.line.points.count, 4)
        XCTAssertEqual(service.detailFetchCount, 2)
        XCTAssertEqual(service.resolvedSnapshotFetchCount, 0)

        store.stop()
        store.start(service: service, range: .oneWeek)
        await waitUntil {
            !store.isLoadingChart
                && store.chartRenderModels.line.points.count == 3
                && service.resolvedSnapshotFetchCount == 1
        }
        XCTAssertEqual(store.selectedRange, .oneWeek)
        XCTAssertEqual(service.detailFetchCount, 2)
        XCTAssertEqual(service.resolvedSnapshotFetchCount, 1)

        store.stop()
    }

    func testSelectChartModeIsInstantAndSharesPrecomputedPoints() async {
        let service = MockAssetDetailService()
        service.detailSnapshots[.oneDay] = makeSnapshot(range: .oneDay, closePrices: [100, 102])
        service.detailSnapshots[.oneMonth] = makeSnapshot(range: .oneMonth, closePrices: [95, 100, 105])

        let store = AssetDetailStore(symbol: "AAPL")
        store.start(service: service)
        await waitUntil { !store.isLoading && !store.isLoadingChart }

        store.selectRange(.oneMonth)
        await waitUntil { !store.isLoadingChart && store.chartRenderModels.line.points.count == 3 }

        XCTAssertEqual(store.effectiveChartMode, .line)
        let lineDigest = store.chartRenderModels.line.pointsDigest

        store.selectChartMode(.candles)
        XCTAssertEqual(store.effectiveChartMode, .candles)
        XCTAssertFalse(store.isLoadingChart)
        XCTAssertEqual(store.chartRenderModels.candles.points.count, 3)
        XCTAssertEqual(store.chartRenderModels.candles.pointsDigest, lineDigest)

        store.stop()
    }

    func testPositionPreservedOnTransientErrorAndClearedOnNil404() async {
        let service = MockAssetDetailService()
        service.detailSnapshots[.oneDay] = makeSnapshot(range: .oneDay, closePrices: [100, 101])
        service.positionResult = .success(makePosition(symbol: "AAPL", qty: "10"))

        let store = AssetDetailStore(symbol: "AAPL")
        store.start(service: service)
        await waitUntil { store.position?.quantity == "10" }

        service.positionResult = .failure(URLError(.timedOut))
        await store.refresh(service: service)
        XCTAssertEqual(store.position?.quantity, "10")

        service.positionResult = .success(nil)
        await store.refresh(service: service)
        XCTAssertNil(store.position)

        store.stop()
    }

    func testStartAfterStopResumesWithoutWipingLoadedAsset() async {
        let service = MockAssetDetailService()
        service.detailSnapshots[.oneDay] = makeSnapshot(range: .oneDay, closePrices: [100, 101])

        let store = AssetDetailStore(symbol: "AAPL")
        store.start(service: service)
        await waitUntil { store.asset != nil && !store.isLoadingChart }
        let initialDetailFetches = service.detailFetchCount

        store.stop()
        store.start(service: service)

        XCTAssertNotNil(store.asset)
        XCTAssertFalse(store.isLoading)
        XCTAssertEqual(service.detailFetchCount, initialDetailFetches)

        store.stop()
    }

    func testNewsHTMLDecoderHandlesNamedAndNumericEntities() {
        XCTAssertEqual(
            AssetNewsHTMLDecoder.decode("AT&amp;T&#39;s Q4 &ldquo;Beat&rdquo; &mdash; &gt;10% &amp; &#x20AC;5M"),
            "AT&T's Q4 “Beat” — >10% & €5M"
        )
        XCTAssertEqual(
            AssetNewsHTMLDecoder.decode("Plain headline without entities"),
            "Plain headline without entities"
        )
        XCTAssertEqual(
            AssetNewsHTMLDecoder.decode("Keep &unknown; intact"),
            "Keep &unknown; intact"
        )
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        condition: () -> Bool
    ) async {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while !condition() && DispatchTime.now().uptimeNanoseconds < deadline {
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    private func makeBar(timestamp: String, close: Double) -> AlpacaMarketBar {
        AlpacaMarketBar(
            symbol: "AAPL",
            open: close,
            high: close + 1,
            low: close - 1,
            close: close,
            volume: 100,
            vwap: close,
            tradeCount: 5,
            timestamp: timestamp
        )
    }

    private func makeSnapshot(range: AssetChartRange, closePrices: [Double]) -> AssetDetailSnapshot {
        let bars = closePrices.enumerated().map { index, price in
            makeBar(
                timestamp: String(format: "2026-06-17T14:%02d:00Z", index),
                close: price
            )
        }
        let asset = AlpacaAsset(
            id: "asset-aapl",
            assetClass: "us_equity",
            exchange: "NASDAQ",
            symbol: "AAPL",
            name: "Apple Inc. Common Stock",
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
            attributes: ["has_options"]
        )
        return AssetDetailSnapshot(
            asset: asset,
            stockSnapshot: nil,
            bars: bars,
            chartBaseline: closePrices.first,
            range: range,
            feed: .iex,
            sessionProgress: nil,
            latestBar: nil
        )
    }

    private func makePosition(symbol: String, qty: String) -> Holding {
        Holding(
            assetID: "asset-1",
            symbol: symbol,
            exchange: "NASDAQ",
            assetClass: "us_equity",
            assetMarginable: true,
            quantity: qty,
            quantityAvailable: qty,
            averageEntryPrice: "100",
            side: "long",
            marketValue: "1050",
            costBasis: "1000",
            unrealizedPL: "50",
            unrealizedPLPC: "0.05",
            unrealizedIntradayPL: "10",
            unrealizedIntradayPLPC: "0.01",
            currentPrice: "105",
            lastDayPrice: "104",
            changeToday: "0.01"
        )
    }

    func testTradeMarkersSupportOneDayAndMultiDayAndClearWhenDisabled() async {
        let service = MockAssetDetailService()
        service.detailSnapshots[.oneDay] = AssetDetailSnapshot(
            asset: makeSnapshot(range: .oneDay, closePrices: [100]).asset,
            stockSnapshot: nil,
            bars: [
                makeBar(timestamp: "2026-06-17T13:30:00Z", close: 107),
                makeBar(timestamp: "2026-06-17T13:35:00Z", close: 108),
                makeBar(timestamp: "2026-06-17T13:40:00Z", close: 109)
            ],
            chartBaseline: 106,
            range: .oneDay,
            feed: .iex,
            sessionProgress: nil,
            latestBar: nil
        )
        service.detailSnapshots[.oneMonth] = AssetDetailSnapshot(
            asset: makeSnapshot(range: .oneMonth, closePrices: [100]).asset,
            stockSnapshot: nil,
            bars: [
                makeBar(timestamp: "2026-06-15T04:00:00Z", close: 100),
                makeBar(timestamp: "2026-06-16T04:00:00Z", close: 105),
                makeBar(timestamp: "2026-06-17T04:00:00Z", close: 109)
            ],
            chartBaseline: 100,
            range: .oneMonth,
            feed: .iex,
            sessionProgress: nil,
            latestBar: nil
        )
        service.symbolOrders = [
            AlpacaOrder(
                id: "ord-prev-day",
                clientOrderID: nil,
                createdAt: nil,
                updatedAt: nil,
                submittedAt: nil,
                filledAt: "2026-06-16T15:00:00Z",
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "AAPL",
                assetClass: "us_equity",
                quantity: "10",
                filledQuantity: "10",
                filledAveragePrice: "104.5",
                notional: nil,
                orderClass: nil,
                orderType: "market",
                side: "buy",
                type: "market",
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: nil,
                stopPrice: nil,
                status: "filled",
                extendedHours: false,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            ),
            AlpacaOrder(
                id: "ord-today",
                clientOrderID: nil,
                createdAt: nil,
                updatedAt: nil,
                submittedAt: nil,
                filledAt: "2026-06-17T13:36:30Z",
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "AAPL",
                assetClass: "us_equity",
                quantity: "5",
                filledQuantity: "5",
                filledAveragePrice: "108.2",
                notional: nil,
                orderClass: nil,
                orderType: "market",
                side: "sell",
                type: "market",
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: nil,
                stopPrice: nil,
                status: "filled",
                extendedHours: false,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        ]

        let store = AssetDetailStore(symbol: "AAPL")
        store.start(service: service)
        await waitUntil { !store.isLoading && !store.isLoadingChart && !store.chartTradeMarkers.isEmpty }

        XCTAssertEqual(service.symbolOrdersFetchCount, 1)
        XCTAssertEqual(store.chartTradeMarkers.markers.count, 1)
        XCTAssertEqual(store.chartTradeMarkers.markers[0].side, .sell)
        XCTAssertEqual(store.chartTradeMarkers.markers[0].x, 1.0, accuracy: 1e-6)

        store.selectRange(.oneMonth)
        await waitUntil { !store.isLoadingChart && store.chartTradeMarkers.markers.count == 2 }
        XCTAssertEqual(service.symbolOrdersFetchCount, 1)

        store.setShowsTradeMarkers(false)
        XCTAssertTrue(store.chartTradeMarkers.isEmpty)

        store.setShowsTradeMarkers(true)
        XCTAssertEqual(store.chartTradeMarkers.markers.count, 2)
        XCTAssertEqual(service.symbolOrdersFetchCount, 1)

        store.selectRange(.oneDay)
        XCTAssertEqual(store.chartTradeMarkers.markers.count, 1)
        XCTAssertEqual(store.chartTradeMarkers.markers[0].side, .sell)

        store.stop()
    }

    func testAssetSharePayloadIncludesBuyMarkersOnlyWhenEnabled() async {
        let service = MockAssetDetailService()
        service.detailSnapshots[.oneDay] = AssetDetailSnapshot(
            asset: makeSnapshot(range: .oneDay, closePrices: [100]).asset,
            stockSnapshot: nil,
            bars: [
                makeBar(timestamp: "2026-06-17T13:30:00Z", close: 85.0),
                makeBar(timestamp: "2026-06-17T13:35:00Z", close: 88.0),
                makeBar(timestamp: "2026-06-17T13:40:00Z", close: 90.8)
            ],
            chartBaseline: 83.0,
            range: .oneDay,
            feed: .iex,
            sessionProgress: nil,
            latestBar: nil
        )
        service.symbolOrders = [
            AlpacaOrder(
                id: "buy-dip",
                clientOrderID: nil,
                createdAt: nil,
                updatedAt: nil,
                submittedAt: nil,
                filledAt: "2026-06-17T13:31:00Z",
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "ANT",
                assetClass: "us_equity",
                quantity: "20",
                filledQuantity: "20",
                filledAveragePrice: "85.1",
                notional: nil,
                orderClass: nil,
                orderType: "market",
                side: "buy",
                type: "market",
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: nil,
                stopPrice: nil,
                status: "filled",
                extendedHours: false,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            ),
            AlpacaOrder(
                id: "sell-trim",
                clientOrderID: nil,
                createdAt: nil,
                updatedAt: nil,
                submittedAt: nil,
                filledAt: "2026-06-17T13:36:00Z",
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "ANT",
                assetClass: "us_equity",
                quantity: "5",
                filledQuantity: "5",
                filledAveragePrice: "88.2",
                notional: nil,
                orderClass: nil,
                orderType: "market",
                side: "sell",
                type: "market",
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: nil,
                stopPrice: nil,
                status: "filled",
                extendedHours: false,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        ]

        let store = AssetDetailStore(symbol: "ANT")
        store.setShowsTradeMarkers(true)
        store.start(service: service)
        _ = await store.waitForShareableChartData()
        await store.waitForTradeMarkersIfNeeded()

        let enabledPayload = AssetSharePayload(store: store)
        XCTAssertEqual(enabledPayload.chartModel.series.tradeMarkers.count, 2)
        XCTAssertEqual(enabledPayload.chartModel.series.tradeMarkers.map(\.side), [.buy, .sell])

        let renderedLight = SharePosterRenderer.image(
            locale: Locale(identifier: "zh-Hans"),
            colorScheme: .light, market: .greenUp
        ) {
            AssetShareCard(payload: enabledPayload)
        }
        XCTAssertNotNil(renderedLight)

        store.setShowsTradeMarkers(false)
        let disabledPayload = AssetSharePayload(store: store)
        XCTAssertTrue(disabledPayload.chartModel.series.tradeMarkers.isEmpty)

        let renderedDisabledLight = SharePosterRenderer.image(
            locale: Locale(identifier: "zh-Hans"),
            colorScheme: .light, market: .greenUp
        ) {
            AssetShareCard(payload: disabledPayload)
        }
        XCTAssertNotNil(renderedDisabledLight)
        XCTAssertNotEqual(renderedLight?.pngData, renderedDisabledLight?.pngData)

        store.stop()
    }

    func testMarketSessionTimelineTracksPriorDaySessionWithPriorCycleFlag() throws {
        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))

        func nyDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(
                nyCalendar.date(
                    from: DateComponents(
                        timeZone: nyCalendar.timeZone,
                        year: year,
                        month: month,
                        day: day,
                        hour: hour,
                        minute: minute
                    )
                )
            )
        }

        let mondayPreReference = try nyDate(2026, 11, 30, 4, 44)
        let mondayRegularStart = try nyDate(2026, 11, 30, 9, 30)
        let mondayRegularEnd = try nyDate(2026, 11, 30, 16, 0)
        let intervals: [MarketSessionInterval] = [
            MarketSessionInterval(
                session: .overnight,
                start: try nyDate(2026, 11, 29, 20, 0),
                end: try nyDate(2026, 11, 30, 4, 0),
                marketDate: "2026-11-30"
            ),
            MarketSessionInterval(
                session: .preMarket,
                start: try nyDate(2026, 11, 30, 4, 0),
                end: mondayRegularStart,
                marketDate: "2026-11-30"
            ),
            MarketSessionInterval(
                session: .regular,
                start: mondayRegularStart,
                end: mondayRegularEnd,
                marketDate: "2026-11-30"
            ),
            MarketSessionInterval(
                session: .afterHours,
                start: mondayRegularEnd,
                end: try nyDate(2026, 11, 30, 20, 0),
                marketDate: "2026-11-30"
            )
        ]

        let timeline = try XCTUnwrap(
            MarketSessionTimeline(
                progress: MarketSessionProgress(intervals: intervals, referenceDate: mondayPreReference)
            )
        )

        XCTAssertFalse(timeline.isPriorCycle(nil))
        XCTAssertEqual(timeline.markerDate(for: nil), mondayPreReference)
        XCTAssertEqual(timeline.activeSession(for: nil), .preMarket)

        let fridayEarlierRegular = try nyDate(2026, 11, 27, 10, 30)
        let fridayLaterRegular = try nyDate(2026, 11, 27, 12, 20)
        XCTAssertTrue(timeline.isPriorCycle(fridayEarlierRegular))
        XCTAssertTrue(timeline.isPriorCycle(fridayLaterRegular))
        XCTAssertEqual(timeline.activeSession(for: fridayEarlierRegular), .regular)
        XCTAssertEqual(timeline.activeSession(for: fridayLaterRegular), .regular)

        let earlierMarker = timeline.markerDate(for: fridayEarlierRegular)
        let laterMarker = timeline.markerDate(for: fridayLaterRegular)
        XCTAssertGreaterThanOrEqual(earlierMarker, mondayRegularStart)
        XCTAssertLessThan(earlierMarker, laterMarker)
        XCTAssertLessThanOrEqual(laterMarker, mondayRegularEnd)

        let mondayPreBar = try nyDate(2026, 11, 30, 4, 20)
        XCTAssertFalse(timeline.isPriorCycle(mondayPreBar))
        XCTAssertTrue(timeline.isWithinCycle(mondayPreBar))
        XCTAssertEqual(timeline.markerDate(for: mondayPreBar), mondayPreBar)
        XCTAssertEqual(timeline.activeSession(for: mondayPreBar), .preMarket)
    }

    func testMarketDataStatusDistinguishesLiveExtendedUnavailableAndClosed() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func nyDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(
                calendar.date(
                    from: DateComponents(
                        timeZone: calendar.timeZone,
                        year: year,
                        month: month,
                        day: day,
                        hour: hour,
                        minute: minute
                    )
                )
            )
        }

        let overnightStart = try nyDate(2026, 12, 1, 20, 0)
        let overnightEnd = try nyDate(2026, 12, 2, 4, 0)
        let regularStart = try nyDate(2026, 12, 2, 9, 30)
        let regularEnd = try nyDate(2026, 12, 2, 16, 0)
        let intervals: [MarketSessionInterval] = [
            MarketSessionInterval(session: .overnight, start: overnightStart, end: overnightEnd, marketDate: "2026-12-02"),
            MarketSessionInterval(session: .regular, start: regularStart, end: regularEnd, marketDate: "2026-12-02")
        ]

        let store = AssetDetailStore(symbol: "GOOGL")
        store.dailyBar = AlpacaMarketBar(
            symbol: "GOOGL",
            open: 295,
            high: 301,
            low: 294,
            close: 300,
            volume: 100_000,
            vwap: 298,
            tradeCount: 1_000,
            timestamp: "2026-12-01T21:00:00Z"
        )

        store.feed = .overnight
        store.sessionProgress = MarketSessionProgress(
            intervals: intervals,
            referenceDate: try nyDate(2026, 12, 1, 22, 47)
        )
        store.latestTrade = AlpacaRealtimeTrade(
            symbol: "GOOGL",
            price: 298.20,
            size: 10,
            exchange: "V",
            timestamp: "2026-12-01T21:00:56Z",
            conditions: nil,
            tape: nil
        )
        XCTAssertEqual(store.marketDataStatus, .extendedUnavailable(session: .overnight, feed: .overnight))
        XCTAssertFalse(store.isOneDayLive)

        store.latestTrade = AlpacaRealtimeTrade(
            symbol: "GOOGL",
            price: 299.10,
            size: 5,
            exchange: "B",
            timestamp: "2026-12-02T03:40:00Z",
            conditions: nil,
            tape: nil
        )
        XCTAssertEqual(store.marketDataStatus, .liveExtended(session: .overnight, feed: .overnight))
        XCTAssertTrue(store.isOneDayLive)

        store.feed = .iex
        store.sessionProgress = MarketSessionProgress(
            intervals: intervals,
            referenceDate: try nyDate(2026, 12, 2, 11, 0)
        )
        XCTAssertEqual(store.marketDataStatus, .liveRegular(feed: .iex))
        XCTAssertTrue(store.isOneDayLive)

        store.sessionProgress = MarketSessionProgress(
            intervals: intervals,
            referenceDate: try nyDate(2026, 12, 2, 18, 0)
        )
        XCTAssertEqual(store.marketDataStatus, .closed)
        XCTAssertFalse(store.isOneDayLive)
    }

    func testOneDaySessionMapperNeverSynthesizesFakeBarsOrEmptyDomains() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func nyDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(
                calendar.date(
                    from: DateComponents(
                        timeZone: calendar.timeZone,
                        year: year,
                        month: month,
                        day: day,
                        hour: hour,
                        minute: minute
                    )
                )
            )
        }

        let prevBar1 = AlpacaMarketBar(
            symbol: "GOOGL",
            open: 295,
            high: 296,
            low: 294,
            close: 295.5,
            volume: 1_000,
            vwap: 295.2,
            tradeCount: 10,
            timestamp: "2026-12-01T15:00:00Z"
        )
        let prevBar2 = AlpacaMarketBar(
            symbol: "GOOGL",
            open: 295.5,
            high: 300,
            low: 295,
            close: 300,
            volume: 2_000,
            vwap: 298,
            tradeCount: 20,
            timestamp: "2026-12-01T20:55:00Z"
        )

        let overnightInterval = MarketSessionInterval(
            session: .overnight,
            start: try nyDate(2026, 12, 1, 20, 0),
            end: try nyDate(2026, 12, 2, 4, 0),
            marketDate: "2026-12-02"
        )
        let preMarketInterval = MarketSessionInterval(
            session: .preMarket,
            start: try nyDate(2026, 12, 2, 4, 0),
            end: try nyDate(2026, 12, 2, 9, 30),
            marketDate: "2026-12-02"
        )
        let regularInterval = MarketSessionInterval(
            session: .regular,
            start: try nyDate(2026, 12, 2, 9, 30),
            end: try nyDate(2026, 12, 2, 16, 0),
            marketDate: "2026-12-02"
        )

        let overnightContext = AssetIntradaySessionContext(
            symbol: "GOOGL",
            feed: .overnight,
            sessionProgress: MarketSessionProgress(
                intervals: [overnightInterval, preMarketInterval, regularInterval],
                referenceDate: try nyDate(2026, 12, 1, 22, 47)
            ),
            latestTrade: nil,
            quote: nil,
            latestOvernightBar: nil,
            overnightSupplementEntries: []
        )
        let overnightInput = AssetIntradaySessionMapper.makeRenderInput(
            from: [prevBar1, prevBar2],
            range: .oneDay,
            priceChangeBaseline: 294,
            context: overnightContext
        )
        XCTAssertEqual(overnightInput.bars.count, 2)
        XCTAssertNil(overnightInput.xDomain)

        let preMarketContext = AssetIntradaySessionContext(
            symbol: "GOOGL",
            feed: .iex,
            sessionProgress: MarketSessionProgress(
                intervals: [overnightInterval, preMarketInterval, regularInterval],
                referenceDate: try nyDate(2026, 12, 2, 6, 0)
            ),
            latestTrade: nil,
            quote: nil,
            latestOvernightBar: nil,
            overnightSupplementEntries: []
        )
        let preMarketInput = AssetIntradaySessionMapper.makeRenderInput(
            from: [prevBar1, prevBar2],
            range: .oneDay,
            priceChangeBaseline: 294,
            context: preMarketContext
        )
        XCTAssertEqual(preMarketInput.bars.count, 2)
        XCTAssertNil(preMarketInput.xDomain)

        let singleRegularBar = AlpacaMarketBar(
            symbol: "GOOGL",
            open: 301,
            high: 302,
            low: 300.5,
            close: 301.5,
            volume: 500,
            vwap: 301.2,
            tradeCount: 5,
            timestamp: "2026-12-02T14:35:00Z"
        )
        let regularContext = AssetIntradaySessionContext(
            symbol: "GOOGL",
            feed: .iex,
            sessionProgress: MarketSessionProgress(
                intervals: [overnightInterval, preMarketInterval, regularInterval],
                referenceDate: try nyDate(2026, 12, 2, 9, 36)
            ),
            latestTrade: nil,
            quote: nil,
            latestOvernightBar: nil,
            overnightSupplementEntries: []
        )
        let regularInput = AssetIntradaySessionMapper.makeRenderInput(
            from: [singleRegularBar],
            range: .oneDay,
            priceChangeBaseline: 300,
            context: regularContext
        )
        XCTAssertEqual(regularInput.bars.count, 1)
        XCTAssertNil(regularInput.xDomain)
    }

    func testSundayEveningOvernightClockAndSessionMatching() throws {
        let sundayOvernightClock = AlpacaMarketClock(
            timestamp: "2026-12-06T20:30:00-05:00",
            isMarketDay: false,
            isOpen: false,
            nextOpen: "2026-12-07T09:30:00-05:00",
            nextClose: "2026-12-07T16:00:00-05:00",
            phase: "overnight",
            phaseUntil: "2026-12-07T04:00:00-05:00"
        )
        XCTAssertEqual(sundayOvernightClock.activeSession, .overnight)

        let holidayPreClock = AlpacaMarketClock(
            timestamp: "2026-12-06T08:00:00-05:00",
            isMarketDay: false,
            isOpen: false,
            nextOpen: "2026-12-07T09:30:00-05:00",
            nextClose: "2026-12-07T16:00:00-05:00",
            phase: "pre_market",
            phaseUntil: nil
        )
        XCTAssertNil(holidayPreClock.activeSession)

        let mondayDay = AlpacaCalendarDay(
            date: "2026-12-07",
            coreStart: "2026-12-07T09:30:00-05:00",
            coreEnd: "2026-12-07T16:00:00-05:00",
            preStart: "2026-12-07T04:00:00-05:00",
            preEnd: "2026-12-07T09:30:00-05:00",
            postStart: "2026-12-07T16:00:00-05:00",
            postEnd: "2026-12-07T20:00:00-05:00",
            settlementDate: nil
        )
        let sundayMaintenanceTime = try XCTUnwrap(AlpacaDateParser.date("2026-12-06T20:30:00-05:00"))
        let sundayNMSOvernightTime = try XCTUnwrap(AlpacaDateParser.date("2026-12-06T21:30:00-05:00"))
        let intervalAt2030 = try XCTUnwrap(MarketSessionSchedule.activeInterval(at: sundayMaintenanceTime, in: [mondayDay]))
        let intervalAt2130 = try XCTUnwrap(MarketSessionSchedule.activeInterval(at: sundayNMSOvernightTime, in: [mondayDay]))
        XCTAssertEqual(intervalAt2030.session, .overnight)
        XCTAssertEqual(intervalAt2030.marketDate, "2026-12-07")
        XCTAssertEqual(intervalAt2130.session, .overnight)
        XCTAssertEqual(intervalAt2130.marketDate, "2026-12-07")
    }

    func testRegularSessionCloseIgnoresOvernightAndAfterHoursBars() {
        let regularBar = AlpacaMarketBar(
            symbol: "GOOG",
            open: 180.0,
            high: 181.0,
            low: 179.5,
            close: 180.50,
            volume: 1000,
            vwap: nil,
            tradeCount: nil,
            timestamp: "2026-12-01T15:55:00-05:00"
        )
        let afterHoursBar = AlpacaMarketBar(
            symbol: "GOOG",
            open: 180.40,
            high: 180.40,
            low: 179.00,
            close: 179.20,
            volume: 200,
            vwap: nil,
            tradeCount: nil,
            timestamp: "2026-12-01T17:30:00-05:00"
        )
        let overnightBar = AlpacaMarketBar(
            symbol: "GOOG",
            open: 177.80,
            high: 177.90,
            low: 177.50,
            close: 177.65,
            volume: 100,
            vwap: nil,
            tradeCount: nil,
            timestamp: "2026-12-02T00:05:00-05:00"
        )

        let series = AssetDetailBarSeries.normalized(from: [regularBar, afterHoursBar, overnightBar])
        XCTAssertEqual(series.latestClose, 177.65)
        XCTAssertEqual(series.latestRegularSessionClose, 180.50)

        let store = AssetDetailStore(symbol: "GOOG")
        store.feed = .vicuServer
        store.dailyBar = AlpacaMarketBar(
            symbol: "GOOG",
            open: 180.0,
            high: 181.5,
            low: 179.5,
            close: 180.50,
            volume: 50000,
            vwap: nil,
            tradeCount: nil,
            timestamp: "2026-12-01T16:00:00-05:00"
        )
        store.latestCoreSessionClose = 177.65
        XCTAssertEqual(store.coreSessionPrice, 180.50)
    }
}

@MainActor
private final class MockAssetDetailService: AssetDetailServicing {
    var detailSnapshots: [AssetChartRange: AssetDetailSnapshot] = [:]
    var delayedRanges: [AssetChartRange: UInt64] = [:]
    var positionResult: Result<Holding?, Error> = .success(nil)
    var symbolOrders: [AlpacaOrder] = []
    var detailFetchCount = 0
    var resolvedSnapshotFetchCount = 0
    var symbolOrdersFetchCount = 0
    let streamSubject = PublishSubject<AssetRealtimeEvent>()

    var preferredLocale: Locale { Locale(identifier: "en_US") }

    func fetchAssetDetailSnapshot(
        symbol: String,
        range: AssetChartRange,
        feed: AlpacaMarketDataFeed
    ) async throws -> AssetDetailSnapshot {
        detailFetchCount += 1
        if let delay = delayedRanges[range] {
            try await Task.sleep(nanoseconds: delay)
        }
        try Task.checkCancellation()
        guard let snapshot = detailSnapshots[range] else {
            throw URLError(.resourceUnavailable)
        }
        return snapshot
    }

    func fetchAssetSnapshot(symbol: String, feed: AlpacaMarketDataFeed) async throws -> AlpacaStockSnapshot? {
        nil
    }

    func fetchResolvedAssetSnapshot(symbol: String, feed: AlpacaMarketDataFeed) async throws -> AlpacaResolvedStockSnapshot {
        resolvedSnapshotFetchCount += 1
        return AlpacaResolvedStockSnapshot(snapshot: nil, feed: feed, activeSession: nil, latestBar: nil)
    }

    func fetchOpenPosition(symbol: String) async throws -> Holding? {
        try positionResult.get()
    }

    func fetchSymbolOrders(symbol: String, after: Date?, forceRefresh: Bool) async throws -> [AlpacaOrder] {
        symbolOrdersFetchCount += 1
        return symbolOrders
    }

    func streamAssetMarketData(
        symbol: String,
        feed: AlpacaMarketDataFeed,
        channels: Set<AlpacaRealtimeChannel>
    ) throws -> Observable<AssetRealtimeEvent> {
        streamSubject.asObservable()
    }
}
