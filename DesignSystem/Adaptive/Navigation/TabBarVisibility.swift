import SwiftUI

extension EnvironmentValues {
    @Entry var isSelectedTab = true
}

extension View {
    func hidesTabBarWhenCompact() -> some View {
        modifier(CompactTabBarHidden(requiresVerticalToolbar: false))
    }

    func hidesTabBarBesideVerticalToolbar() -> some View {
        modifier(CompactTabBarHidden(requiresVerticalToolbar: true))
    }
}

private struct CompactTabBarHidden: ViewModifier {
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    @Environment(\.isDetailBehindList) private var isDetailBehindList
    @Environment(\.isSelectedTab) private var isSelectedTab
    @Environment(\.hasVerticalToolbar) private var hasVerticalToolbar
    @State private var hasShownVerticalToolbar = false
    let requiresVerticalToolbar: Bool

    private var isHidden: Bool {
        !isListDetailExpanded && !isDetailBehindList && isSelectedTab && (!requiresVerticalToolbar || hasVerticalToolbar || hasShownVerticalToolbar)
    }

    func body(content: Content) -> some View {
        content
            .toolbar(isHidden ? .hidden : .automatic, for: .tabBar)
            .onChange(of: hasVerticalToolbar, initial: true) { _, isVertical in
                if isVertical { hasShownVerticalToolbar = true }
            }
    }
}
