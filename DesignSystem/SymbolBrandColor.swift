import CoreGraphics
import Observation
import SwiftUI
import UIKit

enum SymbolBrandTone: Equatable, Sendable {
    case chromatic(hueDegrees: Double)
    case achromatic
}

enum SymbolBrandColorExtractor {
    static let sampleSide = 32

    private static let bucketCount = 36
    private static let minimumAlpha: UInt8 = 128
    private static let minimumChroma = 0.04
    private static let minimumLightness = 0.18
    private static let minimumChromaticShare = 0.04

    static func tone(from image: CGImage) -> SymbolBrandTone? {
        guard let samples = rgbaSamples(from: image) else { return nil }
        return tone(rgba: samples)
    }

    static func tone(rgba: [UInt8]) -> SymbolBrandTone? {
        var weights = [Double](repeating: 0, count: bucketCount)
        var sines = [Double](repeating: 0, count: bucketCount)
        var cosines = [Double](repeating: 0, count: bucketCount)
        var opaqueCount = 0
        var chromaticCount = 0

        var index = 0
        while index + 3 < rgba.count {
            defer { index += 4 }
            guard rgba[index + 3] >= minimumAlpha else { continue }
            opaqueCount += 1

            let lch = OKColor.lch(
                red: Double(rgba[index]) / 255,
                green: Double(rgba[index + 1]) / 255,
                blue: Double(rgba[index + 2]) / 255
            )
            guard lch.chroma >= minimumChroma, lch.lightness >= minimumLightness else { continue }
            chromaticCount += 1

            let bucket = min(bucketCount - 1, Int(lch.hueDegrees / 360 * Double(bucketCount)))
            let radians = lch.hueDegrees * .pi / 180
            weights[bucket] += lch.chroma
            sines[bucket] += sin(radians) * lch.chroma
            cosines[bucket] += cos(radians) * lch.chroma
        }

        guard opaqueCount > 0 else { return nil }
        guard Double(chromaticCount) / Double(opaqueCount) >= minimumChromaticShare else {
            return .achromatic
        }

        var peak = 0
        var peakWeight = -1.0
        for bucket in 0..<bucketCount {
            let weight = weights[(bucket + bucketCount - 1) % bucketCount]
                + weights[bucket]
                + weights[(bucket + 1) % bucketCount]
            if weight > peakWeight {
                peakWeight = weight
                peak = bucket
            }
        }

        var sine = 0.0
        var cosine = 0.0
        for offset in -1...1 {
            let bucket = (peak + offset + bucketCount) % bucketCount
            sine += sines[bucket]
            cosine += cosines[bucket]
        }
        var hue = atan2(sine, cosine) * 180 / .pi
        if hue < 0 { hue += 360 }
        if hue >= 360 { hue = 0 }
        return .chromatic(hueDegrees: hue)
    }

    static func rgbaSamples(from image: CGImage) -> [UInt8]? {
        let side = sampleSide
        var premultiplied = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = premultiplied.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var index = 0
        while index + 3 < premultiplied.count {
            let alpha = Int(premultiplied[index + 3])
            if alpha > 0, alpha < 255 {
                for channel in 0..<3 {
                    premultiplied[index + channel] = UInt8(min(255, Int(premultiplied[index + channel]) * 255 / alpha))
                }
            }
            index += 4
        }
        return premultiplied
    }
}

enum SymbolBrandPalette {
    struct RGB: Equatable, Sendable {
        let red: Double
        let green: Double
        let blue: Double
    }

    static let minimumHueSeparation = 25.0
    private static let lightnessOffsets = [0.0, 0.10, -0.10]

    static func lightnessSteps(for tones: [SymbolBrandTone?]) -> [Int] {
        var steps = [Int](repeating: 0, count: tones.count)
        for index in tones.indices.dropFirst() {
            guard let tone = tones[index] else { continue }
            var taken = Set<Int>()
            if let previous = tones[index - 1], isSimilar(tone, previous) {
                taken.insert(steps[index - 1])
            }
            if index == tones.count - 1, index > 1, let first = tones[0], isSimilar(tone, first) {
                taken.insert(steps[0])
            }
            steps[index] = lightnessOffsets.indices.first { !taken.contains($0) } ?? 0
        }
        return steps
    }

