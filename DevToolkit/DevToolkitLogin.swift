#if DEBUG
import SwiftUI

struct DevLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = DevToolkitStore.shared
    @State private var email = DevToolkitStore.shared.lastLoginEmail
    @State private var isLoading = false
    @State private var failure: String?
    @State private var endpointUnsupported = false
    @State private var successTrigger = 0
    @State private var errorTrigger = 0
    @State private var loginTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var canSubmit: Bool {
        !isLoading && Self.isValidEmail(email)
    }

    private static func isValidEmail(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return false }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    var body: some View {
        Form {
            Section {
                TextField(text: $email) { Text(verbatim: "邮箱") }
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit(submit)
            }

            Section {
                LabeledContent { Text(verbatim: store.activeEndpoint.name) } label: { Text(verbatim: "接入点") }
                LabeledContent {
                    Text(verbatim: store.activeEndpoint.loginHostDisplay).lineLimit(1).truncationMode(.middle)
                } label: {
                    Text(verbatim: "登录地址")
                }
            }

            if let failure {
                Section {
                    Label {
                        Text(verbatim: failure)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(AppTheme.ColorToken.negative)
                    }
                    if endpointUnsupported {
                        NavigationLink {
                            DevEndpointsView()
                        } label: {
                            Text(verbatim: "切换接入点")
                        }
                    }
                }
            }

            Section {
                Button(action: submit) {
                    HStack {
                        Spacer()
                        if isLoading {
                            ProgressView()
                        } else {
                            Text(verbatim: "登录")
                        }
                        Spacer()
                    }
                }
                .disabled(!canSubmit)
            }
        }
        .navigationTitle(Text(verbatim: "免验证码登录"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button { focused = false } label: { Text(verbatim: "完成") }
            }
        }
        .sensoryFeedback(.success, trigger: successTrigger)
        .sensoryFeedback(.error, trigger: errorTrigger)
        .onAppear { if email.isEmpty { focused = true } }
        .onDisappear { loginTask?.cancel() }
    }

    private func submit() {
        guard canSubmit else { return }
        focused = false
        isLoading = true
        failure = nil
        endpointUnsupported = false
        loginTask?.cancel()
        loginTask = Task {
            defer { isLoading = false }
            do {
                try await store.devLogin(email: email)
                guard !Task.isCancelled else { return }
                successTrigger += 1
                store.toastCenter?.show("已登录 \(store.lastLoginEmail)")
                if DevToolkitWindowController.existing?.isPresentingToolkit == true {
                    DevToolkitWindowController.existing?.dismissToolkit()
                } else {
                    dismiss()
                }
            } catch where error is CancellationError || error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorTrigger += 1
                endpointUnsupported = DevLoginFailure.isUnsupported(error)
                failure = endpointUnsupported
                    ? "当前接入点不支持免验证码登录"
                    : APIErrorDisplayMessage.message(for: error, locale: AppLocale.current)
            }
        }
    }
}

enum DevLoginFailure {
    static func isUnsupported(_ error: Error) -> Bool {
        if let server = error as? VicuServerError {
            return server.isUnimplemented
        }
        if let api = error as? APIClientError, case .requestFailed(let code, _) = api {
            return code == 404 || code == 501
        }
        return false
    }
}
#endif
