import Foundation

struct PendingOrderReplacement: Sendable {
    let request: AlpacaReplaceOrderRequest
    let deadline: ContinuousClock.Instant

    init(request: AlpacaReplaceOrderRequest, now: ContinuousClock.Instant = .now) {
        self.request = request
        deadline = now.advanced(by: .seconds(5))
    }
}

struct PortfolioState: Sendable {
    var account: AlpacaAccount?
    var positions: [Holding] = [] {
        didSet {
            rebuildOptionStrategyCache()
            if !isReplacingPositionsForPriceOnly {
                rebuildClosingCombinations()
                rebuildPositionIntents()
            }
        }
    }
    private(set) var optionStrategies: [OptionStrategyGroup] = []
    private(set) var optionStrategiesByID: [String: OptionStrategyGroup] = [:]
    private(set) var optionStrategiesByUnderlying: [String: [OptionStrategyGroup]] = [:]
    var pendingReplacements: [String: PendingOrderReplacement] = [:]
    var orders: [AlpacaOrder] = [] {
        didSet {
            rebuildClosingCombinations()
            rebuildPositionIntents()
        }
    }
    var livePrices: [String: LivePriceQuote] = [:]
    private(set) var report = PortfolioReport()
    private(set) var valuationRevision = 0
    private(set) var structuralRevision = 0
    private var isReplacingPositionsForPriceOnly = false
    private(set) var closingCombinationIDs: Set<String> = []
    private(set) var positionIntents: [String: OrderPositionIntent] = [:]
    var historyRange: PortfolioHistoryRange = .oneDay
    var isDailyHistory = false
    var history: [PortfolioHistoryPoint] = []
    var historyLoadedRange: PortfolioHistoryRange?
    var historyByRange: [PortfolioHistoryRange: [PortfolioHistoryPoint]] = [:]
    var historyUpdatedAtByRange: [PortfolioHistoryRange: Date] = [:]
    var isRefreshing = false
    var isLoadingHistory = false
    var hasLoadedAccount = false
    var hasLoadedPositions = false
    var hasLoadedOrders = false
    var hasLoadedHistory = false
    var historyErrorByRange: [PortfolioHistoryRange: String] = [:]
    var historyServerErrorNoticeID = 0

    func historyError(for range: PortfolioHistoryRange) -> String? {
        historyErrorByRange[range]
    }

    func displayedHistory(for range: PortfolioHistoryRange) -> [PortfolioHistoryPoint] {
        if let cached = historyByRange[range] {
            return cached
        }
        if historyLoadedRange == range {
            return history
        }
        return []
    }

    func isHistoryFresh(for range: PortfolioHistoryRange, now: Date = Date()) -> Bool {
        guard let updatedAt = historyUpdatedAtByRange[range],
              historyByRange[range] != nil else {
            return false
        }
        return now.timeIntervalSince(updatedAt) < range.cacheFreshTTL
    }

    mutating func applyAccount(_ account: AlpacaAccount, fetchedAt: Date? = nil) {
        self.account = account
        report.account = account
        report.accountFetchedAt = fetchedAt
        report.accountPositions = valuedPositions(asOf: fetchedAt)
        hasLoadedAccount = true
        structuralRevision &+= 1
        valuationRevision &+= 1
        applyPrices()
    }

    mutating func applyPositions(_ positions: [Holding], fetchedAt: Date? = nil) {
        if let fetchedAt {
            pruneLivePrices(olderThan: fetchedAt)
        }
        hasLoadedPositions = true
        self.positions = positions
        report.positions = positions
        if report.accountPositions.isEmpty ||
            fetchedAt == nil ||
            (report.accountFetchedAt.map { $0 >= fetchedAt! } ?? false) {
            report.accountPositions = positions
        }
        structuralRevision &+= 1
        valuationRevision &+= 1
        applyPrices()
    }

    mutating func replacePositionsPreservingOrders(_ positions: [Holding]) {
        isReplacingPositionsForPriceOnly = true
        defer { isReplacingPositionsForPriceOnly = false }
        self.positions = positions
    }

    mutating func recordValuationChange() {
        valuationRevision &+= 1
    }

    mutating func reconcileReplacement(_ order: AlpacaOrder, now: ContinuousClock.Instant = .now) -> AlpacaOrder {
        guard let replacement = pendingReplacements[order.id] else { return order }
        guard now < replacement.deadline else {
            pendingReplacements.removeValue(forKey: order.id)
            return order
        }
        if let pending = orders.first(where: { $0.id == order.id }),
           pending.normalizedStatus == "pending_replace",
           OrderStatusFilter.open.matches(order),
           order.normalizedStatus != "pending_cancel",
           !order.reflects(replacement.request),
           (NumberParser.decimal(from: order.filledQuantity) ?? 0) == (NumberParser.decimal(from: pending.filledQuantity) ?? 0) {
            return pending
        }
        if order.normalizedStatus != "pending_replace" {
            pendingReplacements.removeValue(forKey: order.id)
        }
        return order
    }

