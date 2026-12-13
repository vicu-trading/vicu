import SwiftUI

struct HomeHeroSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HomeSkeletonBlock(width: 188, height: 44, fill: Color(.secondarySystemFill), cornerRadius: 14)

                HStack(spacing: 8) {
                    HomeSkeletonBlock(width: 74, height: 16, fill: Color(.secondarySystemFill), cornerRadius: 5)
                    HomeSkeletonBlock(width: 58, height: 16, fill: Color(.tertiarySystemFill), cornerRadius: 5)
                    HomeSkeletonBlock(width: 38, height: 16, fill: Color(.tertiarySystemFill), cornerRadius: 5)
                }
            }

            HomeChartSkeleton()
                .frame(height: 216)

            HStack(spacing: 12) {
                HomeRangePickerSkeleton()

                Spacer(minLength: 8)

                HomeChartModePickerSkeleton()
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeSkeletonPresentation()
    }
}

struct HomeOverviewMetricsSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            HomeSkeletonSectionHeader(titleWidth: 86)

            HStack(spacing: 0) {
                overviewCellSkeleton(titleWidth: 46, valueWidth: 68)
                Divider().padding(.vertical, 12)
                overviewCellSkeleton(titleWidth: 54, valueWidth: 72)
                Divider().padding(.vertical, 12)
                overviewCellSkeleton(titleWidth: 62, valueWidth: 64)
            }
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeSkeletonPresentation()
    }

    private func overviewCellSkeleton(titleWidth: CGFloat, valueWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HomeSkeletonBlock(width: titleWidth, height: 12, fill: Color(.tertiarySystemFill), cornerRadius: 4)
            HomeSkeletonBlock(width: valueWidth, height: 18, fill: Color(.secondarySystemFill), cornerRadius: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
    }
}

struct HomeAccountMetricsSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            HomeSkeletonSectionHeader(titleWidth: 86)

            VStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { index in
                    HomeMetricRowSkeleton(index: index)

                    if index < 3 {
                        Divider().padding(.leading, 44)
                    }
                }
            }
            .padding(.horizontal, 16)
            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeSkeletonPresentation()
    }
}

struct HomeHoldingsRingSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            HomeSkeletonSectionHeader(titleWidth: 56, countWidth: 18)

            HomeSkeletonBlock(height: 32, fill: Color(.tertiarySystemFill), cornerRadius: 9)

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color(.tertiarySystemFill), lineWidth: 16)
                        .frame(width: 176, height: 176)

                    VStack(spacing: 6) {
                        HomeSkeletonBlock(width: 44, height: 12, fill: Color(.tertiarySystemFill), cornerRadius: 4)
                        HomeSkeletonBlock(width: 78, height: 28, fill: Color(.secondarySystemFill), cornerRadius: 7)
                        HomeSkeletonBlock(width: 60, height: 14, fill: Color(.tertiarySystemFill), cornerRadius: 4)
                    }
                }
                .frame(width: 200, height: 200)
                .padding(.top, 20)
                .padding(.bottom, 4)

                VStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { index in
                        HomeHoldingsRingRowSkeleton(index: index)

                        if index < 2 {
                            Divider().padding(.leading, 64)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeSkeletonPresentation()
    }
}

struct OrdersLockedSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HomeSkeletonBlock(height: 36, fill: Color(.tertiarySystemFill), cornerRadius: 10)
            HomeOrderRowsSkeleton(rowCount: 11, isNeutral: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeSkeletonPresentation()
    }
}

struct HomeRecentOrdersSummarySkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            HomeSkeletonSectionHeader(titleWidth: 128, countWidth: 18)
            HomeOrderRowsSkeleton(rowCount: 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeSkeletonPresentation()
    }
}

struct HomeChartSkeleton: View {
    var body: some View {
        ZStack {
            HomeChartSkeletonArea()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.primary.opacity(0.10),
                            Color.primary.opacity(0.01)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            HomeChartSkeletonLine()
                .stroke(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HomeMetricRowSkeleton: View {
    let index: Int

    var body: some View {
        HStack(spacing: 14) {
            HomeSkeletonBlock(width: 24, height: 24, fill: Color(.tertiarySystemFill), cornerRadius: 8)
                .frame(width: 30)

            HomeSkeletonBlock(width: titleWidth, height: 16, fill: Color(.secondarySystemFill), cornerRadius: 5)

            Spacer(minLength: 12)

            HomeSkeletonBlock(width: valueWidth, height: 18, fill: Color(.secondarySystemFill), cornerRadius: 5)
        }
        .padding(.vertical, AppTheme.Spacing.rowVertical)
    }

    private var titleWidth: CGFloat {
        [104, 58, 132, 136][index % 4]
    }

    private var valueWidth: CGFloat {
        [112, 88, 104, 78][index % 4]
    }
}

private struct HomeHoldingsRingRowSkeleton: View {
    let index: Int

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(.tertiarySystemFill))
                .frame(width: 8, height: 8)

            HomeSkeletonBlock(width: 32, height: 32, fill: Color(.secondarySystemFill), cornerRadius: 9)

            VStack(alignment: .leading, spacing: 5) {
                HomeSkeletonBlock(width: [54, 46, 62][index % 3], height: 16, fill: Color(.secondarySystemFill), cornerRadius: 5)
                HomeSkeletonBlock(width: [68, 56, 74][index % 3], height: 12, fill: Color(.tertiarySystemFill), cornerRadius: 4)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 5) {
                HomeSkeletonBlock(width: [46, 52, 42][index % 3], height: 16, fill: Color(.secondarySystemFill), cornerRadius: 5)
                HomeSkeletonBlock(width: [58, 48, 62][index % 3], height: 12, fill: Color(.tertiarySystemFill), cornerRadius: 4)
            }

            HomeSkeletonBlock(width: 10, height: 13, fill: Color(.tertiarySystemFill), cornerRadius: 4)
        }
        .frame(minHeight: 56)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HomeOrderRowsSkeleton: View {
    let rowCount: Int
    var isNeutral = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<rowCount, id: \.self) { index in
                HomeOrderRowSkeleton(index: index, isNeutral: isNeutral)

                if index < rowCount - 1 {
                    Divider()
                }
            }
        }
        .padding(.horizontal, 16)
        .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }
}

