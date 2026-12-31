import SwiftUI

extension EnvironmentValues {
    @Entry var isListDetailExpanded = false
    @Entry var isExpandedSidebar = false
    @Entry var isDetailBehindList = false
    @Entry var listColumnWidth: CGFloat = 0
    @Entry var placesControlsBelowTabs = false
    @Entry var usesSidebarControls = false
    @Entry var canUpdateDetailSelection = false
}

struct ListDetailSplit<Route: Hashable, Sidebar: View, Destination: View, Placeholder: View>: View {
    @Binding var path: [Route]
    var prefersSidebarWhenCompact = false
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let destination: (Route) -> Destination
    @ViewBuilder let placeholder: () -> Placeholder

    @Environment(\.adaptiveProfile) private var profile
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.tabBarPlacement) private var tabBarPlacement
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isReturningToList = false
    @State private var expandedRoot: Route?
    @State private var sidebarIsVisible = false
    @State private var visibleRoot: Route?
    @State private var hidesRootBackButton = false
    @State private var detailNavigation = SplitDetailNavigation()

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let isExpanded = sizeClass == .regular && profile.navigation.showsListAndDetail(width: width)
            splitView(width: width, isExpanded: isExpanded)
                .padding(.top, tabBarPlacement == .topBar ? -proxy.safeAreaInsets.top : 0)
        }
    }

    private func splitView(width: CGFloat, isExpanded: Bool) -> some View {
        let navigation = profile.navigation
        let usesSidebarControls = isExpanded && tabBarPlacement == .topBar
        let sidebarWidth = usesSidebarControls
            ? navigation.sidebarWidth.fitting(width, largeText: typeSize > .large)
            : navigation.sidebarWidth

        let showsSidebar = path.isEmpty || (prefersSidebarWhenCompact && path.count == 1 && expandedRoot == path.first)
        let targetColumn: NavigationSplitViewColumn = showsSidebar ? .sidebar : .detail
        let compactColumn: NavigationSplitViewColumn = isReturningToList ? .sidebar : targetColumn
        let preferredColumn = Binding {
            isExpanded || hidesRootBackButton ? targetColumn : compactColumn
        } set: { column in
            guard !isExpanded, !hidesRootBackButton else { return }
            isReturningToList = column == .sidebar && targetColumn != .sidebar
        }
        return NavigationSplitView(columnVisibility: .constant(.all), preferredCompactColumn: preferredColumn) {
            sidebar()
                .verticalBarsDisabled()
                .background {
                    if tabBarPlacement == .topBar {
                        SplitTabInsets().allowsHitTesting(false)
                    }
                }
                .environment(\.usesSidebarControls, usesSidebarControls)
                .environment(\.isExpandedSidebar, isExpanded)
                .environment(\.canUpdateDetailSelection, isExpanded && path.count == 1 && visibleRoot == path.first)
                .onAppear { sidebarIsVisible = true }
                .onDisappear { sidebarIsVisible = false }
                .containerBackground(AppTheme.ColorToken.pageBackground, for: .navigationSplitView)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(
                    min: sidebarWidth.min,
                    ideal: sidebarWidth.ideal,
                    max: sidebarWidth.max
                )
        } detail: {
            NavigationStack(path: detailPath) {
                detailRoot(isExpanded: isExpanded)
                    .navigationBarBackButtonHidden(hidesRootBackButton)
                    .navigationDestination(for: Route.self, destination: destination)
            }
            .environment(\.isDetailBehindList, !isExpanded && showsSidebar)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: path.first) { previous, current in
            if isExpanded || current == nil { expandedRoot = current }
            guard isExpanded, let previous, current != nil, path.count == 1 else { return }
            detailNavigation.returnToRoot(for: previous)
        }
        .transformEnvironment(\.horizontalSizeClass) { value in
            if !isExpanded { value = .compact }
        }
        .environment(\.isListDetailExpanded, isExpanded)
        .environment(\.listColumnWidth, isExpanded ? sidebarWidth.ideal : width)
        .environment(\.placesControlsBelowTabs, !isExpanded && tabBarPlacement == .topBar)
        .task(id: isExpanded) {
            if isExpanded {
                isReturningToList = false
                expandedRoot = path.first
            } else if hidesRootBackButton {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
            }
            hidesRootBackButton = isExpanded
        }
        .onChange(of: targetColumn) {
            isReturningToList = false
        }
        .onChange(of: sidebarIsVisible && !isExpanded && !hidesRootBackButton && compactColumn == .sidebar) { _, returned in
            guard returned, !path.isEmpty else { return }
            if path.count > 1 {
                isReturningToList = false
            } else {
                path.removeAll()
            }
        }
    }

    @ViewBuilder
    private func detailRoot(isExpanded: Bool) -> some View {
        if let route = path.first {
            destination(route)
                .background(SplitDetailRoot(navigation: detailNavigation, selection: route))
                .toolbar(.visible, for: .navigationBar)
                .onAppear { visibleRoot = route }
                .onDisappear {
                    if visibleRoot == route { visibleRoot = nil }
                }
                .id(route)
        } else if isExpanded {
            placeholder()
        } else {
            Color.clear
        }
    }

    private var detailPath: Binding<[Route]> {
        let selection = path.first
        return Binding {
            path.first == selection ? Array(path.dropFirst()) : []
        } set: { tail in
            guard let root = selection, root == path.first, !path.dropFirst().elementsEqual(tail) else { return }
            path = [root] + tail
        }
    }
}

