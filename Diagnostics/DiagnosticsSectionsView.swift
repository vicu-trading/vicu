import SwiftUI
import UIKit

struct DiagnosticsSectionsView: View {
    @Environment(AppToastCenter.self) private var toastCenter: AppToastCenter?
    private let center: DiagnosticsCenter
    @State private var copyTrigger = 0

    init(center: DiagnosticsCenter = .shared) {
        self.center = center
    }

    var body: some View {
        let sections = center.sections()

        ForEach(sections) { section in
            Section {
                ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                    LabeledContent {
                        Text(verbatim: item.value)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    } label: {
                        Text(verbatim: item.label)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(verbatim: section.title)
            }
        }

        Section {
            if center.recentErrors.isEmpty {
                Text(verbatim: "无")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(center.recentErrors) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: record.message)
                            .font(.subheadline)
                            .lineLimit(3)
                            .textSelection(.enabled)
                        Text(verbatim: "\(record.date.formatted(date: .omitted, time: .standard)) · \(record.source)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text(verbatim: "最近错误")
        }

        Section {
            Button {
                UIPasteboard.general.string = center.report()
                copyTrigger += 1
                (toastCenter ?? DevToolkitStore.shared.toastCenter)?.show("已复制诊断信息", systemImage: "doc.on.doc")
            } label: {
                Label {
                    Text(verbatim: "复制诊断信息")
                } icon: {
                    Image(systemName: "doc.on.doc")
                        .accessibilityHidden(true)
                }
            }
            .sensoryFeedback(.success, trigger: copyTrigger)

            ShareLink(
                item: DiagnosticsReportTransferable(center: center),
                preview: SharePreview(Text(verbatim: "Vicu 诊断信息"))
            ) {
                Label {
                    Text(verbatim: "分享诊断信息")
                } icon: {
                    Image(systemName: "square.and.arrow.up")
                        .accessibilityHidden(true)
                }
            }
        }
    }
}