    mutating func applyOrders(
        _ orders: [AlpacaOrder],
        preserving changedIDs: Set<String> = [],
        now: ContinuousClock.Instant = .now
    ) {
        var updated = orders
        if !changedIDs.isEmpty {
            let changed = self.orders.filter { changedIDs.contains($0.id) }
            let changedByID = Dictionary(changed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            updated = orders.compactMap { changedIDs.contains($0.id) ? changedByID[$0.id] : $0 }
            Self.insertMissing(changed, into: &updated)
        }
        if !pendingReplacements.isEmpty {
            pendingReplacements = pendingReplacements.filter { now < $0.value.deadline }
            updated = updated.map { reconcileReplacement($0, now: now) }
            Self.insertMissing(self.orders.filter { pendingReplacements[$0.id] != nil }, into: &updated)
        }
        self.orders = updated
        hasLoadedOrders = true
        structuralRevision &+= 1
        valuationRevision &+= 1
    }

    private static func insertMissing(_ missing: [AlpacaOrder], into orders: inout [AlpacaOrder]) {
        func placedAt(_ order: AlpacaOrder) -> Date? {
            AlpacaDateParser.date(order.submittedAt ?? order.createdAt)
        }
        var ids = Set(orders.map(\.id))
        for order in missing where ids.insert(order.id).inserted {
            guard let date = placedAt(order) else {
                orders.insert(order, at: 0)
                continue
            }
            let index = orders.firstIndex { placedAt($0).map { $0 <= date } ?? false } ?? orders.endIndex
            orders.insert(order, at: index)
        }
    }

    mutating func applyHistory(
        _ history: [PortfolioHistoryPoint],
        for range: PortfolioHistoryRange? = nil,
        at timestamp: Date = Date()
    ) {
        let targetRange = range ?? historyRange
        historyErrorByRange[targetRange] = nil
        historyByRange[targetRange] = history
        historyUpdatedAtByRange[targetRange] = timestamp
        if historyRange == targetRange {
            self.history = history
            self.historyLoadedRange = targetRange
            self.hasLoadedHistory = true
        }
        structuralRevision &+= 1
        valuationRevision &+= 1
    }

    mutating func markHistoryFailed(
        _ range: PortfolioHistoryRange,
        message: String,
        isServerError: Bool = false,
        forceNotice: Bool = false
    ) {
        let wasFailed = historyErrorByRange[range] != nil
        historyErrorByRange[range] = message
        if isServerError, !wasFailed || forceNotice {
            historyServerErrorNoticeID &+= 1
        }
    }

    mutating func selectHistoryRange(_ range: PortfolioHistoryRange) {
        historyRange = range
        if let cached = historyByRange[range] {
            history = cached
            historyLoadedRange = range
            hasLoadedHistory = true
        }
        structuralRevision &+= 1
        valuationRevision &+= 1
    }

    func heldQuantity(of symbol: String) -> Decimal? {
        let held = positions.filter { $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame }
        guard !held.isEmpty else { return hasLoadedPositions ? 0 : nil }
        let quantities = held.compactMap { $0.isTradableBySymbol ? $0.signedQuantity : nil }
        return quantities.count == held.count ? quantities.reduce(0, +) : nil
    }

    func optionStrategy(id: String) -> OptionStrategyGroup? {
        optionStrategiesByID[id]
    }

    private mutating func rebuildPositionIntents() {
        let updated = OrderPositionEffect.intents(
            in: orders,
            held: hasLoadedPositions ? OrderPositionEffect.heldQuantities(in: positions) : nil,
            unresolvableSymbols: OrderPositionEffect.unresolvableSymbols(in: positions)
        )
        if positionIntents != updated {
            positionIntents = updated
        }
    }

    private mutating func rebuildClosingCombinations() {
        guard orders.contains(where: \.isMultiLegOptionOrder) else {
            if !closingCombinationIDs.isEmpty {
                closingCombinationIDs = []
            }
            return
        }
        let updated = OrderPositionEffect.closingCombinationIDs(
            in: orders,
            heldContracts: OrderPositionEffect.heldQuantities(in: positions)
        )
        if closingCombinationIDs != updated {
            closingCombinationIDs = updated
        }
    }

    private mutating func rebuildOptionStrategyCache() {
        let options = positions.filter { $0.assetCategory == .option }
        guard !options.isEmpty else {
            optionStrategies = []
            optionStrategiesByID = [:]
            optionStrategiesByUnderlying = [:]
            return
        }

        let stocks = positions.filter { $0.assetCategory != .option }
        let groups = OptionStrategyMatcher.groups(
            for: options.compactMap { OptionStrategyLegInput(position: $0) },
            stocks: stocks.compactMap { OptionStrategyStockInput(position: $0) }
        )
        optionStrategies = groups
        optionStrategiesByID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        optionStrategiesByUnderlying = Dictionary(grouping: groups, by: \.underlying)
    }

    mutating func prepareForRefresh() {
        isRefreshing = true
        if displayedHistory(for: historyRange).isEmpty {
            isLoadingHistory = true
        }
    }

    mutating func clear() {
        isRefreshing = false
        isLoadingHistory = false
        account = nil
        livePrices = [:]
        report = PortfolioReport()
        positions = []
        orders = []
        pendingReplacements = [:]
        history = []
        historyLoadedRange = nil
        historyByRange = [:]
        historyUpdatedAtByRange = [:]
        historyErrorByRange = [:]
        hasLoadedAccount = false
        hasLoadedPositions = false
        hasLoadedOrders = false
        hasLoadedHistory = false
        structuralRevision &+= 1
        valuationRevision &+= 1
    }
}

struct NormalizedPortfolioHistoryPoint: Identifiable, Equatable, Sendable {
    let date: Date
    let equity: Double
    let profitLoss: Double?
    let profitLossPercent: Double?