private struct AdaptiveDetailTitle: ViewModifier {
    @Environment(\.placesControlsBelowTabs) private var placesControlsBelowTabs
    let mode: NavigationBarItem.TitleDisplayMode

    func body(content: Content) -> some View {
        content.navigationBarTitleDisplayMode(placesControlsBelowTabs ? .large : mode)
    }
}

extension View {
    func adaptiveDetailTitle(_ mode: NavigationBarItem.TitleDisplayMode = .inline) -> some View {
        modifier(AdaptiveDetailTitle(mode: mode))
    }
}

@MainActor
final class FormViewport {
    static let endMarker = "end"
    private let startsAtBottom: Bool
    var rows: [String: CGFloat] = [:]
    var target: (id: String, anchor: UnitPoint)?
    var isInteracting = false
    private(set) var isAtEnd = false

    init(startsAtBottom: Bool = false) {
        self.startsAtBottom = startsAtBottom
    }

    func rememberNavigationSource(_ id: String) {
        isInteracting = false
        if let end = rows[Self.endMarker], end <= 1 {
            isAtEnd = true
            target = (Self.endMarker, .top)
        } else {
            isAtEnd = false
            target = (id, UnitPoint(x: 0.5, y: min(1, max(0, rows[id] ?? 0.5))))
        }
    }

    func remember(_ geometry: ScrollGeometry, anchorsEndOnResize: Bool) {
        guard geometry.containerSize.height > 0 else { return }
        isAtEnd = false
        if geometry.visibleRect.minY + geometry.contentInsets.top <= 1 {
            target = startsAtBottom ? rows.min(by: { $0.value < $1.value }).map { ($0.key, .top) } : nil
        } else if geometry.visibleRect.maxY + 1 >= geometry.contentSize.height + geometry.contentInsets.bottom ||
                    (anchorsEndOnResize && geometry.contentOffset.y + 1 >= AdaptiveScrollRange(geometry).maximumOffset) {
            isAtEnd = !startsAtBottom
            target = startsAtBottom ? nil : (Self.endMarker, .top)
        } else if let row = rows.min(by: { abs($0.value - 0.5) < abs($1.value - 0.5) }) {
            target = (row.key, UnitPoint(x: 0.5, y: min(1, max(0, row.value))))
        }
    }
}

private extension EnvironmentValues {
    @Entry var formViewport: FormViewport?
}

private struct FormPositionMarker: ViewModifier {
    @Environment(\.formViewport) private var viewport
    let id: String

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat?.self) { proxy in
                guard let bounds = proxy.bounds(of: .scrollView), bounds.height > 0 else { return nil }
                return (proxy.size.height / 2 - bounds.minY) / bounds.height
            } action: { y in
                viewport?.rows[id] = y
            }
            .onDisappear { viewport?.rows[id] = nil }
            .id(id)
    }
}

private struct AdaptiveScrollRange: Equatable {
    let size: CGSize
    let topInset: CGFloat
    let maximumOffset: CGFloat

    var width: CGFloat { size.width }

    init(_ geometry: ScrollGeometry) {
        size = geometry.containerSize
        topInset = geometry.contentInsets.top
        maximumOffset = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height
    }
}

@MainActor
private final class ResizeSettling {
    private var resizedAt: ContinuousClock.Instant?

    func follows(_ before: AdaptiveScrollRange, _ after: AdaptiveScrollRange) -> Bool {
        if before.size != after.size {
            resizedAt = .now
            return true
        }
        guard let resizedAt else { return false }
        return resizedAt.duration(to: .now) < .seconds(1)
    }
}

