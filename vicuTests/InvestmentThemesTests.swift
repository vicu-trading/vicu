import Foundation
import RxSwift
import Testing
@testable import vicu

struct InvestmentThemesTests {
    @Test
    func marketTemperatureDecodesProtoJSONAndSkipsUnknownKinds() throws {
        let json = """
        {
          "temperature": {
            "sessionDateIso": "2026-12-04",
            "score": 68,
            "level": "MARKET_TEMPERATURE_LEVEL_WARM",
            "previousScore": 61,
            "components": [
              {"kind": "MARKET_TEMPERATURE_KIND_FEAR", "score": 74, "value": 15.82, "fearSource": "MARKET_TEMPERATURE_FEAR_SOURCE_VIX", "weight": 0.6, "staleSessions": 0},
              {"kind": "MARKET_TEMPERATURE_KIND_FLOW", "value": -3.2, "weight": 0.4, "staleSessions": 2},
              {"kind": "MARKET_TEMPERATURE_KIND_FROM_THE_FUTURE", "score": 90}
            ],
            "readingZh": "波动率处于低位，温度偏热。",
            "slot": "THEME_BRIEF_SLOT_INTRADAY",
            "generatedAt": "2026-12-04T15:40:00Z"
          },
          "history": [{"dateIso": "2026-12-03", "score": 61}, {"dateIso": "2026-12-04", "score": 68}]
        }
        """
        let temperature = try #require(
            try JSONDecoder().decode(GetMarketTemperatureResponseDTO.self, from: Data(json.utf8)).toDomain()
        )
        #expect(temperature.score == 68)
        #expect(temperature.level == .warm)
        #expect(temperature.previousScore == 61)
        #expect(temperature.slot == .intraday)
        #expect(temperature.generatedAt != nil)
        #expect(temperature.components.map(\.kind) == [.fear, .flow])
        #expect(temperature.components[0].usesRealizedVolatility == false)
        #expect(temperature.components[0].weight == 0.6)
        #expect(temperature.components[0].staleSessions == nil)
        #expect(temperature.components[1].score == 0)
        #expect(temperature.components[1].value == -3.2)
        #expect(temperature.components[1].weight == 0.4)
        #expect(temperature.components[1].staleSessions == 2)
        #expect(temperature.contributions.map(\.kind) == [.flow, .fear])
        #expect(abs(temperature.contributions[0].points - (-20.0)) < 0.001)
        #expect(abs(temperature.contributions[1].points - 14.4) < 0.001)
        #expect(temperature.history.map(\.score) == [61, 68])
        #expect(temperature.localizedReading(locale: Locale(identifier: "en")).isEmpty)
        #expect(temperature.localizedReading(locale: Locale(identifier: "zh-Hans")) == "波动率处于低位，温度偏热。")

