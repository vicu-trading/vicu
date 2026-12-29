import SwiftUI

struct TechnicalPatternCarousel: View {
    let snapshot: TechnicalSnapshot
    let open: (TechnicalPattern) -> Void

    @State private var visiblePatternID: TechnicalPattern.ID?

    private static let visibleFraction: CGFloat = 0.74

    var body: some View {
        if snapshot.patterns.count == 1, let pattern = snapshot.patterns.first {
            card(pattern)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppTheme.Spacing.group) {
                    ForEach(snapshot.patterns) { pattern in
                        card(pattern)
                            .containerRelativeFrame(.horizontal) { width, _ in width * Self.visibleFraction }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $visiblePatternID, anchor: .leading)
            .pageContentMargins()
            .pageBleed()
        }
    }

    private func card(_ pattern: TechnicalPattern) -> some View {
        TechnicalPatternCard(pattern: pattern, bars: snapshot.bars) { open(pattern) }
    }
}
