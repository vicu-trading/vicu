import Observation
import SwiftUI

enum AppToastTone: Equatable {
    case success
    case error
    case warning
}

struct AppToastMessage: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let systemImage: String
    let tone: AppToastTone
}

@MainActor
@Observable
final class AppToastCenter {
    static let errorSystemImage = "exclamationmark.circle.fill"
    static let errorDuration: Duration = .seconds(2.8)

    var toast: AppToastMessage?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    func show(
        _ message: String,
        systemImage: String = "checkmark.circle.fill",
        tone: AppToastTone = .success,
        duration: Duration = .seconds(1.7)
    ) {
        dismissTask?.cancel()
        toast = AppToastMessage(message: message, systemImage: systemImage, tone: tone)

        dismissTask = Task { @MainActor in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else {
                return
            }
            toast = nil
        }
    }

    func showError(
        _ error: Error,
        locale: Locale = AppLocale.current,
        duration: Duration = errorDuration
    ) {
        DiagnosticsCenter.shared.recordError(error, source: "toast")
        presentError(APIErrorDisplayMessage.message(for: error, locale: locale), duration: duration)
    }

    func showErrorMessage(
        _ message: String,
        duration: Duration = errorDuration
    ) {
        DiagnosticsCenter.shared.recordError(message: message, source: "toast")
        presentError(message, duration: duration)
    }

    private func presentError(_ message: String, duration: Duration) {
        let displayMessage = APIErrorMessageSanitizer.displayMessage(message) ?? L10n.API.unexpected(locale: AppLocale.current)
        show(
            displayMessage,
            systemImage: Self.errorSystemImage,
            tone: .error,
            duration: duration
        )
    }
}

struct AppToastOverlay: View {
    @Environment(AppToastCenter.self) private var toastCenter

    private static let navigationBarHeight: CGFloat = 44
    private static let gapBelowNavigationBar: CGFloat = 8

    var body: some View {
        VStack {
            if let toast = toastCenter.toast {
                AppToastCapsule(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: toastCenter.toast)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, Self.navigationBarHeight + Self.gapBelowNavigationBar)
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .allowsHitTesting(false)
    }
}

private struct AppToastCapsule: View {
    let toast: AppToastMessage
    private let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)

    var body: some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(Color.white.opacity(0.14)), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(Color(.separator).opacity(0.16))
                }
                .shadow(color: .black.opacity(0.14), radius: 18, y: 8)
        }
    }

    private var content: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.systemImage)
                .font(.callout.weight(.semibold))
                .foregroundStyle(iconTint)
                .fixedSize()

            Text(toast.message)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 42)
    }

    private var iconTint: Color {
        switch toast.tone {
        case .success:
            AppTheme.ColorToken.positive
        case .error:
            AppTheme.ColorToken.negative
        case .warning:
            AppTheme.ColorToken.warning
        }
    }
}
