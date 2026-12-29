import SwiftUI

extension View {
    func pagePadding(_ base: CGFloat = AppTheme.Spacing.pageHorizontal) -> some View {
        modifier(PageMargins(role: .padding, base: base))
    }

    func pageBleed(_ base: CGFloat = AppTheme.Spacing.pageHorizontal) -> some View {
        modifier(PageMargins(role: .bleed, base: base))
    }

    func pageContentMargins(_ base: CGFloat = AppTheme.Spacing.pageHorizontal) -> some View {
        modifier(PageMargins(role: .contentMargins, base: base))
    }

    func readableFormMargins() -> some View {
        modifier(ReadableFormMargins())
    }

    func detailListMargins() -> some View {
        modifier(DetailListMargins())
    }

    func overflowsPageMargins() -> some View {
        modifier(PageMarginOverflow())
    }
}

private struct ReadableFormMargins: ViewModifier {
    @Environment(\.adaptiveProfile) private var profile
    @Environment(\.tabBarPlacement) private var tabBarPlacement
    @Environment(\.isListDetailExpanded) private var isExpanded
    @Environment(\.detailListMargin) private var detailListMargin

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let inset = tabBarPlacement == .topBar && !isExpanded
                ? profile.formInset(for: proxy.size.width)
                : nil
            content
                .contentMargins(.leading, inset, for: .scrollContent)
                .contentMargins(.trailing, inset ?? detailListMargin, for: .scrollContent)
        }
    }
}

private struct DetailListMargins: ViewModifier {
    @Environment(\.detailListMargin) private var detailListMargin

    func body(content: Content) -> some View {
        content.contentMargins(.trailing, detailListMargin, for: .scrollContent)
    }
}

private extension EnvironmentValues {
    var detailListMargin: CGFloat? {
        isListDetailExpanded && !hasVerticalToolbar && tabBarPlacement != .topBar
            ? AppTheme.Spacing.pageHorizontal
            : nil
    }
}

private struct PageMargins: ViewModifier {
    enum Role {
        case padding
        case bleed
        case contentMargins
    }

    let role: Role
    let base: CGFloat

    func body(content: Content) -> some View {
        VerticalBarReader { barEdge in
            inset(
                content,
                leading: barEdge == .leading ? 0 : base,
                trailing: barEdge == .trailing ? 0 : base
            )
        }
    }

    @ViewBuilder
    private func inset(_ content: Content, leading: CGFloat, trailing: CGFloat) -> some View {
        switch role {
        case .padding:
            content.padding(EdgeInsets(top: 0, leading: leading, bottom: 0, trailing: trailing))
        case .bleed:
            content
                .padding(EdgeInsets(top: 0, leading: -leading, bottom: 0, trailing: -trailing))
                .clipShape(PageBleedShape(leading: leading, trailing: trailing))
        case .contentMargins:
            content
                .contentMargins(.leading, leading, for: .scrollContent)
                .contentMargins(.trailing, trailing, for: .scrollContent)
        }
    }
}

private struct PageMarginOverflow: ViewModifier {
    func body(content: Content) -> some View {
        VerticalBarReader { barEdge in
            content.scrollClipDisabled(barEdge == nil)
        }
    }
}

private struct PageBleedShape: Shape {
    let leading: CGFloat
    let trailing: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(CGRect(
            x: rect.minX - leading,
            y: rect.minY - rect.height,
            width: rect.width + leading + trailing,
            height: rect.height * 3
        ))
    }
}
