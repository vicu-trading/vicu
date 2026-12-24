import XCTest
@testable import vicu

final class TechnicalPatternTests: XCTestCase {
    private let doubleBottomPath: [(Int, Double)] = [(0, 130), (40, 132), (70, 100), (85, 114), (100, 100.5)]

    func testDoubleBottomStaysFormingBelowNeckline() throws {
        let bars = makeBars(doubleBottomPath + [(108, 110)])
        let pattern = try XCTUnwrap(pattern(.doubleBottom, in: bars))

        XCTAssertEqual(pattern.stage, .forming)
        XCTAssertEqual(try XCTUnwrap(pattern.level(.resistance)), 114, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(pattern.level(.invalidation)), 100, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(pattern.level(.target)), 128, accuracy: 2)
    }

    func testDoubleBottomBreaksUpOnCloseAboveNeckline() throws {
        let bars = makeBars(doubleBottomPath + [(118, 118)])
        let pattern = try XCTUnwrap(pattern(.doubleBottom, in: bars))

        guard case .brokeUp(let index) = pattern.stage else { return XCTFail("\(pattern.stage)") }
        XCTAssertGreaterThan(bars[index].close, try XCTUnwrap(pattern.level(.resistance)))
        XCTAssertLessThanOrEqual(bars[index - 1].close, try XCTUnwrap(pattern.level(.resistance)))
    }

    func testMirroredPathProducesDoubleTopWithPositivePrices() throws {
        let mirrored = (doubleBottomPath + [(118, 118)]).map { ($0.0, 232 - $0.1) }
        let pattern = try XCTUnwrap(pattern(.doubleTop, in: makeBars(mirrored)))

        guard case .brokeDown = pattern.stage else { return XCTFail("\(pattern.stage)") }
        XCTAssertEqual(try XCTUnwrap(pattern.level(.support)), 118, accuracy: 1)
        XCTAssertLessThan(try XCTUnwrap(pattern.level(.target)), 118)
        XCTAssertGreaterThan(try XCTUnwrap(pattern.level(.invalidation)), 118)
    }

    func testBrokenFloorAndShortHistoryProduceNothing() {
        XCTAssertNil(pattern(.doubleBottom, in: makeBars(doubleBottomPath + [(106, 108), (118, 94)])))
        XCTAssertTrue(TechnicalPatternAnalyzer.standard.analyze([]).isEmpty)
        XCTAssertTrue(TechnicalPatternAnalyzer.standard.analyze(makeBars([(0, 100), (30, 90)])).isEmpty)
    }

    func testFlatAndTrailingFlatSeriesProduceNoPatternsOrNaN() {
        let flat = (0..<220).map { index in
            TechnicalBar(
                date: Date(timeIntervalSince1970: Double(index) * 86_400),
                open: 100,
                high: 100,
                low: 100,
                close: 100,
                volume: 0
            )
        }
        XCTAssertTrue(TechnicalPatternAnalyzer.standard.analyze(flat).isEmpty)

        let trailingFlat = (0..<220).map { index -> TechnicalBar in
            let close = index < 120 ? (100.0 + sin(Double(index) * 0.25) * 15.0) : 100.0
            let spread = index < 120 ? 1.0 : 0.0
            return TechnicalBar(
                date: Date(timeIntervalSince1970: Double(index) * 86_400),
                open: close,
                high: close + spread,
                low: close - spread,
                close: close,
                volume: 0
            )
        }
        let trailingPatterns = TechnicalPatternAnalyzer.standard.analyze(trailingFlat)
        XCTAssertTrue(trailingPatterns.allSatisfy { $0.quality.isFinite })
        XCTAssertFalse(trailingPatterns.contains { $0.kind == .bollingerSqueeze })
        XCTAssertFalse(trailingPatterns.contains {
            [.ascendingTriangle, .descendingTriangle, .symmetricalTriangle,
             .risingWedge, .fallingWedge, .risingChannel, .fallingChannel, .rectangle].contains($0.kind)
        })
    }

