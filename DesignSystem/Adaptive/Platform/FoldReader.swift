import SwiftUI

extension GeometryProxy {
    var foldX: CGFloat? {
        guard #available(iOS 27.1, *) else { return nil }
        return reservedRegions(kind: .division, options: .includeInactive)
            .map(\.frame)
            .first { $0.height > $0.width }?
            .midX
            .rounded()
    }

    var adaptiveWindow: AdaptiveWindow {
        AdaptiveWindow(width: size.width, foldX: foldX)
    }
}

extension View {
    @ViewBuilder
    func onFoldChange(_ action: @escaping (CGFloat?) -> Void) -> some View {
        if #available(iOS 27.1, *) {
            onGeometryChange(for: CGFloat?.self) { $0.foldX } action: { action($0) }
        } else {
            self
        }
    }
}

private extension GeometryProxy {
    var toolbarClearance: EdgeInsets {
        guard #available(iOS 27.1, *) else { return EdgeInsets() }
        let bounds = CGRect(origin: .zero, size: size)
        var padding = EdgeInsets()
        for region in reservedRegions(kind: .occlusion) where region.frame.intersects(bounds) {
            if region.frame.midX > bounds.midX {
                padding.trailing = max(padding.trailing, ceil(bounds.maxX - region.frame.minX))
            } else {
                padding.leading = max(padding.leading, ceil(region.frame.maxX))
            }
        }
        guard padding.leading + padding.trailing <= size.width / 2 else { return EdgeInsets() }
        return padding
    }
}

private struct ToolbarOcclusionPadding: ViewModifier {
    @State private var clearance = EdgeInsets()
    let enabled: Bool

    func body(content: Content) -> some View {
        content
            .padding(enabled ? clearance : EdgeInsets())
            .onGeometryChange(for: EdgeInsets.self) { $0.toolbarClearance } action: { clearance = $0 }
    }
}

extension View {
    func avoidsToolbarOcclusions(enabled: Bool) -> some View {
        modifier(ToolbarOcclusionPadding(enabled: enabled))
    }
}

private struct AdaptiveNavigationHeading<Label: View>: ViewModifier {
    let title: String
    let subtitle: String
    let label: Label
    @State private var hasDivision = false

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content
                .onGeometryChange(for: Bool.self) { geometry in
                    guard let fold = geometry.foldX else { return false }
                    return fold > 0 && fold < geometry.size.width
                } action: { hasDivision = $0 }
                .navigationTitle(Text(verbatim: title))
                .navigationSubtitle(Text(verbatim: hasDivision ? subtitle : ""))
                .toolbarTitleDisplayMode(hasDivision ? .inlineLarge : .inline)
                .toolbar {
                    if !hasDivision {
                        ToolbarItem(placement: .principal) { label }
                    }
                }
        } else {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { label }
                }
        }
    }
}

extension View {
    func adaptiveNavigationHeading<Label: View>(
        _ title: String,
        subtitle: String,
        @ViewBuilder label: () -> Label
    ) -> some View {
        modifier(AdaptiveNavigationHeading(title: title, subtitle: subtitle, label: label()))
    }
}
