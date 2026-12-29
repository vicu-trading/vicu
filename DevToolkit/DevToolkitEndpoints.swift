#if DEBUG
import SwiftUI

struct DevEndpointsView: View {
    @State private var store = DevToolkitStore.shared
    @State private var switching: DevEndpoint?
    @State private var editing: DevEndpoint?

    var body: some View {
        List {
            Section {
                ForEach(store.builtInEndpoints) { row($0) }
            } header: {
                Text(verbatim: "内置")
            }
            Section {
                ForEach(store.customEndpoints) { row($0) }
                NavigationLink {
                    DevEndpointEditView(endpoint: nil)
                } label: {
                    Label { Text(verbatim: "添加接入点") } icon: { Image(systemName: "plus") }
                }
            } header: {
                Text(verbatim: "自定义")
            }
        }
        .navigationTitle(Text(verbatim: "接入点"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $editing) { endpoint in
            DevEndpointEditView(endpoint: endpoint)
        }
        .sheet(item: $switching) { endpoint in
            DevEndpointSwitchSheet(endpoint: endpoint)
        }
    }

    private func row(_ endpoint: DevEndpoint) -> some View {
        let isActive = endpoint.id == store.activeEndpoint.id
        return HStack(spacing: 12) {
            Button {
                guard !isActive else { return }
                switching = endpoint
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(verbatim: endpoint.name)
                            if endpoint.isProduction {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.ColorToken.warning)
                                    .accessibilityLabel(Text(verbatim: "生产环境"))
                            }
                        }
                        Text(verbatim: endpoint.hostDisplay)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if isActive {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.primary)
                            .accessibilityLabel(Text(verbatim: "当前"))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isActive ? .isSelected : [])

            if !endpoint.isBuiltIn {
                Button {
                    editing = endpoint
                } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.primary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(verbatim: "编辑 \(endpoint.name)"))
            }
        }
    }
}

struct DevEndpointSwitchSheet: View {
    enum Probe: Equatable {
        case checking
        case reachable(Int)
        case unreachable(String)
    }

    let endpoint: DevEndpoint
    @Environment(\.adaptiveProfile) private var profile
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 48
    @State private var probe: Probe = .checking
    @State private var probeAttempt = 0
    @State private var isSwitching = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent { Text(verbatim: endpoint.name) } label: { Text(verbatim: "名称") }
                    LabeledContent {
                        Text(verbatim: endpoint.hostDisplay).lineLimit(1).truncationMode(.middle)
                    } label: { Text(verbatim: "API 地址") }
                    LabeledContent { statusText } label: { Text(verbatim: "连接") }
                }

                if endpoint.isProduction {
                    Section {
                        Label {
                            Text(verbatim: "生产环境中的实盘订单会真实成交")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(AppTheme.ColorToken.warning)
                        }
                    }
                }

                Section {
                    switch probe {
                    case .unreachable:
                        Button { probeAttempt += 1 } label: { centered("重试") }
                            .disabled(isSwitching)
                        Button(role: .destructive) { commitSwitch() } label: {
                            centered("仍要切换并退出 App")
                        }
                        .disabled(isSwitching)
                    default:
                        Button { commitSwitch() } label: {
                            centered("切换并退出 App")
                        }
                        .disabled(probe == .checking || isSwitching)
                    }
                }
            }
            .navigationTitle(Text(verbatim: "切换接入点"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { AppSheetCloseButton(isDisabled: isSwitching) } }
            .interactiveDismissDisabled(isSwitching)
            .appFeedback(.selection, trigger: probeAttempt)
            .task(id: probeAttempt) { await check() }
        }
        .presentationDetents([initialDetent, .large])
    }

    private var initialDetent: PresentationDetent {
        let connectionRows = 2
        let actionRows = 2
        let warningRows = endpoint.isProduction ? 2 : 0
        let rows = 2 + connectionRows + actionRows + warningRows
        return .height(profile.listSheetHeight(rows: rows, rowHeight: rowHeight))
    }

    @ViewBuilder private var statusText: some View {
        switch probe {
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(verbatim: "检查中…").foregroundStyle(.secondary)
            }
        case .reachable(let ms):
            Text(verbatim: "可连接 · \(ms) ms").monospacedDigit()
        case .unreachable(let reason):
            Label {
                Text(verbatim: reason).lineLimit(2)
            } icon: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.ColorToken.negative)
            }
        }
    }

    private func centered(_ title: String) -> some View {
        HStack { Spacer(); Text(verbatim: title); Spacer() }
    }

    private func commitSwitch() {
        isSwitching = true
        DevToolkitStore.shared.switchAndExit(to: endpoint)
    }

    private func check() async {
        probe = .checking
        var request = URLRequest(
            url: endpoint.apiURL.appending(path: "healthz"),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 6
        )
        request.httpMethod = "GET"
        let start = ContinuousClock.now
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled else { return }
            guard let http = response as? HTTPURLResponse else {
                probe = .unreachable("无法连接")
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                probe = .unreachable("HTTP \(http.statusCode)")
                return
            }
            let elapsed = ContinuousClock.now - start
            probe = .reachable(Int(elapsed / .milliseconds(1)))
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            probe = .unreachable((error as? URLError)?.localizedDescription ?? "无法连接")
        }
    }
}

