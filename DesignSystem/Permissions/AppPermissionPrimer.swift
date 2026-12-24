import SwiftUI

struct AppPermissionPrimer<Illustration: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let title: LocalizedStringKey
    var onContinue: (() -> Void)? = nil
    @ViewBuilder let illustration: Illustration

    @State private var contentHeight: CGFloat = 320

    private var clampedHeight: CGFloat {
        min(max(contentHeight, 260), 620)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                illustration
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 28)
                    .padding(.bottom, 24)
                    .accessibilityAddTraits(.isHeader)
                AppSheetActionButton(title: L10n.Permissions.continueAction) {
                    onContinue?()
                    dismiss()
                }
                .accessibilityIdentifier("permission.primer.continue")
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .presentationDetents(
            dynamicTypeSize.isAccessibilitySize ? [.height(clampedHeight), .large] : [.height(clampedHeight)]
        )
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled()
    }
}
