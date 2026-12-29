import SwiftUI

extension View {
    func sidebarRowBackground(isSelected: Bool = false) -> some View {
        modifier(SidebarRowBackground(isSelected: isSelected))
    }
}

private struct SidebarRowBackground: ViewModifier {
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    let isSelected: Bool

    func body(content: Content) -> some View {
        if isListDetailExpanded {
            content
                .foregroundStyle(Color(uiColor: .label), Color(uiColor: .secondaryLabel))
                .listRowBackground(isSelected ? AppTheme.ColorToken.selectedRow : AppTheme.ColorToken.groupedSurface)
        } else {
            content
        }
    }
}
