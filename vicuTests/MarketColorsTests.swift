import SwiftUI
import XCTest
@testable import vicu

@MainActor
final class MarketColorsTests: XCTestCase {
    func testDirectionMatchesTheDisplayedNumber() {
        let money: [(String, String, MarketDirection)] = [
            ("0", "+$0.00", .flat), ("-0.0099", "+$0.00", .flat), ("0.0099", "+$0.00", .flat),
            ("-0.01", "-$0.01", .falling), ("0.01", "+$0.01", .rising)
        ]
        for (raw, text, direction) in money {
            let value = Decimal(string: raw)
            XCTAssertEqual(AppFormatter.signedMoney(value, precision: .alpacaDefault), text)
            XCTAssertEqual(MarketDirection.money(value, precision: .alpacaDefault), direction, raw)
        }
        let ratios: [(String, String, MarketDirection)] = [
            ("0", "+0.00%", .flat), ("-0.00009", "+0.00%", .flat), ("0.00009", "+0.00%", .flat),
            ("-0.0001", "-0.01%", .falling), ("0.0001", "+0.01%", .rising)
        ]
        for (raw, text, direction) in ratios {
            let value = Decimal(string: raw)
            XCTAssertEqual(AppFormatter.signedPercent(value, precision: .alpacaDefault), text)
            XCTAssertEqual(MarketDirection.percentRatio(value, precision: .alpacaDefault), direction, raw)
        }
        for points in [-0.006, -0.004, 0, 0.004, 0.006] {
            let text = ThemeSharePayload.formattedPercent(points)
            let expected: MarketDirection = text.hasPrefix("+") ? .rising : text.hasPrefix("-") ? .falling : .flat
            XCTAssertEqual(MarketDirection.percentPoints(points), expected, text)
        }
    }

    func testMissingAndInvalidValuesNeverPickADirection() {
        for mode in MarketColorMode.allCases {
            for value in [nil, Double.nan, .infinity, -.infinity] as [Double?] {
                XCTAssertEqual(mode.money(value), .secondary)
                XCTAssertEqual(mode.percentRatio(value), .secondary)
                XCTAssertEqual(mode.percentPoints(value), .secondary)
                XCTAssertEqual(mode.priceChange(amount: value, ratio: value, neutral: .primary), .primary)
            }
            XCTAssertEqual(mode.priceChange(amount: 0.004, ratio: -0.02), mode.down)
            XCTAssertEqual(mode.priceChange(amount: 0.02, ratio: nil), mode.up)
        }
        XCTAssertEqual(MarketDirection.money(.nan), .flat)
        XCTAssertEqual(MarketDirection.percentRatio(.nan), .flat)
        for value in [0.4, -0.4, .nan, .infinity] {
            XCTAssertEqual(ThemeSharePayload.flowDirection(value), .flat)
        }
        XCTAssertEqual(ThemeSharePayload.flowDirection(-0.6), .falling)
        XCTAssertEqual(ThemeSharePayload.flowDirection(48_000_000), .rising)
    }

    func testPayoffBoundsKeepTextAndColorTogether() {
        let locale = Locale(identifier: "en")
        for value in ["0.004", "-0.004", "0"] {
            let bound = OptionPayoffBoundDecimal.finite(Decimal(string: value)!)
            XCTAssertEqual(OptionStrategyDisplay.boundText(bound, locale: locale), AppFormatter.money(Decimal.zero))
            XCTAssertEqual(OptionStrategyDisplay.boundTint(.redUp, bound, isMaxProfit: true), .primary)
            XCTAssertEqual(OptionStrategyDisplay.boundTint(.redUp, bound, isMaxProfit: false), .primary)
        }
        XCTAssertEqual(OptionStrategyDisplay.boundTint(.greenUp, .finite(-5), isMaxProfit: true), .red)
        XCTAssertEqual(OptionStrategyDisplay.boundTint(.redUp, .finite(-5), isMaxProfit: true), .green)
        XCTAssertEqual(OptionStrategyDisplay.boundTint(.redUp, .finite(5), isMaxProfit: true), .primary)
    }

