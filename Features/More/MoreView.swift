import SwiftUI

struct MoreView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var isExitingGuest = false

    private var notificationsEnabledSummary: String {
        let prefs = app.notificationPreferences
        let hasActiveChannel = prefs.isEnabled && prefs.tradeOrderSubmittedNotificationsEnabled
        return hasActiveChannel
            ? L10n.More.notificationsOn(locale: locale)
            : L10n.More.notificationsOff(locale: locale)
    }

    var body: some View {
        List {
            if app.isGuestSession {
                guestSection
            } else {
                accountSections
            }

            Section {
                if !app.isGuestSession {
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        AppSettingsRow(
                            title: L10n.More.notificationsRowTitle,
                            detail: notificationsEnabledSummary,
                            systemImage: AppIcon.More.notifications,
                            badgeColor: .red
                        )
                    }
                }

                NavigationLink {
                    SettingsView()
                } label: {
                    AppSettingsRow(
                        title: L10n.More.settingsRowTitle,
                        detail: app.appearanceMode.titleText(locale: locale),
                        systemImage: AppIcon.More.settings,
                        badgeColor: .gray
                    )
                }
            } header: {
                Text(L10n.More.preferencesSection)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.More.title)
        .navigationBarTitleDisplayMode(.large)
    }

    @ViewBuilder
    private var accountSections: some View {
        if let user = app.vicuSession {
            Section {
                NavigationLink {
                    AccountProfileView()
                } label: {
                    HStack(spacing: 14) {
                        let trimmedName = user.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                        AppAccountAvatar(size: 48, iconSize: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: trimmedName.isEmpty || trimmedName.contains("@") ? "Vicu" : trimmedName)
                                .font(AppTypography.rowTitle)
                            Text(verbatim: user.accountSummary).foregroundStyle(.secondary).font(AppTypography.caption)
                        }.lineLimit(1)
                        Spacer()
                        Text(verbatim: user.tier.displayTitle(locale: locale)).font(AppTypography.control)
                    }.padding(.vertical, 6).accessibilityElement(children: .combine)
                }
            }
            Section {
                Button { app.showsBrokerManager = true } label: {
                    Label(user.connections.isEmpty ? "acct.addBroker" : "acct.brokers", systemImage: "building.columns")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                if let active = app.activeLinkedIdentity {
                    NavigationLink { AccountView() } label: {
                        VStack(alignment: .leading) {
                            Text("acct.trading")
                            Text(verbatim: active.brokerSummary(locale)).font(AppTypography.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text(L10n.More.brokerageSection) }
        }
    }

    private var guestSection: some View {
        Section {
            Label("acct.guest", systemImage: "person.crop.circle")
            Button("acct.enter") { app.accessSheet = .signIn }
                .accessibilityIdentifier("acct.guestContinue")
            Button("passkey.sign_out", role: .destructive) { isExitingGuest = true }
        } footer: { Text("acct.keep") }
        .confirmationDialog("acct.exitGuest", isPresented: $isExitingGuest, titleVisibility: .visible) {
            Button("passkey.sign_out", role: .destructive) { Task { await app.logoutVicuSession() } }
        }
    }
}