    static func fallbackTone(for symbol: String) -> SymbolBrandTone {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var hash: UInt32 = 2_166_136_261
        for scalar in normalized.unicodeScalars {
            hash = (hash ^ scalar.value) &* 16_777_619
        }
        let scrambled = (Double(hash) * 0.618_033_988_749_895).truncatingRemainder(dividingBy: 1)
        return .chromatic(hueDegrees: scrambled * 360)
    }

    static func isSimilar(_ lhs: SymbolBrandTone, _ rhs: SymbolBrandTone) -> Bool {
        switch (lhs, rhs) {
        case (.achromatic, .achromatic):
            return true
        case let (.chromatic(left), .chromatic(right)):
            let distance = abs(left - right).truncatingRemainder(dividingBy: 360)
            return min(distance, 360 - distance) < minimumHueSeparation
        default:
            return false
        }
    }

    static func rgb(hueDegrees: Double, isDark: Bool, lightnessStep: Int = 0) -> RGB {
        let offset = lightnessOffsets[min(max(lightnessStep, 0), lightnessOffsets.count - 1)]
        let lightness = (isDark ? 0.76 : 0.62) + offset
        var chroma = 0.15
        while chroma > 0 {
            if let rgb = OKColor.srgb(lightness: lightness, chroma: chroma, hueDegrees: hueDegrees) {
                return rgb
            }
            chroma -= 0.01
        }
        let grey = OKColor.srgb(lightness: lightness, chroma: 0, hueDegrees: 0)
        return grey ?? RGB(red: 0.5, green: 0.5, blue: 0.5)
    }

    static func color(for tone: SymbolBrandTone, colorScheme: ColorScheme, lightnessStep: Int = 0) -> Color {
        switch tone {
        case .achromatic:
            let step = min(max(lightnessStep, 0), lightnessOffsets.count - 1)
            let white = colorScheme == .dark
                ? [0.72, 0.86, 0.56][step]
                : [0.34, 0.50, 0.22][step]
            return Color(.sRGB, white: white)
        case .chromatic(let hueDegrees):
            let rgb = rgb(hueDegrees: hueDegrees, isDark: colorScheme == .dark, lightnessStep: lightnessStep)
            return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
        }
    }
}

@MainActor
final class SymbolBrandColorStore {
    @MainActor
    @Observable
    fileprivate final class Entry {
        var tone: SymbolBrandTone?

        init(_ tone: SymbolBrandTone? = nil) {
            self.tone = tone
        }
    }

    static let shared = SymbolBrandColorStore()
    static let defaultMaxCachedTones = 256

    private var storage: [String: SymbolBrandTone] = [:]
    private var sources: [String: String] = [:]
    private var keyOrder: [String] = []
    private var failedKeys: Set<String> = []
    private var failedSources: [String: String] = [:]
    private var inFlightKeys: Set<String> = []
    private var entries: [String: Entry] = [:]
    private var persistTask: Task<Void, Never>?

