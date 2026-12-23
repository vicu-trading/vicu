import Foundation
import Testing
@testable import vicu

struct SignalIntervalTests {
    private static let history = [
        period(.hold, .score, "2024-09-18", "", "456.60", "460.00", 20),
        period(.sell, .stop, "2024-09-13", "2024-09-18", "447.61", "456.60", 3),
        period(.buy, .score, "2024-08-29", "2024-09-13", "468.37", "447.61", 10)
    ]

    @Test
    func pairsSignalsIntoIntervalsWithDirectionalReturns() throws {
        let intervals = SignalInterval.intervals(from: Self.history)
        try #require(intervals.count == 2)

        let short = intervals[0]
        #expect(short.direction == .short)
        #expect(!short.isStoppedOut)
        #expect(SignalStyle.signedReturn(try #require(short.returnFraction)) == "-2.0%")

        let long = intervals[1]
        #expect(long.direction == .long)
        #expect(long.isStoppedOut)
        #expect(SignalStyle.signedReturn(try #require(long.returnFraction)) == "-4.4%")
    }

    @Test
    func compoundsReturnsAcrossIntervals() throws {
        let intervals = SignalInterval.intervals(from: [
            Self.period(.hold, .score, "2026-03-01", "", "88", "88", 1),
            Self.period(.buy, .score, "2026-02-01", "2026-03-01", "110", "88", 10),
            Self.period(.hold, .score, "2026-01-10", "2026-02-01", "150", "110", 10),
            Self.period(.buy, .score, "2026-01-01", "2026-01-10", "100", "150", 5)
        ])
        #expect(SignalInterval.compoundedReturn(intervals) == Decimal(string: "0.2"))
        #expect(SignalInterval.compoundedReturn([]) == nil)
    }

    @Test
    func marksOnlyTheCurrentSignalAsOngoing() throws {
        let current = Self.period(.buy, .score, "2026-10-26", "", "548.56", "577.74", 39)
        let interval = try #require(SignalInterval.intervals(from: [current]).first)
        #expect(interval.isOngoing)
        #expect(!interval.isStoppedOut)
    }

