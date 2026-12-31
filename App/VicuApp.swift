import SwiftUI
import WidgetKit

@main
enum AppEntry {
    @MainActor
    static func main() {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["XCTestConfigurationFilePath"] != nil || environment["XCInjectBundleInto"] != nil {
            UnitTestHostApp.main()
            return
        }
        #endif
        VicuApp.main()
    }
}

#if DEBUG
struct UnitTestHostApp: App {
    var body: some Scene {
        WindowGroup { Color.clear }
    }
}
#endif

struct VicuApp: App {
    @UIApplicationDelegateAdaptor(VicuAppDelegate.self) private var appDelegate
    @State private var appModel = AppModel()
    @State private var toastCenter = AppToastCenter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appModel)
                .environment(appModel.brokerRuntime)
                .environment(toastCenter)
                .environment(appModel.permissions)
                .task {
                    AppImagePipeline.makeShared()
                    RetiredAPIKeyCleanup.removeStoredKeys(configurationStore: appModel.services.configurationStore)
                    DevToolkitStore.shared.attach(app: appModel, toastCenter: toastCenter)
                    await appModel.bootstrap()
                    #if DEBUG
                    await DevLaunchLogin.runIfRequested(toastCenter: toastCenter)
                    #endif
                    if appModel.activeAccountContext == nil,
                       appModel.vicuSession?.isGuest == false,
                       appModel.vicuSession?.profile.status != .disabled {
                        await appModel.refreshVicuUserSessionSilently()
                    }
                }
        }
    }
}

private struct RootView: View {
    @UserPreference(AppConfigurationKeys.App.loadingStyle) private var loadingStyle
    @UserPreference(AppConfigurationKeys.App.refreshStyle) private var refreshStyle
    @UserPreference(AppConfigurationKeys.App.marketColors) private var marketColors
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var windowSizeClass
    @State private var displayedSelectedTab: AppTab?
    @State private var ordersNavigationPath: [OrdersRoute] = []
    @State private var marketsNavigationPath: [MarketsRoute] = []
    @State private var marketsStackID = UUID()
    @State private var searchNavigationPath: [MarketSearchRoute] = []
    @State private var isSearchFocusRequested = false
    @State private var showsNotificationPrimer = false
    @State private var shouldRequestNotificationsAfterPrimer = false
    @State private var isRequestingNotificationsAfterPrimer = false

    private var root: some View {
        @Bindable var app = app

        return Group {
            switch app.credentialGateState {
            case .loading:
                CredentialBootstrapView()
            case .requiresCredentials:
                BrokerOnboardingView()
            case .requiresActivation:
                AccountAccess(route: .activation, mandatory: true)
            case .disabled:
                ContentUnavailableView {
                    Label(L10n.string("acct.disabled", locale: app.appLanguage.locale), systemImage: "person.crop.circle.badge.exclamationmark")
                } actions: {
                    Button(L10n.VicuOAuth.logoutAction) { app.isConfirmingSignOut = true }
                }
            case .unlocked:
                appTabs(selection: $app.selectedTab)
                    .id(app.pageCacheScopeID)
            }
        }
    }

    private var accountPresentation: some View {
        @Bindable var app = app
        return root
        .modifier(AccountSignOutConfirmation())
        .sheet(item: $app.accessSheet) { route in
            AccountAccess(route: route)
        }
        .sheet(isPresented: $app.showsBrokerManager, onDismiss: {
            app.flushPendingPaperAccountPrompt()
        }) {
            BrokerManager(usesRegularWidth: windowSizeClass == .regular)
                .interactiveDismissDisabled(app.isOAuthAuthorizing)
                .inAppWebSheet()
        }
        .alert(L10n.string("acct.membership", locale: app.appLanguage.locale), isPresented: Binding(get: { app.accountNotice != nil }, set: { if !$0 { app.accountNotice = nil } })) {
            Button(L10n.string("acct.refresh", locale: app.appLanguage.locale)) { Task { await app.refreshVicuUserSessionSilently() } }
            Button(L10n.string("acct.cancel", locale: app.appLanguage.locale), role: .cancel) {}
        } message: { Text(verbatim: app.accountNotice ?? "") }
    }

