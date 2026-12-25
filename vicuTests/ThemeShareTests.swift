import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import vicu

struct ThemeShareTests {
    private static let heatmapSize = CGSize(width: 528, height: 206)
    private static let noBriefHeatmapSize = CGSize(width: 528, height: 375)

    private func member(_ symbol: String, _ changePercent: Double?) -> ThemeMember {
        ThemeMember(
            symbol: symbol,
            name: symbol,
            exchange: "NASDAQ",
            fractionable: true,
            note: "",
            checkedAt: nil,
            quote: changePercent.map {
                ThemeMemberQuote(
                    price: 100,
                    previousClose: 100,
                    changePercent: $0,
                    sessionDateISO: "2026-12-07",
                    priceAsOf: nil
                )
            }
        )
    }

    private func brief(
        sessionDateISO: String?,
        driverEn: String = "Mega caps edge higher",
        driverZh: String = "超大市值股小幅收高"
    ) -> CloudThemeBrief {
        CloudThemeBrief(
            slug: "mega-cap",
            sessionDateISO: sessionDateISO,
            driverEn: driverEn,
            driverZh: driverZh,
            breadthEn: "Ten of twelve members rose.",
            breadthZh: "12 只成分股中 10 只上涨。",
            riskEn: "",
            riskZh: "",
            generatedAt: nil,
            slot: .postMarket
        )
    }

    private func quoteSummary(
        changePercent: Double = 1.5,
        advancers: Int = 8,
        decliners: Int = 2,
        unchanged: Int = 0,
        sessionDateISO: String? = "2026-12-07"
    ) -> ThemeQuoteSummary {
        ThemeQuoteSummary(
            changePercent: changePercent,
            advancers: advancers,
            decliners: decliners,
            unchanged: unchanged,
            quotedCount: advancers + decliners + unchanged,
            memberCount: advancers + decliners + unchanged,
            sessionDateISO: sessionDateISO,
            priceAsOf: nil,
            updatedAt: nil
        )
    }

    private func theme(
        slug: String = "mega-cap",
        name: String = "Mega Cap",
        nameZh: String = "超大市值",
        quote: ThemeQuoteSummary? = nil,
        heat: ThemeHeat? = ThemeHeat(score: 88, rank: 1, sessionDateISO: "2026-12-07", change5DPercent: 3.4, change20DPercent: 8.2)
    ) -> InvestmentTheme {
        InvestmentTheme(
            id: slug,
            slug: slug,
            name: name,
            nameZh: nameZh,
            memberCount: 10,
            quote: quote ?? quoteSummary(),
            heat: heat
        )
    }

    @Test
    func squarifiedRectsTileTheBoundsWithProportionalAreas() {
        let weights: [Double] = [1.71, 1.12, 0.94, 0.63, 0.62, 0.58, 0.47, 0.43, 0.43, 0.43, 0.43, 0.43]
        let size = Self.heatmapSize
        let rects = SquarifiedTreemapLayout.rects(weights: weights, in: size)
        let total = weights.reduce(0, +)
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -0.001, dy: -0.001)

        #expect(rects.count == weights.count)
        for (weight, rect) in zip(weights, rects) {
            #expect(bounds.contains(rect))
            let expectedArea = weight / total * size.width * size.height
            #expect(abs(rect.width * rect.height - expectedArea) < 0.01)
        }

