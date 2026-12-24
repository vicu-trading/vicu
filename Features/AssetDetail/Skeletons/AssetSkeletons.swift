import SwiftUI

struct OptionsChainSkeleton: View {
    let rowCount: Int

    init(rowCount: Int = 6) {
        self.rowCount = rowCount
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<rowCount, id: \.self) { index in
                    OptionsChainSkeletonRow(index: index)

                    if index < rowCount - 1 {
                        Divider()
                    }
                }
            }
            .padding(.top, 4)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct OptionsChainSkeletonRow: View {
    let index: Int

    private let columns = [
        GridItem(.flexible(minimum: 62), spacing: 10),
        GridItem(.flexible(minimum: 62), spacing: 10),
        GridItem(.flexible(minimum: 62), spacing: 10),
        GridItem(.flexible(minimum: 62), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    AssetSkeletonCapsule(width: titleWidth, height: 18, fill: Color(.secondarySystemFill), cornerRadius: 5)
                    AssetSkeletonCapsule(width: subtitleWidth, height: 13, fill: Color(.tertiarySystemFill), cornerRadius: 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                AssetSkeletonCapsule(width: 48, height: 24, fill: badgeTint.opacity(0.12))
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(0..<8, id: \.self) { metricIndex in
                    VStack(alignment: .leading, spacing: 5) {
                        AssetSkeletonCapsule(width: metricTitleWidth(for: metricIndex), height: 10, fill: Color(.tertiarySystemFill), cornerRadius: 3)
                        AssetSkeletonCapsule(width: metricValueWidth(for: metricIndex), height: 15, fill: Color(.secondarySystemFill), cornerRadius: 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            AssetSkeletonCapsule(width: 42, height: 11, fill: Color(.tertiarySystemFill), cornerRadius: 4)
        }
        .padding(.vertical, 14)
    }

    private var titleWidth: CGFloat {
        [210, 198, 224, 206, 216, 194][index % 6]
    }

    private var subtitleWidth: CGFloat {
        [138, 126, 148, 132, 154, 118][index % 6]
    }

    private var badgeTint: Color {
        index.isMultiple(of: 2) ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    private func metricTitleWidth(for metricIndex: Int) -> CGFloat {
        [22, 24, 24, 28, 18, 34, 34, 26][metricIndex % 8]
    }

    private func metricValueWidth(for metricIndex: Int) -> CGFloat {
        [68, 62, 66, 60, 36, 44, 42, 28][(metricIndex + index) % 8]
    }
}

struct AssetSkeletonCapsule: View {
    let width: CGFloat?
    let height: CGFloat
    let fill: Color
    let cornerRadius: CGFloat?

    init(width: CGFloat? = nil, height: CGFloat, fill: Color, cornerRadius: CGFloat? = nil) {
        self.width = width
        self.height = height
        self.fill = fill
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius ?? height / 2, style: .continuous)
            .fill(fill)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
    }
}

#Preview("Options Chain") {
    OptionsChainSkeleton(rowCount: 5)
        .background(Color(.systemBackground))
}
