import SwiftUI

extension View {
    func groupedRowBackground(isFirst: Bool, isLast: Bool) -> some View {
        let radius = AppTheme.CornerRadius.groupedSurface
        return background(
            AppTheme.ColorToken.groupedSurface,
            in: UnevenRoundedRectangle(
                topLeadingRadius: isFirst ? radius : 0,
                bottomLeadingRadius: isLast ? radius : 0,
                bottomTrailingRadius: isLast ? radius : 0,
                topTrailingRadius: isFirst ? radius : 0,
                style: .continuous
            )
        )
    }
}
