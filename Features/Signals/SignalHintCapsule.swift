import SwiftUI

struct SignalHintCapsule: View {
    let hint: SignalHint
    let open: () -> Void
    let dismiss: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(AppTheme.ColorToken.positive)
                        .accessibilityHidden(true)
                    Text(L10n.Signals.text("hint.\(hint.horizon.rawValue)", locale: locale))
                        .foregroundStyle(.primary)
                }
                .padding(.leading, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("asset.signalHint")

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L10n.Signals.text("hint.dismiss", locale: locale))
        }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
        .buttonStyle(.plain)
        .background {
            Capsule()
                .fill(Color(.secondarySystemFill))
                .padding(.vertical, 6)
        }
        .fixedSize()
    }
}
