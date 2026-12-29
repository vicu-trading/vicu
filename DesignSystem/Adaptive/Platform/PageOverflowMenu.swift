import SwiftUI

struct PageOverflowMenu<Content: View>: ToolbarContent {
    let title: String
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        if #available(iOS 27.0, *) {
            ToolbarOverflowMenu {
                content
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    content
                } label: {
                    Label(title, systemImage: "ellipsis")
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel(title)
            }
        }
    }
}