    func testInvalidBarsAndClampedCompletedCountAreSafe() {
        var bars = makeBars(doubleBottomPath + [(108, 110)])
        bars.insert(
            TechnicalBar(date: Date(timeIntervalSince1970: 50 * 86_400), open: 100, high: .nan, low: 99, close: 100, volume: 1),
            at: 20
        )
        bars.insert(
            TechnicalBar(date: Date(timeIntervalSince1970: 51 * 86_400), open: 100, high: .infinity, low: 99, close: 100, volume: 1),
            at: 21
        )
        bars.insert(
            TechnicalBar(date: Date(timeIntervalSince1970: 52 * 86_400), open: 0, high: 1, low: 0, close: 0, volume: 1),
            at: 22
        )

        XCTAssertTrue(TechnicalPatternAnalyzer.standard.analyze(bars).isEmpty)

        let negative = TechnicalSnapshot.analyzing(symbol: "TEST", bars: bars, completedCount: -5)
        XCTAssertTrue(negative.patterns.isEmpty)
        XCTAssertTrue(negative.bars.allSatisfy(\.isValid))

        let oversized = TechnicalSnapshot.analyzing(symbol: "TEST", bars: bars, completedCount: 999)
        XCTAssertEqual(oversized.bars.count, bars.count - 3)
        XCTAssertNotNil(oversized.patterns.first { $0.kind == .doubleBottom })

        let invertedHL = (0..<120).map { index -> TechnicalBar in
            let close = 100.0 + sin(Double(index) * 0.2) * 10.0
            return TechnicalBar(
                date: Date(timeIntervalSince1970: Double(index) * 86_400),
                open: close,
                high: close - 1,
                low: close + 1,
                close: close,
                volume: 100
            )
        }
        let series = TechnicalSeries(bars: invertedHL)
        XCTAssertTrue(series.ranges.allSatisfy { $0.isFinite && $0 >= 0 })
        XCTAssertTrue(zip(series.highs, series.lows).allSatisfy { $0 >= $1 })
    }

    func testAverageCrossIgnoresZeroSpreadTouchWithoutSignChange() {
        let detector = TechnicalAverageCrossDetector()
        let exactZeroKiss = Array(repeating: 100.0, count: 220)
        let kissBars = exactZeroKiss.enumerated().map { index, close in
            TechnicalBar(
                date: Date(timeIntervalSince1970: Double(index) * 86_400),
                open: close,
                high: close + 0.5,
                low: close - 0.5,
                close: close,
                volume: 1
            )
        }
        XCTAssertTrue(detector.detect(in: TechnicalContext(bars: kissBars)).isEmpty)

        var bounced = Array(repeating: 100.0, count: 200)
        bounced.append(contentsOf: Array(repeating: 102.0, count: 10))
        bounced.append(contentsOf: Array(repeating: 100.0, count: 5))
        bounced.append(contentsOf: [101.0, 102.0, 103.0, 104.0, 105.0])
        let bouncedBars = bounced.enumerated().map { index, close in
            TechnicalBar(
                date: Date(timeIntervalSince1970: Double(index) * 86_400),
                open: close,
                high: close + 0.5,
                low: close - 0.5,
                close: close,
                volume: 1
            )
        }
        XCTAssertTrue(detector.detect(in: TechnicalContext(bars: bouncedBars)).isEmpty)
    }