struct DevEndpointEditView: View {
    private enum Field: Hashable {
        case name, apiURL, loginURL
    }

    let endpoint: DevEndpoint?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var apiURL: String
    @State private var loginURL: String
    @State private var confirmsDelete = false
    @State private var confirmsActiveURLChange = false
    @FocusState private var focused: Field?

    init(endpoint: DevEndpoint?) {
        self.endpoint = endpoint
        _name = State(initialValue: endpoint?.name ?? "")
        _apiURL = State(initialValue: endpoint?.apiURL.absoluteString ?? "")
        _loginURL = State(initialValue: endpoint?.loginURL?.absoluteString ?? "")
    }

    private var isEditingActive: Bool {
        endpoint?.id == DevToolkitStore.shared.activeEndpoint.id
    }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var parsedAPI: URL? { DevEndpoint.parse(apiURL) }
    private var loginIsValid: Bool {
        loginURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || DevEndpoint.parse(loginURL) != nil
    }
    private var canSave: Bool { !trimmedName.isEmpty && parsedAPI != nil && loginIsValid }

    var body: some View {
        Form {
            Section {
                TextField(text: $name) { Text(verbatim: "名称") }
                    .focused($focused, equals: .name)
            }
            Section {
                urlField("API 地址", text: $apiURL)
                    .focused($focused, equals: .apiURL)
                if !apiURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && parsedAPI == nil {
                    Text(verbatim: "地址格式不正确").font(.footnote).foregroundStyle(AppTheme.ColorToken.negative)
                }
            } header: {
                Text(verbatim: "API 地址")
            }
            Section {
                urlField("与 API 地址相同", text: $loginURL)
                    .focused($focused, equals: .loginURL)
                if !loginIsValid {
                    Text(verbatim: "地址格式不正确").font(.footnote).foregroundStyle(AppTheme.ColorToken.negative)
                }
            } header: {
                Text(verbatim: "免验证码登录地址")
            }
            if endpoint != nil {
                Section {
                    Button(role: .destructive) { confirmsDelete = true } label: { Text(verbatim: "删除接入点") }
                        .confirmationDialog(Text(verbatim: "删除「\(trimmedName)」"), isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button(role: .destructive) {
                                deleteAndFinish()
                            } label: {
                                Text(verbatim: isEditingActive ? "删除并退出 App" : "删除")
                            }
                        } message: {
                            if isEditingActive {
                                Text(verbatim: "当前正在使用此接入点，删除后将切回默认接入点。")
                            }
                        }
                }
            }
        }
        .navigationTitle(Text(verbatim: endpoint == nil ? "添加接入点" : "编辑接入点"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: handleSaveTap) { Text(verbatim: "存储") }
                    .disabled(!canSave)
                    .confirmationDialog(Text(verbatim: "更改 API 地址"), isPresented: $confirmsActiveURLChange, titleVisibility: .visible) {
                        Button {
                            saveAndRestart()
                        } label: {
                            Text(verbatim: "存储并退出 App")
                        }
                    } message: {
                        Text(verbatim: "当前正在使用此接入点，更改 API 地址后需重启 App 生效。")
                    }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button { focused = nil } label: { Text(verbatim: "完成") }
            }
        }
    }

    private func urlField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(text: text) { Text(verbatim: prompt) }
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private func buildUpdated() -> DevEndpoint? {
        guard let api = parsedAPI else { return nil }
        return DevEndpoint(
            id: endpoint?.id ?? UUID().uuidString,
            name: trimmedName,
            apiURL: api,
            loginURL: DevEndpoint.parse(loginURL)
        )
    }

    private func handleSaveTap() {
        focused = nil
        guard let updated = buildUpdated() else { return }
        if isEditingActive && updated.apiURL != endpoint?.apiURL {
            confirmsActiveURLChange = true
            return
        }
        DevToolkitStore.shared.saveEndpoint(updated)
        dismiss()
    }

    private func saveAndRestart() {
        guard let updated = buildUpdated() else { return }
        DevToolkitStore.shared.saveEndpoint(updated)
        DevToolkitStore.shared.switchAndExit(to: updated)
    }

    private func deleteAndFinish() {
        guard let endpoint else { return }
        let store = DevToolkitStore.shared
        store.deleteEndpoint(endpoint)
        if isEditingActive, let fallback = store.builtInEndpoints.first {
            store.switchAndExit(to: fallback)
        } else {
            dismiss()
        }
    }
}
#endif
