import SwiftUI

@MainActor
enum FinancialChartOverlayRenderer {
    struct Metrics {
        let lineWidth: CGFloat
        let anchorDiameter: CGFloat

        static let regular = Metrics(lineWidth: 1.6, anchorDiameter: 7)
        static let compact = Metrics(lineWidth: 1.5, anchorDiameter: 5)
    }

    private static let clipOutset: CGFloat = 5
    private static let areaOpacity: Double = 0.07

    static func drawArea(
        _ overlay: FinancialChartOverlay,
        context: GraphicsContext,
        coords: FinancialChartCoordinateSystem
    ) {
        guard overlay.area.count >= 3 else { return }
        var path = Path()
        path.addLines(points(overlay.area, coords: coords))
        path.closeSubpath()
        clipped(context, coords: coords).fill(path, with: .color(Color.primary.opacity(areaOpacity)))
    }

    static func drawStrokes(
        _ overlay: FinancialChartOverlay,
        context: GraphicsContext,
        coords: FinancialChartCoordinateSystem,
        metrics: Metrics = .regular
    ) {
        let context = clipped(context, coords: coords)
        for stroke in overlay.strokes where stroke.vertices.count >= 2 {
            var path = Path()
            path.addLines(points(stroke.vertices, coords: coords))
            let isDashed = stroke.style == .dashed
            context.stroke(
                path,
                with: .color(stroke.style == .primary ? Color.primary : Color(.secondaryLabel)),
                style: StrokeStyle(
                    lineWidth: isDashed ? 1 : metrics.lineWidth,
                    lineCap: .round,
                    lineJoin: .round,
                    dash: isDashed ? [4, 4] : []
                )
            )
        }
        for center in points(overlay.anchors, coords: coords) {
            let radius = metrics.anchorDiameter / 2
            let dot = Path(ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: metrics.anchorDiameter,
                height: metrics.anchorDiameter
            ))
            context.fill(dot, with: .color(AppTheme.ColorToken.groupedSurface))
            context.stroke(dot, with: .color(.primary), lineWidth: metrics.lineWidth)
        }
    }

    private static func clipped(
        _ context: GraphicsContext,
        coords: FinancialChartCoordinateSystem
    ) -> GraphicsContext {
        var context = context
        context.clip(to: Path(coords.plotRect.insetBy(dx: -clipOutset, dy: -clipOutset)))
        return context
    }

    private static func points(
        _ vertices: [FinancialChartOverlay.Vertex],
        coords: FinancialChartCoordinateSystem
    ) -> [CGPoint] {
        vertices.map { coords.point(forX: $0.x, price: $0.price) }
    }
}
