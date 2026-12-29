import SwiftUI

extension EnvironmentValues {
    @Entry var isSelectedTab = true
}

extension View {
    func hidesTabBarWhenCompact() -> some View {
        modifier(CompactTabBarHidden())
    }
}

private struct CompactTabBarHidden: ViewModifier {
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    @Environment(\.isSelectedTab) private var isSelectedTab

    func body(content: Content) -> some View {
        content.toolbar(isListDetailExpanded || !isSelectedTab ? .automatic : .hidden, for: .tabBar)
    }
}