    func testCupHandleInvalidationMatchesHandleLow() throws {
        var closes: [Double] = []
        closes.append(contentsOf: (0..<10).map { 100.0 + Double($0) * 1.0 })
        closes.append(110.0)
        for step in 1...59 {
            let progress = Double(step) / 60.0
            let bowl = 4.0 * progress * (1.0 - progress)
            closes.append(110.0 - 25.0 * bowl)
        }
        closes.append(110.0)
        closes.append(contentsOf: [108.0, 106.0, 104.0, 105.0, 107.0, 111.5])
        closes.append(contentsOf: [112.0, 111.5, 112.5])
        var bars = closes.enumerated().map { index, close in
            TechnicalBar(
                date: Date(timeIntervalSince1970: Double(index) * 86_400),
                open: close - 0.1,
                high: close + 0.5,
                low: close - 0.5,
                close: close,
                volume: 100
            )
        }
        let pattern = try XCTUnwrap(TechnicalCupHandleDetector().detect(in: TechnicalContext(bars: bars)).first)
        XCTAssertGreaterThan(try XCTUnwrap(pattern.level(.invalidation)), 100)

        bars.append(TechnicalBar(date: Date(timeIntervalSince1970: Double(bars.count) * 86_400), open: 102, high: 103, low: 99, close: 99.5, volume: 100))
        XCTAssertTrue(TechnicalCupHandleDetector().detect(in: TechnicalContext(bars: bars)).isEmpty)
    }

    func testFigureClampsIndicesAndDeduplicatesAxisMarks() throws {
        let outOfRange = TechnicalPattern(
            kind: .doubleBottom,
            stage: .forming,
            span: 10...50,
            lines: [],
            area: [],
            anchors: [],
            levels: [.init(kind: .resistance, price: 100)],
            quality: 0.8
        )
        let emptyFigure = TechnicalPatternFigure(pattern: outOfRange, bars: [])
        XCTAssertNil(emptyFigure.startDate)
        XCTAssertNil(emptyFigure.endDate)
        XCTAssertTrue(emptyFigure.series(priceLabel: { "\($0)" }, dateLabel: { _ in "d" }).points.isEmpty)

        let shortBars = makeBars([(0, 100), (1, 101), (2, 102)])
        let clampedFigure = TechnicalPatternFigure(pattern: outOfRange, bars: shortBars)
        let series = clampedFigure.series(priceLabel: { "\($0)" }, dateLabel: { _ in "d" })
        XCTAssertEqual(series.annotations.axisMarks.count, 1)
        XCTAssertTrue(series.annotations.priceLevels.allSatisfy { $0.startX >= 0 })
    }

