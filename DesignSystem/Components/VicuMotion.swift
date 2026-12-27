import SwiftUI

enum VicuLoadingStyle: String, Codable, Sendable {
    case monochrome
    case color

    var dip: String { self == .color ? "VicuDip" : "VicuDipMono" }
    var rally: String { self == .color ? "VicuRally" : "VicuRallyMono" }
}

extension EnvironmentValues {
    @Entry var vicuLoadingStyle: VicuLoadingStyle = AppConfigurationKeys.App.loadingStyle.defaultValue
    @Entry var vicuRefreshStyle: VicuLoadingStyle = AppConfigurationKeys.App.refreshStyle.defaultValue
}

enum VicuMotion {
    static let loop: TimeInterval = 2.6
    static let sweepEnd = 1.15

    static func smooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    static func strokes(_ progress: Double) -> (dip: Double, rally: Double) {
        let phase = smooth(progress)
        return (min(1, phase / 0.53), max(0, (phase - 0.4) / 0.6))
    }

    static func solidFraction(at time: Double) -> Double {
        let t = time.truncatingRemainder(dividingBy: loop)
        return smooth((t - 1.53) / 0.62) * (1 - smooth((t - 2.24) / 0.36))
    }
}

struct VicuBrandMark: View, Animatable {
    var style: VicuLoadingStyle = .color
    var icon: AppIconChoice = .original
    nonisolated var progress: Double = 1
    var shimmer: Double = -1

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let strokes = VicuMotion.strokes(progress)
        let reversed = style == .color && icon == .reversed
        ZStack {
            layer(reversed ? "VicuDipReversed" : style.dip, fraction: strokes.dip, rising: false, light: shimmer / 0.45)
            layer(reversed ? "VicuRallyReversed" : style.rally, fraction: strokes.rally, rising: true, light: (shimmer - 0.36) / 0.6)
        }
        .scaleEffect(1.25)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func layer(_ name: String, fraction: Double, rising: Bool, light: Double) -> some View {
        let image = Image(name).resizable().scaledToFit()
        if rising && fraction < 1 {
            image.mask {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let radius = width * 0.82 * fraction
                    RadialGradient(
                        colors: [.white, .clear],
                        center: UnitPoint(x: 0.37, y: 0.66),
                        startRadius: max(0, radius - width * 0.12),
                        endRadius: max(0.001, radius)
                    )
                }
            }
        } else if fraction < 1 {
            image.mask {
                LinearGradient(
                    colors: [.white, .clear],
                    startPoint: point(fraction - 0.16, rising: rising),
                    endPoint: point(fraction, rising: rising)
                )
            }
        } else {
            image
            if light > 0 && light < VicuMotion.sweepEnd {
                LinearGradient(
                    colors: [.clear, .white.opacity(style == .color ? 0.76 : 0.36), .clear],
                    startPoint: point(light - 0.34, rising: rising),
                    endPoint: point(light, rising: rising)
                )
                .mask(image)
            }
        }
    }

    private func point(_ fraction: Double, rising: Bool) -> UnitPoint {
        let t = 1.34 * fraction - 0.06
        return rising
            ? UnitPoint(x: 0.40 + 0.38 * t, y: 0.82 - 0.67 * t)
            : UnitPoint(x: 0.19 + 0.33 * t, y: 0.22 + 0.56 * t)
    }
}

struct VicuLoadingView: View {
    let label: LocalizedStringKey?
    @Environment(\.isPullRefreshing) private var isPullRefreshing

    init(_ label: LocalizedStringKey? = nil) {
        self.label = label
    }

