import SwiftUI

extension MarketDirection {
    static func money(_ amount: Decimal?, precision: BrokerPrecision = AppPrecision.current) -> Self {
        guard let amount, !amount.isNaN else { return .flat }
        return Self(AppPrecision.truncateMoney(amount, precision: precision))
    }

    static func percentRatio(
        _ ratio: Decimal?,
        fractionLength: Int? = nil,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Self {
        guard let ratio, !ratio.isNaN else { return .flat }
        return Self(AppPrecision.truncatePercentRatio(ratio, fractionLength: fractionLength, precision: precision))
    }

    static func percentPoints(_ percent: Double?) -> Self {
        percentRatio(AppPrecision.decimal(from: percent.map { MarketHeatPalette.normalizedPercent($0) / 100 }))
    }

    static func priceChange(amount: Decimal?, ratio: Decimal?, fractionLength: Int? = nil) -> Self {
        let direction = money(amount)
        return direction == .flat ? percentRatio(ratio, fractionLength: fractionLength) : direction
    }

    static func priceChange(amount: Double?, ratio: Double?) -> Self {
        priceChange(amount: AppPrecision.decimal(from: amount), ratio: AppPrecision.decimal(from: ratio))
    }
}

extension MarketColorMode {
    func money(_ amount: Decimal?, neutral: Color = .secondary) -> Color {
        color(for: .money(amount), neutral: neutral)
    }

    func money(_ amount: Double?, neutral: Color = .secondary) -> Color {
        money(AppPrecision.decimal(from: amount), neutral: neutral)
    }

    func percentRatio(_ ratio: Double?, neutral: Color = .secondary) -> Color {
        color(for: .percentRatio(AppPrecision.decimal(from: ratio)), neutral: neutral)
    }

    func percentPoints(_ percent: Double?, neutral: Color = .secondary) -> Color {
        color(for: .percentPoints(percent), neutral: neutral)
    }

    func priceChange(amount: Double?, ratio: Double?, neutral: Color = .secondary) -> Color {
        color(for: .priceChange(amount: amount, ratio: ratio), neutral: neutral)
    }
}

struct MarketHeatPalette {
    struct RGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double

        func mixed(with other: RGB, amount: Double) -> RGB {
            RGB(
                red: red + (other.red - red) * amount,
                green: green + (other.green - green) * amount,
                blue: blue + (other.blue - blue) * amount
            )
        }

        var color: Color {
            Color(red: red / 255, green: green / 255, blue: blue / 255)
        }

        var contrastAgainstWhite: Double {
            func linearize(_ channel: Double) -> Double {
                let srgb = channel / 255.0
                return srgb <= 0.03928 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
            return 1.05 / (luminance + 0.05)
        }
    }

    static let label = Color.white

    static let stepCount = 5

    let separator: Color
    private let upSteps: [RGB]
    private let downSteps: [RGB]
    private let flat: RGB
    private let overflow: RGB

    init(colorScheme: ColorScheme, market: MarketColorMode) {
        let green: [RGB]
        let red: [RGB]
        switch colorScheme {
        case .dark:
            green = [
                RGB(red: 44, green: 74, blue: 60),
                RGB(red: 38, green: 92, blue: 62),
                RGB(red: 30, green: 108, blue: 62),
                RGB(red: 20, green: 122, blue: 58),
                RGB(red: 15, green: 132, blue: 57)
            ]
            red = [
                RGB(red: 92, green: 54, blue: 52),
                RGB(red: 124, green: 52, blue: 48),
                RGB(red: 156, green: 50, blue: 44),
                RGB(red: 188, green: 48, blue: 40),
                RGB(red: 217, green: 48, blue: 37)
            ]
            flat = RGB(red: 70, green: 73, blue: 79)
            overflow = RGB(red: 70, green: 73, blue: 79)
            separator = Color.black.opacity(0.32)
        default:
            green = [
                RGB(red: 86, green: 124, blue: 104),
                RGB(red: 52, green: 128, blue: 84),
                RGB(red: 20, green: 124, blue: 60),
                RGB(red: 10, green: 106, blue: 48),
                RGB(red: 4, green: 86, blue: 38)
            ]
            red = [
                RGB(red: 158, green: 104, blue: 98),
                RGB(red: 176, green: 84, blue: 76),
                RGB(red: 200, green: 56, blue: 46),
                RGB(red: 176, green: 38, blue: 30),
                RGB(red: 146, green: 26, blue: 22)
            ]
            flat = RGB(red: 108, green: 113, blue: 121)
            overflow = RGB(red: 108, green: 113, blue: 121)
            separator = Color.white.opacity(0.30)
        }
        upSteps = market.rising(green: green, red: red)
        downSteps = market.falling(green: green, red: red)
    }

    static func normalizedPercent(_ changePercent: Double) -> Double {
        guard changePercent.isFinite else {
            return 0
        }

        let rounded = (changePercent * 100).rounded() / 100
        return rounded == 0 ? 0 : rounded
    }

    static func step(changePercent: Double, smallestMove: Double, largestMove: Double) -> Int {
        let span = largestMove - smallestMove
        guard span > 0, span.isFinite else {
            return stepCount / 2
        }

        let position = min(max((abs(changePercent) - smallestMove) / span, 0), 1)
        return min(Int(position * Double(stepCount)), stepCount - 1)
    }

    func rgb(changePercent: Double?, smallestMove: Double, largestMove: Double) -> RGB {
        guard let changePercent else {
            return overflow
        }

        let normalized = Self.normalizedPercent(changePercent)
        guard normalized != 0 else {
            return flat
        }

        let step = Self.step(changePercent: changePercent, smallestMove: smallestMove, largestMove: largestMove)
        return normalized > 0 ? upSteps[step] : downSteps[step]
    }

    func fill(changePercent: Double?, smallestMove: Double, largestMove: Double) -> Color {
        rgb(changePercent: changePercent, smallestMove: smallestMove, largestMove: largestMove).color
    }
}