    var id: Date { date }
}

enum PortfolioEquitySeriesNormalizer {
    static func liveAccountEquity(from account: AlpacaAccount?) -> Double? {
        if let portfolioValue = NumberParser.double(from: account?.portfolioValue), portfolioValue.isFinite {
            return portfolioValue
        }
        if let equity = NumberParser.double(from: account?.equity), equity.isFinite {
            return equity
        }
        return nil
    }

    static func normalize(
        history: [PortfolioHistoryPoint],
        account: AlpacaAccount?,
        range: PortfolioHistoryRange = .oneDay,
        isDailySeries: Bool = false,
        now: Date = Date()
    ) -> [NormalizedPortfolioHistoryPoint] {
        guard !history.isEmpty else {
            return []
        }

        let liveEquity = liveAccountEquity(from: account)
        let offset = range == .oneDay
            ? inferredIntradayBaselineOffset(history: history, liveEquity: liveEquity)
            : 0
        let firstNormalizedEquity = history[0].equity + offset

        var normalized = history.map { point in
            let normalizedEquity = point.equity + offset
            let resolvedPL = point.profitLoss.flatMap { $0.isFinite ? $0 : nil }
            let resolvedPLPct: Double?
            if let existingPct = point.profitLossPercent, existingPct.isFinite {
                resolvedPLPct = existingPct
            } else if range == .oneDay, firstNormalizedEquity > 0, let resolvedPL {
                resolvedPLPct = resolvedPL / firstNormalizedEquity
            } else {
                resolvedPLPct = nil
            }

            return NormalizedPortfolioHistoryPoint(
                date: point.date,
                equity: normalizedEquity,
                profitLoss: resolvedPL,
                profitLossPercent: resolvedPLPct
            )
        }

        if range.usesCalendarWindowDomain,
           let liveEquity,
           let lastPoint = normalized.last {
            let nyCalendar = PortfolioHistoryRange.newYorkCalendar
            let parsedLastEquity = NumberParser.double(from: account?.lastEquity)
            let hasMaterialEquityDiff = abs(liveEquity - lastPoint.equity) > 0.01
            let isAtOrAheadOfNow = lastPoint.date >= now
            let treatsRangeAsDaily = isDailySeries || range != .oneWeek
            let isSameOrFutureNYDay = isAtOrAheadOfNow ||
                (treatsRangeAsDaily && nyCalendar.isDate(lastPoint.date, inSameDayAs: now))

            if isSameOrFutureNYDay {
                if hasMaterialEquityDiff,
                   let settledYesterday = parsedLastEquity,
                   settledYesterday > 0,
                   normalized.count >= 2,
                   normalized[normalized.count - 2].equity <= 0.01 {
                    let prevBar = normalized[normalized.count - 2]
                    let yesterdayRef = nyCalendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-24 * 3600)
                    if nyCalendar.isDate(prevBar.date, inSameDayAs: yesterdayRef) {
                        normalized[normalized.count - 2] = NormalizedPortfolioHistoryPoint(
                            date: prevBar.date,
                            equity: settledYesterday,
                            profitLoss: prevBar.profitLoss,
                            profitLossPercent: prevBar.profitLossPercent
                        )
                    }
                }

                normalized[normalized.count - 1] = NormalizedPortfolioHistoryPoint(
                    date: max(lastPoint.date, now),
                    equity: liveEquity,
                    profitLoss: lastPoint.profitLoss,
                    profitLossPercent: lastPoint.profitLossPercent
                )
            } else if now.timeIntervalSince(lastPoint.date) > 6 * 3600 || hasMaterialEquityDiff {
                let oneDay: TimeInterval = 24 * 3600
                let hasSettledYesterdayEquity = (parsedLastEquity ?? 0) > 0 && lastPoint.equity <= 0.01
                let yesterdayRef = nyCalendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-oneDay)
                let lastPointIsStaleYesterdayBar = hasSettledYesterdayEquity &&
                    normalized.count >= 2 &&
                    nyCalendar.isDate(lastPoint.date, inSameDayAs: yesterdayRef)

                if lastPointIsStaleYesterdayBar, let settledYesterday = parsedLastEquity {
                    normalized[normalized.count - 1] = NormalizedPortfolioHistoryPoint(
                        date: lastPoint.date,
                        equity: settledYesterday,
                        profitLoss: lastPoint.profitLoss,
                        profitLossPercent: lastPoint.profitLossPercent
                    )
                } else {
                    let carryCutoff = now.addingTimeInterval(hasSettledYesterdayEquity ? -2 * oneDay : -oneDay)

                    if carryCutoff.timeIntervalSince(lastPoint.date) > 12 * 3600 {
                        let step: TimeInterval = range == .oneWeek ? oneDay : 7 * oneDay
                        var cursor = lastPoint.date.addingTimeInterval(step)
                        while cursor < carryCutoff {
                            if cursor > (normalized.last?.date ?? .distantPast) {
                                normalized.append(
                                    NormalizedPortfolioHistoryPoint(
                                        date: cursor,
                                        equity: lastPoint.equity,
                                        profitLoss: lastPoint.profitLoss,
                                        profitLossPercent: lastPoint.profitLossPercent
                                    )
                                )
                            }
                            cursor = cursor.addingTimeInterval(step)
                        }
                        if carryCutoff > (normalized.last?.date ?? .distantPast) {
                            normalized.append(
                                NormalizedPortfolioHistoryPoint(
                                    date: carryCutoff,
                                    equity: lastPoint.equity,
                                    profitLoss: lastPoint.profitLoss,
                                    profitLossPercent: lastPoint.profitLossPercent
                                )
                            )
                        }
                    }

                    if hasSettledYesterdayEquity, let settledYesterday = parsedLastEquity {
                        let yesterdayDate = now.addingTimeInterval(-oneDay)
                        if yesterdayDate > (normalized.last?.date ?? .distantPast) && yesterdayDate < now {
                            normalized.append(
                                NormalizedPortfolioHistoryPoint(
                                    date: yesterdayDate,
                                    equity: settledYesterday,
                                    profitLoss: lastPoint.profitLoss,
                                    profitLossPercent: lastPoint.profitLossPercent
                                )
                            )
                        }
                    }
                }

                if now > (normalized.last?.date ?? .distantPast) {
                    normalized.append(
                        NormalizedPortfolioHistoryPoint(
                            date: now,
                            equity: liveEquity,
                            profitLoss: lastPoint.profitLoss,
                            profitLossPercent: lastPoint.profitLossPercent
                        )
                    )
                }
            }
        }

