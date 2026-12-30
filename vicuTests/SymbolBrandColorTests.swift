import SwiftUI
import UIKit
import XCTest
@testable import vicu

final class SymbolBrandColorTests: XCTestCase {
    private typealias Pixel = (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)

    private func samples(_ runs: [(pixel: Pixel, count: Int)]) -> [UInt8] {
        runs.flatMap { run in
            (0..<run.count).flatMap { _ in [run.pixel.red, run.pixel.green, run.pixel.blue, run.pixel.alpha] }
        }
    }

    private func hue(of tone: SymbolBrandTone?) -> Double? {
        if case .chromatic(let hueDegrees)? = tone { return hueDegrees }
        return nil
    }

    func testBrandColourOnWhiteBackgroundWinsOverTheBackground() throws {
        let tone = SymbolBrandColorExtractor.tone(rgba: samples([
            ((255, 255, 255, 255), 900),
            ((0x76, 0xB9, 0x00, 255), 124)
        ]))

        let hue = try XCTUnwrap(hue(of: tone))
        XCTAssertTrue((110.0...145.0).contains(hue), "green hue was \(hue)")
    }

    func testRedAndBlueLogosKeepTheirHue() throws {
        let red = try XCTUnwrap(hue(of: SymbolBrandColorExtractor.tone(rgba: samples([((0xE3, 0x19, 0x37, 255), 64)]))))
        let blue = try XCTUnwrap(hue(of: SymbolBrandColorExtractor.tone(rgba: samples([((0x42, 0x85, 0xF4, 255), 64)]))))

        XCTAssertTrue((10.0...35.0).contains(red), "red hue was \(red)")
        XCTAssertTrue((250.0...275.0).contains(blue), "blue hue was \(blue)")
    }

    func testLargestChromaWeightedHueWinsInMultiColourLogo() throws {
        let tone = SymbolBrandColorExtractor.tone(rgba: samples([
            ((0x42, 0x85, 0xF4, 255), 300),
            ((0xE3, 0x19, 0x37, 255), 100)
        ]))

        let hue = try XCTUnwrap(hue(of: tone))
        XCTAssertTrue((250.0...275.0).contains(hue), "hue was \(hue)")
    }

    func testBlackAndWhiteLogoIsAchromatic() {
        let tone = SymbolBrandColorExtractor.tone(rgba: samples([
            ((0, 0, 0, 255), 500),
            ((255, 255, 255, 255), 400),
            ((128, 128, 128, 255), 124)
        ]))

        XCTAssertEqual(tone, .achromatic)
    }

    func testFullyTransparentImageHasNoTone() {
        XCTAssertNil(SymbolBrandColorExtractor.tone(rgba: samples([((0x76, 0xB9, 0x00, 0), 256)])))
    }

