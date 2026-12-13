@preconcurrency import ActivityKit
import Foundation

@MainActor
final class LiveActivityCoordinator {
    private static let sessionMarketName = "NYSE"
    private static let scopeStorageKey = AppConfigurationKey<String>(
        namespace: "liveActivities",
        name: "activeScopeID",
        defaultValue: ""
    )

    private weak var app: AppModel?

    private var orderActivity: Activity<OrderActivityAttributes>?
    private var sessionActivity: Activity<SessionActivityAttributes>?
    private var lastOrderContent: OrderActivityAttributes.ContentState?
    private var lastSessionContent: SessionActivityAttributes.ContentState?
    private var lastMarketOverviewFetch: Date?
    private var activeScopeID: String?
    private var isRunning = false

    init(app: AppModel) {
        self.app = app
    }

    func start() async {
        guard let app, app.canUseAlpacaAPI, let scopeID = app.activeAccountContext?.cacheScopeID else {
            await stop()
            return
        }

        if isRunning {
            guard await ensureActiveScope() != nil else {
                return
            }
            await refreshAll()
            return
        }

        isRunning = true
        await adoptExistingActivities(for: scopeID)
        await refreshAll()
    }

    func stop() async {
        isRunning = false
        activeScopeID = nil
        lastMarketOverviewFetch = nil
        app?.services.configurationStore.removeValue(for: Self.scopeStorageKey)
        await endAllActivities(policy: .immediate)
    }

    func settingsDidChange() async {
        guard let app, isRunning else {
            return
        }

        guard await ensureActiveScope() != nil else {
            return
        }

        guard app.liveActivitySettings.isEnabled else {
            await endAllActivities(policy: .immediate)
            return
        }

        if !app.liveActivitySettings.orderCardEnabled {
            await endOrderActivity(policy: .immediate)
        }

        if !app.liveActivitySettings.sessionCardEnabled {
            await endSessionActivity(policy: .immediate)
        }

        await refreshAll()
    }

    func portfolioDidRefresh() async {
        guard isRunning else {
            return
        }

        guard await ensureActiveScope() != nil else {
            return
        }

        await refreshAll()
    }

    func orderDidChange(_ order: AlpacaOrder) async {
        guard isRunning, let app else {
            return
        }

        guard await ensureActiveScope() != nil else {
            return
        }

        await refreshOrderCard(
            orders: app.portfolio.orders,
            preferred: order
        )
    }

    func tradeEventDidArrive(_ event: AlpacaTradeEvent) async {
        guard isRunning, let app else {
            return
        }

        guard await ensureActiveScope() != nil else {
            return
        }

        await refreshOrderCard(
            orders: app.portfolio.orders,
            preferred: event.order
        )
    }

    func marketOverviewDidChange(_ overview: MarketOverview?) async {
        guard isRunning else {
            return
        }

        guard await ensureActiveScope() != nil else {
            return
        }

        await refreshSessionCard(overview: overview)
    }

    func sceneDidBecomeActive() async {
        guard let app, app.canUseAlpacaAPI, app.activeAccountContext != nil else {
            await stop()
            return
        }

        guard isRunning else {
            return
        }

        guard await ensureActiveScope() != nil else {
            return
        }

        await refreshAll()
    }

    private func ensureActiveScope() async -> String? {
        guard let app, app.canUseAlpacaAPI, let scopeID = app.activeAccountContext?.cacheScopeID else {
            await stop()
            return nil
        }

        if let activeScopeID, activeScopeID != scopeID {
            lastMarketOverviewFetch = nil
            await endAllActivities(policy: .immediate)
        }

        if activeScopeID != scopeID {
            activeScopeID = scopeID
            app.services.configurationStore.setValue(scopeID, for: Self.scopeStorageKey)
        }

        return scopeID
    }

    private func isCurrent(_ scopeID: String?) -> Bool {
        isRunning && activeScopeID == scopeID
    }

