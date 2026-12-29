import CoreGraphics

struct AdaptiveSidebarWidth: Equatable, Sendable {
    var min: CGFloat = 300
    var ideal: CGFloat = 380
    var max: CGFloat = 480

    func fitting(_ windowWidth: CGFloat, largeText: Bool) -> Self {
        let contentWidth: CGFloat = largeText ? 356 : 328
        let minimumDetailWidth: CGFloat = 440
        let limit = Swift.max(min, Swift.min(max, windowWidth - minimumDetailWidth))
        let requested = Swift.max(contentWidth, (windowWidth * 0.36).rounded())
        return Self(min: min, ideal: Swift.min(requested, ideal, limit), max: limit)
    }
}

protocol AdaptiveNavigationStrategy: Sendable {
    var sidebarWidth: AdaptiveSidebarWidth { get }

    func showsListAndDetail(width: CGFloat) -> Bool
}

struct SideBySideNavigation: AdaptiveNavigationStrategy {
    var minWidth: CGFloat = 780
    var sidebarWidth = AdaptiveSidebarWidth()

    func showsListAndDetail(width: CGFloat) -> Bool {
        width >= minWidth
    }
}

struct StackedNavigation: AdaptiveNavigationStrategy {
    var sidebarWidth = AdaptiveSidebarWidth()

    func showsListAndDetail(width: CGFloat) -> Bool {
        false
    }
}
