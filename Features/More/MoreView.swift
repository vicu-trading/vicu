import SwiftUI

struct MoreView: View {
    @UserPreference(AppConfigurationKeys.App.marketColors) private var marketColors
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    private var notificationsEnabledSummary: String {
        let prefs = app.notificationPreferences
        let hasActiveChannel = prefs.isEnabled
            && app.pushAlerts.isAuthorized
            && (prefs.tradeOrderSubmittedNotificationsEnabled || app.pushAlerts.preferences.isAnyEnabled)
        return hasActiveChannel
            ? L10n.More.notificationsOn(locale: locale)
            : L10n.More.notificationsOff(locale: locale)
    }

    private var feedbackSummary: String {
        let settings = app.preferences[FeedbackPreferences.key]
        switch (settings.sounds, settings.haptics) {
        case (true, true): return L10n.More.notificationsOn(locale: locale)
        case (false, false): return L10n.More.notificationsOff(locale: locale)
        case (true, false): return L10n.string("feedback.soundsOnly", locale: locale)
        case (false, true): return L10n.string("feedback.hapticsOnly", locale: locale)
        }
    }

    var body: some View {
        List {
            if app.isGuestSession {
                guestSection
            } else if let user = app.vicuSession {
                profileSection(user)
            }

            Section {
                NavigationLink {
                    NoticesView()
                } label: {
                    AppSettingsRow(
                        title: L10n.Notices.title,
                        systemImage: AppIcon.More.notices,
                        badgeColor: .blue
                    )
                }
                .accessibilityIdentifier("more.notices")
            }

            if !app.isGuestSession, let user = app.vicuSession {
                Section {
                    tradingAccountRows(user)
                        .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                } header: { Text(L10n.More.brokerageSection) }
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
                    FeedbackSettingsView()
                } label: {
                    AppSettingsRow(
                        title: "feedback.title",
                        detail: feedbackSummary,
                        systemImage: "waveform",
                        badgeColor: .purple
                    )
                }

                NavigationLink {
                    AppearanceSettingsView()
                } label: {
                    AppSettingsRow(
                        title: L10n.Settings.appearance,
                        subtitle: app.appearanceMode.titleText(locale: locale) + " · " + marketColors.title(locale: locale),
                        systemImage: AppIcon.Settings.appearance,
                        badgeColor: .indigo
                    )
                }
                .accessibilityIdentifier("more.appearance")

                NavigationLink {
                    SettingsView()
                } label: {
                    AppSettingsRow(
                        title: L10n.More.settingsRowTitle,
                        systemImage: AppIcon.More.settings,
                        badgeColor: .teal
                    )
                }
            } header: {
                Text(L10n.More.preferencesSection)
            }
        }
        .listStyle(.insetGrouped)
        .globalNotice()
        .navigationTitle(L10n.More.title)
        .navigationBarTitleDisplayMode(.large)
        .task(id: app.vicuSession?.userID) {
            if let user = app.vicuSession, user.profile.username == nil {
                await app.refreshVicuUserSessionSilently()
            }
        }
    }

    private func profileSection(_ user: VicuSession) -> some View {
        Section {
            NavigationLink {
                AccountProfileView()
            } label: {
                HStack(spacing: 14) {
                    AppAccountAvatar(size: 48, iconSize: 44)
                    Text(verbatim: user.accountTitle)
                        .font(AppTypography.rowTitle)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer()
                    Text(verbatim: user.tier.displayTitle(locale: locale)).font(AppTypography.control)
                }.padding(.vertical, 6).accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func tradingAccountRows(_ user: VicuSession) -> some View {
        let current = app.currentBrokerConnection
        if let current {
            NavigationLink {
                if current.oauthConnected {
                    AccountView()
                } else {
                    BrokerConnectionDetailView(snapshot: current)
                }
            } label: {
                BrokerConnectionRow(identity: current)
            }
        }
        if user.connections.count > 1 || (current == nil && !user.connections.isEmpty) {
            Button { app.showsBrokerManager = true } label: {
                HStack(spacing: 12) {
                    BrokerActionLabel(
                        title: current == nil ? "acct.chooseAccount" : "acct.switchAccount",
                        systemImage: "arrow.left.arrow.right"
                    )
                    Spacer(minLength: 8)
                    Text("acct.accountCount \(user.connections.count)")
                        .font(AppTypography.rowMeta)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .disabled(app.isOAuthAuthorizing)
        }
        Button { app.presentBrokerConnectSheet() } label: {
            BrokerActionLabel(
                title: user.connections.isEmpty ? "acct.connectAccount" : "acct.connectMore",
                systemImage: "plus"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(app.isOAuthAuthorizing)
    }

    private var guestSection: some View {
        Section {
            LabeledContent {
                if let username = app.vicuSession?.profile.username {
                    Text(verbatim: username).monospacedDigit()
                }
            } label: {
                Label("acct.guest", systemImage: "person.crop.circle")
            }
            Button("acct.enter") { app.accessSheet = .signIn }
                .accessibilityIdentifier("acct.guestContinue")
            Button(L10n.VicuOAuth.logoutAction, role: .destructive) { app.isConfirmingSignOut = true }
        } footer: { Text("acct.keep") }
    }
}
