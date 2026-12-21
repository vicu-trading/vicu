import SwiftUI

struct DevToolkitView: View {
    @State private var store = DevToolkitStore.shared
    @State private var confirmsDisable = false

    var body: some View {
        NavigationStack {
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
                } header: {
                    Text(verbatim: "工具")
                }
                #endif

                DevDiagnosticsSection(session: store.app?.vicuSession)

                Section {
                    Button(role: .destructive) {
                        confirmsDisable = true
                    } label: {
                        Text(verbatim: "关闭开发者工具")
                    }
                }
            }
            .navigationTitle(Text(verbatim: "开发者工具"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { AppSheetCloseButton() }
            }
            .confirmationDialog(Text(verbatim: "关闭开发者工具"), isPresented: $confirmsDisable, titleVisibility: .visible) {
                Button(role: .destructive) {
                    store.isEnabled = false
                } label: {
                    Text(verbatim: "关闭")
                }
            } message: {
                Text(verbatim: "在设置中连续点按版本号 5 次可重新开启。")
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
    }
}
#endif
