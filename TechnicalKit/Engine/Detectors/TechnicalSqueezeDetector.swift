import Foundation

struct TechnicalSqueezeDetector: TechnicalPatternDetector {
    private static let lookback = 125
    private static let maximumAge = 3
    private static let rank = 0.02
    private static let visibleBars = 60

    func detect(in context: TechnicalContext) -> [TechnicalPattern] {
        [squeeze(in: context.series)].compactMap { $0 }
    }

    private func squeeze(in series: TechnicalSeries) -> TechnicalPattern? {
        let bands = TechnicalIndicators.bollingerBands(series.closes)
        let widths = bands.compactMap { $0?.relativeWidth }
        guard widths.count >= Self.lookback else { return nil }
        let window = widths.suffix(Self.lookback).sorted()
        guard series.range > 0, (window.last ?? 0) > 0 else { return nil }
        let threshold = window[Int(Double(window.count) * Self.rank)]
        let recent = (series.lastIndex - Self.maximumAge + 1)...series.lastIndex
        guard let tightest = recent.last(where: { (bands[$0]?.relativeWidth ?? .infinity) <= threshold }),
              let band = bands[tightest],
              band.relativeWidth > 1e-6 else { return nil }

        let breakout = ((tightest + 1)..<(series.lastIndex + 1)).first {
            series.closes[$0] > band.upper || series.closes[$0] < band.lower
        }
        let stage: TechnicalPatternStage = breakout.map {
            series.closes[$0] > band.upper ? .brokeUp(index: $0) : .brokeDown(index: $0)
        } ?? .forming
        let start = max(series.lastIndex - Self.visibleBars, 19)
        let upper = (start...series.lastIndex).compactMap { index in
            bands[index].map { TechnicalPoint(index: index, price: $0.upper) }
        }
        let lower = (start...series.lastIndex).compactMap { index in
            bands[index].map { TechnicalPoint(index: index, price: $0.lower) }
        }
        return TechnicalPattern(
            kind: .bollingerSqueeze,
            stage: stage,
            span: start...series.lastIndex,
            lines: [.init(role: .outline, points: upper), .init(role: .outline, points: lower)],
            area: upper + lower.reversed(),
            anchors: [],
            levels: [
                .init(kind: .resistance, price: band.upper),
                .init(kind: .support, price: band.lower)
            ],
            quality: 0.5
        )
    }
}
