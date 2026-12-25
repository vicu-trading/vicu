import SwiftUI

@MainActor
struct AppPermissionGate: Identifiable {
    nonisolated let id: AppPermission.ID
    let permission: AppPermission
    let onGranted: (@MainActor () -> Void)?

    init(
        _ permission: AppPermission,
        onGranted: (@MainActor () -> Void)? = nil
    ) {
        id = permission.id
        self.permission = permission
        self.onGranted = onGranted
    }
}

extension View {
    func permissionSheet(_ permission: Binding<AppPermission?>, onDismiss: (() -> Void)? = nil) -> some View {
        sheet(item: permission, onDismiss: onDismiss) { permission in
            AppPermissionSheet(permission: permission)
        }
    }

    func permissionSheet(_ gate: Binding<AppPermissionGate?>) -> some View {
        sheet(item: gate) { item in
            AppPermissionSheet(permission: item.permission, onGranted: item.onGranted)
        }
    }
}

extension Binding where Value == Bool {
    @MainActor
    func requiring(
        _ permission: AppPermission,
        in permissions: AppPermissionCenter,
        blocked: Binding<AppPermissionGate?>
    ) -> Binding<Bool> {
        Binding(
            get: { wrappedValue && (permissions.isGranted(permission) || permissions.isMuted(permission)) },
            set: { isOn in
                guard isOn, !permissions.isGranted(permission) else {
                    wrappedValue = isOn
                    return
                }
                Task { @MainActor in
                    switch await permissions.request(permission) {
                    case .granted:
                        wrappedValue = true
                    case .blocked:
                        blocked.wrappedValue = AppPermissionGate(permission) { wrappedValue = true }
                    case .declined, .restricted:
                        break
                    }
                }
            }
        )
    }
}

struct AppPermissionSheet: View {
    @Environment(AppPermissionCenter.self) private var permissions
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let permission: AppPermission
    var title: LocalizedStringKey? = nil
    var dismissOnGrant = true
    var onOpenSettings: (() -> Void)? = nil
    var onGranted: (@MainActor () -> Void)? = nil

    @State private var didGrant = false
    @State private var wasMutedBeforeGrant = false

    private var isMuted: Bool {
        permissions.isMuted(permission) || wasMutedBeforeGrant
    }

    var body: some View {
        AppActionSheetContainer(
            title: title ?? permission.offTitle(isMuted: isMuted),
            minHeight: 240,
            fallbackHeight: 380,
            allowsLargeDetent: dynamicTypeSize.isAccessibilitySize
        ) {
            VStack(spacing: 20) {
                AppPermissionSettingsPreview(permission: permission, row: permission.settingsRow(isMuted: isMuted))
                AppSheetActionButton(title: L10n.Permissions.openSettings, wrapsTitle: dynamicTypeSize.isAccessibilitySize) {
                    onOpenSettings?()
                    permissions.openSettings(for: permission)
                }
                .accessibilityIdentifier("permission.sheet.openSettings")
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
        .task(id: permission.id) {
            if await permissions.refresh(permission) == .granted, !Task.isCancelled {
                handleGranted()
            }
        }
        .onChange(of: permissions.status(of: permission)) { previous, status in
            wasMutedBeforeGrant = previous == .muted && status == .granted
            if status == .granted { handleGranted() }
        }
    }

    private func handleGranted() {
        guard !didGrant else { return }
        didGrant = true
        onGranted?()
        if dismissOnGrant { dismiss() }
    }
}

private struct AppPermissionSettingsPreview: View {
    let permission: AppPermission
    let row: AppPermission.SettingsRow

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isOn = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VicuBrandMark()
                    .frame(width: 20, height: 20)
                    .frame(width: 30, height: 30)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
                Text(verbatim: "Vicu")
                    .font(.body.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14)
            .accessibilityHidden(true)
            AppSheetDivider()
            if case .app = permission.settingsPage {
                placeholderRow(width: 116)
                AppSheetDivider()
            }
            highlightedRow
            AppSheetDivider()
            placeholderRow(width: 140)
        }
        .appSheetCard(horizontalPadding: 16, verticalPadding: 0)
        .modifier(SettingsRowAccessibilityModifier(row: row))
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                isOn = true
                return
            }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { isOn = true }
        }
    }

    @ViewBuilder
    private var highlightedRow: some View {
        if case .choices(let choices) = row.control {
            choicesRow(choices)
        } else if dynamicTypeSize.isAccessibilitySize, case .value(let value) = row.control {
            HStack(spacing: 12) {
                AppSettingsIconBadge(systemImage: row.systemImage, color: row.color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(value)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(isOn ? 1 : 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .opacity(isOn ? 1 : 0)
            }
            .padding(.vertical, 14)
        } else {
            HStack(spacing: 12) {
                AppSettingsIconBadge(systemImage: row.systemImage, color: row.color)
                Text(row.title)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                switch row.control {
                case .toggle:
                    Toggle(isOn: $isOn) { EmptyView() }
                        .labelsHidden()
                        .tint(.green)
                        .allowsHitTesting(false)
                case .value(let value):
                    HStack(spacing: 6) {
                        Text(value)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .opacity(isOn ? 1 : 0)
                case .choices:
                    EmptyView()
                }
            }
            .padding(.vertical, 14)
        }
    }

    private func choicesRow(_ choices: [AppPermission.SettingsRow.Choice]) -> some View {
        let isStacked = dynamicTypeSize >= .xxLarge
        let outer = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        let inner = isStacked
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(spacing: 8))

        return outer {
            ForEach(choices) { choice in
                inner {
                    Image(systemName: choice.systemImage)
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text(choice.title)
                        .font(AppTypography.chip)
                        .multilineTextAlignment(isStacked ? .leading : .center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: isStacked ? .leading : .center)
                    ZStack {
                        Image(systemName: "circle")
                            .foregroundStyle(.tertiary)
                            .opacity(isOn ? 0 : 1)
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.primary)
                            .opacity(isOn ? 1 : 0)
                    }
                    .font(.title3)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(choice.title))
            }
        }
        .padding(.vertical, 14)
    }

    private func placeholderRow(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8.4, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(width: 30, height: 30)
            Capsule()
                .fill(Color(.tertiarySystemFill))
                .frame(maxWidth: width)
                .frame(height: 10)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }
}

private struct SettingsRowAccessibilityModifier: ViewModifier {
    let row: AppPermission.SettingsRow

    @ViewBuilder
    func body(content: Content) -> some View {
        switch row.control {
        case .choices:
            content.accessibilityElement(children: .contain).accessibilityLabel(Text(row.title))
        case .toggle:
            content.accessibilityElement(children: .ignore).accessibilityLabel(Text(row.title))
        case .value(let value):
            content.accessibilityElement(children: .ignore).accessibilityLabel(Text(row.title)).accessibilityValue(Text(value))
        }
    }
}
