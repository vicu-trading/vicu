import SwiftUI
import UIKit

struct AppCopyableIdentifier: View {
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    let value: String
    var displayValue: String?
    var copyLabel: LocalizedStringKey = L10n.Common.copy
    var accessibilityLabel: LocalizedStringKey?
    var leadingCount: Int = 8
    var trailingCount: Int = 6
    var font: Font = AppTypography.rowMeta.monospaced()
    var foregroundColor: Color = .secondary
    var minHeight: CGFloat? = nil

    @State private var isRecentlyCopied = false
    @State private var copyFeedbackTrigger = 0
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button(action: copy) {
            HStack(spacing: 6) {
                Text(abbreviatedValue)
                    .font(font)
                    .foregroundStyle(foregroundColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .minimumScaleFactor(0.85)

                Image(systemName: isRecentlyCopied ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(isRecentlyCopied ? .semibold : .regular))
                    .foregroundStyle(isRecentlyCopied ? AppTheme.ColorToken.positive : Color(.tertiaryLabel))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 2)
            .frame(minHeight: minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .appFeedback(.copied, trigger: copyFeedbackTrigger)
        .contextMenu {
            Button(action: copy) {
                Label(copyLabel, systemImage: "doc.on.doc")
            }
        }
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(accessibilityLabel ?? copyLabel)
        .accessibilityValue(value)
        .accessibilityHint(L10n.Common.copyToClipboardHint)
    }

    private var abbreviatedValue: String {
        Self.abbreviated(
            AppFormatter.displayText(displayValue ?? value),
            leadingCount: leadingCount,
            trailingCount: trailingCount
        )
    }

    static func abbreviated(_ raw: String, leadingCount: Int = 8, trailingCount: Int = 6) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard leadingCount > 0, trailingCount > 0 else {
            return trimmed
        }
        guard trimmed.count > leadingCount + trailingCount + 1 else {
            return trimmed
        }

        let prefix = trimmed.prefix(leadingCount)
        let suffix = trimmed.suffix(trailingCount)
        return "\(prefix)…\(suffix)"
    }

    private func copy() {
        UIPasteboard.general.string = value
        copyFeedbackTrigger += 1
        toastCenter.show(L10n.Common.copiedToClipboard(locale: locale))

        resetTask?.cancel()
        withAnimation(.snappy(duration: 0.2)) {
            isRecentlyCopied = true
        }
        resetTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.2)) {
                isRecentlyCopied = false
            }
        }
    }
}

#Preview {
    VStack(alignment: .trailing, spacing: 16) {
        AppCopyableIdentifier(value: "10806a57-a959-4e3b-8a10-35afe52cb1bc")
        AppCopyableIdentifier(value: "vicu-f8151853-42aa-4c9b-9b1c-b68a96beb47d")
        AppCopyableIdentifier(value: "8ccae427-5dd0-41fe-9c12-7ba5e422c766")
    }
    .environment(AppToastCenter())
    .padding()
}