        return normalized
    }

    static func inferredIntradayBaselineOffset(
        history: [PortfolioHistoryPoint],
        liveEquity: Double?
    ) -> Double {
        guard let liveEquity, liveEquity > 0,
              let first = history.first,
              let last = history.last else {
            return 0
        }

        let hasVariation = history.contains { abs($0.equity - first.equity) > 0.001 }
        guard hasVariation else {
            return 0
        }

        let gap = liveEquity - last.equity
        guard gap > max(1.0, liveEquity * 0.15) else {
            return 0
        }

        let firstIsZeroBasedOrPL: Bool = {
            if let firstPL = first.profitLoss, firstPL.isFinite {
                return abs(first.equity - firstPL) <= max(1.0, abs(firstPL) * 0.05)
            }
            return first.equity <= 0.01
        }()

        let lastIsZeroBasedOrPL: Bool = {
            if let lastPL = last.profitLoss, lastPL.isFinite {
                return abs(last.equity - lastPL) <= max(1.0, abs(lastPL) * 0.05)
            }
            return abs(last.equity) <= 0.01
        }()

        guard firstIsZeroBasedOrPL && lastIsZeroBasedOrPL else {
            return 0
        }

        return gap
    }
}

enum PortfolioChartTimeline {
    static func xDomain(
        for range: PortfolioHistoryRange,
        dates: [Date],
        now: Date = Date()
    ) -> ClosedRange<Double> {
        let firstDate = dates.first
        let lastDate = dates.last

        if !range.usesCalendarWindowDomain {
            guard let firstDate, let lastDate, lastDate > firstDate else {
                let anchor = (firstDate ?? now).timeIntervalSince1970
                return anchor...(anchor + 1)
            }
            return firstDate.timeIntervalSince1970...lastDate.timeIntervalSince1970
        }

        let referenceNow = max(now, lastDate ?? now)
        let window = range.calendarWindow(now: referenceNow)
        let lower = min(window.lowerBound, firstDate ?? window.lowerBound).timeIntervalSince1970
        let upper = max(window.upperBound, lastDate ?? window.upperBound).timeIntervalSince1970
        return lower...max(upper, lower + 1)
    }

