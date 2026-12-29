import SwiftUI

struct WatchlistsLoadingView: View {
    @Environment(\.usesSidebarControls) private var usesSidebarControls

    var body: some View {
        VStack(spacing: 0) {
            if !usesSidebarControls {
                WatchlistTabsSkeleton()
            }

            WatchlistListHeaderSkeleton()
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal + 4)

            List {
                Section {
                    ForEach(0..<6, id: \.self) { index in
                        WatchlistAssetRowSkeleton(index: index)
                            .listRowInsets(usesSidebarControls ? AppTheme.Spacing.sidebarAssetRowInsets : AppTheme.Spacing.assetRowInsets)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 4, for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct WatchlistTabsSkeleton: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { index in
                    WatchlistTabSkeleton(index: index)
                }
            }
            .pagePadding()
        }
        .overflowsPageMargins()
        .padding(.top, WatchlistChipMetrics.barTopPadding)
    }
}

private struct WatchlistTabSkeleton: View {
    let index: Int

    var body: some View {
        HStack(spacing: 6) {
            if index == 0 {
                Image(systemName: "heart.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }

            WatchlistsSkeletonBlock(width: titleWidth, height: 14, fill: Color(.secondarySystemFill), cornerRadius: 5)
        }
        .padding(.horizontal, 14)
        .frame(height: WatchlistChipMetrics.height)
        .background(AppTheme.ColorToken.groupedSurface, in: Capsule())
        .frame(minHeight: WatchlistChipMetrics.hitHeight)
    }

    private var titleWidth: CGFloat {
        [68, 56, 78, 52][index % 4]
    }
}

private struct WatchlistListHeaderSkeleton: View {
    var body: some View {
        HStack(spacing: 12) {
            WatchlistsSkeletonBlock(width: 64, height: 12, fill: Color(.tertiarySystemFill), cornerRadius: 4)
                .frame(maxWidth: .infinity, alignment: .leading)

            WatchlistsSkeletonBlock(width: 64, height: 12, fill: Color(.secondarySystemFill), cornerRadius: 4)
        }
        .frame(minHeight: 44)
    }
}

private struct WatchlistAssetRowSkeleton: View {
    let index: Int

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(.tertiarySystemFill))
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 5) {
                WatchlistsSkeletonBlock(width: symbolWidth, height: 15, fill: Color(.secondarySystemFill), cornerRadius: 5)
                WatchlistsSkeletonBlock(width: nameWidth, height: 11, fill: Color(.tertiarySystemFill), cornerRadius: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 5) {
                WatchlistsSkeletonBlock(width: 58, height: 15, fill: Color(.secondarySystemFill), cornerRadius: 5)
                WatchlistsSkeletonBlock(width: 48, height: 11, fill: Color(.tertiarySystemFill), cornerRadius: 4)
            }
        }
        .frame(minHeight: 52)
    }

    private var symbolWidth: CGFloat {
        [50, 44, 56, 42, 62, 48][index % 6]
    }

    private var nameWidth: CGFloat {
        [136, 172, 118, 152, 108, 160][index % 6]
    }
}

private struct WatchlistsSkeletonBlock: View {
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

#Preview("Watchlists Skeleton") {
    NavigationStack {
        WatchlistsLoadingView()
            .background(AppTheme.ColorToken.pageBackground)
            .navigationTitle("自选列表")
            .navigationBarTitleDisplayMode(.inline)
    }
}
