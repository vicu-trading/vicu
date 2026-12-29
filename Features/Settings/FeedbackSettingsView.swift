import SwiftUI

struct FeedbackSettingsView: View {
    @UserPreference(FeedbackPreferences.key) private var settings

    var body: some View {
        Form {
            Section {
                Toggle("feedback.sounds", isOn: $settings.sounds)
                Toggle("feedback.haptics", isOn: $settings.haptics)
                VStack(alignment: .leading, spacing: 8) {
                    Text("feedback.strength")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(settings.haptics ? .primary : Color(.tertiaryLabel))
                    Picker("feedback.strength", selection: $settings.strength) {
                        Text("feedback.strength.light").tag(HapticStrength.light)
                        Text("feedback.strength.medium").tag(HapticStrength.medium)
                        Text("feedback.strength.strong").tag(HapticStrength.strong)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .tint(.primary)
                    .onChange(of: settings.strength) { AppFeedback.shared.preview(.selection) }
                }
                .disabled(!settings.haptics)
            }
            .tint(.green)

            Section("feedback.details") {
                Toggle("feedback.keypad", isOn: $settings.keypadSounds)
                    .disabled(!settings.sounds)
                Toggle("feedback.chart", isOn: $settings.chartHaptics)
                    .disabled(!settings.haptics)
                Toggle("feedback.orders", isOn: $settings.orderSounds)
                    .disabled(!settings.sounds)
            }
            .tint(.green)

            Section("feedback.preview") {
                preview("feedback.tick", .favoriteAdded)
                preview("feedback.latch", .accountChanged)
                preview("feedback.glass", .saved)
                preview("feedback.knock", .orderRejected)
            }
        }
        .globalNotice()
        .navigationTitle("feedback.title")
        .detailListMargins()
        .adaptiveDetailTitle()
        .onChange(of: settings.sounds) { AppFeedback.shared.prepare() }
        .onChange(of: settings.haptics) { AppFeedback.shared.prepare() }
        .onChange(of: settings.chartHaptics) { AppFeedback.shared.prepare() }
    }

    private func preview(_ label: LocalizedStringKey, _ event: FeedbackEvent) -> some View {
        let isSilent = settings.silences(event)

        return Button {
            AppFeedback.shared.preview(event)
        } label: {
            HStack {
                Text(label)
                Spacer()
                Image(systemName: "play.circle")
                    .font(.title3)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(isSilent ? Color(.tertiaryLabel) : .primary)
        }
        .disabled(isSilent)
        .accessibilityHint("feedback.previewHint")
    }
}
