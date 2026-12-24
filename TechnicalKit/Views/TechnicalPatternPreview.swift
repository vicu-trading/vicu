import SwiftUI

struct TechnicalPatternPreview: View, Equatable {
    let figure: TechnicalPatternFigure

    private static let insets = FinancialChartInsets(top: 6, leading: 4, bottom: 6, trailing: 4)

    var body: some View {
        let points = figure.points
        let overlay = figure.overlay
        Canvas { context, size in
            guard size.width > 1, size.height > 1, points.count > 1 else { return }
            let coords = FinancialChartCoordinateSystem(
                canvasSize: size,
                insets: Self.insets,
                xDomain: 0...Double(points.count - 1),
                yDomain: Self.priceDomain(points, overlay: overlay)
            )
            FinancialChartOverlayRenderer.drawArea(overlay, context: context, coords: coords)
            context.stroke(
                FinancialChartPathBuilder.linePath(
                    through: points.map { coords.point(forX: $0.x, price: $0.close) },
                    interpolation: .linear
                ),
                with: .color(Color(.secondaryLabel).opacity(0.65)),
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            )
            FinancialChartOverlayRenderer.drawStrokes(overlay, context: context, coords: coords, metrics: .compact)
        }
        .accessibilityHidden(true)
    }

    private static func priceDomain(
        _ points: [FinancialChartPoint],
        overlay: FinancialChartOverlay
    ) -> ClosedRange<Double> {
        var low = points.map(\.low).min() ?? 0
        var high = points.map(\.high).max() ?? 1
        for stroke in overlay.strokes {
            for vertex in stroke.vertices where vertex.price.isFinite {
                low = min(low, vertex.price)
                high = max(high, vertex.price)
            }
        }
        for anchor in overlay.anchors where anchor.price.isFinite {
            low = min(low, anchor.price)
            high = max(high, anchor.price)
        }
        if high > low {
            let pad = (high - low) * 0.04
            return (low - pad)...(high + pad)
        }
        let pad = max(abs(low) * 0.005, 1e-6)
        return (low - pad)...(high + pad)
    }
}