    func testWidgetStorageReportsOnlyRealChanges() throws {
        let suite = "MarketColorsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(MarketColorMode.shared(in: nil), .greenUp)
        XCTAssertFalse(MarketColorMode.redUp.share(in: nil))
        XCTAssertFalse(MarketColorMode.greenUp.share(in: defaults))
        XCTAssertTrue(MarketColorMode.redUp.share(in: defaults))
        XCTAssertFalse(MarketColorMode.redUp.share(in: defaults))
        XCTAssertEqual(MarketColorMode.shared(in: defaults), .redUp)
        defaults.set("unknown", forKey: MarketColorMode.storageKey)
        XCTAssertEqual(MarketColorMode.shared(in: defaults), .greenUp)
        XCTAssertTrue(MarketColorMode.redUp.share(in: defaults))
    }

    func testWidgetColorsFollowTheRoundedChange() {
        func item(_ change: Double?) -> HotThemeWidgetItem {
            HotThemeWidgetItem(
                slug: "ai", name: "AI", nameZh: "", changePercent: change,
                advancers: 1, decliners: 1, unchanged: 0, rank: 1
            )
        }
        let cases: [(Double?, String, MarketDirection)] = [
            (nil, "--", .flat), (.nan, "--", .flat), (-0.004, "0.00%", .flat),
            (-0.006, "-0.01%", .falling), (0.006, "+0.01%", .rising)
        ]
        for (change, text, direction) in cases {
            XCTAssertEqual(item(change).formattedChange, text)
            XCTAssertEqual(item(change).direction, direction)
        }
        XCTAssertEqual(HotThemesPalette.text(for: .rising, market: .redUp), HotThemesPalette.redText)
        XCTAssertEqual(HotThemesPalette.text(for: .falling, market: .redUp), HotThemesPalette.greenText)
        XCTAssertEqual(HotThemesPalette.mark(for: .rising, market: .greenUp), HotThemesPalette.greenMark)
        XCTAssertEqual(HotThemesPalette.mark(for: .falling, market: .greenUp), HotThemesPalette.redMark)
        for mode in MarketColorMode.allCases {
            XCTAssertEqual(HotThemesPalette.mark(for: .flat, market: mode), HotThemesPalette.unchangedMark)
        }
    }

    func testWidgetReusesItsSnapshotUntilTheRefreshIsDue() {
        let fetched = Date(timeIntervalSince1970: 1_000_000)
        let snapshot = HotThemesSnapshot(items: [], fetchedAt: fetched)
        XCTAssertTrue(snapshot.isFresh(at: fetched))
        XCTAssertTrue(snapshot.isFresh(at: fetched.addingTimeInterval(HotThemesSnapshot.refreshInterval - 1)))
        XCTAssertFalse(snapshot.isFresh(at: snapshot.nextRefresh))
        XCTAssertFalse(snapshot.isFresh(at: fetched.addingTimeInterval(-1)))
    }

    func testParticlesAppearOnlyWhileWaitingForChartData() async throws {
        let window = try makeWindow(width: 400, height: 500)
        defer { close(window) }
        let app = AppModel(services: .testing())
        let store = AssetDetailStore(symbol: "AAPL")
        store.isLoading = true
        store.isLoadingChart = true

        @ViewBuilder
        func content(home: Bool, loading: Bool) -> some View {
            Group {
                if home && loading {
                    HomeHeroView(showsInitialSkeleton: true)
                } else if home {
                    HomeHeroSkeleton()
                } else {
                    AssetHeroChartInteractionSection(store: store)
                }
            }
            .environment(app)
            .environment(app.brokerRuntime)
            .environment(app.permissions)
            .environment(AppToastCenter())
            .environment(\.scenePhase, .active)
            .environment(\.vicuLoadingStyle, .color)
        }

        let host = UIHostingController(rootView: content(home: true, loading: true))
        window.rootViewController = host
        window.makeKeyAndVisible()
        for home in [true, false] {
            for loading in [true, false] {
                store.isLoadingChart = loading
                host.rootView = content(home: home, loading: loading)
                try await Task.sleep(for: .milliseconds(160))
                let colors = tally(capture(window))
                XCTAssertEqual(colors.red > 200, loading, "home \(home), loading \(loading)")
                XCTAssertEqual(colors.green > 200, loading, "home \(home), loading \(loading)")
            }
        }
    }

