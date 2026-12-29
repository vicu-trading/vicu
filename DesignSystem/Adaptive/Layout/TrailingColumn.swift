import SwiftUI

struct TrailingColumn<Content: View>: View {
    var requiresVerticalFold = false
    @ViewBuilder let content: Content

    @Environment(\.adaptiveProfile) private var profile
    @State private var foldX: CGFloat?

    var body: some View {
        TrailingColumnLayout(foldX: foldX, strategy: profile.columns, requiresVerticalFold: requiresVerticalFold) {
            content
        }
        .onFoldChange { foldX = $0 }
    }
}

private struct TrailingColumnLayout: Layout {
    var foldX: CGFloat?
    var strategy: any AdaptiveColumnStrategy
    var requiresVerticalFold: Bool

    private func frame(width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        if requiresVerticalFold {
            guard let foldX, foldX > 0, foldX < width else { return (0, width) }
        }
        guard let split = strategy.split(in: AdaptiveWindow(width: width, foldX: foldX)) else { return (0, width) }
        return (split.trailingX, split.trailingWidth)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let column = ProposedViewSize(width: frame(width: width).width, height: proposal.height)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(column).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let column = frame(width: bounds.width)
        for subview in subviews {
            subview.place(
                at: CGPoint(x: bounds.minX + column.x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: column.width, height: bounds.height)
            )
        }
    }
}
