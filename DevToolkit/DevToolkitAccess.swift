import SwiftUI
import UIKit

enum DevToolkitAccess {
    static let entitlement = "dev_tools"

    static func isAllowed(_ session: VicuSession?) -> Bool {
        #if DEBUG
        true
        #else
        hasEntitlement(session)
        #endif
    }

    static func hasEntitlement(_ session: VicuSession?) -> Bool {
        guard let session, session.ready else { return false }
        return session.profile.entitlements.contains(entitlement)
    }
}

enum DevToolkitKeys {
    #if DEBUG
    static let enabled = "devToolkit.enabled"
    #else
    static let releaseEnabledUserID = "devToolkit.diagEnabledUserID"
    #endif
    static let capsuleY = "devToolkit.capsuleY"
    static let capsuleLeading = "devToolkit.capsuleLeading"
}

struct DevDiagnosticsSection: View {
    private struct DiagnosticRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    let session: VicuSession?
    @State private var copyTrigger = 0

    var body: some View {
        Section {
            ForEach(rows) { row in
                LabeledContent {
                    Text(verbatim: row.value)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                } label: {
                    Text(verbatim: row.label)
                }
                .accessibilityElement(children: .combine)
            }
            Button {
                UIPasteboard.general.string = rows.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
                copyTrigger += 1
                DevToolkitStore.shared.toastCenter?.show("已复制诊断信息", systemImage: "doc.on.doc")
            } label: {
                Label {
                    Text(verbatim: "复制诊断信息")
                } icon: {
                    Image(systemName: "doc.on.doc")
                        .accessibilityHidden(true)
                }
            }
            .sensoryFeedback(.success, trigger: copyTrigger)
        } header: {
            Text(verbatim: "诊断")
        }
    }

    private var rows: [DiagnosticRow] {
        var result: [DiagnosticRow] = [
            DiagnosticRow(label: "版本", value: AppVersionInfo.formattedVersion),
            DiagnosticRow(label: "接入点", value: APIPaths.VicuServer.resolvedEndpointDisplay),
        ]
        if let session {
            result.append(DiagnosticRow(label: "用户 ID", value: session.userID))
            if let username = session.profile.username?.trimmingCharacters(in: .whitespacesAndNewlines),
               !username.isEmpty {
                result.append(DiagnosticRow(label: "用户名", value: username))
            }
            result.append(DiagnosticRow(label: "账号类型", value: accountTypeText(for: session)))
        } else {
            result.append(DiagnosticRow(label: "用户 ID", value: "未登录"))
        }
        result.append(DiagnosticRow(label: "系统", value: "iOS \(UIDevice.current.systemVersion)"))
        return result
    }

    private func accountTypeText(for session: VicuSession) -> String {
        if session.isGuest {
            return "访客"
        }
        switch session.profile.status {
        case .active:
            return "注册用户"
        case .pendingActivation:
            return "注册用户（待激活）"
        case .disabled:
            return "注册用户（已停用）"
        }
    }
}