private struct HomeOrderRowSkeleton: View {
    let index: Int
    var isNeutral = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    HomeSkeletonBlock(width: [52, 44, 58][index % 3], height: 18, fill: Color(.secondarySystemFill), cornerRadius: 5)
                    HomeSkeletonBlock(width: [34, 38, 32][index % 3], height: 15, fill: sideFill, cornerRadius: 5)
                }

                HomeSkeletonBlock(width: [116, 136, 104][index % 3], height: 13, fill: Color(.tertiarySystemFill), cornerRadius: 4)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 7) {
                HomeSkeletonBlock(width: [56, 72, 64][index % 3], height: 15, fill: statusFill, cornerRadius: 5)
                HomeSkeletonBlock(width: [48, 42, 50][index % 3], height: 12, fill: Color(.tertiarySystemFill), cornerRadius: 4)
            }

            HomeSkeletonBlock(width: 10, height: 13, fill: Color(.tertiarySystemFill), cornerRadius: 4)
        }
        .padding(.vertical, AppTheme.Spacing.rowVertical)
    }

    private var sideFill: Color {
        if isNeutral {
            return Color(.tertiarySystemFill)
        }
        return index.isMultiple(of: 2) ? AppTheme.ColorToken.positive.opacity(0.14) : AppTheme.ColorToken.negative.opacity(0.14)
    }

    private var statusFill: Color {
        if isNeutral {
            return Color(.tertiarySystemFill)
        }
        return [AppTheme.ColorToken.positive.opacity(0.14), AppTheme.ColorToken.warning.opacity(0.16), Color(.tertiarySystemFill)][index % 3]
    }
}

private struct HomeRangePickerSkeleton: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<6, id: \.self) { index in
                HomeSkeletonBlock(width: 42, height: 30, fill: index == 0 ? Color.primary.opacity(0.14) : Color(.secondarySystemFill), cornerRadius: 15)
            }
        }
    }
}

private struct HomeChartModePickerSkeleton: View {
    var body: some View {
        HomeSkeletonBlock(width: 34, height: 30, fill: Color(.secondarySystemFill), cornerRadius: 15)
    }
}

private struct HomeSkeletonSectionHeader: View {
    let titleWidth: CGFloat
    var countWidth: CGFloat? = nil

    var body: some View {
        HStack(spacing: 8) {
            HomeSkeletonBlock(width: titleWidth, height: 17, fill: Color(.tertiarySystemFill), cornerRadius: 5)

            Spacer(minLength: 12)

            if let countWidth {
                HomeSkeletonBlock(width: countWidth, height: 15, fill: Color(.tertiarySystemFill), cornerRadius: 5)
            }

            HomeSkeletonBlock(width: 10, height: 13, fill: Color(.tertiarySystemFill), cornerRadius: 4)
        }
    }
}

private struct HomeSkeletonBlock: View {
    let width: CGFloat?
    let height: CGFloat
    let fill: Color
    let cornerRadius: CGFloat

    init(width: CGFloat? = nil, height: CGFloat, fill: Color, cornerRadius: CGFloat? = nil) {
        self.width = width
        self.height = height
        self.fill = fill
        self.cornerRadius = cornerRadius ?? height / 2
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(fill)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
    }
}

private struct HomeChartSkeletonLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let points = chartPoints(in: rect)

        guard let firstPoint = points.first else {
            return path
        }

        path.move(to: firstPoint)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }

        return path
    }
}

private struct HomeChartSkeletonArea: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let points = chartPoints(in: rect)

        guard let firstPoint = points.first, let lastPoint = points.last else {
            return path
        }

        path.move(to: CGPoint(x: firstPoint.x, y: rect.maxY))
        path.addLine(to: firstPoint)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        path.addLine(to: CGPoint(x: lastPoint.x, y: rect.maxY))
        path.closeSubpath()

        return path
    }
}

private func chartPoints(in rect: CGRect) -> [CGPoint] {
    [
        CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.58),
        CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.50),
        CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.63),
        CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.45),
        CGPoint(x: rect.minX + rect.width * 0.48, y: rect.minY + rect.height * 0.52),
        CGPoint(x: rect.minX + rect.width * 0.60, y: rect.minY + rect.height * 0.36),
        CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.42),
        CGPoint(x: rect.minX + rect.width * 0.84, y: rect.minY + rect.height * 0.30),
        CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.24)
    ]
}

private extension View {
    func homeSkeletonPresentation() -> some View {
        redacted(reason: .placeholder)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#Preview("Home Skeletons") {
    ScrollView {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.section) {
            HomeHeroSkeleton()
            HomeAccountMetricsSkeleton()
            HomeHoldingsRingSkeleton()
            HomeRecentOrdersSummarySkeleton()
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, AppTheme.Spacing.pageTop)
    }
    .background(AppTheme.ColorToken.pageBackground)
}