    @MainActor
    func testSettlementCutoffHandlesDSTEarlyCloseAndHolidays() throws {
        let iso = ISO8601DateFormatter()
        let winterBefore = try XCTUnwrap(iso.date(from: "2026-01-15T21:10:00Z"))
        let winterAfter = try XCTUnwrap(iso.date(from: "2026-01-15T21:16:00Z"))
        let summerBefore = try XCTUnwrap(iso.date(from: "2026-07-15T20:10:00Z"))
        let summerAfter = try XCTUnwrap(iso.date(from: "2026-07-15T20:16:00Z"))
        let earlyDay = AlpacaCalendarDay(
            date: "2026-11-27",
            coreStart: "2026-11-27T14:30:00Z",
            coreEnd: "2026-11-27T18:00:00Z",
            preStart: nil,
            preEnd: nil,
            postStart: nil,
            postEnd: nil,
            settlementDate: nil
        )
        let earlyBefore = try XCTUnwrap(iso.date(from: "2026-11-27T18:10:00Z"))
        let earlyAfter = try XCTUnwrap(iso.date(from: "2026-11-27T18:16:00Z"))
        let holiday = try XCTUnwrap(iso.date(from: "2026-07-03T16:00:00Z"))

        func bar(_ day: String) -> SignalBar {
            SignalBar(startDay: day, day: day, date: SignalDateParser.parse(day) ?? Date(), open: 100, high: 101, low: 99, close: 100, volume: 1)
        }

        XCTAssertEqual(AppModel.completedTechnicalBarCount(for: [bar("2026-01-14"), bar("2026-01-15")], at: winterBefore, calendar: []), 1)
        XCTAssertEqual(AppModel.completedTechnicalBarCount(for: [bar("2026-01-14"), bar("2026-01-15")], at: winterAfter, calendar: []), 2)
        XCTAssertEqual(AppModel.completedTechnicalBarCount(for: [bar("2026-07-14"), bar("2026-07-15")], at: summerBefore, calendar: []), 1)
        XCTAssertEqual(AppModel.completedTechnicalBarCount(for: [bar("2026-07-14"), bar("2026-07-15")], at: summerAfter, calendar: []), 2)
        XCTAssertEqual(AppModel.completedTechnicalBarCount(for: [bar("2026-11-25"), bar("2026-11-27")], at: earlyBefore, calendar: [earlyDay]), 1)
        XCTAssertEqual(AppModel.completedTechnicalBarCount(for: [bar("2026-11-25"), bar("2026-11-27")], at: earlyAfter, calendar: [earlyDay]), 2)
        XCTAssertEqual(AppModel.completedTechnicalBarCount(for: [bar("2026-07-01"), bar("2026-07-02")], at: holiday, calendar: []), 2)

        XCTAssertTrue(AppModel.isTechnicalSnapshotFresh(loadedAt: winterBefore, at: winterBefore.addingTimeInterval(60), calendar: []))
        XCTAssertFalse(AppModel.isTechnicalSnapshotFresh(loadedAt: winterBefore, at: winterAfter, calendar: []))
        XCTAssertFalse(AppModel.isTechnicalSnapshotFresh(loadedAt: earlyBefore, at: earlyAfter, calendar: [earlyDay]))
        let lateNight = try XCTUnwrap(iso.date(from: "2026-01-16T04:58:00Z"))
        let nextDay = try XCTUnwrap(iso.date(from: "2026-01-16T05:02:00Z"))
        XCTAssertFalse(AppModel.isTechnicalSnapshotFresh(loadedAt: lateNight, at: nextDay, calendar: []))
    }

    @MainActor
    func testRefreshTechnicalsDeduplicatesAndPreventsStaleOverwrite() async {
        let recorder = DelayedDailyBarsMarket()
        let app = AppModel(services: .testing(vicuMarket: recorder))

        async let first: Void = app.refreshTechnicals(symbol: "aapl")
        async let second: Void = app.refreshTechnicals(symbol: "AAPL")
        let countAfterWait = await recorder.waitForCalls(1)
        XCTAssertEqual(countAfterWait, 1)
        await recorder.releaseAll(with: alpacaBars(from: makeBars(doubleBottomPath + [(108, 110)])))
        await first
        await second
        let totalCalls = await recorder.callCount
        XCTAssertEqual(totalCalls, 1)
        XCTAssertNotNil(app.technicalSnapshot(for: "AAPL"))

        await recorder.reset()
        let staleBars = alpacaBars(from: makeBars([(0, 100), (30, 90)]))
        let freshBars = alpacaBars(from: makeBars(doubleBottomPath + [(108, 110)]))

        let slowTask = Task { await app.refreshTechnicals(symbol: "AAPL", force: true) }
        _ = await recorder.waitForCalls(1)
        let fastTask = Task { await app.refreshTechnicals(symbol: "AAPL", force: true) }
        _ = await recorder.waitForCalls(2)
        await recorder.release(callIndex: 1, with: freshBars)
        await fastTask.value
        await recorder.release(callIndex: 0, with: staleBars)
        await slowTask.value

        let snapshot = app.technicalSnapshot(for: "AAPL")
        XCTAssertEqual(snapshot?.bars.count, freshBars.count)
    }

    private func alpacaBars(from bars: [TechnicalBar]) -> [AlpacaMarketBar] {
        let iso = ISO8601DateFormatter()
        return bars.map { bar in
            AlpacaMarketBar(
                symbol: "AAPL",
                open: bar.open,
                high: bar.high,
                low: bar.low,
                close: bar.close,
                volume: bar.volume,
                vwap: nil,
                tradeCount: nil,
                timestamp: iso.string(from: bar.date)
            )
        }
    }