    @Test
    func buildsChartAroundTheIntervalWithExcursions() throws {
        let intervals = SignalInterval.intervals(from: Self.history)
        let long = try #require(SignalIntervalChartBuilder.build(
            interval: intervals[1], dailyBars: Self.dailyBars, weekly: false, asOfDate: "2024-10-31"
        ))
        #expect(long.bars.count == 31)
        #expect(long.bars[long.entryIndex].day == "2024-08-29")
        #expect(long.bars[long.exitIndex].day == "2024-09-13")
        #expect(SignalStyle.signedReturn(long.maxGain) == "+3.5%")
        #expect(SignalStyle.signedReturn(-long.maxLoss) == "-4.9%")

        let short = try #require(SignalIntervalChartBuilder.build(
            interval: intervals[0], dailyBars: Self.dailyBars, weekly: false, asOfDate: "2024-10-31"
        ))
        #expect(short.maxGain == 0)
        #expect(SignalStyle.signedReturn(-short.maxLoss) == "-3.0%")
    }

    @Test
    func weeklyBarsEndOnTheLastSessionOfTheWeek() throws {
        let weekly = SignalInterval.intervals(from: [
            Self.period(.hold, .score, "2024-09-27", "", "458.00", "458.00", 4),
            Self.period(.buy, .score, "2024-08-30", "2024-09-27", "475.92", "458.00", 4)
        ])[0]
        let chart = try #require(SignalIntervalChartBuilder.build(
            interval: weekly, dailyBars: Self.dailyBars, weekly: true, asOfDate: "2024-10-31"
        ))
        #expect(chart.bars[chart.entryIndex].startDay == "2024-08-26")
        #expect(chart.bars[chart.entryIndex].day == "2024-08-30")
        #expect(chart.exitIndex - chart.entryIndex == 4)
    }

    @Test
    func returnsNoChartWhenTheEntryBarIsMissing() {
        let interval = SignalInterval.intervals(from: Self.history)[1]
        let bars = Self.dailyBars.filter { !($0.timestamp ?? "").hasPrefix("2024-08-29") }
        #expect(SignalIntervalChartBuilder.build(
            interval: interval, dailyBars: bars, weekly: false, asOfDate: "2024-10-31"
        ) == nil)
    }

    @Test
    func longDailyIntervalsFallBackToWeeklyCandles() throws {
        let start = try #require(SignalDateParser.parse("2024-01-01"))
        let bars = (0..<400).compactMap { offset -> AlpacaMarketBar? in
            let date = start.addingTimeInterval(Double(offset) * 86_400)
            guard offset % 7 < 5 else { return nil }
            return Self.bar(SignalDateParser.day(of: date), 100, 101, 99, 100)
        }
        let interval = try #require(SignalInterval.intervals(from: [
            Self.period(.hold, .score, "2024-10-01", "", "100", "100", 10),
            Self.period(.buy, .score, "2024-04-02", "2024-10-01", "100", "100", 130)
        ]).first)
        let chart = try #require(SignalIntervalChartBuilder.build(
            interval: interval, dailyBars: bars, weekly: false, asOfDate: "2025-02-01"
        ))
        #expect(chart.bars.count <= SignalIntervalChartBuilder.maxVisibleBars)
        #expect(chart.bars[chart.entryIndex].startDay == "2024-04-01")
        #expect(chart.exitIndex - chart.entryIndex == 26)
    }

    @Test
    func signalDatesDoNotShiftWithTheDeviceTimeZone() {
        #expect(SignalStyle.date("2024-09-13", locale: Locale(identifier: "zh-Hans")) == "2024年9月13日")
    }

    @Test
    func priceLadderHandlesBoundaryCasesAndNearestKeyLevels() throws {
        let zeroEntry = SignalInterval(
            id: "buy-2026-01-01", direction: .long, entryDate: "2026-01-01",
            entryPrice: 0, exitDate: nil, exitPrice: 100, bars: 1, isStoppedOut: false
        )
        #expect(SignalPriceLadder(interval: zeroEntry, riskLine: 90, keyLevels: []) == nil)

        let flat = SignalInterval(
            id: "buy-2026-01-01", direction: .long, entryDate: "2026-01-01",
            entryPrice: 100, exitDate: nil, exitPrice: 100, bars: 0, isStoppedOut: false
        )
        let flatLadder = try #require(SignalPriceLadder(interval: flat, riskLine: 0, keyLevels: []))
        #expect(flatLadder.levels.map(\.kind) == [.entry])
        #expect(flatLadder.entryPosition == 0.5)
        #expect(flatLadder.latestPosition == 0.5)

        let tiedRisk = try #require(SignalPriceLadder(interval: flat, riskLine: 100, keyLevels: []))
        #expect(tiedRisk.levels.map(\.kind) == [.risk, .entry])

        let belowRisk = SignalInterval(
            id: "buy-2026-01-01", direction: .long, entryDate: "2026-01-01",
            entryPrice: 100, exitDate: nil, exitPrice: 90, bars: 3, isStoppedOut: false
        )
        let belowRiskLadder = try #require(SignalPriceLadder(
            interval: belowRisk,
            riskLine: 95,
            keyLevels: [
                SignalKeyLevel(kind: .support, price: 80),
                SignalKeyLevel(kind: .resistance, price: 98),
                SignalKeyLevel(kind: .resistance, price: 115),
                SignalKeyLevel(kind: .resistance, price: 130)
            ]
        ))
        #expect(belowRiskLadder.levels.map(\.kind) == [.risk, .entry, .resistance])
        #expect(belowRiskLadder.levels.last?.price == 115)
        #expect(belowRiskLadder.latestPosition < belowRiskLadder.levels[0].position)

        let shortSignal = SignalInterval(
            id: "sell-2026-01-01", direction: .short, entryDate: "2026-01-01",
            entryPrice: 100, exitDate: nil, exitPrice: 92, bars: 4, isStoppedOut: false
        )
        let shortLadder = try #require(SignalPriceLadder(
            interval: shortSignal,
            riskLine: nil,
            keyLevels: [
                SignalKeyLevel(kind: .support, price: 75),
                SignalKeyLevel(kind: .support, price: 86),
                SignalKeyLevel(kind: .resistance, price: 112)
            ]
        ))
        #expect(shortLadder.levels.map(\.kind) == [.support, .entry, .resistance])
        #expect(shortLadder.levels.first?.price == 86)
        #expect(shortLadder.latestPosition < shortLadder.entryPosition)
    }

    @Test
    func ruleSetInferenceUsesReasonsAndStructuralMarkers() {
        let base = SymbolSignal(
            horizon: .short, isAvailable: true, signalID: "", action: .hold,
            sinceDate: "", sincePrice: 0, barsHeld: 0, gauge: 0.5, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: nil,
            isWeakening: true, positionLimit: nil, entryLimitPrice: nil,
            reasons: [SignalReason(factor: .trend, positive: false, weight: 60)],
            history: [], signalCount: 0, averageBars: 0, windowStartDate: "",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 100
        )
        #expect(base.ruleSet == .swing)

        let mediumWithSell = SymbolSignal(
            horizon: .medium, isAvailable: true, signalID: "", action: .hold,
            sinceDate: "", sincePrice: 0, barsHeld: 0, gauge: 0.5, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: nil,
            isWeakening: false, positionLimit: nil, entryLimitPrice: nil, reasons: [],
            history: [Self.period(.sell, .score, "2026-01-02", "2026-01-10", "100", "95", 6)],
            signalCount: 1, averageBars: 6, windowStartDate: "",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 95
        )
        #expect(mediumWithSell.ruleSet == .trend)

        for reasons in [[SignalReason(factor: .stretch, positive: false, weight: 28)], []] {
            let short = SymbolSignal(
                horizon: .short, isAvailable: true, signalID: "", action: .hold,
                sinceDate: "", sincePrice: 0, barsHeld: 0, gauge: 0.5, lockRemainingBars: 0,
                pendingAction: nil, pendingBars: 0, confirmBars: 1, riskLine: nil,
                isWeakening: false, positionLimit: nil, entryLimitPrice: nil, reasons: reasons,
                history: [], signalCount: 0, averageBars: 0, windowStartDate: "",
                analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 100
            )
            #expect(short.ruleSet == .dip)
        }
    }

    @Test
    func buySignalsFollowTheModelScoreBeforeTheTrend() {
        func buy(_ symbol: String, _ score: Double?, _ trend: Double) -> BuySignal {
            BuySignal(
                symbol: symbol, sinceDate: "", sincePrice: 0, barsHeld: 0, isWeekly: false, lastClose: 0,
                asOfDate: "", trendStrength: trend, trend: nil, entryLimitPrice: nil, modelScore: score
            )
        }
        let scored = BuySignalList.merging([
            BuySignalList(signals: [buy("D", nil, 0.9), buy("C", 0.5, 0.1)], unavailableSymbols: []),
            BuySignalList(signals: [buy("B", 0.5, 0.1), buy("A", 0.7, 0)], unavailableSymbols: []),
        ])
        #expect(scored.signals.map(\.symbol) == ["A", "B", "C", "D"])
        #expect(scored.isRankedByModel)

        let plain = BuySignalList.merging([
            BuySignalList(signals: [buy("A", nil, 0.1), buy("B", nil, 0.4)], unavailableSymbols: [])
        ])
        #expect(plain.signals.map(\.symbol) == ["B", "A"])
        #expect(!plain.isRankedByModel)
    }

    @Test
    func principleDescribesTheModelOnlyWhenOneIsInUse() {
        var signal = SymbolSignal(
            horizon: .short, isAvailable: true, signalID: "", action: .hold,
            sinceDate: "", sincePrice: 0, barsHeld: 0, gauge: 0.5, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 1, riskLine: nil,
            isWeakening: false, positionLimit: nil, entryLimitPrice: nil, reasons: [],
            history: [], signalCount: 0, averageBars: 0, windowStartDate: "",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 100
        )
        #expect(signal.principleTitleKey == "principle")
        #expect(signal.principleStepKeys.first == "principle.dip.1")
        #expect(signal.disclaimerKey == "disclaimer")

        signal.modelID = "model"
        #expect(signal.modelRole == .filter)
        #expect(signal.principleTitleKey == "principle.model")
        let zh = Locale(identifier: "zh-Hans")
        for key in signal.principleStepKeys.flatMap({ ["\($0).title", "\($0).body"] }) + [signal.disclaimerKey] {
            #expect(L10n.Signals.text(key, locale: zh) != "signals.\(key)")
        }
    }

    @Test
    func englishDurationsUseSingularForOne() {
        let en = Locale(identifier: "en")
        #expect(L10n.Signals.format("active.days", locale: en, 1) == "1 day in")
        #expect(L10n.Signals.format("active.days", locale: en, 3) == "3 days in")
        #expect(L10n.Signals.format("active.weeks", locale: en, 1) == "1 week in")
        #expect(L10n.Signals.format("history.days", locale: en, 1) == "1 day")
        #expect(L10n.Signals.format("history.weeks", locale: en, 1) == "1 week")
    }

    @Test
    func dipV2EntryLimitAndPrincipleCopyAreLocalized() {
        let en = Locale(identifier: "en")
        let zh = Locale(identifier: "zh-Hans")
        #expect(L10n.Signals.text("entry_limit", locale: en) == "Suggested limit")
        #expect(L10n.Signals.text("entry_limit", locale: zh) == "参考限价")
        #expect(L10n.Signals.text("principle.dip.2.body", locale: en).contains("0.2 ATR"))
        #expect(L10n.Signals.text("principle.dip.2.body", locale: zh).contains("0.2 倍 ATR"))
        #expect(L10n.Signals.text("principle.dip.3.body", locale: en).contains("5 ATR"))
        #expect(L10n.Signals.text("principle.dip.3.body", locale: zh).contains("5 倍 ATR"))
    }

    @Test
    func entryLimitAppliesOnlyToBuyingInTheNextSession() {
        let live = Decimal(string: "101.25")
        let limit = Decimal(string: "98.42")
        let fresh = Self.shortSignal(barsHeld: 0, entryLimitPrice: limit)
        #expect(fresh.nextSessionEntryLimit == limit)
        #expect(fresh.tradeSeed(side: .buy, livePrice: live).limitPrice == limit)
        #expect(fresh.tradeSeed(side: .buy, livePrice: live).timeInForce == .day)
        #expect(fresh.tradeSeed(side: .sell, livePrice: live).limitPrice == live)
        #expect(fresh.tradeSeed(side: .sell, livePrice: nil).limitPrice == 100)

        let held = Self.shortSignal(barsHeld: 1, entryLimitPrice: limit)
        #expect(held.nextSessionEntryLimit == nil)
        #expect(held.tradeSeed(side: .buy, livePrice: live).limitPrice == live)

        let ended = Self.shortSignal(action: .hold, barsHeld: 0, entryLimitPrice: limit)
        #expect(ended.nextSessionEntryLimit == nil)

        let withoutLimit = Self.shortSignal(barsHeld: 0, entryLimitPrice: nil)
        #expect(withoutLimit.tradeSeed(side: .buy, livePrice: nil).limitPrice == 100)
    }

    @Test
    func signalSharePayloadGatingAndTrainingFlag() throws {
        let closed = Self.period(.buy, .score, "2026-01-02", "2026-01-12", "100", "108", 6)
        let active = Self.period(.buy, .score, "2026-02-01", "", "105", "112", 5)

        let unavailable = SymbolSignal(
            horizon: .short, isAvailable: false, signalID: "", action: .buy,
            sinceDate: "2026-02-01", sincePrice: 105, barsHeld: 5, gauge: 0.7, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: 98,
            isWeakening: false, positionLimit: 0.1, entryLimitPrice: nil, reasons: [],
            history: [active, closed], signalCount: 2, averageBars: 6, windowStartDate: "2026-01-02",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 112
        )
        #expect(SignalSharePayload(symbol: "NVDA", displayName: "NVIDIA", signal: unavailable, activeInterval: nil, asOfDate: "2026-02-06") == nil)

        let holdOnly = SymbolSignal(
            horizon: .short, isAvailable: true, signalID: "", action: .hold,
            sinceDate: "", sincePrice: 0, barsHeld: 0, gauge: 0.5, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: nil,
            isWeakening: false, positionLimit: nil, entryLimitPrice: nil, reasons: [],
            history: [Self.period(.hold, .score, "2026-01-02", "", "100", "100", 10)],
            signalCount: 0, averageBars: 0, windowStartDate: "2026-01-02",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 100
        )
        #expect(SignalSharePayload(symbol: "NVDA", displayName: "NVIDIA", signal: holdOnly, activeInterval: nil, asOfDate: "2026-02-06") == nil)

        let activeInterval = try #require(SignalInterval.intervals(from: [active]).first)
        var activeOnlySignal = Self.shortSignal(barsHeld: 5, entryLimitPrice: nil)
        activeOnlySignal.modelID = "m1"
        let activeOnly = try #require(SignalSharePayload(
            symbol: "NVDA", displayName: "NVIDIA", signal: activeOnlySignal,
            activeInterval: activeInterval, asOfDate: "2026-02-06"
        ))
        #expect(activeOnly.current != nil)
        #expect(activeOnly.history == nil)
        #expect(activeOnly.includesTrainingData)

        let swingSignal = SymbolSignal(
            horizon: .medium, isAvailable: true, signalID: "", action: .hold,
            sinceDate: "", sincePrice: 0, barsHeld: 0, gauge: 0.5, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: nil,
            isWeakening: false, positionLimit: nil, entryLimitPrice: nil, reasons: [],
            history: [closed], signalCount: 1, averageBars: 6, windowStartDate: "2026-01-02",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 108, modelID: "m2"
        )
        let historyOnly = try #require(SignalSharePayload(
            symbol: "NVDA", displayName: "NVIDIA", signal: swingSignal,
            activeInterval: nil, asOfDate: "2026-02-06"
        ))
        #expect(historyOnly.current == nil)
        #expect(historyOnly.history != nil)
        #expect(!historyOnly.includesTrainingData)

        let bothSignal = SymbolSignal(
            horizon: .short, isAvailable: true, signalID: "", action: .buy,
            sinceDate: "2026-02-01", sincePrice: 105, barsHeld: 5, gauge: 0.7, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: 98,
            isWeakening: false, positionLimit: 0.1, entryLimitPrice: nil, reasons: [],
            history: [active, closed], signalCount: 2, averageBars: 6, windowStartDate: "2026-01-02",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 112
        )
        let both = try #require(SignalSharePayload(
            symbol: "NVDA", displayName: "NVIDIA", signal: bothSignal,
            activeInterval: activeInterval, asOfDate: "2026-02-06"
        ))
        #expect(both.current != nil)
        #expect(both.history != nil)
        #expect(!both.includesTrainingData)
    }

    private static func shortSignal(
        action: SignalAction = .buy,
        barsHeld: Int,
        entryLimitPrice: Decimal?
    ) -> SymbolSignal {
        SymbolSignal(
            horizon: .short, isAvailable: true, signalID: "", action: action,
            sinceDate: "2026-12-22", sincePrice: 100, barsHeld: barsHeld, gauge: 0.5, lockRemainingBars: 0,
            pendingAction: nil, pendingBars: 0, confirmBars: 0, riskLine: 90,
            isWeakening: false, positionLimit: 0.1, entryLimitPrice: entryLimitPrice, reasons: [],
            history: [], signalCount: 0, averageBars: 0, windowStartDate: "",
            analysisState: .unavailable, analysis: nil, isWeekly: false, lastClose: 100
        )
    }

    private static func period(
        _ action: SignalAction,
        _ trigger: SignalTrigger,
        _ start: String,
        _ end: String,
        _ startPrice: String,
        _ endPrice: String,
        _ bars: Int
    ) -> SignalPeriod {
        SignalPeriod(
            action: action,
            trigger: trigger,
            startDate: start,
            endDate: end,
            startPrice: Decimal(string: startPrice) ?? 0,
            endPrice: Decimal(string: endPrice) ?? 0,
            bars: bars
        )
    }

    private static func bar(_ day: String, _ open: Double, _ high: Double, _ low: Double, _ close: Double) -> AlpacaMarketBar {
        AlpacaMarketBar(
            symbol: "BRK.B",
            open: open,
            high: high,
            low: low,
            close: close,
            volume: 1_000,
            vwap: nil,
            tradeCount: nil,
            timestamp: "\(day)T05:00:00Z"
        )
    }

    private static let dailyBars: [AlpacaMarketBar] = fixture.split(separator: "\n").compactMap { line in
        let parts = line.split(separator: " ")
        let prices = parts.dropFirst().compactMap { Double($0) }
        guard let day = parts.first, prices.count == 4 else { return nil }
        return bar(String(day), prices[0], prices[1], prices[2], prices[3])
    }

    private static let fixture = """
        2024-08-01 439.67 440.61 430.95 431.81
        2024-08-02 429.77 436.25 423.49 428.36
        2024-08-05 413.43 417.82 406.11 413.72
        2024-08-06 416.41 427.46 415.10 422.14
        2024-08-07 426.07 433.17 425.60 427.02
        2024-08-08 429.24 432.26 427.60 431.54
        2024-08-09 431.92 434.75 430.21 431.67
        2024-08-12 434.16 434.16 429.01 430.39
        2024-08-13 431.83 432.81 425.90 432.41
        2024-08-14 433.00 438.98 431.71 438.47
        2024-08-15 441.80 442.59 438.72 440.84
        2024-08-16 441.55 445.20 440.45 444.51
        2024-08-19 446.01 450.45 445.73 448.77
        2024-08-20 449.30 450.50 446.38 448.36
        2024-08-21 449.84 451.28 443.84 446.60
        2024-08-22 446.30 449.60 444.65 449.03
        2024-08-23 450.00 453.72 448.81 453.38
        2024-08-26 455.31 459.27 453.34 454.49
        2024-08-27 455.94 462.10 454.62 460.63
        2024-08-28 461.17 466.60 460.78 464.59
        2024-08-29 467.11 469.85 463.00 468.37
        2024-08-30 470.52 476.95 470.00 475.92
        2024-09-03 475.00 482.89 473.72 476.83
        2024-09-04 478.68 484.82 474.22 478.57
        2024-09-05 479.43 479.43 462.88 464.92
        2024-09-06 463.82 468.17 458.55 459.42
        2024-09-09 463.97 466.00 459.26 459.61
        2024-09-10 461.82 464.32 456.21 458.92
        2024-09-11 457.62 457.62 445.25 453.10
        2024-09-12 454.84 455.00 449.27 450.87
        2024-09-13 451.58 452.43 447.21 447.61
        2024-09-16 448.80 452.99 448.34 451.78
        2024-09-17 453.50 461.10 453.29 456.68
        2024-09-18 458.08 459.84 454.88 456.60
        2024-09-19 462.00 462.19 457.25 459.71
        2024-09-20 457.76 457.95 454.05 455.31
        2024-09-23 457.31 459.65 453.42 454.98
        2024-09-24 454.33 455.60 451.77 454.56
        2024-09-25 454.90 455.81 451.21 452.36
        2024-09-26 452.74 457.00 451.34 454.18
        2024-09-27 456.04 458.27 455.04 457.47
        2024-09-30 458.40 460.63 454.55 460.26
        2024-10-01 459.11 459.79 454.82 457.41
        2024-10-02 458.70 458.70 454.19 456.67
        2024-10-03 455.47 455.97 450.92 452.96
        2024-10-04 455.01 462.18 453.81 461.97
        2024-10-07 462.34 462.34 452.41 453.50
        2024-10-08 455.96 457.56 452.85 453.80
        2024-10-09 452.75 457.88 452.36 455.90
        2024-10-10 457.50 457.51 452.72 454.93
        2024-10-11 455.90 463.45 455.90 460.21
        2024-10-14 461.92 462.00 458.10 459.98
        2024-10-15 460.99 466.66 460.51 462.68
        2024-10-16 463.25 466.00 462.20 465.69
        2024-10-17 466.10 467.84 464.27 465.85
        2024-10-18 467.00 467.00 463.25 464.80
        2024-10-21 464.53 465.79 461.68 464.16
        2024-10-22 464.11 465.15 457.60 461.45
        2024-10-23 460.15 463.26 458.75 460.61
        2024-10-24 460.90 461.05 453.96 457.77
        2024-10-25 458.60 459.45 453.03 454.01
        2024-10-28 455.59 459.24 455.00 458.49
        2024-10-29 458.60 458.92 454.39 454.62
        2024-10-30 454.67 457.67 453.82 454.96
        2024-10-31 455.19 456.84 450.57 450.92
        """
}