    private func refreshOrderCard(orders: [AlpacaOrder], preferred: AlpacaOrder?) async {
        guard let app, isRunning else {
            return
        }

        let settings = app.liveActivitySettings
        guard settings.isEnabled, settings.orderCardEnabled else {
            await endOrderActivity(policy: .immediate)
            return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        let now = Date()
        guard preferred != nil || app.portfolio.hasLoadedOrders else {
            return
        }

        guard let order = preferred ?? LiveActivityPolicy.representativeOrder(in: orders, now: now) else {
            await endOrderActivity(policy: .immediate)
            return
        }

        let workingCount = LiveActivityPolicy.workingOrderCount(in: orders)
        let locale = app.appLanguage.locale
        let attributes = LiveActivityPresentation.orderAttributes(
            for: order,
            locale: locale
        )
        let content = LiveActivityPresentation.orderContent(
            for: order,
            additionalWorkingCount: max(0, workingCount - 1),
            locale: locale,
            now: now
        )

        await pushOrder(attributes: attributes, content: content, now: now)
    }

    private func pushOrder(
        attributes: OrderActivityAttributes,
        content: OrderActivityAttributes.ContentState,
        now: Date
    ) async {
        let scopeID = activeScopeID
        if let activity = orderActivity, activity.attributes.orderID == attributes.orderID {
            if content.phase.isTerminal {
                orderActivity = nil
                lastOrderContent = nil
                await activity.end(
                    ActivityContent(state: content, staleDate: nil),
                    dismissalPolicy: LiveActivityPolicy.dismissalDate(for: content.phase, now: now)
                        .map { .after($0) } ?? .default
                )
            } else if content != lastOrderContent {
                lastOrderContent = content
                await activity.update(
                    ActivityContent(
                        state: content,
                        staleDate: LiveActivityPolicy.staleDate(for: content.phase, now: now)
                    )
                )
            }
            return
        }

        await endOrderActivity(policy: .immediate)

        guard isCurrent(scopeID), !content.phase.isTerminal else {
            return
        }

        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(
                    state: content,
                    staleDate: LiveActivityPolicy.staleDate(for: content.phase, now: now)
                ),
                pushType: nil
            )
            orderActivity = activity
            lastOrderContent = content
        } catch {
            orderActivity = nil
            lastOrderContent = nil
        }
    }

    private func endOrderActivity(policy: ActivityUIDismissalPolicy) async {
        guard let activity = orderActivity else {
            return
        }

        orderActivity = nil
        lastOrderContent = nil
        await activity.end(nil, dismissalPolicy: policy)
    }

    private func refreshSessionCard(overview: MarketOverview?) async {
        guard let app, isRunning else {
            return
        }

        let settings = app.liveActivitySettings
        guard settings.isEnabled, settings.sessionCardEnabled else {
            await endSessionActivity(policy: .immediate)
            return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        let scopeID = activeScopeID
        var snapshot = overview ?? app.cachedMarketOverview
        if snapshot == nil, shouldRefreshMarketOverview(now: Date()) {
            lastMarketOverviewFetch = Date()
            snapshot = try? await app.fetchMarketOverview()
        }

        guard isCurrent(scopeID), let snapshot else {
            return
        }

        let now = Date()
        let intervals = MarketSessionSchedule.intervals(
            from: snapshot.calendar,
            overnightDays: snapshot.overnightCalendar
        )

        guard let active = MarketSessionSchedule.activeInterval(at: now, in: intervals) else {
            await endSessionActivity(
                policy: .after(now.addingTimeInterval(LiveActivityPolicy.sessionLinger))
            )
            return
        }

        let progress = MarketSessionSchedule.progress(for: active, in: intervals, at: now)
        let content = LiveActivityPresentation.sessionContent(
            active: active,
            progress: progress,
            account: app.portfolio.account,
            workingOrders: LiveActivityPolicy.workingOrderCount(in: app.portfolio.orders),
            marketName: Self.sessionMarketName,
            locale: app.appLanguage.locale
        )

        guard content != lastSessionContent else {
            return
        }

        let activityContent = ActivityContent(state: content, staleDate: active.end)
        lastSessionContent = content

        if let activity = sessionActivity {
            await activity.update(activityContent)
        } else {
            sessionActivity = try? Activity.request(
                attributes: LiveActivityPresentation.sessionAttributes(marketName: Self.sessionMarketName),
                content: activityContent,
                pushType: nil
            )
        }
    }

    private func shouldRefreshMarketOverview(now: Date) -> Bool {
        guard let lastMarketOverviewFetch else {
            return true
        }

        return now.timeIntervalSince(lastMarketOverviewFetch) > 5 * 60
    }

    private func endSessionActivity(policy: ActivityUIDismissalPolicy) async {
        guard let activity = sessionActivity else {
            return
        }

        sessionActivity = nil
        lastSessionContent = nil
        await activity.end(nil, dismissalPolicy: policy)
    }

    private func refreshAll() async {
        guard let app else {
            return
        }

        await refreshOrderCard(orders: app.portfolio.orders, preferred: nil)
        await refreshSessionCard(overview: app.cachedMarketOverview)
    }

    private func adoptExistingActivities(for scopeID: String) async {
        let storedScope = app?.services.configurationStore.value(for: Self.scopeStorageKey) ?? ""
        let matchesScope = !storedScope.isEmpty && storedScope == scopeID

        activeScopeID = scopeID
        app?.services.configurationStore.setValue(scopeID, for: Self.scopeStorageKey)

        guard matchesScope else {
            await endAllActivities(policy: .immediate)
            return
        }

        let orderActivities = Activity<OrderActivityAttributes>.activities
        if let first = orderActivities.first {
            orderActivity = first
            lastOrderContent = first.content.state
        }
        for extra in orderActivities.dropFirst() {
            await extra.end(nil, dismissalPolicy: .immediate)
        }

        let sessionActivities = Activity<SessionActivityAttributes>.activities
        if let first = sessionActivities.first {
            sessionActivity = first
            lastSessionContent = first.content.state
        }
        for extra in sessionActivities.dropFirst() {
            await extra.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func endAllActivities(policy: ActivityUIDismissalPolicy) async {
        await endOrderActivity(policy: policy)
        await endSessionActivity(policy: policy)

        for activity in Activity<OrderActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: policy)
        }
        for activity in Activity<SessionActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: policy)
        }
    }
}
