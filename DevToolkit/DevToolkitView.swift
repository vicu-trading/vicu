import SwiftUI

struct DevToolkitView: View {
    var body: some View {
        NavigationStack {
            DevToolkitPage()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { AppSheetCloseButton() }
                }
        }
    }
}

struct DevToolkitPage: View {
    private enum Row { case disable }

    @Environment(\.dismiss) private var dismiss
    @State private var store = DevToolkitStore.shared
    @State private var confirmsDisable = false
    @State private var disablesOnExit = false

    var body: some View {
        List {
            #if DEBUG
            Section {
                NavigationLink {
                    DevEndpointsView()
                } label: {
                    DevToolRow(title: "接入点", detail: store.activeEndpoint.name, systemImage: "server.rack")
                }
                NavigationLink {
                    DevLoginView()
                } label: {
                    DevToolRow(title: "免验证码登录", detail: sessionSummary, systemImage: "person.badge.key")
                }
                NavigationLink {
                    DevHeaderRulesView()
                } label: {
                    DevToolRow(title: "请求头", detail: rulesSummary, systemImage: "list.bullet.rectangle")
                }
                if let notices = store.app?.noticeStore {
                    Toggle(isOn: Binding(
                        get: { !notices.samples.isEmpty },
                        set: { notices.samples = $0 ? AppNotice.samples : [] }
                    )) {
                        Label {
                            Text("notices.samples")
                        } icon: {
                            Image(systemName: "megaphone")
                        }
                    }
                    .tint(.green)
                }
            } header: {
                Text(verbatim: "工具")
            }
            #endif

            Section {
                Toggle(isOn: $store.showsFloatingEntry) {
                    Text(verbatim: "悬浮入口")
                }
                .tint(.green)
            }

            DiagnosticsSectionsView()

            Section {
                Button(role: .destructive) {
                    confirmsDisable = true
                } label: {
                    Text(verbatim: "关闭开发者选项")
                }
                .id(Row.disable)
            }
        }
        .preservesListEnd(lastID: Row.disable, keepsLastRowVisible: confirmsDisable)
        .navigationTitle(Text(verbatim: "开发者选项"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(Text(verbatim: "关闭开发者选项"), isPresented: $confirmsDisable) {
            Button(role: .cancel) {
            } label: {
                Text(verbatim: "取消")
            }
            Button(role: .destructive) {
                disablesOnExit = true
                dismiss()
            } label: {
                Text(verbatim: "关闭")
            }
        } message: {
            Text(verbatim: "在设置中连续点按版本号 5 次可重新开启。")
        }
        .onDisappear {
            if disablesOnExit {
                disablesOnExit = false
                store.isEnabled = false
            }
        }
    }

    #if DEBUG
    private var sessionSummary: String {
        guard let session = store.app?.vicuSession else { return "未登录" }
        return session.isGuest ? "访客" : session.displayName
    }

    private var rulesSummary: String {
        store.activeRuleCount == 0 ? "未启用" : "\(store.activeRuleCount) 条生效"
    }
    #endif
}

struct DevToolkitSettingsEntry: View {
    @State private var store = DevToolkitStore.shared

    var body: some View {
        if store.isEnabled {
            NavigationLink {
                DevToolkitPage()
            } label: {
                HStack(spacing: 12) {
                    AppSettingsIconBadge(systemImage: "hammer", color: .purple)
                    Text(verbatim: "开发者选项")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

#if DEBUG
struct DevToolRow: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        LabeledContent {
            Text(verbatim: detail)
                .monospacedDigit()
                .lineLimit(1)
        } label: {
            Label {
                Text(verbatim: title)
            } icon: {
                Image(systemName: systemImage)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
