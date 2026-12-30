import SwiftUI

struct VerticalBarReader<Content: View>: View {
    @Environment(\.verticalToolbarEdge) private var barEdge
    @ViewBuilder let content: (HorizontalEdge?) -> Content

    var body: some View {
        content(barEdge)
    }
}

extension View {
    @ViewBuilder
    func verticalBarsDisabled() -> some View {
        if #available(iOS 27.1, *) {
            environment(\.areVerticalBarsDisabled, true)
                .toolbarVerticalBehavior(.disabled)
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

private extension EnvironmentValues {
    @Entry var areVerticalBarsDisabled = false
}

extension EnvironmentValues {
    @Entry var presentingToolbarEdge: HorizontalEdge?

    var verticalToolbarEdge: HorizontalEdge? {
        guard #available(iOS 27.1, *), !areVerticalBarsDisabled else { return nil }
        return toolbarVerticalEdge
    }

    var hasVerticalToolbar: Bool { verticalToolbarEdge != nil }
}
