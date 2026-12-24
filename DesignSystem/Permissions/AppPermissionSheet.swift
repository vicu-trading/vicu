import SwiftUI

@MainActor
struct AppPermissionGate: Identifiable {
    nonisolated let id: AppPermission.ID
    let permission: AppPermission
    let onGranted: (@MainActor () -> Void)?
    let onDismissWithoutGrant: (@MainActor () -> Void)?

    init(
        _ permission: AppPermission,
        onGranted: (@MainActor () -> Void)? = nil,
        onDismissWithoutGrant: (@MainActor () -> Void)? = nil
    ) {
        id = permission.id
        self.permission = permission
        self.onGranted = onGranted
        self.onDismissWithoutGrant = onDismissWithoutGrant
    }
}

extension View {
    func permissionSheet(_ permission: Binding<AppPermission?>, onDismiss: (() -> Void)? = nil) -> some View {
        sheet(item: permission, onDismiss: onDismiss) { permission in
            AppPermissionSheet(permission: permission)
        }
    }

    func permissionSheet(_ gate: Binding<AppPermissionGate?>) -> some View {
        modifier(AppPermissionGateSheetModifier(gate: gate))
    }
}

private struct AppPermissionGateSheetModifier: ViewModifier {
    @Binding var gate: AppPermissionGate?
    @State private var presentedGate: AppPermissionGate?
    @State private var didGrant = false

    func body(content: Content) -> some View {
        content
            .onChange(of: gate?.id) { _, newID in
                if let current = gate, newID != nil {
                    presentedGate = current
                    didGrant = false
                }
            }
            .sheet(item: $gate, onDismiss: {
                let closing = presentedGate
                let granted = didGrant
                presentedGate = nil
                didGrant = false
                if !granted {
                    closing?.onDismissWithoutGrant?()
                }
            }) { item in
                AppPermissionSheet(permission: item.permission) {
                    didGrant = true
                    item.onGranted?()
                }
                .onAppear {
                    if presentedGate?.id != item.id {
                        presentedGate = item
                        didGrant = false
                    }
                }
            }
    }
}

extension Binding where Value == Bool {
    @MainActor
    func requiring(
        _ permission: AppPermission,
        in permissions: AppPermissionCenter,
        blocked: Binding<AppPermissionGate?>,
        onGranted: (@MainActor () -> Void)? = nil
    ) -> Binding<Bool> {
        Binding(
            get: { wrappedValue && permissions.isGranted(permission) },
            set: { isOn in
                guard isOn else {
                    wrappedValue = false
                    return
                }
                if permissions.isGranted(permission) {
                    wrappedValue = true
                    onGranted?()
                    return
                }
                if permissions.isDenied(permission) {
                    blocked.wrappedValue = AppPermissionGate(permission, onGranted: {
                        wrappedValue = true
                        onGranted?()
                    })
                    return
                }
                Task { @MainActor in
                    switch await permissions.request(permission) {
                    case .granted:
                        wrappedValue = true
                        onGranted?()
                    case .blocked:
                        blocked.wrappedValue = AppPermissionGate(permission, onGranted: {
                            wrappedValue = true
                            onGranted?()
                        })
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
    var onGranted: (@MainActor () -> Void)? = nil

    @State private var didGrant = false

    var body: some View {
        AppActionSheetContainer(
            title: permission.offTitle,
            minHeight: 240,
            fallbackHeight: 380,
            allowsLargeDetent: dynamicTypeSize.isAccessibilitySize
        ) {
            VStack(spacing: 20) {
                AppPermissionSettingsPreview(permission: permission)
                AppSheetActionButton(title: L10n.Permissions.openSettings) {
                    permissions.openSettings(for: permission)
                }
                .accessibilityIdentifier("permission.sheet.openSettings")
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
        .task(id: permission.id) {
            if await permissions.refresh(permission) == .granted {
                handleGranted()
            }
        }
        .onChange(of: permissions.isGranted(permission)) { _, isGranted in
            if isGranted { handleGranted() }
        }
    }

    private func handleGranted() {
        guard !didGrant else { return }
        didGrant = true
        onGranted?()
        dismiss()
    }
}

private struct AppPermissionSettingsPreview: View {
    let permission: AppPermission

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isOn = false

    private var row: AppPermission.SettingsRow { permission.settingsRow }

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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(row.title))
        .modifier(SettingsRowAccessibilityValueModifier(control: row.control))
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
        if dynamicTypeSize.isAccessibilitySize, case .value(let value) = row.control {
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
                }
            }
            .padding(.vertical, 14)
        }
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

private struct SettingsRowAccessibilityValueModifier: ViewModifier {
    let control: AppPermission.SettingsRow.Control

    @ViewBuilder
    func body(content: Content) -> some View {
        if case .value(let value) = control {
            content.accessibilityValue(Text(value))
        } else {
            content
        }
    }
}