    private let defaults: UserDefaults
    private let storageKey: String
    private let sourcesStorageKey: String
    private let maxCachedTones: Int
    private static let achromaticMarker = -1.0

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "symbolBrandTones.v1",
        maxCachedTones: Int = SymbolBrandColorStore.defaultMaxCachedTones
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.sourcesStorageKey = "\(storageKey).sources"
        self.maxCachedTones = max(1, maxCachedTones)
        if let stored = defaults.dictionary(forKey: storageKey) as? [String: Double] {
            for (rawKey, value) in stored {
                let key = Self.normalized(rawKey)
                guard !key.isEmpty else { continue }
                let tone: SymbolBrandTone = value < 0 ? .achromatic : .chromatic(hueDegrees: value)
                storage[key] = tone
                keyOrder.append(key)
            }
            trimOverflowIfNeeded()
        }
        if let storedSources = defaults.dictionary(forKey: sourcesStorageKey) as? [String: String] {
            for (rawKey, source) in storedSources {
                let key = Self.normalized(rawKey)
                guard storage[key] != nil, !source.isEmpty else { continue }
                sources[key] = source
            }
        }
    }

    deinit {
        persistTask?.cancel()
    }

    func tone(for symbol: String) -> SymbolBrandTone? {
        let key = Self.normalized(symbol)
        guard !key.isEmpty else { return nil }
        if let entry = entries[key] {
            return entry.tone
        }
        let entry = Entry(storage[key])
        entries[key] = entry
        return entry.tone
    }

    func ingest(symbol: String, image: UIImage, source: String? = nil) {
        let key = Self.normalized(symbol)
        guard !key.isEmpty,
              shouldIngest(key: key, source: source),
              let cgImage = image.cgImage else {
            return
        }
        guard let tone = SymbolBrandColorExtractor.tone(from: cgImage) else {
            recordFailure(key: key, source: source)
            return
        }
        storeTone(tone, forKey: key, source: source)
        persistNow()
    }

    func ingestAsync(symbol: String, image: UIImage, source: String? = nil) {
        let key = Self.normalized(symbol)
        guard !key.isEmpty,
              shouldIngest(key: key, source: source),
              !inFlightKeys.contains(key),
              let cgImage = image.cgImage else {
            return
        }
        inFlightKeys.insert(key)
        Task.detached(priority: .utility) {
            let tone = SymbolBrandColorExtractor.tone(from: cgImage)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.inFlightKeys.remove(key)
                guard self.shouldIngest(key: key, source: source) else { return }
                guard let tone else {
                    self.recordFailure(key: key, source: source)
                    return
                }
                self.storeTone(tone, forKey: key, source: source)
                self.schedulePersist()
            }
        }
    }

    func remove(symbol: String) {
        let key = Self.normalized(symbol)
        guard !key.isEmpty else { return }
        let hadValue = storage.removeValue(forKey: key) != nil
        sources.removeValue(forKey: key)
        failedKeys.remove(key)
        failedSources.removeValue(forKey: key)
        keyOrder.removeAll { $0 == key }
        entries[key]?.tone = nil
        if hadValue {
            schedulePersist()
        }
    }

    private func shouldIngest(key: String, source: String?) -> Bool {
        if let source {
            if storage[key] != nil, sources[key] == source {
                return false
            }
            if failedKeys.contains(key), failedSources[key] == source {
                return false
            }
            return true
        }
        return storage[key] == nil && !failedKeys.contains(key)
    }

    private func recordFailure(key: String, source: String?) {
        failedKeys.insert(key)
        if let source {
            failedSources[key] = source
        }
    }

    private func storeTone(_ tone: SymbolBrandTone, forKey key: String, source: String?) {
        storage[key] = tone
        if let source {
            sources[key] = source
        } else {
            sources.removeValue(forKey: key)
        }
        failedKeys.remove(key)
        failedSources.removeValue(forKey: key)
        keyOrder.removeAll { $0 == key }
        keyOrder.append(key)
        entries[key]?.tone = tone
        trimOverflowIfNeeded()
    }

    private func trimOverflowIfNeeded() {
        while keyOrder.count > maxCachedTones {
            let oldest = keyOrder.removeFirst()
            storage.removeValue(forKey: oldest)
            sources.removeValue(forKey: oldest)
            failedSources.removeValue(forKey: oldest)
            entries[oldest]?.tone = nil
        }
    }

    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    private func persistNow() {
        persistTask?.cancel()
        persistTask = nil
        defaults.set(
            storage.mapValues { tone -> Double in
                if case .chromatic(let hueDegrees) = tone { return hueDegrees }
                return Self.achromaticMarker
            },
            forKey: storageKey
        )
        defaults.set(sources, forKey: sourcesStorageKey)
    }

    private static func normalized(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

enum OKColor {
    struct LCH: Equatable, Sendable {
        let lightness: Double
        let chroma: Double
        let hueDegrees: Double
    }

    static func lch(red: Double, green: Double, blue: Double) -> LCH {
        let r = linear(red)
        let g = linear(green)
        let b = linear(blue)

        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)

        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bAxis = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s

        var hue = atan2(bAxis, a) * 180 / .pi
        if hue < 0 { hue += 360 }
        if hue >= 360 { hue = 0 }
        return LCH(lightness: lightness, chroma: (a * a + bAxis * bAxis).squareRoot(), hueDegrees: hue)
    }

    static func srgb(lightness: Double, chroma: Double, hueDegrees: Double) -> SymbolBrandPalette.RGB? {
        let radians = hueDegrees * .pi / 180
        let a = chroma * cos(radians)
        let b = chroma * sin(radians)

        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)

        let red = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let green = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let blue = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s

        let tolerance = 0.0005
        let range = (0 - tolerance)...(1 + tolerance)
        guard range.contains(red), range.contains(green), range.contains(blue) else { return nil }
        return SymbolBrandPalette.RGB(red: gamma(red), green: gamma(green), blue: gamma(blue))
    }

    private static func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    private static func gamma(_ channel: Double) -> Double {
        let clamped = min(max(channel, 0), 1)
        return clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1 / 2.4) - 0.055
    }
}