    static func axisLabels(
        for range: PortfolioHistoryRange,
        dates: [Date],
        isDailySeries: Bool = false,
        now: Date = Date(),
        locale: Locale = .current
    ) -> [String] {
        let domain = xDomain(for: range, dates: dates, now: now)
        let span = domain.upperBound - domain.lowerBound
        guard span > 1 else {
            return []
        }

        let slotCount: Int
        switch range {
        case .oneDay, .oneWeek, .oneMonth, .threeMonths:
            slotCount = 5
        case .oneYear:
            slotCount = 6
        case .yearToDate:
            let nyCalendar = PortfolioHistoryRange.newYorkCalendar
            let currentMonth = max(1, min(12, nyCalendar.component(.month, from: Date(timeIntervalSince1970: domain.upperBound))))
            if currentMonth == 1 {
                slotCount = 5
            } else {
                slotCount = currentMonth <= 6 ? currentMonth : 6
            }
        }

        let referenceEndDate = Date(timeIntervalSince1970: domain.upperBound)
        let labels = (0..<slotCount).map { slot -> String in
            let fraction: Double
            if slotCount <= 1 {
                fraction = 0.5
            } else {
                fraction = 0.05 + 0.90 * (Double(slot) / Double(slotCount - 1))
            }
            let timestamp = domain.lowerBound + span * fraction
            let date = Date(timeIntervalSince1970: timestamp)
            return formatTick(
                date: date,
                range: range,
                isDailySeries: isDailySeries,
                referenceEndDate: referenceEndDate,
                locale: locale
            )
        }

        return deduped(labels)
    }

    private static func formatTick(
        date: Date,
        range: PortfolioHistoryRange,
        isDailySeries: Bool = false,
        referenceEndDate: Date,
        locale: Locale
    ) -> String {
        switch range {
        case .oneDay:
            return formatTime(date)
        case .oneWeek:
            let tz: TimeZone = isDailySeries ? PortfolioHistoryRange.newYorkTimeZone : .current
            return formatMonthDay(date, timeZone: tz)
        case .oneMonth, .threeMonths:
            return formatMonthDay(date, timeZone: PortfolioHistoryRange.newYorkTimeZone)
        case .oneYear:
            return formatYearMonth(date)
        case .yearToDate:
            let nyCalendar = PortfolioHistoryRange.newYorkCalendar
            if nyCalendar.component(.month, from: date) == 1 &&
                nyCalendar.component(.month, from: referenceEndDate) == 1 {
                return formatMonthDay(date, timeZone: PortfolioHistoryRange.newYorkTimeZone)
            }
            return formatShortMonth(date, locale: locale)
        }
    }

    private static func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private static func formatMonthDay(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "M/d"
        return formatter.string(from: date)
    }

    private static func formatYearMonth(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = PortfolioHistoryRange.newYorkTimeZone
        formatter.dateFormat = "yy/MM"
        return formatter.string(from: date)
    }

    private static func formatShortMonth(_ date: Date, locale: Locale) -> String {
        let resolvedLocale = AppLocale.resolvedLocale(for: locale)
        let formatter = DateFormatter()
        formatter.locale = resolvedLocale
        formatter.timeZone = PortfolioHistoryRange.newYorkTimeZone
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        return formatter.string(from: date)
    }

    private static func deduped(_ labels: [String]) -> [String] {
        var result: [String] = []
        for label in labels where !label.isEmpty && result.last != label {
            result.append(label)
        }
        return result
    }
}