    func testCandlesRecolorInPlaceWhenTheModeChanges() async throws {
        let points = (0..<12).map { index -> FinancialChartPoint in
            let base = Double(index)
            let date = Date(timeIntervalSince1970: 1_700_000_000 + base * 86_400)
            return FinancialChartPoint(
                date: date, x: base, open: 100 + base, high: 104 + base, low: 99 + base, close: 103 + base
            )
        }
        func chart(_ mode: MarketColorMode) -> some View {
            FinancialChartView(
                series: FinancialChartSeries(kind: .candles, points: points),
                style: FinancialChartStyle(market: mode, showsEndpointPulse: false),
                transitionKey: "1D",
                selection: .constant(nil),
                isScrubbing: .constant(false),
                selectionLabel: { _ in "" }
            )
            .frame(width: 320, height: 240)
        }
        let window = try makeWindow(width: 320, height: 240)
        defer { close(window) }
        let host = UIHostingController(rootView: chart(.greenUp))
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(900))
        let green = tally(capture(window))
        XCTAssertGreaterThan(green.green, 200)
        XCTAssertEqual(green.red, 0)

        host.rootView = chart(.redUp)
        try await Task.sleep(for: .milliseconds(150))
        let red = tally(capture(window))
        XCTAssertGreaterThan(red.red, 200)
        XCTAssertEqual(red.green, 0)
    }

    func testSharePercentKeepsItsOwnDirectionWhenAmountTruncatesToZero() throws {
        let payload = AssetPositionSharePayload(
            symbol: "AAPL",
            displayName: "Apple",
            exchange: "NASDAQ",
            position: position(profit: "0.004", ratio: "0.12")
        )
        func pixels(_ market: MarketColorMode) throws -> (red: Int, green: Int) {
            let poster = try XCTUnwrap(SharePosterRenderer.image(
                locale: Locale(identifier: "en"), colorScheme: .light, market: market
            ) {
                AssetPositionShareCard(payload: payload, scope: .position)
            })
            return tally(try XCTUnwrap(UIImage(data: poster.pngData)))
        }

        let normal = try pixels(.greenUp)
        let reversed = try pixels(.redUp)
        XCTAssertGreaterThan(normal.green, reversed.green + 100)
        XCTAssertGreaterThan(reversed.red, normal.red + 100)
    }

    func testShareCardsRenderTheSelectedColors() throws {
        let gain = position(profit: "120.00", ratio: "0.12")
        let flat = position(profit: "0.004", ratio: "0.000004")
        let payload = PositionsSharePayload(positions: [gain], account: nil)
        for scheme in [ColorScheme.light, .dark] {
            for format in SharePosterFormat.allCases {
                func poster(_ mode: MarketColorMode, _ card: some View) throws -> (red: Int, green: Int) {
                    let image = try XCTUnwrap(SharePosterRenderer.image(
                        options: SharePosterOptions(format: format),
                        locale: Locale(identifier: "zh-Hans"), colorScheme: scheme, market: mode
                    ) { card })
                    XCTAssertEqual(image.image.size, format.renderSize)
                    let attachment = XCTAttachment(image: image.image)
                    attachment.name = "Poster-\(mode.rawValue)-\(scheme)-\(format)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    return tally(try XCTUnwrap(UIImage(data: image.pngData)))
                }
                let normal = try poster(.greenUp, PositionsShareCard(payload: payload))
                let reversed = try poster(.redUp, PositionsShareCard(payload: payload))
                XCTAssertGreaterThan(normal.green, normal.red + 500)
                XCTAssertGreaterThan(reversed.red, reversed.green + 500)

                let neutral = PositionsShareCard(payload: PositionsSharePayload(positions: [flat], account: nil))
                let first = try poster(.greenUp, neutral)
                let second = try poster(.redUp, neutral)
                XCTAssertEqual(first.green, second.green)
                XCTAssertEqual(first.red, second.red)
            }
        }
    }

    func testAppearancePageFitsEveryWidthAndTextSize() async throws {
        let app = AppModel(services: .testing())
        for (language, dark) in [("zh-Hans", false), ("en", true)] {
            for width in [320.0, 402.0] {
                for size in [DynamicTypeSize.large, .accessibility3] {
                    let window = try makeWindow(width: width, height: 1400)
                    window.overrideUserInterfaceStyle = dark ? .dark : .light
                    let host = UIHostingController(rootView: NavigationStack { AppearanceSettingsView() }
                        .environment(app)
                        .environment(AppToastCenter())
                        .environment(\.locale, Locale(identifier: language))
                        .dynamicTypeSize(size))
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    try await Task.sleep(for: .milliseconds(350))
                    let attachment = XCTAttachment(image: capture(window))
                    attachment.name = "Appearance-\(language)-\(Int(width))-\(size)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    let list = try XCTUnwrap(host.view.firstDescendant(UICollectionView.self))
                    XCTAssertEqual(list.numberOfSections, 4)
                    XCTAssertEqual(list.numberOfItems(inSection: 2), 2)
                    XCTAssertLessThanOrEqual(list.contentSize.width, width)
                    XCTAssertEqual(list.visibleCells.filter { $0.frame.maxX > width + 0.5 || $0.frame.minX < -0.5 }.count, 0)
                    if width == 402 && size == .large {
                        app.preferences[AppConfigurationKeys.App.marketColors] = .redUp
                        try await Task.sleep(for: .milliseconds(350))
                        let reversed = XCTAttachment(image: capture(window))
                        reversed.name = "Appearance-\(language)-402-redUp"
                        reversed.lifetime = .keepAlways
                        add(reversed)
                        app.preferences[AppConfigurationKeys.App.marketColors] = .greenUp
                    }
                    close(window)
                }
            }
        }
    }

    func testColorPreviewStacksInsteadOfTruncating() {
        func height(_ size: DynamicTypeSize) -> CGFloat {
            let host = UIHostingController(rootView: MarketColorPreview(mode: .redUp).dynamicTypeSize(size))
            let fitted = host.sizeThatFits(in: CGSize(width: 250, height: 1000))
            XCTAssertLessThanOrEqual(fitted.width, 250.5)
            return fitted.height
        }
        XCTAssertLessThan(height(.large), 120)
        XCTAssertGreaterThan(height(.accessibility5), height(.large) * 2)
    }

    func testCandlePreviewSwapsColorsWithoutSwappingTrends() throws {
        for rising in [true, false] {
            for mode in MarketColorMode.allCases {
                let renderer = ImageRenderer(content: MarketCandleSample(mode: mode, rising: rising)
                    .frame(width: 156, height: 62))
                let colors = tally(try XCTUnwrap(renderer.uiImage))
                XCTAssertGreaterThan(min(colors.green, colors.red), 25)
                XCTAssertEqual(colors.green > colors.red, rising == (mode == .greenUp))
            }
        }
    }

    func testIconChoiceUsesARegisteredAlternateAndFallsBackToTheOriginal() throws {
        XCTAssertNil(AppIconChoice.original.alternateName)
        XCTAssertEqual(AppIconChoice(alternateName: nil), .original)
        XCTAssertEqual(AppIconChoice(alternateName: "Removed"), .original)
        let name = try XCTUnwrap(AppIconChoice.reversed.alternateName)
        XCTAssertEqual(AppIconChoice(alternateName: name), .reversed)
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        XCTAssertNotNil(alternates[name])
    }

    private func position(profit: String, ratio: String) -> Holding {
        Holding(
            assetID: "aapl", symbol: "AAPL", exchange: "NASDAQ", assetClass: "us_equity", assetMarginable: nil,
            quantity: "10", quantityAvailable: "10", averageEntryPrice: "100.00", side: "long",
            marketValue: "1120.00", costBasis: "1000.00", unrealizedPL: profit, unrealizedPLPC: ratio,
            unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: "112.00",
            lastDayPrice: nil, changeToday: nil
        )
    }

    private func makeWindow(width: Double, height: Double) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        return window
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func capture(_ window: UIWindow) -> UIImage {
        UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    private func tally(_ image: UIImage) -> (red: Int, green: Int) {
        guard let source = image.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return (0, 0) }
        var bytes = [UInt8](repeating: 0, count: source.width * source.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: source.width, height: source.height, bitsPerComponent: 8,
                bytesPerRow: source.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        }
        var red = 0
        var green = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let (r, g, b) = (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
            if r > 180, r - g > 110, r - b > 90 { red += 1 }
            if g > 150, g - r > 90, g - b > 60 { green += 1 }
        }
        return (red, green)
    }
}

private extension UIView {
    func firstDescendant<T: UIView>(_ type: T.Type) -> T? {
        for view in subviews {
            if let match = view as? T ?? view.firstDescendant(type) { return match }
        }
        return nil
    }
}