    func testExtractsToneFromRenderedImage() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
            UIColor(red: 0x42 / 255.0, green: 0x85 / 255.0, blue: 0xF4 / 255.0, alpha: 1).setFill()
            context.fill(CGRect(x: 24, y: 24, width: 48, height: 48))
        }

        let tone = SymbolBrandColorExtractor.tone(from: try XCTUnwrap(image.cgImage))
        let hue = try XCTUnwrap(hue(of: tone))
        XCTAssertTrue((250.0...275.0).contains(hue), "hue was \(hue)")
    }

    func testPaletteColoursStayInGamutAndKeepTheHue() {
        for isDark in [false, true] {
            for step in 0...2 {
                for hue in stride(from: 0.0, to: 360.0, by: 15.0) {
                    let rgb = SymbolBrandPalette.rgb(hueDegrees: hue, isDark: isDark, lightnessStep: step)
                    for channel in [rgb.red, rgb.green, rgb.blue] {
                        XCTAssertTrue((0.0...1.0).contains(channel))
                    }

                    let roundTrip = OKColor.lch(red: rgb.red, green: rgb.green, blue: rgb.blue)
                    let distance = abs(roundTrip.hueDegrees - hue)
                    XCTAssertLessThan(min(distance, 360 - distance), 2, "hue \(hue) step \(step) dark \(isDark)")
                }
            }
        }
    }

    func testDarkPaletteIsLighterThanLightPalette() {
        let light = SymbolBrandPalette.rgb(hueDegrees: 260, isDark: false)
        let dark = SymbolBrandPalette.rgb(hueDegrees: 260, isDark: true)

        XCTAssertGreaterThan(
            OKColor.lch(red: dark.red, green: dark.green, blue: dark.blue).lightness,
            OKColor.lch(red: light.red, green: light.green, blue: light.blue).lightness
        )
    }

    func testNeighbouringSimilarHuesGetDifferentLightnessSteps() {
        let steps = SymbolBrandPalette.lightnessSteps(for: [
            .chromatic(hueDegrees: 255),
            .chromatic(hueDegrees: 262),
            .chromatic(hueDegrees: 268),
            .chromatic(hueDegrees: 20),
            .achromatic,
            .achromatic
        ])

        XCTAssertNotEqual(steps[0], steps[1])
        XCTAssertNotEqual(steps[1], steps[2])
        XCTAssertEqual(steps[3], 0)
        XCTAssertNotEqual(steps[4], steps[5])
    }

    func testLastSegmentAvoidsBothRingNeighbours() {
        let steps = SymbolBrandPalette.lightnessSteps(for: [
            .chromatic(hueDegrees: 350),
            .chromatic(hueDegrees: 130),
            .chromatic(hueDegrees: 355),
            .chromatic(hueDegrees: 5)
        ])

        XCTAssertNotEqual(steps[3], steps[2])
        XCTAssertNotEqual(steps[3], steps[0])
    }

    func testSegmentsWithoutToneNeverTakeALightnessStep() {
        let steps = SymbolBrandPalette.lightnessSteps(for: [
            .chromatic(hueDegrees: 200),
            nil,
            .chromatic(hueDegrees: 204),
            .chromatic(hueDegrees: 90)
        ])

        XCTAssertEqual(steps, [0, 0, 0, 0])
    }

    func testFallbackToneIsStableAndCaseInsensitive() {
        XCTAssertEqual(SymbolBrandPalette.fallbackTone(for: "qqq"), SymbolBrandPalette.fallbackTone(for: "QQQ"))
        XCTAssertNotEqual(SymbolBrandPalette.fallbackTone(for: "QQQ"), SymbolBrandPalette.fallbackTone(for: "SPY"))
    }

    @MainActor
    func testStorePersistsTonesAndSkipsKnownSymbols() throws {
        let suiteName = "SymbolBrandColorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        func solidImage(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            }
        }

        let store = SymbolBrandColorStore(defaults: defaults, storageKey: "tones")
        store.ingest(symbol: " nvda ", image: solidImage(UIColor(red: 0x76 / 255.0, green: 0xB9 / 255.0, blue: 0, alpha: 1)))
        store.ingest(symbol: "AAPL", image: solidImage(.black))
        let green = try XCTUnwrap(store.tone(for: "NVDA"))

        store.ingest(symbol: "NVDA", image: solidImage(.red))
        XCTAssertEqual(store.tone(for: "nvda"), green)
        XCTAssertEqual(store.tone(for: "AAPL"), .achromatic)

        let reloaded = SymbolBrandColorStore(defaults: defaults, storageKey: "tones")
        XCTAssertEqual(reloaded.tone(for: "NVDA"), green)
        XCTAssertEqual(reloaded.tone(for: "AAPL"), .achromatic)
        XCTAssertNil(reloaded.tone(for: "MSFT"))
    }

    func testBrightYellowAndNeonLimeBrandLogosKeepTheirHue() throws {
        let snap = try XCTUnwrap(hue(of: SymbolBrandColorExtractor.tone(rgba: samples([((0xFF, 0xFC, 0x00, 255), 64)]))))
        let bestBuy = try XCTUnwrap(hue(of: SymbolBrandColorExtractor.tone(rgba: samples([((0xFF, 0xF2, 0x00, 255), 64)]))))
        let lime = try XCTUnwrap(hue(of: SymbolBrandColorExtractor.tone(rgba: samples([((0xCC, 0xFF, 0x00, 255), 64)]))))

        XCTAssertTrue((95.0...120.0).contains(snap), "snap hue was \(snap)")
        XCTAssertTrue((95.0...120.0).contains(bestBuy), "bestBuy hue was \(bestBuy)")
        XCTAssertTrue((115.0...135.0).contains(lime), "lime hue was \(lime)")
    }

    func testThreeAdjacentAchromaticSegmentsGetThreeDistinctColors() {
        let steps = SymbolBrandPalette.lightnessSteps(for: [
            .achromatic,
            .achromatic,
            .achromatic
        ])
        XCTAssertEqual(steps, [0, 1, 2])

        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let resolved = steps.map { step in
                UIColor(SymbolBrandPalette.color(for: .achromatic, colorScheme: scheme, lightnessStep: step))
            }
            let whites = resolved.map { color -> CGFloat in
                var w: CGFloat = 0
                color.getWhite(&w, alpha: nil)
                return w
            }
            XCTAssertEqual(Set(whites.map { Int(($0 * 1000).rounded()) }).count, 3)
        }
    }

    @MainActor
    func testStoreEvictsOldestBeyondCapacityAndCachesNegativeAsync() async throws {
        let suiteName = "SymbolBrandColorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        func solidImage(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
        }

        let clearImage = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }

        let store = SymbolBrandColorStore(defaults: defaults, storageKey: "tones", maxCachedTones: 2)
        store.ingest(symbol: "AAPL", image: solidImage(.black))
        store.ingest(symbol: "NVDA", image: solidImage(.green))
        store.ingest(symbol: "TSLA", image: solidImage(.red))

        XCTAssertNil(store.tone(for: "AAPL"))
        XCTAssertNotNil(store.tone(for: "NVDA"))
        XCTAssertNotNil(store.tone(for: "TSLA"))

        store.ingestAsync(symbol: "HOOD", image: solidImage(.blue))
        store.ingestAsync(symbol: "EMPTY", image: clearImage)

        try await Task.sleep(for: .milliseconds(900))
        XCTAssertNotNil(store.tone(for: "HOOD"))
        XCTAssertNil(store.tone(for: "EMPTY"))

        let reloaded = SymbolBrandColorStore(defaults: defaults, storageKey: "tones", maxCachedTones: 2)
        XCTAssertNotNil(reloaded.tone(for: "HOOD"))
    }

    @MainActor
    func testStoreResamplesWhenSourceChangesAndClearsOnRemove() throws {
        let suiteName = "SymbolBrandColorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        func solidImage(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            }
        }

        let store = SymbolBrandColorStore(defaults: defaults, storageKey: "tones")
        store.ingest(symbol: "NVDA", image: solidImage(.black))
        XCTAssertEqual(store.tone(for: "NVDA"), .achromatic)

        store.ingest(
            symbol: "NVDA",
            image: solidImage(UIColor(red: 0x76 / 255.0, green: 0xB9 / 255.0, blue: 0, alpha: 1)),
            source: "https://cdn.example.com/logos/v1/us_equity/a.png"
        )
        let green = try XCTUnwrap(store.tone(for: "NVDA"))
        XCTAssertNotEqual(green, .achromatic)

        store.ingest(
            symbol: "NVDA",
            image: solidImage(.red),
            source: "https://cdn.example.com/logos/v1/us_equity/a.png"
        )
        XCTAssertEqual(store.tone(for: "NVDA"), green)

        store.ingest(
            symbol: "NVDA",
            image: solidImage(.red),
            source: "https://cdn.example.com/logos/v1/us_equity/b.png"
        )
        let red = try XCTUnwrap(store.tone(for: "NVDA"))
        XCTAssertNotEqual(red, green)

        let reloaded = SymbolBrandColorStore(defaults: defaults, storageKey: "tones")
        XCTAssertEqual(reloaded.tone(for: "NVDA"), red)

        reloaded.remove(symbol: "nvda")
        XCTAssertNil(reloaded.tone(for: "NVDA"))
    }
}
