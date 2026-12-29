import SwiftUI

struct AdaptiveProfile: Sendable {
    var columns: any AdaptiveColumnStrategy
    var navigation: any AdaptiveNavigationStrategy

    func wrapsAssetName(availableWidth: CGFloat) -> Bool {
        availableWidth >= 480
    }

    func placesAssetNoticeInToolbar(viewport: CGFloat) -> Bool {
        viewport > 0 && viewport < 500
    }

    func plotHeight(ideal: CGFloat, origin: CGFloat, viewport: CGFloat, controls: CGFloat) -> CGFloat {
        guard viewport > 0, origin > 0 else { return ideal }
        let minimum: CGFloat = 124
        return min(ideal, max(minimum, viewport - origin - controls - 8))
    }

    enum FormContent {
        case brief
        case detailed
    }

    private var readableWidth: CGFloat { 680 }
    private var maximumFormWidth: CGFloat { 1000 }

    func detailWidth(for content: FormContent, in geometry: GeometryProxy) -> CGFloat {
        guard content == .brief, geometry.foldX == nil else { return .infinity }
        return geometry.size.width > geometry.size.height ? maximumFormWidth : readableWidth
    }

    func formSplit(for content: FormContent, in geometry: GeometryProxy) -> AdaptiveSplit? {
        let window = geometry.adaptiveWindow
        if content == .brief, window.foldX == nil {
            guard window.width > geometry.size.height else { return nil }
            return columns.split(in: AdaptiveWindow(width: min(window.width, maximumFormWidth)))
        }
        return columns.split(in: window)
    }

    func formInset(for width: CGFloat) -> CGFloat? {
        let inset = (width - readableWidth) / 2
        return inset >= AppTheme.Spacing.pageHorizontal ? inset : nil
    }

    func listSheetHeight(rows: Int, rowHeight: CGFloat) -> CGFloat {
        let chromeHeight: CGFloat = 144
        return chromeHeight + CGFloat(rows) * rowHeight
    }

    func placesOrderActionsInForm(_ geometry: GeometryProxy) -> Bool {
        geometry.size.height > geometry.size.width && columns.split(in: geometry.adaptiveWindow) != nil
    }

    func usesCompactOrderEntry(height: CGFloat, split: AdaptiveSplit?) -> Bool {
        split == nil && height < 690
    }

    func orderEntryHeight(in size: CGSize, split: AdaptiveSplit?) -> CGFloat {
        min(size.height, split == nil ? 800 : 480)
    }
}

extension AdaptiveProfile {
    static let standard = AdaptiveProfile(
        columns: FoldAlignedColumns(),
        navigation: SideBySideNavigation()
    )

    static let singleColumn = AdaptiveProfile(
        columns: SingleColumn(),
        navigation: StackedNavigation()
    )
}

extension EnvironmentValues {
    @Entry var adaptiveProfile = AdaptiveProfile.standard

    var usesPhoneNavigationBar: Bool {
        !isListDetailExpanded && tabBarPlacement != .topBar && !hasVerticalToolbar
    }

    var prefersMultilineAssetName: Bool {
        isListDetailExpanded || tabBarPlacement == .topBar || hasVerticalToolbar
            || dynamicTypeSize > .xLarge || accessibilityReduceMotion
    }

    var expandsShortInputSheet: Bool {
        horizontalSizeClass != .regular || dynamicTypeSize.isAccessibilitySize
    }

    var prefersStackedMetrics: Bool {
        dynamicTypeSize > .xLarge || (tabBarPlacement == .topBar && isListDetailExpanded)
    }
}