    private var brokerPresentation: some View {
        accountPresentation
        .overlay {
            AppToastOverlay()
        }
        .sheet(
            item: Binding<OAuthReconnectPrompt?>(
                get: { app.showsBrokerManager ? nil : app.oauthReconnectPrompt },
                set: { nextValue in
                    if nextValue == nil {
                        app.dismissOAuthReconnectSheet()
                    } else {
                        app.oauthReconnectPrompt = nextValue
                    }
                }
            ),
            onDismiss: {
                app.flushPendingPaperAccountPrompt()
            }
        ) { prompt in
            BrokerConnectSheet(prompt: prompt)
                .inAppWebSheet()
        }
        .sheet(
            item: Binding<BrokerConnectPrompt?>(
                get: { app.showsBrokerManager ? nil : app.brokerConnectPrompt },
                set: { nextValue in
                    if nextValue == nil {
                        app.dismissBrokerConnectSheet()
                    } else {
                        app.brokerConnectPrompt = nextValue
                    }
                }
            ),
            onDismiss: {
                app.flushPendingPaperAccountPrompt()
                app.presentPendingBrokerAccountChoice()
            }
        ) { _ in
            BrokerConnectSheet()
                .inAppWebSheet()
        }
        .sheet(
            item: Binding<PaperAccountConnectedPrompt?>(
                get: { app.paperAccountConnectedPrompt },
                set: { nextValue in
                    if nextValue == nil {
                        app.dismissPaperAccountConnectedPrompt()
                    } else {
                        app.paperAccountConnectedPrompt = nextValue
                    }
                }
            )
        ) { prompt in
            PaperAccountConnectedSheet(prompt: prompt)
                .inAppWebSheet()
        }
    }

