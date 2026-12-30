import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app

    private var supportURL: URL {
        let isChinese = app.appLanguage.locale.language.languageCode?.identifier == "zh"
        return URL(string: isChinese ? "https://vicu.trading/zh/support/" : "https://vicu.trading/support/")!
    }

    var body: some View {
        @Bindable var app = app

        Form {
            Section {
                Picker(selection: $app.appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.title)
                            .tag(language)
                    }
                } label: {
                    AppSettingsRow(
                        title: L10n.Settings.appLanguage,
                        systemImage: AppIcon.Settings.language,
                        badgeColor: .blue
                    )
                }
                .pickerStyle(.menu)
                .tint(.secondary)
            } header: {
                Text(L10n.Settings.language)
            } footer: {
                Text(L10n.Settings.languageFooter)
            }

            if !app.isGuestSession {
                Section {
                    Toggle(isOn: $app.allowsFractionalShares) {
                        AppSettingsRow(
                            title: L10n.Settings.fractionalShares,
                            systemImage: AppIcon.Settings.fractionalShares,
                            badgeColor: .indigo
                        )
                    }
                    .tint(.green)
                    .formPositionMarker("fractional")
                } header: {
                    Text(L10n.Settings.trading)
                } footer: {
                    Text(L10n.Settings.fractionalSharesFooter)
                }
            }

            Section {
                if !app.isGuestSession {
                    Toggle(isOn: $app.showsChartTradeMarkers) {
                        AppSettingsRow(
                            title: L10n.Chart.tradeMarkers,
                            systemImage: AppIcon.Settings.tradeMarkers,
                            badgeColor: .blue
                        )
                    }
                    .tint(.green)
                    .formPositionMarker("trades")
                }

                Toggle(isOn: $app.showsChartSignalMarkers) {
                    AppSettingsRow(
                        title: L10n.Chart.signalMarkers,
                        systemImage: AppIcon.Settings.signalMarkers,
                        badgeColor: .teal
                    )
                }
                .tint(.green)
                .formPositionMarker("signals")
            } header: {
                Text(L10n.Chart.sectionTitle)
            } footer: {
                Text(app.isGuestSession ? L10n.Chart.signalMarkersFooter : L10n.Chart.markersFooter)
            }

            Section {
                AppSettingsLinkRow(
                    title: L10n.Settings.termsOfUse,
                    destination: URL(string: "https://vicu.trading/terms/")!,
                    systemImage: AppIcon.Settings.termsOfUse,
                    badgeColor: .indigo
                )
                .accessibilityIdentifier("settings.termsOfUse")
                .formPositionMarker("terms")

                AppSettingsLinkRow(
                    title: L10n.Settings.privacyPolicy,
                    destination: URL(string: "https://vicu.trading/privacy/")!,
                    systemImage: AppIcon.Settings.privacyPolicy,
                    badgeColor: .blue
                )
                .accessibilityIdentifier("settings.privacyPolicy")

                AppSettingsLinkRow(
                    title: L10n.Settings.support,
                    destination: supportURL,
                    systemImage: AppIcon.Settings.support,
                    badgeColor: .orange
                )
            } header: {
                Text(L10n.Settings.privacyAndSupport)
            }

            Section {
                AppSettingsRow(
                    title: L10n.Settings.version,
                    detail: AppVersionInfo.formattedVersion,
                    systemImage: AppIcon.Settings.version,
                    badgeColor: .blue
                )
                .devToolkitUnlockGesture()

                DevToolkitSettingsEntry()

                AppSettingsRow(
                    title: L10n.Settings.endpoint,
                    detail: APIPaths.VicuServer.resolvedEndpointDisplay,
                    systemImage: AppIcon.Settings.endpoint,
                    badgeColor: .teal
                )
                .accessibilityIdentifier("settings.endpoint")
                .formEndMarker()
            } header: {
                Text(L10n.Settings.about)
            }
        }
        .formStyle(.grouped)
        .preservesFormPosition()
        .globalNotice()
        .navigationTitle(Text(verbatim: L10n.string("settings.title", locale: app.appLanguage.locale)))
        .detailListMargins()
        .adaptiveDetailTitle()
        .appFeedback(.selection, trigger: app.appLanguage)
        .inAppWebSheet()
    }
}

#Preview {
    NavigationStack {
        SettingsView()
            .environment(AppModel())
    }
}