        for first in rects.indices {
            for second in rects.indices where second > first {
                let overlap = rects[first].intersection(rects[second])
                #expect(overlap.isNull || overlap.width * overlap.height < 0.001)
            }
        }
    }

    @Test
    func squarifiedKeepsEveryCellReadableAcrossCompact18AndNoBrief24Layouts() {
        let compactLinear = (0..<17).map { Double(30 - $0) } + [7.5]
        let compactBigAndFlat = [1.0] + Array(repeating: 0.25, count: 17)
        let compactEqual = Array(repeating: 1.0, count: 18)

        for weights in [compactLinear, compactBigAndFlat, compactEqual] {
            let rects = SquarifiedTreemapLayout.rects(weights: weights, in: Self.heatmapSize)
            #expect(rects.count == 18)
            #expect(rects.allSatisfy { $0.width >= 45 && $0.height >= 38 })
            #expect(rects[0].minX == 0 && rects[0].minY == 0)
        }

        let noBriefWeights = (0..<23).map { max(Double(30 - $0), 7.5) } + [7.5]
        let noBriefRects = SquarifiedTreemapLayout.rects(weights: noBriefWeights, in: Self.noBriefHeatmapSize)
        #expect(noBriefRects.count == 24)
        #expect(noBriefRects.allSatisfy { $0.width >= 40 && $0.height >= 38 })
    }

    @Test
    func squarifiedHandlesInvalidInputsAndSingleElement() {
        let single = SquarifiedTreemapLayout.rects(weights: [3.5], in: Self.heatmapSize)
        #expect(single == [CGRect(origin: .zero, size: Self.heatmapSize)])

        let rects = SquarifiedTreemapLayout.rects(
            weights: [2, 0, -1, .nan, .infinity, -.infinity, 1],
            in: CGSize(width: 300, height: 100)
        )
        #expect(rects[1] == .zero && rects[2] == .zero && rects[3] == .zero && rects[4] == .zero && rects[5] == .zero)
        #expect(abs(rects[0].width * rects[0].height - 20_000) < 0.01)
        #expect(abs(rects[6].width * rects[6].height - 10_000) < 0.01)

        #expect(SquarifiedTreemapLayout.rects(weights: [], in: CGSize(width: 10, height: 10)).isEmpty)
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: .zero) == [.zero, .zero])
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: CGSize(width: CGFloat.infinity, height: 100)) == [.zero, .zero])
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: CGSize(width: 100, height: 100), ratio: .infinity) == [.zero, .zero])
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: CGSize(width: 100, height: 100), ratio: 0) == [.zero, .zero])
    }

    @Test
    func squarifiedSurvivesFloatingPointDriftAndExtremeScaleWeights() {
        let driftWeights = [1e15] + Array(repeating: 0.3, count: 100)
        let driftRects = SquarifiedTreemapLayout.rects(weights: driftWeights, in: Self.heatmapSize)
        let bounds = CGRect(origin: .zero, size: Self.heatmapSize).insetBy(dx: -0.001, dy: -0.001)

        #expect(driftRects.count == driftWeights.count)
        #expect(driftRects.allSatisfy { rect in
            rect.origin.x.isFinite && rect.origin.y.isFinite
                && rect.width > 0 && rect.height > 0
                && bounds.contains(rect)
        })

        for extreme in [1e155, 1e-200] {
            let rects = SquarifiedTreemapLayout.rects(
                weights: [extreme, extreme, extreme, extreme],
                in: Self.heatmapSize
            )
            #expect(rects.allSatisfy { abs($0.width - 264) < 0.1 && abs($0.height - 103) < 0.1 })
        }
    }

    @Test
    func tilesSortByAbsoluteMoveTieBreakAndSkipInvalidMembers() {
        let tiles = ThemeSharePayload.tiles(
            members: [
                member("AAPL", -0.28),
                member("NVDA", 1.71),
                member("MSFT", -1.71),
                member("XYZ", nil),
                member("NAN", .nan),
                member("INF", .infinity),
                member("TSLA", -0.62)
            ],
            limit: ThemeSharePayload.maximumTileCount
        )

        #expect(tiles.map(\.label) == ["MSFT", "NVDA", "TSLA", "AAPL"])
        #expect(tiles.map(\.changePercent) == [-1.71, 1.71, -0.62, -0.28])
        #expect(ThemeSharePayload.tiles(members: [member("XYZ", nil), member("BAD", .nan)], limit: 24).isEmpty)
    }

    @Test
    func tilesFoldPastLimitAndKeepExactCapUnfolded() {
        let twentyFour = (1...24).map { member("S\($0)", Double($0)) }
        let exact = ThemeSharePayload.tiles(members: twentyFour, limit: 24)
        #expect(exact.count == 24)
        #expect(exact.last?.label == "S1")

        let twentyFive = (1...25).map { member("S\($0)", Double($0)) }
        let foldedTwentyFive = ThemeSharePayload.tiles(members: twentyFive, limit: 24)
        #expect(foldedTwentyFive.count == 24)
        #expect(foldedTwentyFive.last == ThemeShareTile(label: "+2", changePercent: nil))

        let thirty = (1...30).map { member("S\($0)", Double($0)) }
        let foldedThirty = ThemeSharePayload.tiles(members: thirty, limit: 24)
        #expect(foldedThirty.count == 24)
        #expect(foldedThirty.first?.label == "S30")
        #expect(foldedThirty.last == ThemeShareTile(label: "+7", changePercent: nil))
    }

    @Test
    func weightsFloorQuietMembersAndStayEqualWhenNothingMoved() {
        let tiles = [
            ThemeShareTile(label: "NVDA", changePercent: 2),
            ThemeShareTile(label: "TSLA", changePercent: -1),
            ThemeShareTile(label: "MSFT", changePercent: 0.1),
            ThemeShareTile(label: "+3", changePercent: nil)
        ]

        #expect(ThemeSharePayload.largestMove(in: tiles) == 2)
        #expect(ThemeSharePayload.weights(for: tiles) == [2, 1, 0.5, 0.5])

        let flat = [ThemeShareTile(label: "A", changePercent: 0), ThemeShareTile(label: "B", changePercent: 0)]
        #expect(ThemeSharePayload.weights(for: flat) == [1, 1])
    }

    @Test
    func briefRequiresMatchingNonEmptySessionDates() {
        let zh = Locale(identifier: "zh-Hans")
        let en = Locale(identifier: "en")

        let sameSession = ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-07"),
            quoteSessionDateISO: "2026-12-07",
            locale: zh
        )
        #expect(sameSession?.headline == "超大市值股小幅收高")
        #expect(sameSession?.analysis == "12 只成分股中 10 只上涨。")
        #expect(sameSession?.slot == .postMarket)

        let englishSameSession = ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-07"),
            quoteSessionDateISO: "2026-12-07",
            locale: en
        )
        #expect(englishSameSession?.headline == "Mega caps edge higher")
        #expect(englishSameSession?.analysis == "Ten of twelve members rose.")

        #expect(ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-04"),
            quoteSessionDateISO: "2026-12-07",
            locale: zh
        ) == nil)
        #expect(ThemeSharePayload.brief(from: brief(sessionDateISO: nil), quoteSessionDateISO: "2026-12-07", locale: zh) == nil)
        #expect(ThemeSharePayload.brief(from: brief(sessionDateISO: "2026-12-07"), quoteSessionDateISO: nil, locale: zh) == nil)
        #expect(ThemeSharePayload.brief(from: brief(sessionDateISO: " "), quoteSessionDateISO: " ", locale: zh) == nil)
        #expect(ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-07", driverEn: "", driverZh: ""),
            quoteSessionDateISO: "2026-12-07",
            locale: zh
        ) == nil)
        #expect(ThemeSharePayload.brief(from: nil, quoteSessionDateISO: "2026-12-07", locale: zh) == nil)
    }

    @Test
    func sessionDateTextUsesTradingDateAndRejectsInvalidStrings() throws {
        let zh = Locale(identifier: "zh-Hans")
        #expect(ThemeSharePayload.sessionDateText(iso: "2026-12-07", locale: zh) == "2026年12月7日")

        let lateNightInAsia = try #require(ISO8601DateFormatter().date(from: "2026-12-07T16:11:00Z"))
        let expectedFallback = "2026年12月7日"
        #expect(ThemeSharePayload.sessionDateText(iso: nil, locale: zh, now: lateNightInAsia) == expectedFallback)

        for invalid in ["2026-02-30", "2026-13-45", "2026-00-00", "bad-2026-12-07", "-2026-12-07", "26-12-07", "", "not-a-date"] {
            #expect(ThemeSharePayload.sessionDateText(iso: invalid, locale: zh, now: lateNightInAsia) == expectedFallback)
        }
    }

    @Test
    func percentFormattingDirectionAndPaletteAgreeAtZeroBoundary() {
        for tiny in [-0.004, -0.001, -0.0, 0.0, 0.001, 0.004] {
            #expect(ThemeSharePayload.normalizedPercent(tiny) == 0)
            #expect(MarketDirection.percentPoints(tiny) == .flat)
            #expect(ThemeSharePayload.formattedPercent(tiny) == "0.00%")
        }

        #expect(MarketDirection.percentPoints(-0.006) == .falling)
        #expect(ThemeSharePayload.formattedPercent(-0.006) == "-0.01%")
        #expect(MarketDirection.percentPoints(0.006) == .rising)
        #expect(ThemeSharePayload.formattedPercent(0.006) == "+0.01%")
        #expect(ThemeSharePayload.formattedPercent(nil) == AppFormatter.placeholder)
        #expect(AppFormatter.signedPercent(-0.00001) == "+0.00%")

        let lightPalette = MarketHeatPalette(colorScheme: .light, market: .greenUp)
        let darkPalette = MarketHeatPalette(colorScheme: .dark, market: .greenUp)
        #expect(lightPalette.rgb(changePercent: -0.001, smallestMove: 0, largestMove: 2.0) == lightPalette.rgb(changePercent: 0, smallestMove: 0, largestMove: 2.0))
        #expect(lightPalette.rgb(changePercent: 0, smallestMove: 0, largestMove: 2.0) != lightPalette.rgb(changePercent: 0.5, smallestMove: 0, largestMove: 2.0))

        for palette in [lightPalette, darkPalette] {
            let samples: [Double?] = [nil, -2.0, -1.0, -0.1, 0.0, 0.1, 1.0, 2.0]
            for value in samples {
                let contrast = palette.rgb(changePercent: value, smallestMove: 0, largestMove: 2.0).contrastAgainstWhite
                #expect(contrast >= 4.5)
            }
        }
    }

    @Test
    func marketColorsReverseEveryHeatStepAndPreserveNeutralValues() {
        for scheme in [ColorScheme.light, .dark] {
            let normal = MarketHeatPalette(colorScheme: scheme, market: .greenUp)
            let reversed = MarketHeatPalette(colorScheme: scheme, market: .redUp)
            for move in (-5...5).map(Double.init) {
                let expected = normal.rgb(changePercent: -move, smallestMove: 1, largestMove: 5)
                let actual = reversed.rgb(changePercent: move, smallestMove: 1, largestMove: 5)
                #expect(expected == actual)
                #expect(actual.contrastAgainstWhite >= 4.5)
            }
            for move in [nil, 0, -0.004, 0.004] as [Double?] {
                let value = normal.rgb(changePercent: move, smallestMove: 1, largestMove: 5)
                #expect(reversed.rgb(changePercent: move, smallestMove: 1, largestMove: 5) == value)
            }
        }
    }

    @Test
    @MainActor
    func posterUsesSelectedMarketColors() {
        struct Sample: View {
            @Environment(\.marketColors) var mode
            var body: some View { mode.up }
        }
        func render(_ mode: MarketColorMode) -> Data? {
            let poster = SharePosterRenderer.image(locale: .current, colorScheme: .light, market: mode) {
                Sample()
            }
            return poster?.pngData
        }
        guard let normal = render(.greenUp), let reversed = render(.redUp) else {
            Issue.record("Missing market color poster")
            return
        }
        #expect(normal != reversed)
    }

    @Test
    func heatShadesStepAcrossTheCardsOwnRangeOfMoves() {
        let moves: [Double] = [4.88, 4.57, 3.57, 3.39, 3.19, 3.15, 1.46]
        let steps = moves.map { MarketHeatPalette.step(changePercent: $0, smallestMove: 1.46, largestMove: 4.88) }
        #expect(steps == [4, 4, 3, 2, 2, 2, 0])

        #expect(MarketHeatPalette.step(changePercent: -4.88, smallestMove: 1.46, largestMove: 4.88) == 4)
        #expect(MarketHeatPalette.step(changePercent: 2, smallestMove: 2, largestMove: 2) == 2)

        for scheme in [ColorScheme.light, .dark] {
            let palette = MarketHeatPalette(colorScheme: scheme, market: .greenUp)
            for sign in [1.0, -1.0] {
                let shades = [0.1, 0.5, 0.9, 1.3, 1.9].map {
                    palette.rgb(changePercent: sign * $0, smallestMove: 0, largestMove: 2)
                }
                #expect(Set(shades.map { "\($0.red)-\($0.green)-\($0.blue)" }).count == MarketHeatPalette.stepCount)
                #expect(shades.allSatisfy { $0.contrastAgainstWhite >= 4.5 })
            }
        }
    }

    @Test
    @MainActor
    func renderedPosterProducesExpectedImageAcrossCountsAndColorSchemes() {
        let zh = Locale(identifier: "zh-Hans")
        let matchedBrief = brief(sessionDateISO: "2026-12-07")
        let cases: [(members: [ThemeMember], brief: CloudThemeBrief?, expectedTileCap: Int)] = [
            ([], nil, 0),
            ([member("NVDA", 2.4)], matchedBrief, 1),
            ([member("NVDA", 2.4), member("AAPL", -1.1), member("BRK.B", 0.0)], matchedBrief, 3),
            ((1...30).map { member("SYM\($0)", Double($0) * 0.4) }, matchedBrief, ThemeSharePayload.compactMaximumTileCount),
            ((1...30).map { member("SYM\($0)", Double($0) * 0.4) }, nil, ThemeSharePayload.maximumTileCount)
        ]

        for testCase in cases {
            let summary = quoteSummary()
            let payload = ThemeSharePayload(
                theme: theme(name: "Artificial Intelligence & Cloud Infrastructure Leaders", quote: summary),
                quote: summary,
                members: testCase.members,
                cloudBrief: testCase.brief,
                locale: zh
            )
            #expect(payload.tiles.count == testCase.expectedTileCap)

            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let rendered = SharePosterRenderer.image(locale: zh, colorScheme: scheme, market: .greenUp) {
                    ThemeShareCard(payload: payload, options: ThemeShareOptions())
                }
                #expect(rendered != nil)
                #expect(rendered?.image.size == CGSize(width: 600, height: 800))
                #expect(rendered?.image.scale == 2.0)
                #expect(!(rendered?.pngData.isEmpty ?? true))
            }
        }
    }

    @Test
    func sessionFollowsTheLatestPriceTimeNotTheMomentOfSharing() throws {
        let iso = ISO8601DateFormatter()
        func date(_ text: String) throws -> Date { try #require(iso.date(from: text)) }

        let preMarket = try date("2026-12-08T13:00:00Z")
        let midSession = try date("2026-12-08T17:00:00Z")
        let afterHours = try date("2026-12-08T22:30:00Z")
        let overnight = try date("2026-12-09T03:00:00Z")
        let nextMorning = try date("2026-12-09T08:00:00Z")

        #expect(ThemeShareSession.resolve(priceAsOf: preMarket, capturedAt: preMarket, intervals: []) == .preMarket)
        #expect(ThemeShareSession.resolve(priceAsOf: midSession, capturedAt: midSession, intervals: []) == .regular)
        #expect(ThemeShareSession.resolve(priceAsOf: midSession, capturedAt: nextMorning, intervals: []) == .closed)
        #expect(ThemeShareSession.resolve(priceAsOf: afterHours, capturedAt: nextMorning, intervals: []) == .afterHours)
        #expect(ThemeShareSession.resolve(priceAsOf: overnight, capturedAt: nextMorning, intervals: []) == .overnight)

        #expect(ThemeShareSession.resolve(priceAsOf: nil, capturedAt: nextMorning, intervals: []) == nil)
        let saturday = try date("2026-12-12T17:00:00Z")
        #expect(ThemeShareSession.resolve(priceAsOf: saturday, capturedAt: saturday, intervals: []) == nil)

        let earlyClose = [
            MarketSessionInterval(session: .regular, start: try date("2026-12-24T14:30:00Z"), end: try date("2026-12-24T18:00:00Z"), marketDate: "2026-12-24"),
            MarketSessionInterval(session: .afterHours, start: try date("2026-12-24T18:00:00Z"), end: try date("2026-12-24T22:00:00Z"), marketDate: "2026-12-24")
        ]
        let twoPM = try date("2026-12-24T19:00:00Z")
        #expect(ThemeShareSession.resolve(priceAsOf: twoPM, capturedAt: twoPM, intervals: earlyClose) == .afterHours)
        let noon = try date("2026-12-24T17:00:00Z")
        #expect(ThemeShareSession.resolve(priceAsOf: noon, capturedAt: twoPM, intervals: earlyClose) == .closed)
    }

    @Test
    func priorSessionBriefAndBalancedWeightsWorkAsExpected() {
        let zh = Locale(identifier: "zh-Hans")
        let prior = brief(sessionDateISO: "2026-12-04", driverZh: "上一交易日简评")
        let payload = ThemeSharePayload(
            theme: theme(quote: quoteSummary(sessionDateISO: "2026-12-07")),
            quote: quoteSummary(sessionDateISO: "2026-12-07"),
            members: [member("NVDA", 1.0), member("AMD", 15.0), member("MSFT", 0.5)],
            cloudBrief: prior,
            locale: zh,
            heldSymbols: ["nvda"],
            netInflow: 125_000_000
        )

        #expect(payload.hasAnyBrief)
        #expect(payload.hasMatchedHoldings)
        #expect(payload.resolvedBrief(locale: zh, allowPriorSession: false) == nil)
        let allowed = payload.resolvedBrief(locale: zh, allowPriorSession: true)
        #expect(allowed?.headline == "上一交易日简评")
        #expect(allowed?.isFromPriorSession == true)
        #expect(allowed?.sessionDateISO == "2026-12-04")
        #expect(ThemeSharePayload.formattedCompactFlow(125_000_000) == "+$125.0M")
        #expect(ThemeSharePayload.formattedCompactFlow(-1_500_000_000) == "-$1.50B")
        #expect(ThemeSharePayload.formattedCompactFlow(999_990_000) == "+$1.00B")
        #expect(ThemeSharePayload.formattedCompactFlow(-999_960) == "-$1.0M")
        #expect(ThemeSharePayload.formattedCompactFlow(0) == "$0")

        let balancedTiles = payload.resolvedTiles(showingBrief: false, sizingMode: .balanced)
        #expect(balancedTiles.map(\.label) == ["NVDA", "AMD", "MSFT"])
        #expect(balancedTiles[0].isHeld == true)
        let balancedWeights = ThemeSharePayload.weights(for: balancedTiles, sizingMode: .balanced)
        #expect(balancedWeights.count == 3)
        #expect(balancedWeights[0] >= balancedWeights[1])
        #expect(balancedWeights[1] >= balancedWeights[2])
    }

    @Test
    func rotationSplitsThemesBySignWithoutOverlap() {
        let mixed = ThemeRotationSharePayload(
            themes: [
                theme(slug: "a", quote: quoteSummary(changePercent: 1.0)),
                theme(slug: "b", quote: quoteSummary(changePercent: 3.0)),
                theme(slug: "c", quote: quoteSummary(changePercent: 0)),
                theme(slug: "d", quote: quoteSummary(changePercent: -2.0))
            ],
            temperatureScore: nil
        )
        #expect(mixed.leaders.map(\.slug) == ["b", "a"])
        #expect(mixed.laggards.map(\.slug) == ["d"])

        let falling = ThemeRotationSharePayload(
            themes: (1...10).map { theme(slug: "t\($0)", quote: quoteSummary(changePercent: -Double($0))) },
            temperatureScore: nil
        )
        #expect(falling.leaders.isEmpty)
        #expect(falling.laggards.first?.slug == "t10")
        #expect(falling.laggards.count == 8)
    }

    @Test
    @MainActor
    func landscapeOptionsAndRotationPosterRenderExpectedSizes() {
        let zh = Locale(identifier: "zh-Hans")
        let summary = quoteSummary()
        let heat = ThemeHeat(
            score: 88,
            rank: 1,
            sessionDateISO: "2026-12-07",
            change5DPercent: 3.4,
            change20DPercent: 8.2,
            excess5DPercent: 2.1,
            excess20DPercent: 5.0,
            breadthRatio: 0.78,
            relativeVolume: 1.32
        )
        let payload = ThemeSharePayload(
            theme: theme(quote: summary, heat: heat),
            quote: summary,
            members: [member("NVDA", 2.4), member("AAPL", -1.1), member("MSFT", 1.2)],
            cloudBrief: brief(sessionDateISO: "2026-12-07"),
            locale: zh,
            heldSymbols: ["NVDA"],
            netInflow: 48_000_000
        )

        let landscape = SharePosterRenderer.image(
            options: SharePosterOptions(appearance: .dark, format: .landscape),
            link: VicuDeepLink.webThemeURL(slug: payload.slug, locale: zh),
            locale: zh,
            colorScheme: .light, market: .greenUp
        ) {
            ThemeShareCard(
                payload: payload,
                options: ThemeShareOptions(sizingMode: .balanced, showsBrief: true, showsHoldings: true)
            )
        }
        #expect(landscape != nil)
        #expect(landscape?.image.size == CGSize(width: 960, height: 540))
        #expect(landscape?.image.scale == 2.0)

        let rotationPayload = ThemeRotationSharePayload(
            themes: [
                theme(slug: "ai", name: "AI", nameZh: "AI 算力", quote: quoteSummary(changePercent: 3.2), heat: heat),
                theme(slug: "energy", name: "Energy", nameZh: "能源", quote: quoteSummary(changePercent: -1.8), heat: heat)
            ],
            temperatureScore: 68
        )
        for format in SharePosterFormat.allCases {
            let rotation = SharePosterRenderer.image(
                options: SharePosterOptions(appearance: .light, format: format),
                link: VicuDeepLink.webHomeURL(locale: zh),
                locale: zh,
                colorScheme: .dark, market: .greenUp
            ) {
                ThemeRotationShareCard(payload: rotationPayload)
            }
            #expect(rotation?.image.size == format.renderSize)
            #expect(rotation?.image.scale == 2.0)
            let expectedPixels = format == .portrait ? (1200, 1600) : (1920, 1080)
            #expect(rotation?.image.cgImage?.width == expectedPixels.0)
            #expect(rotation?.image.cgImage?.height == expectedPixels.1)
        }
    }

    @Test func positionsShareCurrencyFallbackUsesSingleNonUSDCurrency() {
        let hkdHolding = Holding(
            assetID: "hk1",
            symbol: "00700.HK",
            exchange: "HK",
            assetClass: "hk_equity",
            assetMarginable: false,
            quantity: "100",
            quantityAvailable: "100",
            averageEntryPrice: "350.00",
            side: "long",
            marketValue: "38500.00",
            costBasis: "35000.00",
            unrealizedPL: "3500.00",
            unrealizedPLPC: "0.10",
            unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil,
            currentPrice: "385.00",
            lastDayPrice: nil,
            changeToday: nil,
            currency: "HKD"
        )
        let singleHKD = PositionsSharePayload(positions: [hkdHolding], account: nil)
        #expect(singleHKD.currencyCode == "HKD")
        #expect(singleHKD.totalUnrealizedPL == Decimal(string: "3500.00"))
        #expect(singleHKD.totalUnrealizedPLPercent == Decimal(string: "0.1"))
        #expect(singleHKD.allocationSlices(limit: 4, locale: Locale(identifier: "zh-Hans")).count == 1)

        let usdHolding = Holding(
            assetID: "us1",
            symbol: "AAPL",
            exchange: "NASDAQ",
            assetClass: "us_equity",
            assetMarginable: true,
            quantity: "10",
            quantityAvailable: "10",
            averageEntryPrice: "100.00",
            side: "long",
            marketValue: "1200.00",
            costBasis: "1000.00",
            unrealizedPL: "200.00",
            unrealizedPLPC: "0.20",
            unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil,
            currentPrice: "120.00",
            lastDayPrice: nil,
            changeToday: nil,
            currency: "USD"
        )
        let mixed = PositionsSharePayload(positions: [hkdHolding, usdHolding], account: nil)
        #expect(mixed.currencyCode == "USD")
        #expect(mixed.totalUnrealizedPL == Decimal(string: "200.00"))
    }
}