private struct AdaptiveListEnd<ID: Hashable>: ViewModifier {
    let lastID: ID?
    let keepsLastRowVisible: Bool
    @State private var pinnedID: ID?
    @State private var visibleRange: AdaptiveScrollRange?
    @State private var settling = ResizeSettling()

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onScrollPhaseChange { _, phase, context in
                    guard !keepsLastRowVisible else { return }
                    if phase == .interacting { pinnedID = nil }
                    guard phase == .idle else { return }
                    let geometry = context.geometry
                    let atEnd = geometry.visibleRect.maxY + 1 >= geometry.contentSize.height + geometry.contentInsets.bottom
                    pinnedID = atEnd && geometry.visibleRect.minY + geometry.contentInsets.top > 1 ? lastID : nil
                }
                .onChange(of: lastID) { pinnedID = nil }
                .task(id: keepsLastRowVisible ? visibleRange : nil) {
                    guard keepsLastRowVisible, let lastID else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
                .onChange(of: keepsLastRowVisible) {
                    guard let lastID else { return }
                    pinnedID = nil
                    if !keepsLastRowVisible { proxy.scrollTo(lastID, anchor: .bottom) }
                }
                .onScrollGeometryChange(for: AdaptiveScrollRange.self) { geometry in
                    AdaptiveScrollRange(geometry)
                } action: { previous, range in
                    let followsResize = settling.follows(previous, range)
                    guard range.width > 0, let lastID else { return }
                    visibleRange = range
                    guard followsResize, pinnedID == lastID else { return }
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
        }
    }
}

private struct AdaptiveFormPosition: ViewModifier {
    @State private var localViewport = FormViewport()
    @State private var endPosition = ScrollPosition()
    @State private var settling = ResizeSettling()
    var anchorsEndOnResize: Bool
    var sharedViewport: FormViewport?
    var isActive: Bool

    @ViewBuilder
    private func positioned(_ content: Content) -> some View {
        if anchorsEndOnResize {
            content.scrollPosition($endPosition)
        } else {
            content
        }
    }

    private var viewport: FormViewport { sharedViewport ?? localViewport }

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            positioned(content)
                .environment(\.formViewport, viewport)
                .task(id: isActive ? sharedViewport.map(ObjectIdentifier.init) : nil) {
                    guard isActive, let sharedViewport, let target = sharedViewport.target else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    if target.id != FormViewport.endMarker,
                       sharedViewport.rows[target.id] == target.anchor.y { return }
                    proxy.scrollTo(target.id, anchor: target.anchor)
                }
                .onScrollPhaseChange { previous, phase, context in
                    guard isActive else { return }
                    if phase == .interacting { viewport.isInteracting = true }
                    guard phase == .idle, viewport.isInteracting else { return }
                    viewport.isInteracting = false
                    guard previous != .animating else { return }
                    viewport.remember(context.geometry, anchorsEndOnResize: anchorsEndOnResize)
                    if anchorsEndOnResize, viewport.isAtEnd { endPosition.scrollTo(edge: .bottom) }
                }
                .onScrollGeometryChange(for: AdaptiveScrollRange.self) { geometry in
                    AdaptiveScrollRange(geometry)
                } action: { before, after in
                    let followsResize = settling.follows(before, after)
                    guard isActive, after.width > 0, !viewport.isInteracting, let target = viewport.target else { return }
                    guard before.width != after.width ||
                            (followsResize && viewport.isAtEnd && before.maximumOffset != after.maximumOffset) else { return }
                    if anchorsEndOnResize, viewport.isAtEnd {
                        endPosition.scrollTo(edge: .bottom)
                    } else {
                        proxy.scrollTo(target.id, anchor: target.anchor)
                    }
                }
        }
    }
}

extension View {
    func preservesListEnd<ID: Hashable>(lastID: ID?, keepsLastRowVisible: Bool = false) -> some View {
        modifier(AdaptiveListEnd(lastID: lastID, keepsLastRowVisible: keepsLastRowVisible))
    }

    func preservesFormPosition(in viewport: FormViewport? = nil, isActive: Bool = true, anchorsEndOnResize: Bool = false) -> some View {
        modifier(AdaptiveFormPosition(anchorsEndOnResize: anchorsEndOnResize, sharedViewport: viewport, isActive: isActive))
    }

    func formEndMarker() -> some View {
        formPositionMarker(FormViewport.endMarker)
    }

    func formPositionMarker(_ id: String) -> some View {
        modifier(FormPositionMarker(id: id))
    }
}