    var body: some View {
        VStack(spacing: 8) {
            VicuParticleMark()
            if let label {
                Text(label)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(isPullRefreshing ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "common.loading")
        .accessibilityHidden(isPullRefreshing)
    }
}

struct VicuParticleMark: View {
    var initialPhase: TimeInterval = 0
    @Environment(\.isPullRefreshing) private var isPullRefreshing
    @Environment(\.vicuLoadingStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    var body: some View {
        let side: CGFloat = style == .color ? 78 : 66
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || isPullRefreshing)) { clock in
            let t = (initialPhase + max(0, clock.date.timeIntervalSince(start))).truncatingRemainder(dividingBy: VicuMotion.loop)
            let solid = reduceMotion ? 1 : VicuMotion.solidFraction(at: t)
            let base = style == .color ? 0.22 : 0.48
            ZStack {
                VicuBrandMark(style: style, shimmer: reduceMotion ? -1 : (t - 1.55) * 1.1)
                    .frame(width: side, height: side)
                    .compositingGroup()
                    .opacity(base + (1 - base) * solid)
                if solid < 1 {
                    let grains = VicuGrain.samples
                    let palette = style
                    let dark = scheme == .dark
                    Canvas { context, size in
                        for grain in grains {
                            grain.draw(in: &context, size: size, side: side, time: t, style: palette, dark: dark)
                        }
                    }
                    .padding(.vertical, -20)
                    .opacity(1 - solid)
                }
            }
        }
        .frame(maxWidth: 300)
        .frame(height: 108)
        .opacity(isPullRefreshing ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct VicuGrain: Sendable {
    let x, y, direction, delay, angle, reach, lift, radius: Double
    let spark: Bool

    @MainActor static let samples: [VicuGrain] = {
        let dimension = 52
        var bytes = [UInt8](repeating: 0, count: dimension * dimension * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: dimension, height: dimension,
                bitsPerComponent: 8, bytesPerRow: dimension * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.translateBy(x: 0, y: CGFloat(dimension))
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            for name in ["VicuDip", "VicuRally"] {
                UIImage(named: name)?.draw(in: CGRect(x: 0, y: 0, width: dimension, height: dimension))
            }
        }
        var seed: UInt32 = 39881
        func random() -> Double {
            seed = seed &* 1664525 &+ 1013904223
            return Double(seed) / Double(UInt32.max)
        }
        var result: [VicuGrain] = []
        for index in 0..<(dimension * dimension) where bytes[index * 4 + 3] > 127 {
            let x = (Double(index % dimension) + random()) / Double(dimension)
            let y = (Double(index / dimension) + random()) / Double(dimension)
            let dip = bytes[index * 4] > bytes[index * 4 + 1]
            let path = dip ? (y - 0.23) * 0.95 : 0.45 + (0.8 - y) * 0.9
            result.append(VicuGrain(
                x: x - 0.5, y: y - 0.5, direction: dip ? -1 : 1,
                delay: 0.63 * path + random() * 0.24, angle: random() * 2 * .pi,
                reach: 0.08 + 0.92 * pow(random(), 2.1), lift: random() - 0.53,
                radius: 0.55 + pow(random(), 3) * 1.15, spark: random() > 0.84
            ))
        }
        return result
    }()

    func draw(in context: inout GraphicsContext, size: CGSize, side: Double, time: Double, style: VicuLoadingStyle, dark: Bool) {
        let age = (time + VicuMotion.loop - delay).truncatingRemainder(dividingBy: VicuMotion.loop)
        let spread = VicuMotion.smooth(age / 0.68) * (1 - VicuMotion.smooth((age - 0.68) / 0.86))
        draw(in: &context, size: size, side: side, age: age, air: spread * reach, scale: 1, style: style, dark: dark)
    }

    func drawBurst(in context: inout GraphicsContext, size: CGSize, side: Double, progress: Double, style: VicuLoadingStyle, dark: Bool) {
        let spread = 1 - pow(1 - progress, 3)
        let air = spread * (0.12 + 0.88 * reach)
        draw(
            in: &context, size: size, side: side, age: progress * 0.65, air: air,
            scale: style == .color ? 1 : 1.55, style: style, dark: dark
        )
    }

    private func draw(
        in context: inout GraphicsContext, size: CGSize, side: Double, age: Double,
        air: Double, scale: Double, style: VicuLoadingStyle, dark: Bool
    ) {
        let theta = angle + age * 3.4
        let depth = 1 / (1 - 0.21 * air * sin(theta))
        let color = style == .color
        let distance = air * min(size.width * 0.35, 110) * (color ? 1 : 0.66) * scale
        let dx = distance * (0.91 + 0.22 * cos(theta) + 0.21 * lift) * direction
        let dy = distance * (0.52 * lift + 0.19 * sin(theta) - 0.22 * sin(air * 4.8))
        let center = CGPoint(
            x: size.width / 2 + (x * side * 1.25 + dx) * depth,
            y: size.height / 2 + (y * side * 1.25 + dy) * depth
        )
        let r = radius * depth * (color ? 1 : 0.86) * scale
        let tint: Color = color
            ? (direction < 0 ? Color(red: 1, green: 0.27, blue: 0.23) : Color(red: 0.06, green: 0.75, blue: 0.5))
            : Color(white: (dark ? 0.57 : 0.59) + (dark ? direction : -direction) * 0.06)
        let opacity = (color ? 1.0 : 0.74) * (1 - 0.64 * air)
        if color && spark && air > 0.04 {
            let tail = age < 0.68 ? -0.09 : 0.105
            var trail = Path()
            trail.move(to: center)
            trail.addLine(to: CGPoint(x: center.x + dx * tail, y: center.y + dy * tail))
            context.stroke(trail, with: .color(tint.opacity(opacity * 0.45)), lineWidth: r)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - 5*r, y: center.y - 5*r, width: 10*r, height: 10*r)),
                with: .radialGradient(Gradient(colors: [tint.opacity(0.55), .clear]), center: center, startRadius: 0, endRadius: 5*r)
            )
        }
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2*r, height: 2*r)),
            with: .color(tint.opacity(opacity))
        )
    }
}
