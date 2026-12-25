import SwiftUI

struct NotificationPermissionPrimer: View {
    var onContinue: (() -> Void)? = nil

    var body: some View {
        AppPermissionPrimer(title: L10n.Permissions.notificationsPrimer, onContinue: onContinue) {
            VStack(spacing: 8) {
                SampleNotification(title: L10n.Permissions.sampleOrder, detailWidth: 148, delay: .milliseconds(250))
                SampleNotification(title: L10n.Permissions.sampleSignal, detailWidth: 184, delay: .milliseconds(450))
            }
        }
    }
}

struct SampleNotification: View {
    let title: LocalizedStringKey
    let detailWidth: CGFloat
    let delay: Duration

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hasArrived = false

    private var isShown: Bool { hasArrived || reduceMotion }

    var body: some View {
        HStack(spacing: 12) {
            VicuBrandMark()
                .frame(width: 25, height: 25)
                .frame(width: 38, height: 38)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !dynamicTypeSize.isAccessibilitySize {
                        Text(L10n.Permissions.sampleTime)
                            .font(AppTypography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                    .frame(maxWidth: detailWidth)
                    .frame(height: 10)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .opacity(isShown ? 1 : 0)
        .offset(y: isShown ? 0 : -14)
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                hasArrived = true
                return
            }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.4)) { hasArrived = true }
        }
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) { NotificationPermissionPrimer() }
}
