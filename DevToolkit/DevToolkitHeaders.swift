#if DEBUG
import SwiftUI

struct DevHeaderRulesView: View {
    @State private var store = DevToolkitStore.shared
    @State private var editing: DevHeaderRule?

    var body: some View {
        Group {
            if store.headerRules.isEmpty {
                ContentUnavailableView {
                    Label { Text(verbatim: "没有请求头规则") } icon: { Image(systemName: "list.bullet.rectangle") }
                } actions: {
                    NavigationLink {
                        DevHeaderRuleEditView(rule: nil)
                    } label: {
                        Text(verbatim: "添加规则")
                            .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.ColorToken.actionPrimary)
                }
            } else {
                List {
                    ForEach($store.headerRules) { $rule in
                        HStack(spacing: 12) {
                            Button {
                                editing = rule
                            } label: {
                                DevHeaderRuleRow(rule: rule)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Toggle(isOn: $rule.isEnabled) {
                                Text(verbatim: "启用 \(rule.trimmedName)")
                            }
                            .labelsHidden()
                            .tint(.green)
                        }
                        .modifier(DevHeaderRuleDeletion(rule: rule))
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: "请求头"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $editing) { rule in
            DevHeaderRuleEditView(rule: rule)
        }
        .toolbar {
            if !store.headerRules.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        DevHeaderRuleEditView(rule: nil)
                    } label: {
                        Image(systemName: "plus").accessibilityLabel(Text(verbatim: "添加规则"))
                    }
                }
            }
        }
    }
}

private struct DevHeaderRuleDeletion: ViewModifier {
    let rule: DevHeaderRule
    @State private var confirmsDelete = false

    func body(content: Content) -> some View {
        content
            .swipeActions(allowsFullSwipe: false) {
                Button { confirmsDelete = true } label: {
                    Text(verbatim: "删除")
                }
                .tint(.red)
            }
            .confirmationDialog(Text(verbatim: "删除规则"), isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button(role: .destructive) {
                    DevToolkitStore.shared.deleteRule(rule)
                } label: { Text(verbatim: "删除") }
            }
    }
}

private struct DevHeaderRuleRow: View {
    let rule: DevHeaderRule

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: rule.trimmedName)
                .font(.body.monospaced())
                .lineLimit(1)
            Text(verbatim: rule.action == .remove ? "移除" : rule.value)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: rule.trimmedPath.isEmpty ? "全部请求" : rule.trimmedPath)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .opacity(rule.isEnabled ? 1 : 0.5)
        .accessibilityElement(children: .combine)
    }
}

struct DevHeaderRuleEditView: View {
    private enum Field: Hashable {
        case name, value, path
    }

    let original: DevHeaderRule?
    @Environment(\.dismiss) private var dismiss
    @State private var rule: DevHeaderRule
    @State private var confirmsDelete = false
    @FocusState private var focused: Field?

    init(rule: DevHeaderRule?) {
        original = rule
        _rule = State(initialValue: rule ?? DevHeaderRule())
    }

    private var isLocked: Bool { DevHeaderRule.isLocked(rule.trimmedName) }
    private var hasInvalidName: Bool { !rule.trimmedName.isEmpty && !rule.isValidName }
    private var canSave: Bool { rule.isValidName && !isLocked }

    var body: some View {
        Form {
            Section {
                Picker(selection: $rule.action) {
                    Text(verbatim: "设置").tag(DevHeaderRule.Action.set)
                    Text(verbatim: "移除").tag(DevHeaderRule.Action.remove)
                } label: {
                    Text(verbatim: "操作")
                }
                .pickerStyle(.segmented)
            }
            Section {
                field("名称", text: $rule.name)
                    .focused($focused, equals: .name)
                if isLocked {
                    Label {
                        Text(verbatim: "Authorization 和签名请求头不能修改")
                    } icon: {
                        Image(systemName: "lock.fill")
                    }
                    .font(.footnote)
                    .foregroundStyle(AppTheme.ColorToken.warning)
                } else if hasInvalidName {
                    Text(verbatim: "请求头名称格式不正确")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.ColorToken.negative)
                }
                if rule.action == .set {
                    field("值", text: $rule.value)
                        .focused($focused, equals: .value)
                }
            } header: {
                Text(verbatim: "请求头")
            }
            Section {
                field("全部请求", text: $rule.pathContains)
                    .focused($focused, equals: .path)
            } header: {
                Text(verbatim: "路径包含")
            }
            if original != nil {
                Section {
                    Button(role: .destructive) { confirmsDelete = true } label: { Text(verbatim: "删除规则") }
                        .confirmationDialog(Text(verbatim: "删除规则"), isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button(role: .destructive) {
                                DevToolkitStore.shared.deleteRule(rule)
                                dismiss()
                            } label: { Text(verbatim: "删除") }
                        }
                }
            }
        }
        .navigationTitle(Text(verbatim: original == nil ? "添加规则" : "编辑规则"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .appFeedback(.selection, trigger: rule.action)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    focused = nil
                    DevToolkitStore.shared.saveRule(rule)
                    dismiss()
                } label: {
                    Text(verbatim: "存储")
                }
                .disabled(!canSave)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button { focused = nil } label: { Text(verbatim: "完成") }
            }
        }
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        TextField(text: text) { Text(verbatim: prompt) }
            .font(.body.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
#endif