    private func pattern(_ kind: TechnicalPatternKind, in bars: [TechnicalBar]) -> TechnicalPattern? {
        TechnicalPatternAnalyzer.standard.analyze(bars).first { $0.kind == kind }
    }

    private func makeBars(_ path: [(Int, Double)]) -> [TechnicalBar] {
        zip(path, path.dropFirst()).flatMap { start, end in
            (start.0..<end.0).map { index -> Double in
                start.1 + (end.1 - start.1) * Double(index - start.0) / Double(end.0 - start.0)
            }
        }
        .appending(path.last?.1)
        .enumerated()
        .map { index, close in
            TechnicalBar(
                date: Date(timeIntervalSince1970: Double(index) * 86_400),
                open: close - 0.1,
                high: close + 0.6,
                low: close - 0.6,
                close: close,
                volume: 1
            )
        }
    }
}

private extension Array where Element == Double {
    func appending(_ value: Double?) -> [Double] {
        self + (value.map { [$0] } ?? [])
    }
}

private actor DelayedDailyBarsMarket: VicuMarketServicing {
    private var continuations: [CheckedContinuation<[AlpacaMarketBar], Error>] = []
    private var waiters: [(target: Int, continuation: CheckedContinuation<Int, Never>)] = []
    var callCount: Int { continuations.count }

    func reset() {
        continuations = []
        waiters = []
    }

    func waitForCalls(_ target: Int) async -> Int {
        if continuations.count >= target { return continuations.count }
        return await withCheckedContinuation { continuation in
            waiters.append((target, continuation))
        }
    }

    func release(callIndex: Int, with bars: [AlpacaMarketBar]) {
        guard continuations.indices.contains(callIndex) else { return }
        continuations[callIndex].resume(returning: bars)
    }

    func releaseAll(with bars: [AlpacaMarketBar]) {
        for continuation in continuations {
            continuation.resume(returning: bars)
        }
    }

    func fetchDailyBars(symbol: String, from startDate: Date, to endDate: Date) async throws -> [AlpacaMarketBar] {
        try await withCheckedThrowingContinuation { continuation in
            continuations.append(continuation)
            let count = continuations.count
            let ready = waiters.filter { count >= $0.target }
            waiters.removeAll { count >= $0.target }
            for waiter in ready {
                waiter.continuation.resume(returning: count)
            }
        }
    }

    func fetchMarketOverviewData() async throws -> VicuMarketOverviewData { VicuMarketOverviewData(indexQuotes: [], mostActive: []) }
    func fetchMarketIndexQuotes() async throws -> [MarketIndexQuote] { [] }
    func fetchAssets(assetClass: String?) async throws -> [AlpacaAsset] { [] }
    func fetchAssetMarketData(symbol: String, range: AssetChartRange) async throws -> VicuAssetMarketData { throw APIClientError.emptyResponse }
    func fetchStockSnapshot(symbol: String) async throws -> AlpacaStockSnapshot? { nil }
    func fetchOptionChain(symbol: String, type: AlpacaOptionContractType?, expirationDate: String?, limit: Int, pageToken: String?) async throws -> AlpacaOptionChainPage { AlpacaOptionChainPage(snapshots: [], nextPageToken: nil) }
    func fetchOptionSnapshots(symbols: [String], limit: Int) async throws -> AlpacaOptionSnapshotsPage { AlpacaOptionSnapshotsPage(snapshots: [], nextPageToken: nil) }
    func fetchLatestOptionTrades(symbols: [String]) async throws -> [String: AlpacaOptionTrade] { [:] }
    func fetchOptionExpirations(symbol: String) async throws -> [String] { [] }
    func fetchMarketSymbols(symbols: [String]) async throws -> [MarketActiveSymbol] { [] }
    func fetchMostActiveMarketSymbols(top: Int, sort: MarketMostActiveSort) async throws -> [MarketActiveSymbol] { [] }
}