        let empty = try JSONDecoder().decode(GetMarketTemperatureResponseDTO.self, from: Data("{}".utf8))
        #expect(empty.toDomain() == nil)
        #expect(MarketTemperatureLevel(score: 19) == .freezing)
        #expect(MarketTemperatureLevel(score: 80) == .hot)
    }

    @Test
    func marketTemperatureClampsScoresDeduplicatesAndDropsNonFiniteValues() throws {
        let json = """
        {
          "temperature": {
            "score": 140,
            "previousScore": -12,
            "components": [
              {"kind": "MARKET_TEMPERATURE_KIND_FEAR", "score": 74, "value": "15.82"},
              {"kind": "MARKET_TEMPERATURE_KIND_FEAR", "score": 10, "value": 99.0},
              {"kind": "MARKET_TEMPERATURE_KIND_TREND", "score": 55, "value": "NaN"},
              {"kind": "MARKET_TEMPERATURE_KIND_FLOW", "score": 42, "value": "Infinity"}
            ]
          },
          "history": [
            {"dateIso": "2026-12-04", "score": 120},
            {"dateIso": "2026-12-02", "score": -5},
            {"dateIso": "2026-12-04", "score": 72}
          ]
        }
        """
        let temperature = try #require(
            try JSONDecoder().decode(GetMarketTemperatureResponseDTO.self, from: Data(json.utf8)).toDomain()
        )
        #expect(temperature.score == 100)
        #expect(temperature.previousScore == 0)
        #expect(temperature.components.map(\.kind) == [.fear, .trend, .flow])
        #expect(temperature.components[0].score == 74)
        #expect(temperature.components[0].value == 15.82)
        #expect(temperature.components[1].value == nil)
        #expect(temperature.components[2].value == nil)
        #expect(temperature.history.map(\.dateISO) == ["2026-12-02", "2026-12-04"])
        #expect(temperature.history.map(\.score) == [0, 72])
    }

    @Test
    func marketTemperatureComponentFigureFormatsAllKindsAndNormalizesNegativeZero() {
        let en = Locale(identifier: "en")
        let zh = Locale(identifier: "zh-Hans")

        let vix = MarketTemperatureComponent(kind: .fear, score: 70, value: 15.82, usesRealizedVolatility: false)
        #expect(vix.figure(locale: en) == "VIX 15.82")

        let realizedVol = MarketTemperatureComponent(kind: .fear, score: 50, value: 18.4, usesRealizedVolatility: true)
        #expect(realizedVol.figure(locale: en) == "S&P 500 realized volatility 18.40%")
        #expect(realizedVol.figure(locale: zh) == "标普 500 已实现波动率 18.40%")

        let trendNegZero = MarketTemperatureComponent(kind: .trend, score: 50, value: -0.001, usesRealizedVolatility: false)
        let trendText = trendNegZero.figure(locale: en)
        #expect(trendText == "S&P 500 is +0.00% from its 125-day average")
        #expect(trendText?.contains("-0.00") == false)

        let breadthNegZero = MarketTemperatureComponent(kind: .breadth, score: 50, value: -0.0, usesRealizedVolatility: false)
        #expect(breadthNegZero.figure(locale: en) == "0.0% of large caps are up on the session")

        let flow = MarketTemperatureComponent(kind: .flow, score: 65, value: 1.25, usesRealizedVolatility: false)
        #expect(flow.figure(locale: en) == "Net capital flow is +1.25% of turnover")

        let options = MarketTemperatureComponent(kind: .options, score: 60, value: 0.78, usesRealizedVolatility: false)
        #expect(options.figure(locale: en) == "Put/call volume ratio 0.78")

        let haven = MarketTemperatureComponent(kind: .haven, score: 62, value: 2.34, usesRealizedVolatility: false)
        #expect(haven.figure(locale: en) == "Stocks +2.34 percentage points against long Treasuries over 20 sessions")
        #expect(haven.figure(locale: zh) == "近 20 日股票较长期美债 +2.34 个百分点")

        let nonFinite = MarketTemperatureComponent(kind: .trend, score: 50, value: .nan, usesRealizedVolatility: false)
        #expect(nonFinite.figure(locale: en) == nil)
    }

    @Test
    func marketTemperatureHistoryDateParsingPreservesCalendarDayAcrossTimeZones() throws {
        let points = [
            MarketTemperaturePoint(dateISO: "2026-12-04", score: 68),
            MarketTemperaturePoint(dateISO: "2026-12-03", score: 61),
            MarketTemperaturePoint(dateISO: "2026-12-04", score: 70),
            MarketTemperaturePoint(dateISO: "not-a-date", score: 50),
            MarketTemperaturePoint(dateISO: "2026-02-30", score: 50)
        ]

        for tzID in ["America/Los_Angeles", "America/New_York", "Asia/Shanghai"] {
            let tz = try #require(TimeZone(identifier: tzID))
            let series = MarketTemperatureHistoryChart.resolvedSeries(from: points, timeZone: tz)
            #expect(series.count == 2)
            #expect(series.map(\.score) == [61, 70])

            var format = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))
            format.timeZone = tz
            #expect(series[0].date.formatted(format) == "Dec 3")
            #expect(series[1].date.formatted(format) == "Dec 4")
        }
    }

    @Test
    func decodesListThemesConnectJSONResponse() throws {
        let json = """
        {
          "themes": [
            {
              "id": "theme-1",
              "slug": "optical-modules",
              "name": "Optical modules",
              "nameZh": "光模块",
              "description": "Optical transceivers and lasers.",
              "descriptionZh": "连接 GPU 的光模块与激光器。",
              "memberCount": 7,
              "quote": {
                "changePercent": 3.82,
                "advancers": 6,
                "decliners": 1,
                "quotedCount": 7,
                "memberCount": 7,
                "sessionDateIso": "2026-12-02"
              },
              "heat": {
                "score": 86.5,
                "rank": 2,
                "sessionDateIso": "2026-12-01",
                "change5dPercent": 4.2,
                "change20dPercent": -1.5
              }
            },
            { "id": "theme-2", "slug": "unranked", "name": "Unranked" },
            { "id": "theme-3", "slug": "empty-heat", "name": "Empty heat", "heat": {} },
            { "id": "theme-4", "slug": "zero-heat", "name": "Zero heat", "heat": { "rank": 1 } },
            {
              "id": "theme-5",
              "slug": "negative-rank",
              "name": "Negative rank",
              "heat": { "rank": -1, "score": 50 }
            },
            { "id": "theme-6", "slug": "null-heat", "name": "Null heat", "heat": null },
            {
              "id": "theme-7",
              "slug": "non-finite-heat",
              "name": "Non-finite heat",
              "heat": { "rank": 3, "score": "NaN", "change5dPercent": "Infinity", "change20dPercent": "-Infinity" }
            }
          ]
        }
        """

        let decoded = try JSONDecoder().decode(ListThemesResponseDTO.self, from: Data(json.utf8))
        #expect(decoded.themes.count == 7)
        #expect(decoded.themes[1].toDomain().heat == nil)
        #expect(decoded.themes[2].toDomain().heat == nil)

        let zeroHeat = try #require(decoded.themes[3].toDomain().heat)
        #expect(zeroHeat.rank == 1)
        #expect(zeroHeat.score == 0)
        #expect(zeroHeat.change5DPercent == 0)
        #expect(zeroHeat.change20DPercent == 0)
        #expect(zeroHeat.sessionDateISO == nil)
        #expect(zeroHeat.is5DPositive == true)
        #expect(zeroHeat.is20DPositive == true)

        #expect(decoded.themes[4].toDomain().heat == nil)
        #expect(decoded.themes[5].toDomain().heat == nil)

        let nonFiniteHeat = try #require(decoded.themes[6].toDomain().heat)
        #expect(nonFiniteHeat.rank == 3)
        #expect(nonFiniteHeat.score == 0)
        #expect(nonFiniteHeat.change5DPercent == 0)
        #expect(nonFiniteHeat.change20DPercent == 0)

        let theme = decoded.themes[0].toDomain()
        #expect(theme.slug == "optical-modules")
        #expect(theme.localizedName(locale: Locale(identifier: "zh-Hans")) == "光模块")
        #expect(theme.localizedName(locale: Locale(identifier: "en")) == "Optical modules")
        #expect(theme.quote?.advancers == 6)
        #expect(theme.quote?.decliners == 1)
        #expect(theme.quote?.unchanged == 0)
        #expect(theme.quote?.sessionDateISO == "2026-12-02")
        #expect(theme.quote?.isPartialQuote == false)
        #expect(abs((theme.quote?.changeFraction ?? 0) - 0.0382) < 0.00001)
        #expect(theme.heat?.rank == 2)
        #expect(theme.heat?.score == 86.5)
        #expect(theme.heat?.sessionDateISO == "2026-12-01")
        #expect(theme.heat?.change5DPercent == 4.2)
        #expect(abs((theme.heat?.change5DFraction ?? 0) - 0.042) < 0.00001)
        #expect(theme.heat?.is5DPositive == true)
        #expect(abs((theme.heat?.change20DFraction ?? 0) + 0.015) < 0.00001)
        #expect(theme.heat?.is20DPositive == false)
        #expect(theme.withQuote(nil).heat == theme.heat)

        let encodedTheme = try JSONEncoder().encode(theme)
        #expect(try JSONDecoder().decode(InvestmentTheme.self, from: encodedTheme) == theme)
        let detailWithHeat = InvestmentThemeDetail(theme: theme, members: [], quotesVersion: 10)
        let encodedDetail = try JSONEncoder().encode(detailWithHeat)
        #expect(try JSONDecoder().decode(InvestmentThemeDetail.self, from: encodedDetail) == detailWithHeat)

        let cachedThemeData = Data(#"{"id":"t","slug":"s","name":"N","nameZh":"","description":"","descriptionZh":"","memberCount":1,"previewSymbols":[]}"#.utf8)
        #expect(try JSONDecoder().decode(InvestmentTheme.self, from: cachedThemeData).heat == nil)
        let cachedDetailData = Data(#"{"theme":{"id":"t","slug":"s","name":"N","nameZh":"","description":"","descriptionZh":"","memberCount":1,"previewSymbols":[]},"members":[]}"#.utf8)
        let decodedCachedDetail = try JSONDecoder().decode(InvestmentThemeDetail.self, from: cachedDetailData)
        #expect(decodedCachedDetail.theme.heat == nil)
    }

    @Test
    func decodesGetThemeWithQuotesVersion() throws {
        let json = """
        {
          "quotesVersion": "1764687600123",
          "theme": {
            "id": "theme-1",
            "slug": "memory-storage",
            "name": "Memory and storage",
            "nameZh": "存储",
            "memberCount": 2,
            "heat": {
              "score": 91.2,
              "rank": 1,
              "sessionDateIso": "2026-12-01",
              "change5dPercent": 6.4,
              "change20dPercent": 12.1
            }
          },
          "members": [
            {
              "symbol": "mu",
              "name": "Micron Technology",
              "exchange": "NASDAQ",
              "fractionable": true,
              "note": "DRAM, HBM, NAND",
              "quote": {
                "price": 110.0,
                "previousClose": 100.0,
                "changePercent": 10.0,
                "sessionDateIso": "2026-12-02"
              }
            },
            {
              "symbol": "STX",
              "name": "Seagate Technology",
              "exchange": "NASDAQ",
              "fractionable": true,
              "note": "Hard drives",
              "quote": {
                "price": 95.0,
                "previousClose": 100.0,
                "changePercent": -5.0,
                "sessionDateIso": "2026-12-02"
              }
            }
          ]
        }
        """

        let response = try JSONDecoder().decode(GetThemeResponseDTO.self, from: Data(json.utf8))
        let theme = try #require(response.theme?.toDomain())
        let members = response.members.map { $0.toDomain() }
        let detail = InvestmentThemeDetail(theme: theme, members: members, quotesVersion: response.quotesVersion)

        #expect(detail.members.first?.symbol == "MU")
        #expect(detail.members.first?.trimmedNote == "DRAM, HBM, NAND")
        #expect(detail.quotesVersion == 1_764_687_600_123)
        #expect(detail.theme.heat?.rank == 1)
        #expect(detail.theme.heat?.score == 91.2)
        #expect(detail.theme.heat?.change5DPercent == 6.4)
        #expect(detail.theme.heat?.change20DPercent == 12.1)
    }

    @Test
    func decodesThemesTopicFrame() throws {
        let json = """
        {
          "version": 1764687600123,
          "full": false,
          "themes": [
            {
              "id": "a",
              "slug": " Memory-Storage ",
              "quote": {
                "change_percent": 2.5,
                "advancers": 3,
                "decliners": 1,
                "unchanged": 0,
                "quoted_count": 4,
                "member_count": 5,
                "session_date_iso": "2026-12-04",
                "price_as_of": 1764864000,
                "updated_at": 1764864001
              }
            },
            { "id": "b", "slug": "quantum" }
          ]
        }
        """

        let frame = try ThemeQuotesFrameDTO.decode(Data(json.utf8))
        #expect(frame.version == 1_764_687_600_123)
        #expect(!frame.full)
        #expect(frame.themes.map(\.slug) == ["memory-storage", "quantum"])
        let quote = try #require(frame.themes.first?.quote)
        #expect(quote.changePercent == 2.5)
        #expect(quote.quotedCount == 4)
        #expect(quote.memberCount == 5)
        #expect(quote.sessionDateISO == "2026-12-04")
        #expect(quote.priceAsOf == Date(timeIntervalSince1970: 1_764_864_000))
        #expect(frame.themes.last?.quote == nil)
    }

    @Test
    func listThemesDecodesQuotesVersionAsString() throws {
        let json = #"{"themes":[{"slug":"quantum","name":"Quantum"}],"quotesVersion":"42"}"#
        let response = try JSONDecoder().decode(ListThemesResponseDTO.self, from: Data(json.utf8))
        #expect(response.quotesVersion == 42)
        #expect(response.themes.first?.slug == "quantum")
    }

    @Test
    func localMarketIntelligenceComputesPortfolioExposureAndPulse() async throws {
        let themes = [
            InvestmentTheme(
                id: "1",
                slug: "optical-modules",
                name: "Optical modules",
                nameZh: "光模块",
                memberCount: 7,
                quote: ThemeQuoteSummary(
                    changePercent: 3.82,
                    advancers: 6,
                    decliners: 1,
                    unchanged: 0,
                    quotedCount: 7,
                    memberCount: 7,
                    sessionDateISO: "2026-12-02",
                    priceAsOf: nil,
                    updatedAt: nil
                )
            ),
            InvestmentTheme(
                id: "2",
                slug: "crypto",
                name: "Crypto stocks",
                nameZh: "加密货币概念",
                memberCount: 6,
                quote: ThemeQuoteSummary(
                    changePercent: -2.38,
                    advancers: 0,
                    decliners: 6,
                    unchanged: 0,
                    quotedCount: 6,
                    memberCount: 6,
                    sessionDateISO: "2026-12-02",
                    priceAsOf: nil,
                    updatedAt: nil
                )
            )
        ]

        let positionJSON = """
        [
          {
            "symbol": "COHR",
            "asset_class": "us_equity",
            "qty": "10",
            "market_value": "1200.00",
            "unrealized_pl": "100.00",
            "current_price": "120.00"
          }
        ]
        """
        let positions = try JSONDecoder().decode([Holding].self, from: Data(positionJSON.utf8))

        let service = LocalMarketIntelligenceService()
        let exposures = service.computePortfolioExposures(
            positions: positions,
            themes: themes,
            detailsBySlug: [:]
        )

        #expect(exposures.count == 1)
        #expect(exposures[0].theme.slug == "optical-modules")
        #expect(exposures[0].matchedSymbols == ["COHR"])
        #expect(abs(exposures[0].portfolioWeightFraction - 1.0) < 0.0001)

        let mixedHoldings = positions + [
            Holding(
                assetID: nil,
                symbol: "700.HK",
                exchange: "HK",
                assetClass: "us_equity",
                assetMarginable: nil,
                quantity: "100",
                quantityAvailable: "100",
                averageEntryPrice: "300",
                side: "long",
                marketValue: "30000.00",
                costBasis: "30000.00",
                unrealizedPL: "0",
                unrealizedPLPC: "0",
                unrealizedIntradayPL: "0",
                unrealizedIntradayPLPC: "0",
                currentPrice: "300",
                lastDayPrice: "300",
                changeToday: "0",
                currency: "HKD"
            )
        ]
        let usdOnlyExposures = service.computePortfolioExposures(
            positions: mixedHoldings,
            themes: themes,
            detailsBySlug: [:],
            currencyCode: "USD"
        )
        #expect(usdOnlyExposures.count == 1)
        #expect(abs(usdOnlyExposures[0].portfolioWeightFraction - 1.0) < 0.0001)
    }

    @Test
    func decodesCloudMarketPulseAndThemeBriefConnectJSON() throws {
        let pulseJSON = """
        {
          "pulse": {
            "sessionDateIso": "2026-12-02",
            "risingThemes": 14,
            "totalThemes": 19,
            "summaryEn": "AI infrastructure leads while crypto lags.",
            "summaryZh": "AI 算力基建领涨，加密概念承压。",
            "leadingSlug": "optical-modules",
            "laggingSlug": "crypto",
            "suggestedPromptsEn": ["Why is optical leading?"],
            "suggestedPromptsZh": ["光模块为何领涨？"]
          }
        }
        """
        let pulseResp = try JSONDecoder().decode(GetMarketPulseResponseDTO.self, from: Data(pulseJSON.utf8))
        let pulse = try #require(pulseResp.pulse?.toDomain())
        #expect(pulse.risingThemes == 14)
        #expect(pulse.totalThemes == 19)
        #expect(pulse.localizedSummary(locale: Locale(identifier: "zh-Hans")) == "AI 算力基建领涨，加密概念承压。")
        #expect(pulse.localizedSummary(locale: Locale(identifier: "en")) == "AI infrastructure leads while crypto lags.")

        let briefJSON = """
        {
          "brief": {
            "slug": "optical-modules",
            "sessionDateIso": "2026-12-02",
            "driverEn": "Data center interconnect demand.",
            "driverZh": "数据中心光互联需求驱动。",
            "breadthEn": "6 advancing, 1 declining.",
            "breadthZh": "6 涨 1 跌。",
            "riskEn": "",
            "riskZh": "",
            "mode": "THEME_BRIEF_MODE_MOVE",
            "changePercent": 3.8,
            "sources": [
              {"headline": "Coherent raises guidance", "source": "benzinga", "url": "https://example.com/a", "symbols": ["COHR"], "publishedAt": "2026-12-02T21:00:00Z"},
              {"headline": "  ", "url": "javascript:alert(1)"}
            ]
          }
        }
        """
        let briefResp = try JSONDecoder().decode(GetThemeBriefResponseDTO.self, from: Data(briefJSON.utf8))
        let brief = try #require(briefResp.brief?.toDomain())
        let snapshot = brief.toBriefSnapshot(locale: Locale(identifier: "zh-Hans"))
        #expect(snapshot.headline == "数据中心光互联需求驱动。")
        #expect(snapshot.analysis == "6 涨 1 跌。")
        #expect(snapshot.watch == nil)
        #expect(snapshot.mode == .move)
        #expect(snapshot.sources.map(\.headline) == ["Coherent raises guidance"])
        #expect(snapshot.sources.first?.url?.host == "example.com")

        #expect(!brief.isFromOtherSession(than: "2026-12-02"))
        #expect(brief.isFromOtherSession(than: "2026-12-03"))
        #expect(!brief.isFromOtherSession(than: nil))
    }

    @Test
    func themeBriefDecodesItsSlotAndNextScheduledUpdate() throws {
        let json = """
        {"brief":{"slug":"crypto","sessionDateIso":"2026-12-04","driverZh":"盘前走高","mode":"THEME_BRIEF_MODE_SUMMARY",
        "generatedAt":"2026-12-04T14:00:05Z","slot":"THEME_BRIEF_SLOT_PRE_MARKET","nextUpdateAt":"2026-12-04T15:00:00Z",
        "pointsEn":["COIN: amicus brief filed","MSTR: no news"],"pointsZh":["COIN：加州加入法庭之友意见书"," "]}}
        """
        let brief = try #require(try JSONDecoder().decode(GetThemeBriefResponseDTO.self, from: Data(json.utf8)).brief?.toDomain())
        #expect(brief.slot == .preMarket)
        #expect(brief.nextUpdateAt == Date(timeIntervalSince1970: 1_796_396_400))
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "zh-Hans")).slot == .preMarket)
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "zh-Hans")).points == ["COIN：加州加入法庭之友意见书"])
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "en")).points == ["COIN: amicus brief filed", "MSTR: no news"])
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "en")).nextUpdateAt == brief.nextUpdateAt)

        let legacy = try #require(try JSONDecoder().decode(
            GetThemeBriefResponseDTO.self,
            from: Data(#"{"brief":{"slug":"crypto","driverZh":"x","slot":"THEME_BRIEF_SLOT_SOMETHING_NEW"}}"#.utf8)
        ).brief?.toDomain())
        #expect(legacy.slot == nil)
        #expect(legacy.nextUpdateAt == nil)
        #expect(legacy.toBriefSnapshot(locale: Locale(identifier: "zh-Hans")).points.isEmpty)
    }

    @Test
    func themeBriefRefreshWaitsForTheScheduleInsteadOfPolling() {
        let slotAt = Date(timeIntervalSince1970: 1_796_396_400)
        func brief(generatedAt: Date, next: Date?, session: String = "2026-12-04") -> CloudThemeBrief {
            CloudThemeBrief(
                slug: "crypto", sessionDateISO: session, driverEn: "", driverZh: "x", breadthEn: "", breadthZh: "",
                riskEn: "", riskZh: "", generatedAt: generatedAt, mode: .summary, changePercent: 1.0,
                slot: .intraday, nextUpdateAt: next
            )
        }
        let current = brief(generatedAt: slotAt.addingTimeInterval(-1790), next: slotAt)

        #expect(ThemeBriefRefreshPolicy.isPending(brief: nil, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: nil))
        #expect(!ThemeBriefRefreshPolicy.isPending(brief: current, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: nil))
        #expect(ThemeBriefRefreshPolicy.isPending(brief: current, quoteSessionDateISO: "2026-12-07", awaitedSlotAt: nil))
        #expect(ThemeBriefRefreshPolicy.isPending(brief: current, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: slotAt))
        let landed = brief(generatedAt: slotAt.addingTimeInterval(12), next: slotAt.addingTimeInterval(1800))
        #expect(!ThemeBriefRefreshPolicy.isPending(brief: landed, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: slotAt))

        let tenMinutesBefore = slotAt.addingTimeInterval(-600)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: current, now: tenMinutesBefore) == 600 + ThemeBriefRefreshPolicy.scheduleSlack)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: current, now: slotAt.addingTimeInterval(-3 * 86_400)) == ThemeBriefRefreshPolicy.maxIdle)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: current, now: slotAt.addingTimeInterval(300)) == ThemeBriefRefreshPolicy.pendingInterval)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: brief(generatedAt: slotAt, next: nil), now: slotAt) == ThemeBriefRefreshPolicy.unscheduledIdle)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: nil, now: slotAt) == 60)
    }

    @Test
    func themeBriefModeMatchesServerThresholds() {
        #expect(ThemeBriefMode.resolve(themeChangePercent: 0.4, memberChangePercents: [1, -0.5]) == .summary)
        #expect(ThemeBriefMode.resolve(themeChangePercent: -1.6, memberChangePercents: []) == .move)
        #expect(ThemeBriefMode.resolve(themeChangePercent: 0.2, memberChangePercents: [4.2]) == .move)
    }

    @Test
    func stockInsightDecodesItsSectionsMetricsAndState() throws {
        let json = """
        {"state":"STOCK_INSIGHT_STATE_READY","refreshing":true,"insight":{"symbol":"MU","sessionDateIso":"2026-12-04",
        "slot":"THEME_BRIEF_SLOT_INTRADAY","headlineEn":"MU trades above its MA20","headlineZh":"MU 位于 MA20 上方",
        "driversZh":"近 30 个交易日上涨 23.08%。","valuationEn":"Market cap $1.04T.","levelsZh":" ",
        "metrics":{"price":161,"ma20":150.35,"high20d":161,"low20d":140,"change30dPercent":23.08,"netInflow":-488228402.05},
        "sources":[{"headline":"Goldman upgrades Micron","source":"benzinga","url":"https://example.com/a"}],
        "generatedAt":"2026-12-04T16:00:05Z"}}
        """
        let fetch = try JSONDecoder().decode(GetStockInsightResponseDTO.self, from: Data(json.utf8)).toDomain()
        guard case let .ready(insight, refreshing) = fetch else {
            Issue.record("expected a ready insight, got \(fetch)")
            return
        }
        #expect(refreshing)
        #expect(insight.slot == .intraday)
        #expect(insight.metrics.ma20 == 150.35)
        #expect(insight.metrics.netInflow == -488_228_402.05)
        #expect(insight.metrics.ma50 == nil)
        #expect(insight.sources.count == 1)

        let zh = insight.snapshot(locale: Locale(identifier: "zh-Hans"))
        #expect(zh.headline == "MU 位于 MA20 上方")
        #expect(zh.drivers == "近 30 个交易日上涨 23.08%。")
        #expect(zh.valuation == "Market cap $1.04T.")
        #expect(zh.levels == nil)

        let en = insight.snapshot(locale: Locale(identifier: "en"))
        #expect(en.headline == "MU trades above its MA20")
        #expect(en.drivers == nil)
    }

    @Test
    func stockInsightLadderPutsThePriceBetweenItsNearestLevels() {
        let metrics = StockInsightMetrics(
            price: 344.84, ma20: 351.01, ma50: 344.31,
            high20d: 365.20, low20d: 338.03, high60d: 380.00, low60d: 338.03
        )
        let ladder = metrics.keyLevels()
        #expect(ladder.map(\.kind) == [.high20d, .ma20, .price, .ma50, .low60d])
        #expect(ladder[2].distancePercent == nil)
        let ma20Distance = try? #require(ladder[1].distancePercent)
        #expect(abs((ma20Distance ?? 0) - 1.789) < 0.01)
        #expect((ladder[3].distancePercent ?? 0) < 0)

        let atHigh = StockInsightMetrics(price: 100, ma20: 95, ma50: 90, high20d: 100, low20d: 92, high60d: 100, low60d: 80)
        #expect(atHigh.keyLevels().map(\.kind) == [.price, .high60d, .ma20])

        #expect(StockInsightMetrics(price: 100).keyLevels().isEmpty)
        #expect(StockInsightMetrics(ma20: 95).keyLevels().isEmpty)
    }

    @Test
    func tradingSupportSummaryNamesWhatIsMissing() {
        func items(unsupported: Set<String>) -> [AssetCapabilityItem] {
            [("tradable", "tradable"), ("options", "options"), ("overnight", "overnight"), ("borrow", "easy_to_borrow")].map { id, key in
                AssetCapabilityItem(id: id, titleKey: "asset_detail.capabilities.\(key)", isEnabled: !unsupported.contains(id))
            }
        }
        let zh = Locale(identifier: "zh-Hans")
        #expect(AssetCapabilityItem.summary(of: items(unsupported: []), locale: zh) == "全部支持")
        #expect(AssetCapabilityItem.summary(of: items(unsupported: ["overnight", "borrow"]), locale: zh) == "不支持夜盘、易借券")
        #expect(AssetCapabilityItem.summary(of: items(unsupported: ["options", "overnight", "borrow"]), locale: zh) == "支持 1 / 4 项")
        #expect(AssetCapabilityItem.summary(of: items(unsupported: ["overnight"]), locale: Locale(identifier: "en")) == "Not supported: Overnight")
    }

    @Test
    func marketPulseDecodesItsStructuredRead() throws {
        let json = """
        {"pulse":{"sessionDateIso":"2026-12-03","risingThemes":12,"totalThemes":19,
        "summaryEn":"Indicated lower as cybersecurity leads","summaryZh":"盘前指示走低，网络安全领涨",
        "headlineEn":"Indicated lower as cybersecurity leads","headlineZh":"盘前指示走低，网络安全领涨",
        "leadingSlug":"cybersecurity","laggingSlug":"crypto","generatedAt":"2026-12-04T07:20:05Z",
        "slot":"THEME_BRIEF_SLOT_PRE_MARKET",
        "points":[{"tag":"MARKET_PULSE_POINT_TAG_INDEX","textZh":"纳指 100 领跌","textEn":"Nasdaq 100 leads the decline"},
                  {"tag":"MARKET_PULSE_POINT_TAG_FLOW","textEn":"Cybersecurity takes the largest inflow"},
                  {"tag":"MARKET_PULSE_POINT_TAG_FUTURE","textZh":"未知标签"}],
        "indices":[{"symbol":"SPY","changePercent":-1.05,"vsMa20Percent":-0.39,"netInflow":-654551545.4},{"symbol":"IWM"}],
        "inflows":[{"slug":"cybersecurity","netInflow":617242417.9}],
        "outflows":[{"slug":"robotics","netInflow":-418740215.2}],
        "leaders":[{"slug":"cybersecurity","changePercent":13.77,"reasonZh":"抗量子加密呼吁带动网络安全股走强","flowSignal":"MARKET_PULSE_FLOW_SIGNAL_INFLOW"}],
        "laggards":[{"slug":"crypto","changePercent":-6.46,"flowSignal":"MARKET_PULSE_FLOW_SIGNAL_OUTFLOW"}],
        "divergences":[{"slug":"robotics","changePercent":1.2,"reasonZh":"机器人走强但资金流出","flowSignal":"MARKET_PULSE_FLOW_SIGNAL_DIVERGENCE"}],
        "marketReadEn":"Nasdaq leads while small caps trail.",
        "marketReadZh":"纳指领涨，小盘股落后。",
        "news":[{"source":{"headline":"Apple joins call","url":"https://example.com/a"},"whyZh":"强化领涨逻辑"},{"whyZh":"没有来源"}],
        "watchEn":["Friday payrolls",""],"watchZh":["周五非农数据"," "]}}
        """
        let pulse = try #require(try JSONDecoder().decode(GetMarketPulseResponseDTO.self, from: Data(json.utf8)).pulse?.toDomain())
        let zh = Locale(identifier: "zh-Hans")
        #expect(pulse.hasDetail)
        #expect(pulse.slot == .preMarket)
        #expect(pulse.indices?.count == 2)
        #expect(pulse.indices?[0].vsMA20Percent == -0.39)
        #expect(pulse.indices?[1].changePercent == nil)
        #expect(pulse.inflows?.first?.slug == "cybersecurity")
        #expect(pulse.leaders?.first?.reason(locale: zh) == "抗量子加密呼吁带动网络安全股走强")
        #expect(pulse.leaders?.first?.flowSignal == .inflow)
        #expect(pulse.laggards?.first?.reason(locale: zh) == nil)
        #expect(pulse.laggards?.first?.flowSignal == .outflow)
        #expect(pulse.divergences?.first?.slug == "robotics")
        #expect(pulse.divergences?.first?.flowSignal == .divergence)
        #expect(pulse.localizedMarketRead(locale: zh) == "纳指领涨，小盘股落后。")
        #expect(pulse.localizedMarketRead(locale: Locale(identifier: "en")) == "Nasdaq leads while small caps trail.")
        #expect(pulse.news?.count == 1)
        #expect(pulse.localizedWatch(locale: zh) == ["周五非农数据"])
        #expect(pulse.localizedWatch(locale: Locale(identifier: "en")) == ["Friday payrolls"])

        let v5ThemesOnly = try #require(try JSONDecoder().decode(
            GetMarketPulseResponseDTO.self,
            from: Data(#"{"pulse":{"summaryZh":"主题分化","leaders":[{"slug":"cybersecurity","changePercent":2.1}]}}"#.utf8)
        ).pulse?.toDomain())
        #expect(v5ThemesOnly.hasDetail)

        let legacy = try #require(try JSONDecoder().decode(
            GetMarketPulseResponseDTO.self,
            from: Data(#"{"pulse":{"summaryZh":"旧脉搏","leadingSlug":"a","laggingSlug":"b"}}"#.utf8)
        ).pulse?.toDomain())
        #expect(!legacy.hasDetail)
    }

    @Test
    func stockInsightStatesWithoutAnInsightDecode() throws {
        func decode(_ json: String) throws -> StockInsightFetch {
            try JSONDecoder().decode(GetStockInsightResponseDTO.self, from: Data(json.utf8)).toDomain()
        }
        #expect(try decode(#"{"state":"STOCK_INSIGHT_STATE_PENDING"}"#) == .pending)
        #expect(try decode(#"{"state":"STOCK_INSIGHT_STATE_UNAVAILABLE"}"#) == .unavailable)
        #expect(try decode("{}") == .unavailable)
        #expect(try decode(#"{"state":"STOCK_INSIGHT_STATE_READY","insight":{"symbol":"MU"}}"#) == .unavailable)
    }

    @Test
    func stockInsightPollsOnlyWhileOneIsBeingWritten() throws {
        let insight = try #require(CloudStockInsightDTO(
            symbol: "MU", sessionDateIso: nil, slot: nil, headlineEn: "MU", headlineZh: nil,
            driversEn: nil, driversZh: nil, valuationEn: nil, valuationZh: nil, levelsEn: nil, levelsZh: nil,
            metrics: nil, sources: nil, generatedAt: nil
        ).toDomain())
        #expect(StockInsightRefreshPolicy.shouldPoll(after: .pending, attempts: 0))
        #expect(StockInsightRefreshPolicy.shouldPoll(after: .ready(insight, refreshing: true), attempts: 3))
        #expect(!StockInsightRefreshPolicy.shouldPoll(after: .ready(insight, refreshing: false), attempts: 0))
        #expect(!StockInsightRefreshPolicy.shouldPoll(after: .unavailable, attempts: 0))
        #expect(!StockInsightRefreshPolicy.shouldPoll(after: .pending, attempts: StockInsightRefreshPolicy.pollLimit))
    }

    @Test
    func stockInsightRejectsWhitespaceHeadlinesAndSurvivesNonFiniteMetrics() throws {
        let whitespaceHeadlineJSON = """
        {"state":"STOCK_INSIGHT_STATE_READY","insight":{"symbol":"MU","headlineEn":"   ","headlineZh":"\\n"}}
        """
        let whitespaceFetch = try JSONDecoder()
            .decode(GetStockInsightResponseDTO.self, from: Data(whitespaceHeadlineJSON.utf8))
            .toDomain(fallbackSymbol: "MU")
        #expect(whitespaceFetch == .unavailable)

        let nonFiniteMetricsJSON = """
        {"state":"STOCK_INSIGHT_STATE_READY","insight":{"headlineEn":"NVDA leads semis","metrics":{"price":"142.5","peTtm":"NaN","upDownVolumeRatio":"Infinity","volumeRatio":"-Infinity","changePercent":-0.0,"marketCap":1040000000000}}}
        """
        let fetch = try JSONDecoder()
            .decode(GetStockInsightResponseDTO.self, from: Data(nonFiniteMetricsJSON.utf8))
            .toDomain(fallbackSymbol: " nvda ")
        guard case let .ready(insight, _) = fetch else {
            Issue.record("expected ready insight with resilient metric decoding, got \(fetch)")
            return
        }
        #expect(insight.symbol == "NVDA")
        #expect(insight.metrics.price == 142.5)
        #expect(insight.metrics.peTtm == nil)
        #expect(insight.metrics.upDownVolumeRatio == nil)
        #expect(insight.metrics.volumeRatio == nil)
        #expect(insight.metrics.changePercent == 0)
        #expect(insight.metrics.marketCap == 1_040_000_000_000)
    }

    @Test
    func stockInsightFormatterHandlesNegativeZeroAndTrillionMarketCap() {
        #expect(AppFormatter.signedPercent(-0.0) == "+0.00%")
        #expect(AppFormatter.signedMoney(-0.0) == "+$0.00")
        #expect(AppFormatter.compactMoney(1_040_000_000_000.0, fractionLength: 2) == "$1.04T")
    }

    @Test @MainActor
    func appModelNormalizesStockInsightLookupAndResetsState() async {
        let insight = CloudStockInsight(
            symbol: "NVDA",
            sessionDateISO: "2026-12-04",
            slot: .intraday,
            headlineEn: "NVDA holds gains",
            headlineZh: "NVDA 维持涨幅",
            driversEn: "",
            driversZh: "",
            valuationEn: "",
            valuationZh: "",
            levelsEn: "",
            levelsZh: "",
            metrics: StockInsightMetrics(),
            sources: [],
            generatedAt: nil
        )
        let services = AppServices.testing(
            vicuMarketIntelligence: StubMarketIntelligenceService(
                stockInsightResult: .ready(insight, refreshing: true)
            )
        )
        let app = AppModel(services: services)
        let now = Date()
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "user-1",
            displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )

        let fetch = await app.fetchStockInsight(symbol: " nvda ")
        #expect(fetch == .ready(insight, refreshing: true))
        #expect(app.stockInsight(for: "nvda") == insight)
        #expect(app.stockInsight(for: " NVDA ") == insight)
        #expect(app.isStockInsightRefreshing(for: "nvda"))

        app.resetInvestmentThemesState()
        #expect(app.stockInsightsBySymbol.isEmpty)
        #expect(app.stockInsight(for: "NVDA") == nil)
        #expect(!app.isStockInsightRefreshing(for: "NVDA"))
    }

    @Test @MainActor
    func appModelMarketTemperatureRespectsReuseIntervalAndCancelsOnReset() async {
        let sample = CloudMarketTemperature(
            sessionDateISO: "2026-12-04",
            score: 68,
            level: .warm,
            previousScore: 61,
            components: [],
            readingEn: "Risk appetite is warm.",
            readingZh: "风险偏好偏热。",
            slot: .intraday,
            generatedAt: nil,
            history: []
        )
        let spy = TemperatureServiceSpy(result: sample)
        let services = AppServices.testing(
            vicuMarketIntelligence: spy
        )
        let app = AppModel(services: services)
        let now = Date()
        app.vicuSession = VicuSession(
            accessToken: "at",
            accessExpiresAt: now.addingTimeInterval(600),
            refreshToken: "rt",
            refreshExpiresAt: now.addingTimeInterval(3600),
            userID: "user-1",
            displayName: "Trader",
            accountType: .registered,
            hasPasskey: true,
            identities: []
        )

        await spy.setGateEnabled(true)
        let first = Task { @MainActor in
            await app.fetchCloudMarketTemperature()
        }
        await spy.waitForRequestStart()
        let second = Task { @MainActor in
            await app.fetchCloudMarketTemperature()
        }
        await Task.yield()
        await spy.releaseGate()
        await second.value
        #expect(app.cloudMarketTemperature == sample)
        #expect(app.cloudMarketTemperatureUpdatedAt != nil)
        await first.value
        await spy.setGateEnabled(false)
        await app.fetchCloudMarketTemperature()
        #expect(await spy.fetchCount() == 1)

        await app.fetchCloudMarketTemperature(forceRefresh: true)
        #expect(await spy.fetchCount() == 2)

        #expect(AppModel.nextMarketIntelPollDelay(since: nil, now: now) == AppModel.marketPulseReuseInterval)
        #expect(AppModel.nextMarketIntelPollDelay(since: now.addingTimeInterval(-90), now: now) == 30)
        #expect(AppModel.nextMarketIntelPollDelay(since: now.addingTimeInterval(-150), now: now) == 1)

        await spy.setGateEnabled(true)
        let task = Task { @MainActor in
            await app.fetchCloudMarketTemperature(forceRefresh: true)
        }
        await spy.waitForRequestStart()
        app.resetInvestmentThemesState()
        #expect(app.cloudMarketTemperature == nil)
        await spy.releaseGate()
        await task.value
        #expect(app.cloudMarketTemperature == nil)
    }

    @Test @MainActor
    func appModelKeepsTheNewestThemeQuotesAcrossPollsAndFrames() async throws {
        let polled = ThemeQuoteSummary.testValue(changePercent: 1, sessionDateISO: "2026-12-04")
        let pushed = ThemeQuoteSummary.testValue(changePercent: 3, sessionDateISO: "2026-12-04")
        let themeService = ThemeServiceStub(
            list: InvestmentThemeList(
                themes: [
                    InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: polled),
                    InvestmentTheme(id: "2", slug: "robotics", name: "Robotics", quote: polled),
                ],
                quotesVersion: 5
            )
        )
        let services = AppServices.testing(
            vicuTheme: themeService
        )
        let app = AppModel(services: services)
        app.activateTestAccount(environment: .paper)
        #expect(app.activeAccountContext != nil)

        try await app.fetchInvestmentThemes(forceRefresh: true)
        #expect(app.themeQuote(for: "quantum") == polled)

        app.applyThemeQuotesFrame(ThemeQuotesFrame(
            version: 10,
            full: false,
            themes: [.init(slug: "quantum", quote: pushed)]
        ))
        #expect(app.themeQuote(for: "quantum") == pushed)
        #expect(app.themeQuote(for: "robotics") == polled)

        app.applyThemeQuotesFrame(ThemeQuotesFrame(
            version: 7,
            full: false,
            themes: [.init(slug: "quantum", quote: polled)]
        ))
        try await app.fetchInvestmentThemes(forceRefresh: true)
        #expect(app.themeQuote(for: "quantum") == pushed)
        #expect(app.investmentThemes.map(\.slug) == ["quantum", "robotics"])

        #expect(app.themeQuotes["robotics"]?.version == 5)

        app.applyThemeQuotesFrame(ThemeQuotesFrame(
            version: 11,
            full: false,
            themes: [.init(slug: "robotics", quote: nil)]
        ))
        #expect(app.themeQuote(for: "robotics") == nil)
        #expect(app.investmentThemes.first { $0.slug == "robotics" }?.quote == nil)
        #expect(app.themeCatalog.allSatisfy { $0.quote == nil })

        app.resetInvestmentThemesState()
        #expect(app.themeQuotes.isEmpty)
        #expect(app.investmentThemes.isEmpty)
    }

    @Test @MainActor
    func appModelAppliesThemeDetailFramesToOneSharedState() async throws {
        let member = { (symbol: String, price: Double) in
            ThemeMember(
                symbol: symbol,
                name: symbol,
                exchange: "NASDAQ",
                fractionable: true,
                note: "",
                checkedAt: nil,
                quote: ThemeMemberQuote(
                    price: price,
                    previousClose: 100,
                    changePercent: price - 100,
                    sessionDateISO: "2026-12-04",
                    priceAsOf: nil
                )
            )
        }
        let fetchedSummary = ThemeQuoteSummary.testValue(changePercent: 1, sessionDateISO: "2026-12-04")
        let detail = InvestmentThemeDetail(
            theme: InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: fetchedSummary),
            members: [member("IONQ", 101), member("RGTI", 101)],
            quotesVersion: 20
        )
        let themeService = ThemeServiceStub(
            list: InvestmentThemeList(
                themes: [InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: fetchedSummary)],
                quotesVersion: 20
            ),
            detail: detail
        )
        let services = AppServices.testing(
            vicuTheme: themeService
        )
        let app = AppModel(services: services)
        app.activateTestAccount(environment: .paper)

        try await app.fetchInvestmentThemes(forceRefresh: true)
        try await app.fetchInvestmentThemeDetail(slug: "quantum", forceRefresh: true)
        #expect(app.themeDetail(for: "quantum")?.members.map(\.symbol) == ["IONQ", "RGTI"])

        let pushedSummary = ThemeQuoteSummary.testValue(changePercent: 2, sessionDateISO: "2026-12-04")
        let movedQuote = ThemeMemberQuote(
            price: 103,
            previousClose: 100,
            changePercent: 3,
            sessionDateISO: "2026-12-04",
            priceAsOf: nil
        )
        app.applyThemeDetailFrame(ThemeDetailFrame(
            version: 25,
            full: false,
            slug: "quantum",
            removed: false,
            quote: pushedSummary,
            members: [.init(symbol: "IONQ", quote: movedQuote)]
        ))
        let shown = try #require(app.themeDetail(for: "quantum"))
        #expect(shown.members.first?.quote == movedQuote)
        #expect(shown.members.last?.quote?.price == 101)
        #expect(shown.theme.quote == pushedSummary)
        #expect(app.investmentThemes.first?.quote == pushedSummary)
        #expect(shown.quotesVersion == 25)

        app.applyThemeDetailFrame(ThemeDetailFrame(
            version: 22,
            full: false,
            slug: "quantum",
            removed: false,
            quote: fetchedSummary,
            members: [.init(symbol: "IONQ", quote: nil)]
        ))
        try await app.fetchInvestmentThemeDetail(slug: "quantum", forceRefresh: true)
        #expect(app.themeDetail(for: "quantum") == shown)

        app.applyThemeDetailFrame(ThemeDetailFrame(
            version: 30,
            full: true,
            slug: "quantum",
            removed: true,
            quote: nil,
            members: []
        ))
        #expect(app.themeDetail(for: "quantum") == nil)
        #expect(app.themeQuote(for: "quantum") == nil)
    }

    @Test @MainActor
    func appModelAdoptsFetchedMembersWhenQuoteFramesAreNewer() async throws {
        let summary = ThemeQuoteSummary.testValue(changePercent: 1, sessionDateISO: "2026-12-04")
        let theme = InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: summary)
        let themeService = MutableThemeServiceStub(
            list: InvestmentThemeList(themes: [theme], quotesVersion: 20),
            detail: InvestmentThemeDetail(
                theme: theme,
                members: [Self.member("IONQ", 101), Self.member("RGTI", 101)],
                quotesVersion: 20
            )
        )
        let app = AppModel(services: AppServices.testing(vicuTheme: themeService))
        app.activateTestAccount(environment: .paper)

        try await app.fetchInvestmentThemes(forceRefresh: true)
        try await app.fetchInvestmentThemeDetail(slug: "quantum", forceRefresh: true)

        let pushed = Self.quote(103)
        app.applyThemeDetailFrame(ThemeDetailFrame(
            version: 25,
            full: false,
            slug: "quantum",
            removed: false,
            quote: summary,
            members: [.init(symbol: "IONQ", quote: pushed)]
        ))

        themeService.detail = InvestmentThemeDetail(
            theme: theme,
            members: [Self.member("IONQ", 101), Self.member("RGTI", 101), Self.member("QBTS", 102)],
            quotesVersion: 22
        )
        try await app.fetchInvestmentThemeDetail(slug: "quantum", forceRefresh: true)

        let shown = try #require(app.themeDetail(for: "quantum"))
        #expect(shown.members.map(\.symbol) == ["IONQ", "RGTI", "QBTS"])
        #expect(shown.members[0].quote == pushed)
        #expect(shown.members[2].quote?.price == 102)
        #expect(shown.quotesVersion == 25)
    }

    @Test @MainActor
    func appModelRefetchesMembersAfterFullFrameUntilTheyMatch() async throws {
        let summary = ThemeQuoteSummary.testValue(changePercent: 1, sessionDateISO: "2026-12-04")
        let theme = InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: summary)
        let themeService = MutableThemeServiceStub(
            list: InvestmentThemeList(themes: [theme], quotesVersion: 20),
            detail: InvestmentThemeDetail(
                theme: theme,
                members: [Self.member("IONQ", 101), Self.member("RGTI", 101)],
                quotesVersion: 20
            )
        )
        let app = AppModel(services: AppServices.testing(vicuTheme: themeService))
        app.activateTestAccount(environment: .paper)

        try await app.fetchInvestmentThemes(forceRefresh: true)
        try await app.fetchInvestmentThemeDetail(slug: "quantum", forceRefresh: true)

        app.applyThemeDetailFrame(ThemeDetailFrame(
            version: 30,
            full: true,
            slug: "quantum",
            removed: false,
            quote: summary,
            members: [
                .init(symbol: "IONQ", quote: Self.quote(104)),
                .init(symbol: "RGTI", quote: Self.quote(104)),
                .init(symbol: "QBTS", quote: Self.quote(104)),
            ]
        ))
        themeService.detail = InvestmentThemeDetail(
            theme: theme,
            members: [Self.member("IONQ", 101), Self.member("RGTI", 101), Self.member("QBTS", 102)],
            quotesVersion: 28
        )

        let deadline = ContinuousClock.now + .seconds(3)
        while app.themeDetail(for: "quantum")?.members.count != 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let shown = try #require(app.themeDetail(for: "quantum"))
        #expect(shown.members.map(\.symbol) == ["IONQ", "RGTI", "QBTS"])
        #expect(shown.members[0].quote?.price == 104)
        #expect(shown.quotesVersion == 30)
    }

    private static func quote(_ price: Double) -> ThemeMemberQuote {
        ThemeMemberQuote(
            price: price,
            previousClose: 100,
            changePercent: price - 100,
            sessionDateISO: "2026-12-04",
            priceAsOf: nil
        )
    }

    private static func member(_ symbol: String, _ price: Double) -> ThemeMember {
        ThemeMember(
            symbol: symbol,
            name: symbol,
            exchange: "NASDAQ",
            fractionable: true,
            note: "",
            checkedAt: nil,
            quote: quote(price)
        )
    }

    @Test
    func decodesThemeDetailTopicFrame() throws {
        let json = """
        {
          "version": 1764687600999,
          "full": false,
          "slug": "Quantum",
          "quote": {
            "change_percent": 1.5,
            "advancers": 1,
            "decliners": 0,
            "unchanged": 0,
            "quoted_count": 1,
            "member_count": 2,
            "session_date_iso": "2026-12-04"
          },
          "members": [
            {
              "symbol": "ionq",
              "quote": {
                "price": 103,
                "previous_close": 100,
                "change_percent": 3,
                "session_date_iso": "2026-12-04",
                "price_as_of": 1764864000
              }
            },
            { "symbol": "RGTI" }
          ]
        }
        """

        let frame = try ThemeDetailFrameDTO.decode(Data(json.utf8))
        #expect(frame.version == 1_764_687_600_999)
        #expect(frame.slug == "quantum")
        #expect(!frame.removed)
        #expect(frame.quote?.changePercent == 1.5)
        #expect(frame.members.map(\.symbol) == ["IONQ", "RGTI"])
        #expect(frame.members.first?.quote?.previousClose == 100)
        #expect(frame.members.first?.quote?.priceAsOf == Date(timeIntervalSince1970: 1_764_864_000))
        #expect(frame.members.last?.quote == nil)
        #expect(ThemeDetailFrame.topicName(slug: "quantum") == "theme:quantum")

        let removed = try ThemeDetailFrameDTO.decode(Data(#"{"version":2,"full":true,"slug":"quantum","removed":true}"#.utf8))
        #expect(removed.removed)
        #expect(removed.members.isEmpty)
    }

    @Test
    func decodesThemesTopicFrameWithNullThemes() throws {
        let json = #"{"version":42,"full":true,"themes":null}"#
        let frame = try ThemeQuotesFrameDTO.decode(Data(json.utf8))
        #expect(frame.version == 42)
        #expect(frame.full)
        #expect(frame.themes.isEmpty)
    }

    @Test @MainActor
    func appModelDoesNotRollBackClearedQuoteOnOlderDetailResponse() async throws {
        let oldQuote = ThemeQuoteSummary.testValue(changePercent: 1.5, sessionDateISO: "2026-12-04")
        let staleDetail = InvestmentThemeDetail(
            theme: InvestmentTheme(id: "2", slug: "robotics", name: "Robotics", quote: oldQuote),
            members: [],
            quotesVersion: 10
        )
        let themeService = ThemeServiceStub(
            list: InvestmentThemeList(
                themes: [InvestmentTheme(id: "2", slug: "robotics", name: "Robotics", quote: oldQuote)],
                quotesVersion: 10
            ),
            detail: staleDetail
        )
        let services = AppServices.testing(
            vicuTheme: themeService
        )
        let app = AppModel(services: services)
        app.activateTestAccount(environment: .paper)

        try await app.fetchInvestmentThemes(forceRefresh: true)
        app.applyThemeQuotesFrame(ThemeQuotesFrame(
            version: 11,
            full: false,
            themes: [.init(slug: "robotics", quote: nil)]
        ))
        #expect(app.resolvedThemeQuote(for: "robotics", fallback: oldQuote) == nil)

        let fetched = try await app.fetchInvestmentThemeDetail(slug: "robotics", forceRefresh: true)
        #expect(fetched.theme.quote == nil)
        #expect(app.themeDetail(for: "robotics")?.theme.quote == nil)
        #expect(app.resolvedThemeQuote(for: "robotics", fallback: oldQuote) == nil)
    }

    @Test @MainActor
    func appModelFollowThemeQuotesLifecycleAndRetryOnCatalogFetchFailure() async throws {
        let stream = StubVicuMarketStreamClient()
        let themeService = FailingThenSucceedingThemeService(
            list: InvestmentThemeList(
                themes: [InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: nil)],
                quotesVersion: 2
            )
        )
        let services = AppServices.testing(
            vicuTheme: themeService,
            vicuMarketStream: stream
        )
        let app = AppModel(services: services)
        app.activateTestAccount(environment: .paper)
        try await app.fetchInvestmentThemes(forceRefresh: true)

        let follower1 = Task { await app.followThemeQuotes() }
        let follower2 = Task { await app.followThemeQuotes() }
        await Task.yield()
        #expect(stream.activeTopicSubscribers == 1)

        let fullFrame = Data(#"{"version":5,"full":true,"themes":[{"id":"2","slug":"robotics"}]}"#.utf8)
        stream.subject.onNext(.frame(fullFrame))
        await Task.yield()
        try await Task.sleep(for: .milliseconds(30))
        #expect(app.isThemeQuotesLive)

        #expect(themeService.listCallCount == 2)
        stream.subject.onNext(.frame(fullFrame))
        await Task.yield()
        try await Task.sleep(for: .milliseconds(30))
        #expect(themeService.listCallCount == 3)

        stream.subject.onNext(.connection(.disconnected))
        await Task.yield()
        #expect(!app.isThemeQuotesLive)

        follower1.cancel()
        await follower1.value
        #expect(stream.activeTopicSubscribers == 1)

        follower2.cancel()
        await follower2.value
        #expect(stream.activeTopicSubscribers == 0)
        #expect(!app.isThemeQuotesLive)
    }

    @Test
    func vicuMarketStreamClientClearsReceiveLoopOnUnauthenticatedAndBroadcastsDisconnectedOnReset() async throws {
        let keyStore = InMemoryDeviceKeyStore()
        try keyStore.generatePendingKey().commit()
        let signer = VicuRequestSigner(keyStore: keyStore, clock: VicuSigningClock(nowProvider: Date.init))
        let transport = NoopAPITransport()
        let sessionStore = InMemoryVicuSessionStore(initialSession: nil)
        let coordinator = VicuSessionCoordinator(
            sessionStore: sessionStore,
            signer: signer,
            transport: transport,
            baseURL: URL(string: "https://api.vicu.trading")!
        )
        let connect = VicuConnectTransport(
            baseURL: URL(string: "https://api.vicu.trading")!,
            transport: transport,
            signer: signer,
            sessionCoordinator: coordinator
        )
        let client = VicuMarketStreamClient(connect: connect)

        var statuses: [AssetRealtimeConnectionStatus] = []
        let bag = DisposeBag()
        client.topic("themes")
            .subscribe(onNext: { event in
                if case .connection(let status) = event {
                    statuses.append(status)
                }
            })
            .disposed(by: bag)

        for _ in 0..<60 where !statuses.contains(where: { if case .reconnecting = $0 { true } else { false } }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(statuses.contains(where: { if case .reconnecting = $0 { return true }; return false }))

        client.reset()
        #expect(statuses.contains(.disconnected))

        let beforeCount = statuses.count
        client.topic("themes")
            .subscribe(onNext: { event in
                if case .connection(let status) = event {
                    statuses.append(status)
                }
            })
            .disposed(by: bag)
        for _ in 0..<60 where statuses.count <= beforeCount + 1 {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(statuses.count > beforeCount + 1)
    }

    @Test @MainActor
    func appModelPreservesHeatAcrossDiskHydrationCatalogSyncAndDetailFrameRaces() async throws {
        let rank2Heat = ThemeHeat(score: 84, rank: 2, sessionDateISO: "2026-12-03", change5DPercent: 4.0, change20DPercent: 9.0)
        let rank1Heat = ThemeHeat(score: 92, rank: 1, sessionDateISO: "2026-12-04", change5DPercent: 8.0, change20DPercent: 14.0)
        let rank4Heat = ThemeHeat(score: 71, rank: 4, sessionDateISO: "2026-12-05", change5DPercent: 2.0, change20DPercent: 5.0)
        let quote = ThemeQuoteSummary.testValue(changePercent: 1.5, sessionDateISO: "2026-12-04")
        let oldMember = ThemeMember(
            symbol: "IONQ",
            name: "IonQ",
            exchange: "NYSE",
            fractionable: true,
            note: "",
            checkedAt: nil,
            quote: ThemeMemberQuote(price: 101, previousClose: 100, changePercent: 1, sessionDateISO: "2026-12-04", priceAsOf: nil)
        )

        let themeService = MutableThemeServiceStub(
            list: InvestmentThemeList(
                themes: [InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: quote, heat: rank2Heat)],
                quotesVersion: 120
            ),
            detail: InvestmentThemeDetail(
                theme: InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: quote, heat: rank1Heat),
                members: [oldMember],
                quotesVersion: 150
            )
        )
        let pageCache = MemoryPageCacheStore()
        let services = AppServices.testing(
            vicuTheme: themeService,
            pageCache: pageCache
        )
        let app = AppModel(services: services)
        app.activateTestAccount(environment: .paper)
        let context = try #require(app.activeAccountContext)

        let legacyDetail = InvestmentThemeDetail(
            theme: InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: quote, heat: nil),
            members: [oldMember],
            quotesVersion: 100
        )
        pageCache.setValue(
            legacyDetail,
            for: AppPageCacheKeys.marketThemeDetail(slug: "quantum", context: context.market),
            policy: .marketThemeDetail
        )

        try await app.fetchInvestmentThemes(forceRefresh: true)
        let hydrated = await app.hydrateCachedThemeDetailFromDisk(slug: "quantum")
        #expect(hydrated?.theme.heat == rank2Heat)
        #expect(app.themeDetail(for: "quantum")?.theme.heat == rank2Heat)

        let pushedQuote = ThemeMemberQuote(
            price: 105,
            previousClose: 100,
            changePercent: 5,
            sessionDateISO: "2026-12-04",
            priceAsOf: nil
        )
        app.applyThemeDetailFrame(ThemeDetailFrame(
            version: 200,
            full: false,
            slug: "quantum",
            removed: false,
            quote: quote,
            members: [.init(symbol: "IONQ", quote: pushedQuote)]
        ))

        let refreshedDetail = try await app.fetchInvestmentThemeDetail(slug: "quantum", forceRefresh: true)
        #expect(refreshedDetail.theme.heat == rank1Heat)
        #expect(app.themeDetail(for: "quantum")?.theme.heat == rank1Heat)
        #expect(app.themeDetail(for: "quantum")?.members.first?.quote?.price == 105)
        #expect(app.investmentThemes.first(where: { $0.slug == "quantum" })?.heat == rank1Heat)

        themeService.list = InvestmentThemeList(
            themes: [InvestmentTheme(id: "1", slug: "quantum", name: "Quantum", quote: quote, heat: rank4Heat)],
            quotesVersion: 250
        )
        try await app.fetchInvestmentThemes(forceRefresh: true)
        #expect(app.themeDetail(for: "quantum")?.theme.heat == rank4Heat)

        let now = Date()
        #expect(app.shouldRefreshLiveThemeCatalog(now: now) == false)
        #expect(app.shouldRefreshLiveThemeCatalog(now: now.addingTimeInterval(AppModel.liveThemeCatalogRefreshInterval + 1)) == true)
    }

    @Test
    func heatLocalizationFormatsRankAndSessionDate() {
        let en = Locale(identifier: "en")
        let zh = Locale(identifier: "zh-Hans")
        #expect(L10n.format("markets.themes.heat.rank_format", locale: en, 2) == "#2")
        #expect(L10n.format("markets.themes.heat.rank_format", locale: zh, 2) == "第 2 名")
        #expect(L10n.format("markets.themes.heat.as_of_close_format", locale: en, "2026-12-07") == "As of 2026-12-07 close")
        #expect(L10n.format("markets.themes.heat.as_of_close_format", locale: zh, "2026-12-07") == "截至 2026-12-07 收盘")
    }

    @Test
    func themeHeatAndHistoryDTODecodeExtendedFields() throws {
        let heatJSON = """
        {
          "score": 84.5,
          "rank": 2,
          "sessionDateIso": "2026-12-07",
          "change5dPercent": 4.2,
          "change20dPercent": 11.3,
          "excess5dPercent": 2.9,
          "excess20dPercent": 6.4,
          "breadthRatio": 0.75,
          "relativeVolume": 1.35
        }
        """
        let heatDTO = try JSONDecoder().decode(ThemeHeatDTO.self, from: Data(heatJSON.utf8))
        let heat = try #require(heatDTO.toDomain())
        #expect(heat.excess5DPercent == 2.9)
        #expect(heat.excess20DPercent == 6.4)
        #expect(heat.breadthRatio == 0.75)
        #expect(heat.relativeVolume == 1.35)

        let historyJSON = """
        {
          "slug": "optical-modules",
          "benchmarkSymbol": "SPY",
          "points": [
            {
              "sessionDateIso": "2026-12-01",
              "change1dPercent": 1.5,
              "cumulativeReturnPercent": 0.0,
              "benchmarkCumulativeReturnPercent": 0.0,
              "score": 60.0,
              "rank": 4,
              "breadthRatio": 0.5,
              "relativeVolume": 1.1
            },
            {
              "sessionDateIso": "2026-12-02",
              "change1dPercent": 2.0,
              "cumulativeReturnPercent": 2.0,
              "benchmarkCumulativeReturnPercent": 0.5,
              "score": 72.0,
              "rank": 2,
              "breadthRatio": 0.75,
              "relativeVolume": 1.3
            }
          ]
        }
        """
        let historyDTO = try JSONDecoder().decode(GetThemeHistoryResponseDTO.self, from: Data(historyJSON.utf8))
        let history = historyDTO.toDomain(fallbackSlug: "fallback")
        #expect(history.slug == "optical-modules")
        #expect(history.benchmarkSymbol == "SPY")
        #expect(history.points.count == 2)
        #expect(history.points[1].cumulativeReturnPercent == 2.0)
        #expect(history.points[1].benchmarkCumulativeReturnPercent == 0.5)
    }

    @Test
    func themeHeatTreatsOmittedZeroesAsZeroOnlyWhenExtendedFieldsExist() throws {
        let extended = try JSONDecoder().decode(ThemeHeatDTO.self, from: Data(#"{"score":50,"rank":3,"relativeVolume":1.1}"#.utf8))
        let extendedHeat = try #require(extended.toDomain())
        #expect(extendedHeat.excess5DPercent == 0)
        #expect(extendedHeat.breadthRatio == 0)

        let legacy = try JSONDecoder().decode(ThemeHeatDTO.self, from: Data(#"{"score":50,"rank":3}"#.utf8))
        let legacyHeat = try #require(legacy.toDomain())
        #expect(legacyHeat.excess5DPercent == nil)
        #expect(legacyHeat.breadthRatio == nil)
    }

    @Test
    func historyRangesAndRankTicksFollowAvailableData() {
        #expect(ThemeHistoryRange.available(pointCount: 6) == [.oneWeek])
        #expect(ThemeHistoryRange.available(pointCount: 7) == [.oneWeek, .oneMonth])
        #expect(ThemeHistoryRange.available(pointCount: 21) == [.oneWeek, .oneMonth])
        #expect(ThemeHistoryRange.available(pointCount: 22) == ThemeHistoryRange.allCases)
        #expect(ThemeRankAxis.ticks(ranks: [4, 2, 9]) == [-2, -5, -9])
        #expect(ThemeRankAxis.ticks(ranks: [1, 1]) == [-1])
        #expect(ThemeRankAxis.ticks(ranks: []).isEmpty)
    }

    @Test
    func marketPulseNetInflowPrefersFullThemeFlowsAndFallsBack() {
        let pulse = CloudMarketPulse(
            sessionDateISO: "2026-12-07",
            risingThemes: 5,
            totalThemes: 8,
            summaryEn: "",
            summaryZh: "",
            leadingSlug: "ai",
            laggingSlug: "crypto",
            suggestedPromptsEn: [],
            suggestedPromptsZh: [],
            generatedAt: nil,
            inflows: [MarketPulseThemeFlow(slug: "inflow-only", netInflow: 100)],
            outflows: [MarketPulseThemeFlow(slug: "outflow-only", netInflow: -50)],
            themeFlows: [MarketPulseThemeFlow(slug: "mid-pack", netInflow: 25)]
        )
        #expect(pulse.netInflow(forSlug: "MID-PACK") == 25)
        #expect(pulse.netInflow(forSlug: "inflow-only") == 100)
        #expect(pulse.netInflow(forSlug: "outflow-only") == -50)
        #expect(pulse.netInflow(forSlug: "unknown") == nil)
    }

    @Test
    func deepLinksParseThemeSchemeAndUniversalLinks() {
        #expect(VicuDeepLink.destination(for: URL(string: "vicu://themes/optical-modules")!) == .theme(slug: "optical-modules"))
        #expect(VicuDeepLink.destination(for: URL(string: "vicu://theme/ai-infra")!) == .theme(slug: "ai-infra"))
        #expect(VicuDeepLink.destination(for: URL(string: "https://vicu.trading/themes/optical-modules")!) == .theme(slug: "optical-modules"))
        #expect(VicuDeepLink.destination(for: URL(string: "https://vicu.trading/zh/themes/semiconductors")!) == .theme(slug: "semiconductors"))
        #expect(VicuDeepLink.destination(for: URL(string: "https://vicu.trading/themes/BAD_SLUG!")!) == nil)
        #expect(VicuDeepLink.webThemeURL(slug: "ai-infra", locale: Locale(identifier: "zh-Hans"))?.absoluteString == "https://vicu.trading/zh/themes/ai-infra")
        #expect(VicuDeepLink.webThemeURL(slug: "ai-infra", locale: Locale(identifier: "en"))?.absoluteString == "https://vicu.trading/themes/ai-infra")
    }

    @Test
    @MainActor
    func appModelReverseMatchesThemesAndPersistsFollowToggle() {
        let suiteName = "vicu.themes.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let services = AppServices.testing(
            vicuTheme: ThemeServiceStub(list: InvestmentThemeList(themes: [], quotesVersion: 0)),
            pageCache: MemoryPageCacheStore()
        )
        let app = AppModel(services: services)
        app.themeCatalog = [
            InvestmentTheme(id: "1", slug: "ai", name: "AI", previewSymbols: ["NVDA", "AMD"]),
            InvestmentTheme(id: "2", slug: "mobile", name: "Mobile", previewSymbols: ["AAPL"])
        ]
        #expect(app.themes(containingSymbol: "nvda").map { $0.slug } == ["ai"])
        #expect(app.themes(containingSymbol: "TSLA").isEmpty)

        app.followedThemeSlugs = []
        app.toggleFollowTheme("ai", defaults: defaults)
        #expect(app.isFollowingTheme("AI") == true)
        #expect(AppModel.loadFollowedThemeSlugs(defaults: defaults) == ["ai"])
        app.toggleFollowTheme("ai", defaults: defaults)
        #expect(app.isFollowingTheme("ai") == false)
        #expect(AppModel.loadFollowedThemeSlugs(defaults: defaults).isEmpty)
    }
}

private final class StubVicuMarketStreamClient: VicuMarketStreaming, @unchecked Sendable {
    let subject = PublishSubject<VicuMarketTopicEvent>()
    private let lock = NSLock()
    private(set) var activeTopicSubscribers = 0
    private(set) var resetCount = 0

    func stream(symbol: String, includeDepth: Bool) -> Observable<AssetRealtimeEvent> {
        Observable.empty()
    }

    func topic(_ name: String) -> Observable<VicuMarketTopicEvent> {
        Observable.create { [weak self] observer in
            self?.lock.withLock { self?.activeTopicSubscribers += 1 }
            let sub = self?.subject.subscribe(observer)
            return Disposables.create { [weak self] in
                sub?.dispose()
                self?.lock.withLock { self?.activeTopicSubscribers -= 1 }
            }
        }
    }

    func reset() {
        lock.withLock { resetCount += 1 }
        subject.onNext(.connection(.disconnected))
    }
}

private final class FailingThenSucceedingThemeService: VicuThemeServicing, @unchecked Sendable {
    let list: InvestmentThemeList
    private let lock = NSLock()
    private(set) var listCallCount = 0

    init(list: InvestmentThemeList) {
        self.list = list
    }

    func fetchThemes() async throws -> InvestmentThemeList {
        let count = lock.withLock {
            listCallCount += 1
            return listCallCount
        }
        if count == 2 {
            throw URLError(.timedOut)
        }
        return list
    }

    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail {
        throw VicuServerError.unauthenticatedSession
    }
}

private struct NoopAPITransport: APITransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

private struct ThemeServiceStub: VicuThemeServicing {
    let list: InvestmentThemeList
    var detail: InvestmentThemeDetail?

    func fetchThemes() async throws -> InvestmentThemeList { list }
    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail {
        guard let detail else { throw VicuServerError.unauthenticatedSession }
        return detail
    }
}

private final class MutableThemeServiceStub: VicuThemeServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var _list: InvestmentThemeList
    private var _detail: InvestmentThemeDetail

    init(list: InvestmentThemeList, detail: InvestmentThemeDetail) {
        self._list = list
        self._detail = detail
    }

    var list: InvestmentThemeList {
        get { lock.withLock { _list } }
        set { lock.withLock { _list = newValue } }
    }

    var detail: InvestmentThemeDetail {
        get { lock.withLock { _detail } }
        set { lock.withLock { _detail = newValue } }
    }

    func fetchThemes() async throws -> InvestmentThemeList { list }
    func fetchThemeDetail(slug: String) async throws -> InvestmentThemeDetail { detail }
}

private actor TemperatureServiceSpy: VicuMarketIntelligenceServicing {
    private let result: CloudMarketTemperature?
    private var count = 0
    private var gateEnabled = false
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var hasStarted = false

    init(result: CloudMarketTemperature?) {
        self.result = result
    }

    func fetchCount() -> Int { count }

    func setGateEnabled(_ enabled: Bool) {
        gateEnabled = enabled
        hasStarted = false
    }

    func waitForRequestStart() async {
        if hasStarted { return }
        await withCheckedContinuation { continuation in
            startedContinuation = continuation
        }
    }

    func releaseGate() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }

    func fetchMarketPulse() async throws -> CloudMarketPulse? { nil }
    func fetchThemeBrief(slug: String) async throws -> CloudThemeBrief? { nil }
    func fetchStockInsight(symbol: String) async throws -> StockInsightFetch { .unavailable }

    func fetchMarketTemperature() async throws -> CloudMarketTemperature? {
        count += 1
        if gateEnabled {
            hasStarted = true
            startedContinuation?.resume()
            startedContinuation = nil
            await withCheckedContinuation { continuation in
                releaseContinuation = continuation
            }
        }
        return result
    }
}

private struct StubMarketIntelligenceService: VicuMarketIntelligenceServicing {
    let stockInsightResult: StockInsightFetch

    func fetchMarketPulse() async throws -> CloudMarketPulse? { nil }
    func fetchThemeBrief(slug: String) async throws -> CloudThemeBrief? { nil }
    func fetchStockInsight(symbol: String) async throws -> StockInsightFetch { stockInsightResult }
    func fetchMarketTemperature() async throws -> CloudMarketTemperature? { nil }
}

private extension ThemeQuoteSummary {
    static func testValue(changePercent: Double, sessionDateISO: String) -> ThemeQuoteSummary {
        ThemeQuoteSummary(
            changePercent: changePercent,
            advancers: 1,
            decliners: 0,
            unchanged: 0,
            quotedCount: 1,
            memberCount: 1,
            sessionDateISO: sessionDateISO,
            priceAsOf: nil,
            updatedAt: nil
        )
    }
}
