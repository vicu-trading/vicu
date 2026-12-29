import SwiftUI

struct OptionDetailSkeleton: View {
    var body: some View {
        AdaptiveColumns(spacing: 20) {
            VStack(alignment: .leading, spacing: 9) {
                AssetSkeletonCapsule(width: 230, height: 22, fill: Color(.secondarySystemFill), cornerRadius: 6)
                AssetSkeletonCapsule(width: 160, height: 14, fill: Color(.tertiarySystemFill), cornerRadius: 5)
                AssetSkeletonCapsule(width: 240, height: 28, fill: Color(.tertiarySystemFill))
            }
            .adaptiveColumn(.leading)

            AssetSkeletonCapsule(width: 150, height: 48, fill: Color(.secondarySystemFill), cornerRadius: 16)
                .adaptiveColumn(.leading)

            OptionChartLoadingBackground(tint: .secondary)
                .frame(height: 244)
                .adaptiveColumn(.leading)

            LazyVGrid(columns: AssetDetailGrid.twoColumns, spacing: 12) {
                ForEach(0..<8, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        AssetSkeletonCapsule(width: [56, 68, 44, 62][index % 4], height: 11, fill: Color(.tertiarySystemFill), cornerRadius: 4)
                        AssetSkeletonCapsule(width: [82, 74, 96, 58][index % 4], height: 17, fill: Color(.secondarySystemFill), cornerRadius: 5)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(AppTheme.ColorToken.plainSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .adaptiveColumn(.trailing)
        }
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct OptionChartLoadingBackground: View {
    let tint: Color

    var body: some View {
        ZStack {
            Color(.systemBackground)

            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.08))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#Preview("Option Detail Skeleton") {
    ScrollView {
        OptionDetailSkeleton()
            .padding(20)
    }
    .background(Color(.systemBackground))
}
