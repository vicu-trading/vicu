import SwiftUI

enum MoreRoute: Hashable {
    case profile
    case notices
    case brokerAccount
    case notifications
    #if DEBUG
    case notificationPreview
    case liveActivityPreview
    #endif
    case feedback
    case appearance
    case settings
}

struct MoreTabView: View {
    @Environment(AppModel.self) private var app
    @State private var path: [MoreRoute] = []
    @State private var presentedNotice: AppNotice?

    var body: some View {
        ListDetailSplit(path: $path) {
            MoreView(path: $path)
        } destination: { route in
            detail(for: route)
                .hidesTabBarBesideVerticalToolbar()
        } placeholder: {
            NoticesView(presented: $presentedNotice)
        }
        .noticeDetail($presentedNotice)
    }

    @ViewBuilder
    private func detail(for route: MoreRoute) -> some View {
        switch route {
        case .profile:
            AccountProfileView()
        case .notices:
            NoticesView(presented: $presentedNotice)
        case .brokerAccount:
            brokerAccount
        case .notifications:
            NotificationSettingsView()
        #if DEBUG
        case .notificationPreview:
            NotificationPreviewView()
        case .liveActivityPreview:
            LiveActivityPreviewView()
        #endif
        case .feedback:
            FeedbackSettingsView()
        case .appearance:
            AppearanceSettingsView()
        case .settings:
            SettingsView()
        }
    }

    @ViewBuilder
    private var brokerAccount: some View {
        if let current = app.currentBrokerConnection, !current.oauthConnected {
            BrokerConnectionDetailView(snapshot: current)
        } else {
            AccountView()
        }
    }
}

struct MoreView: View {
    @Binding var path: [MoreRoute]
    @UserPreference(AppConfigurationKeys.App.marketColors) private var marketColors
    @Environment(AppModel.self) private var app
    @Environment(\.isListDetailExpanded) private var isListDetailExpanded
    @Environment(\.locale) private var locale

    private var selection: Binding<MoreRoute?> {
        Binding {
            path.first
        } set: { route in
            guard path.count <= 1 || (route != nil && route != path.first) else { return }
            let selection = route.map { [$0] } ?? []
            if path != selection { path = selection }
        }
    }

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
        List(selection: selection) {
            if app.isGuestSession {
                guestSection
            } else if let user = app.vicuSession {
                profileSection(user)
            }

            Section {
                NavigationLink(value: MoreRoute.notices) {
                    AppSettingsRow(
                        title: L10n.Notices.title,
                        systemImage: AppIcon.More.notices,
                        badgeColor: .blue
                    )
                }
                .sidebarRowBackground(isSelected: (path.first ?? .notices) == .notices)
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
                    NavigationLink(value: MoreRoute.notifications) {
                        AppSettingsRow(
                            title: L10n.More.notificationsRowTitle,
                            detail: notificationsEnabledSummary,
                            systemImage: AppIcon.More.notifications,
                            badgeColor: .red
                        )
                    }
                    .sidebarRowBackground(isSelected: path.first == .notifications)
                }

                NavigationLink(value: MoreRoute.feedback) {
                    AppSettingsRow(
                        title: "feedback.title",
                        detail: feedbackSummary,
                        systemImage: "waveform",
                        badgeColor: .purple
                    )
                }
                .sidebarRowBackground(isSelected: path.first == .feedback)

                NavigationLink(value: MoreRoute.appearance) {
                    AppSettingsRow(
                        title: L10n.Settings.appearance,
                        subtitle: app.appearanceMode.titleText(locale: locale) + " · " + marketColors.title(locale: locale),
                        systemImage: AppIcon.Settings.appearance,
                        badgeColor: .indigo
                    )
                }
                .sidebarRowBackground(isSelected: path.first == .appearance)
                .accessibilityIdentifier("more.appearance")

                NavigationLink(value: MoreRoute.settings) {
                    AppSettingsRow(
                        title: L10n.Settings.title,
                        systemImage: AppIcon.More.settings,
                        badgeColor: .teal
                    )
                }
                .sidebarRowBackground(isSelected: path.first == .settings)
            } header: {
                Text(L10n.More.preferencesSection)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .globalNotice()
        .navigationTitle(Text(verbatim: L10n.string("more.title", locale: locale)))
        .navigationBarTitleDisplayMode(isListDetailExpanded ? .inline : .large)
        .task(id: app.vicuSession?.userID) {
            if let user = app.vicuSession, user.profile.username == nil {
                await app.refreshVicuUserSessionSilently()
            }
        }
    }

    private func profileSection(_ user: VicuSession) -> some View {
        Section {
            NavigationLink(value: MoreRoute.profile) {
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
            .sidebarRowBackground(isSelected: path.first == .profile)
        }
    }

    @ViewBuilder
    private func tradingAccountRows(_ user: VicuSession) -> some View {
        let current = app.currentBrokerConnection
        if let current {
            NavigationLink(value: MoreRoute.brokerAccount) {
                BrokerConnectionRow(identity: current)
            }
            .sidebarRowBackground(isSelected: path.first == .brokerAccount)
        }
        if user.connections.count > 1 || (current == nil && !user.connections.isEmpty) {
            Button { app.showsBrokerManager = true } label: {
                HStack(spacing: 12) {
                    BrokerActionLabel(
                        title: current == nil ? "acct.chooseAccount" : "acct.switchAccount",
                        systemImage: "arrow.left.arrow.right",
                        detail: "acct.accountCount \(user.connections.count)"
                    )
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
            .sidebarRowBackground()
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
        .sidebarRowBackground()
    }

    private var guestSection: some View {
        Section {
            Group {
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
            }
            .sidebarRowBackground()
        } footer: { Text("acct.keep") }
    }
}
