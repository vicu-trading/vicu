import SafariServices
import SwiftUI

struct AppSettingsIconBadge: View {
    let systemImage: String
    let color: Color
    var symbolColor: Color = .white

    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 15

    private var clampedBadgeSize: CGFloat {
        min(max(badgeSize, 28), 38)
    }

    private var clampedIconSize: CGFloat {
        min(max(iconSize, 14), 20)
    }

    var body: some View {
        let cornerRadius = clampedBadgeSize * 0.28

        Image(systemName: systemImage)
            .font(.system(size: clampedIconSize, weight: .semibold))
            .foregroundStyle(symbolColor)
            .frame(width: clampedBadgeSize, height: clampedBadgeSize)
            .background(
                color.gradient,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}

struct AppSettingsStatusDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                Circle()
                    .strokeBorder(color.opacity(0.28), lineWidth: 2)
                    .padding(-1.5)
            }
            .accessibilityHidden(true)
    }
}

struct AppSettingsRow: View {
    let title: LocalizedStringKey
    let subtitle: String?
    let detail: String?
    let detailColor: Color
    let detailDotColor: Color?
    let systemImage: String
    let badgeColor: Color

    init(
        title: LocalizedStringKey,
        subtitle: String? = nil,
        detail: String? = nil,
        detailColor: Color = .secondary,
        detailDotColor: Color? = nil,
        systemImage: String,
        badgeColor: Color
    ) {
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.detailColor = detailColor
        self.detailDotColor = detailDotColor
        self.systemImage = systemImage
        self.badgeColor = badgeColor
    }

    var body: some View {
        HStack(spacing: 12) {
            AppSettingsIconBadge(systemImage: systemImage, color: badgeColor)

            let name = VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(.primary)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)

            if let detail, !detail.isEmpty {
                AdaptiveLabelValue {
                    name
                } value: {
                    HStack(spacing: 6) {
                        if let detailDotColor {
                            AppSettingsStatusDot(color: detailDotColor, size: 7)
                        }

                        Text(detail)
                            .font(AppTypography.rowMeta.monospacedDigit())
                            .foregroundStyle(detailColor)
                            .lineLimit(nil)
                    }
                }
            } else {
                name
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct AppSettingsLinkRow: View {
    let title: LocalizedStringKey
    let destination: URL
    let systemImage: String
    let badgeColor: Color

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: 12) {
                AppSettingsIconBadge(systemImage: systemImage, color: badgeColor)

                Text(title)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 12)

                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
    }
}

enum AppVersionInfo {
    static var formattedVersion: String {
        let shortVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let buildNumber = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        #if DEBUG
        let version = (shortVersion?.isEmpty == false ? shortVersion : nil) ?? "1.0"
        if let sha = (Bundle.main.object(forInfoDictionaryKey: "VicuBuildGitSHA") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !sha.isEmpty {
            return "\(version) (dev · \(sha))"
        }
        return "\(version) (dev)"
        #else
        switch (shortVersion, buildNumber) {
        case let (version?, build?) where !version.isEmpty && !build.isEmpty:
            return "\(version) (\(build))"
        case let (version?, _) where !version.isEmpty:
            return version
        case let (_, build?) where !build.isEmpty:
            return build
        default:
            return "1.0"
        }
        #endif
    }
}

extension View {
    func inAppWebSheet() -> some View {
        modifier(InAppWebSheetModifier())
    }
}

private struct InAppWebSheetModifier: ViewModifier {
    @State private var presentedURL: URL?

    func body(content: Content) -> some View {
        content
            .environment(
                \.openURL,
                OpenURLAction { url in
                    guard let scheme = url.scheme?.lowercased(),
                          scheme == "http" || scheme == "https" else {
                        return .systemAction
                    }
                    presentedURL = url
                    return .handled
                }
            )
            .background {
                InAppSafariSheetPresenter(url: $presentedURL)
                    .frame(width: 0, height: 0)
            }
    }
}

@MainActor
private struct InAppSafariSheetPresenter: UIViewControllerRepresentable {
    @Binding var url: URL?

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        context.coordinator.url = $url

        guard let url else {
            context.coordinator.dismissIfNeeded(from: host)
            return
        }

        context.coordinator.present(url, from: host)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: $url)
    }

    @MainActor
    final class Coordinator: NSObject, @MainActor SFSafariViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
        var url: Binding<URL?>
        private var presentedURL: URL?

        init(url: Binding<URL?>) {
            self.url = url
        }

        func present(_ targetURL: URL, from host: UIViewController) {
            guard host.view.window != nil, presentedURL != targetURL else {
                return
            }

            let presentAction = { [weak self, weak host] in
                guard let self, let host, host.view.window != nil else {
                    return
                }

                let safari = SFSafariViewController(url: targetURL)
                safari.delegate = self
                safari.dismissButtonStyle = .close
                safari.modalPresentationStyle = .pageSheet
                safari.presentationController?.delegate = self

                host.present(safari, animated: true)
                self.presentedURL = targetURL
            }

            if host.presentedViewController != nil {
                host.dismiss(animated: false, completion: presentAction)
            } else {
                presentAction()
            }
        }

        func dismissIfNeeded(from host: UIViewController) {
            guard presentedURL != nil else {
                return
            }
            presentedURL = nil
            if host.presentedViewController is SFSafariViewController {
                host.dismiss(animated: true)
            }
        }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            presentedURL = nil
            url.wrappedValue = nil
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            presentedURL = nil
            url.wrappedValue = nil
        }
    }
}
