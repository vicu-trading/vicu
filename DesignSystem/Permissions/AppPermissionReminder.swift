import SwiftUI

struct AppPermissionReminder: View {
    @Environment(AppPermissionCenter.self) private var permissions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let permission: AppPermission
    private let title: LocalizedStringKey?
    private let dismissContext: String?

    init(_ permission: AppPermission, title: LocalizedStringKey? = nil, dismissContext: String? = nil) {
        self.permission = permission
        self.title = title
        self.dismissContext = dismissContext
    }

    var body: some View {
        let _ = permissions.ensureTracked(permission)
        if permissions.showsReminder(for: permission, context: dismissContext) {
            Section {
                AppPermissionBanner(
                    systemImage: permission.offSystemImage,
                    title: title ?? permission.offTitle(isMuted: permissions.isMuted(permission)),
                    actionTitle: L10n.Permissions.openSettings,
                    action: { permissions.openSettings(for: permission) },
                    dismiss: dismissContext.map { context in
                        {
                            if reduceMotion {
                                permissions.dismissReminder(for: permission, context: context)
                            } else {
                                withAnimation {
                                    permissions.dismissReminder(for: permission, context: context)
                                }
                            }
                        }
                    }
                )
            }
        }
    }
}

struct AppPermissionBanner: View {
    let systemImage: String
    let title: LocalizedStringKey
    let actionTitle: LocalizedStringKey
    let action: () -> Void
    var dismiss: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        label
                        closeButton
                    }
                    actionButton
                }
            } else {
                HStack(spacing: 12) {
                    label
                    HStack(spacing: 4) {
                        actionButton
                        closeButton
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("permission.reminder")
    }

    private var label: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(AppTheme.ColorToken.warning)
                .accessibilityHidden(true)
            Text(title)
                .font(AppTypography.description.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actionButton: some View {
        Button(action: action) {
            Text(actionTitle)
                .font(AppTypography.control)
                .lineLimit(dynamicTypeSize >= .xxLarge ? nil : 1)
                .multilineTextAlignment(.center)
                .modifier(CompactFixedSizeModifier(isEnabled: dynamicTypeSize < .xxLarge))
                .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                .padding(.horizontal, 14)
                .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 6 : 0)
                .frame(minHeight: 34)
                .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .accessibilityIdentifier("permission.reminder.action")
    }

    @ViewBuilder
    private var closeButton: some View {
        if let dismiss {
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppSheetPressButtonStyle())
            .padding(.trailing, -12)
            .accessibilityLabel(L10n.Common.close)
            .accessibilityIdentifier("permission.reminder.dismiss")
        }
    }
}

private struct CompactFixedSizeModifier: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.fixedSize()
        } else {
            content
        }
    }
}
