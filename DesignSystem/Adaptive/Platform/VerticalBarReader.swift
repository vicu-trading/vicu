import SwiftUI

struct VerticalBarReader<Content: View>: View {
    @ViewBuilder let content: (HorizontalEdge?) -> Content

    var body: some View {
        if #available(iOS 27.1, *) {
            ToolbarEdgeReader(content: content)
        } else {
            content(nil)
        }
    }
}

@available(iOS 27.1, *)
private struct ToolbarEdgeReader<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var barEdge
    let content: (HorizontalEdge?) -> Content

    var body: some View {
        content(barEdge)
    }
}

extension View {
    @ViewBuilder
    func verticalBarsDisabled(_ disabled: Bool = true) -> some View {
        if #available(iOS 27.1, *) {
            toolbarVerticalBehavior(disabled ? .disabled : .automatic)
        } else {
            self
        }
    }
}

extension AdaptiveProfile {
    var placesInputCompletionInNavigationBar: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }
}

extension EnvironmentValues {
    @Entry var presentingToolbarEdge: HorizontalEdge?

    var hasVerticalToolbar: Bool {
        if #available(iOS 27.1, *) { return toolbarVerticalEdge != nil }
        return false
    }
}