    var body: some View {
        brokerPresentation
        .onAppear {
            AppFeedback.shared.configure(app.preferences, active: scenePhase == .active) { [weak model = app] in
                model?.activeAccountContext?.identityID
            }
        }
        .onChange(of: NavigationResetKey(owner: app.vicuSession?.userID, scope: app.pageCacheScopeID)) { old, new in
            AppFeedback.shared.cancelPending()
            ordersNavigationPath = []
            guard old.owner == new.owner, new.owner != nil else {
                marketsNavigationPath = []
                searchNavigationPath = []
                return
            }
            searchNavigationPath = searchNavigationPath.suffix(1)
            guard let current = marketsNavigationPath.last else {
                return
            }
            switch current {
            case .asset, .theme, .signals:
                marketsNavigationPath = [current]
            case .buySignals, .themesDirectory, .dynamics:
                marketsNavigationPath = []
            }
        }
        .alert(L10n.string("acct.linkUnavailable", locale: app.appLanguage.locale), isPresented: Binding(
            get: { app.accessSheet == nil && app.showInvalidEmailLink },
            set: { app.showInvalidEmailLink = $0 }
        )) {
            Button(L10n.string("acct.done", locale: app.appLanguage.locale), role: .cancel) {}
        } message: {
            Text(L10n.string("acct.useLatestMail", locale: app.appLanguage.locale))
        }
        .onOpenURL { url in
            app.handleDeepLink(url)
        }
        .task(id: canPrimeNotifications) {
            guard canPrimeNotifications else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, canPrimeNotifications else { return }
            shouldRequestNotificationsAfterPrimer = false
            showsNotificationPrimer = true
        }
        .sheet(isPresented: $showsNotificationPrimer, onDismiss: {
            guard shouldRequestNotificationsAfterPrimer else {
                isRequestingNotificationsAfterPrimer = false
                return
            }
            shouldRequestNotificationsAfterPrimer = false
            guard app.vicuSession?.ready == true else {
                isRequestingNotificationsAfterPrimer = false
                return
            }
            Task {
                defer { isRequestingNotificationsAfterPrimer = false }
                await app.pushAlerts.requestPermission()
            }
        }) {
            NotificationPermissionPrimer {
                shouldRequestNotificationsAfterPrimer = true
                isRequestingNotificationsAfterPrimer = true
            }
        }
        .onChange(of: app.vicuSession?.ready) { _, isReady in
            if isReady != true, showsNotificationPrimer {
                shouldRequestNotificationsAfterPrimer = false
                isRequestingNotificationsAfterPrimer = false
                showsNotificationPrimer = false
            }
        }
        .task(id: app.vicuSession?.ready == true && app.activeAccountContext != nil ? app.vicuSession?.userID : nil) {
            await app.followOrderUpdates()
        }
        .background {
            KeyboardOverlapReader { covered in
                app.noticeStore.showsKeyboard = covered
            }
            .ignoresSafeArea()
        }
        .task(id: scenePhase == .background ? nil : app.noticeStore.scopeRevision) {
            guard scenePhase != .background else { return }
            await app.followNotices()
        }
        .onChange(of: scenePhase) { _, phase in
            AppFeedback.shared.setActive(phase == .active)
            switch phase {
            case .background:
                app.noticeStore.suspend()
                app.services.realtime.setSuspended(true)
            case .active:
                app.services.realtime.setSuspended(false)
                if app.isCredentialBootstrapComplete && !app.isOAuthAuthorizing {
                    Task { await app.refreshAuthProviders() }
                }
                Task {
                    await app.permissions.refreshTracked(excluding: .notifications)
                    if app.isCredentialBootstrapComplete {
                        await app.pushAlerts.sceneDidBecomeActive()
                    }
                }
                Task { @MainActor in
                    if app.isCredentialBootstrapComplete {
                        await app.liveActivities.sceneDidBecomeActive()
                    }
                    if app.activeAccountContext != nil {
                        await app.refresh()
                    } else if app.vicuSession?.isGuest == false, app.vicuSession?.profile.status != .disabled {
                        await app.refreshVicuUserSessionSilently()
                    }
                }
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        .environment(\.vicuLoadingStyle, loadingStyle)
        .environment(\.vicuRefreshStyle, refreshStyle)
        .environment(\.marketColors, marketColors)
        .onChange(of: marketColors, initial: true) { _, mode in
            if mode.share(in: MarketColorMode.sharedDefaults) {
                WidgetCenter.shared.reloadTimelines(ofKind: MarketColorMode.widgetKind)
            }
            Task { await app.liveActivities.marketColorsDidChange(to: mode) }
        }
        .environment(\.locale, app.appLanguage.locale)
        .preferredColorScheme(app.appearanceMode.colorScheme)
        .onChange(of: app.appearanceMode) { _, mode in
            DevToolkitWindowController.existing?.applyAppearance(mode)
        }
    }

    private var canPrimeNotifications: Bool {
        scenePhase == .active
            && app.pushAlerts.reviewingOrderID == nil
            && !showsNotificationPrimer
            && !isRequestingNotificationsAfterPrimer
            && app.credentialGateState == .unlocked
            && app.vicuSession?.ready == true
            && app.notificationPreferences.isEnabled
            && app.permissions.status(of: .notifications) == .notDetermined
            && !app.permissions.isRequesting(.notifications)
            && !app.isOAuthAuthorizing
            && !app.isSigningOut
            && !app.isConfirmingSignOut
            && !app.showsBrokerManager
            && app.accessSheet == nil
            && app.accountNotice == nil
            && !app.showInvalidEmailLink
            && app.oauthReconnectPrompt == nil
            && app.brokerConnectPrompt == nil
            && app.paperAccountConnectedPrompt == nil
            && app.pendingOrderDetailRequest == nil
            && app.pendingThemeSlug == nil
            && app.pendingSignalRequest == nil
            && app.pendingOrdersListRequest == nil
            && app.pendingCancellationOrderID == nil
            && ordersNavigationPath.isEmpty
            && marketsNavigationPath.isEmpty
            && app.selectedTab != .search
            && searchNavigationPath.isEmpty
    }

    private func appTabs(selection: Binding<AppTab>) -> some View {
        let iconTab = displayedSelectedTab ?? selection.wrappedValue

        return TabView(selection: tappedTab(selection.withFeedback(.selection))) {
            Tab(
                L10n.Tab.home,
                image: AppIcon.Tab.assetName(for: .home, isSelected: iconTab == .home),
                value: AppTab.home
            ) {
                NavigationStack {
                    HomeView()
                }
                .environment(\.isSelectedTab, app.selectedTab == .home)
            }

            Tab(
                L10n.Tab.markets,
                image: AppIcon.Tab.assetName(for: .markets, isSelected: iconTab == .markets),
                value: AppTab.markets
            ) {
                MarketsTabView(navigationPath: $marketsNavigationPath)
                    .id(marketsStackID)
                    .environment(\.isSelectedTab, app.selectedTab == .markets)
            }

            Tab(
                L10n.Tab.orders,
                image: AppIcon.Tab.assetName(for: .orders, isSelected: iconTab == .orders),
                value: AppTab.orders
            ) {
                OrdersTabView(navigationPath: $ordersNavigationPath)
                    .environment(\.isSelectedTab, app.selectedTab == .orders)
            }

            Tab(
                L10n.Tab.more,
                image: AppIcon.Tab.assetName(for: .more, isSelected: iconTab == .more),
                value: AppTab.more
            ) {
                MoreTabView()
                    .environment(\.isSelectedTab, app.selectedTab == .more)
            }

            Tab(
                L10n.Markets.searchTitle,
                systemImage: AppIcon.Tab.search,
                value: AppTab.search,
                role: Self.searchTabRole
            ) {
                MarketSearchView(navigationPath: $searchNavigationPath, isFocusRequested: $isSearchFocusRequested)
                    .environment(\.isSelectedTab, app.selectedTab == .search)
            }
        }
        .task(id: app.selectedTab) {
            let targetTab = app.selectedTab
            guard let currentTab = displayedSelectedTab, !reduceMotion else {
                displayedSelectedTab = targetTab
                return
            }
            guard currentTab != targetTab else {
                return
            }
            try? await Task.sleep(for: Self.tabIconSwapDelay)
            guard !Task.isCancelled else {
                return
            }
            displayedSelectedTab = targetTab
        }
        .task {
            openPendingOrderDetail(app.pendingOrderDetailRequest)
        }
        .onChange(of: app.pendingOrderDetailRequest) { _, request in
            openPendingOrderDetail(request)
        }
        .onChange(of: app.pendingCancellationOrderID) { _, id in
            if id != nil, !ordersNavigationPath.isEmpty {
                ordersNavigationPath = []
            }
        }
        .task {
            openPendingTheme(app.pendingThemeSlug)
        }
        .onChange(of: app.pendingThemeSlug) { _, slug in
            openPendingTheme(slug)
        }
        .task {
            openPendingSignals(app.pendingSignalRequest)
        }
        .onChange(of: app.pendingSignalRequest) { _, request in
            openPendingSignals(request)
        }
    }

    private func tappedTab(_ selection: Binding<AppTab>) -> Binding<AppTab> {
        Binding {
            selection.wrappedValue
        } set: { tab in
            selection.wrappedValue = tab
            isSearchFocusRequested = tab == .search
        }
    }

    private static let tabIconSwapDelay: Duration = .milliseconds(260)

    private static var searchTabRole: TabRole {
        if #available(iOS 27.0, *) {
            .prominent
        } else {
            .search
        }
    }

    private func openPendingSignals(_ request: SignalNavigationRequest?) {
        guard let request else { return }
        app.selectedTab = .markets
        marketsNavigationPath = [.signals(request)]
        app.consumeSignalRequest(request)
    }

    private func openPendingOrderDetail(_ request: OrderDetailNavigationRequest?) {
        guard let request else {
            return
        }
        guard app.activeAccountContext != nil else {
            app.consumeOrderDetailRequest(request)
            return
        }

        if app.selectedTab != .orders {
            app.selectedTab = .orders
        }
        ordersNavigationPath = [.request(request, app.portfolio.orders.first { $0.id == request.orderID })]
        app.consumeOrderDetailRequest(request)
    }

    private func openPendingTheme(_ slug: String?) {
        guard let slug else {
            return
        }
        app.pendingThemeSlug = nil
        if app.selectedTab != .markets {
            app.selectedTab = .markets
        }
        let resolvedTheme = app.investmentThemes.first(where: { $0.slug == slug })
            ?? InvestmentTheme(id: slug, slug: slug, name: slug)
        marketsNavigationPath = [.theme(ThemeNavigationDestination(theme: resolvedTheme))]
        marketsStackID = UUID()
    }
}

private struct NavigationResetKey: Equatable {
    let owner: String?
    let scope: String?
}

private struct CredentialBootstrapView: View {
    var body: some View {
        VicuLoadingView(L10n.BrokerSettings.bootstrapLoading)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
    }
}
