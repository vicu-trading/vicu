import Foundation

extension AppModel {
    private static let technicalLookback: TimeInterval = 500 * 86_400
    private static let technicalFreshness: TimeInterval = 600
    private static let technicalCacheLimit = 40
    private static let settlementBuffer: TimeInterval = 15 * 60
    private static let regularCloseHour = 16
    private static let regularCloseMinute = 15

    func technicalSnapshot(for symbol: String) -> TechnicalSnapshot? {
        technicalSnapshots[normalizedMarketSymbol(symbol)]?.snapshot
    }

    func refreshTechnicals(symbol: String, force: Bool = false) async {
        let normalized = normalizedMarketSymbol(symbol)
        guard !normalized.isEmpty else { return }

        let clock = services.sessionCoordinator.signer.clock
        let now = clock.serverNow()
        let calendar = cachedMarketOverview?.calendar ?? []
        if !force,
           let known = technicalSnapshots[normalized],
           Self.isTechnicalSnapshotFresh(loadedAt: known.loadedAt, at: now, calendar: calendar) {
            return
        }

        if !force, let existing = inFlightTechnicalTasks[normalized] {
            await existing.task.value
            return
        }

        if force {
            inFlightTechnicalTasks[normalized]?.task.cancel()
        }

        let generation = (technicalRefreshGenerations[normalized] ?? 0) + 1
        technicalRefreshGenerations[normalized] = generation
        let marketService = services.vicuMarket
        let start = now.addingTimeInterval(-Self.technicalLookback)

        let task = Task { @MainActor [weak self] in
            defer {
                if let self, self.inFlightTechnicalTasks[normalized]?.generation == generation {
                    self.inFlightTechnicalTasks[normalized] = nil
                }
            }
            guard let source = try? await marketService.fetchDailyBars(
                symbol: normalized,
                from: start,
                to: now
            ), !Task.isCancelled, let self else { return }

            let fetchedAt = clock.serverNow()
            let currentCalendar = self.cachedMarketOverview?.calendar ?? calendar
            let days = SignalIntervalChartBuilder.signalBars(from: source)
            let completedCount = Self.completedTechnicalBarCount(for: days, at: fetchedAt, calendar: currentCalendar)
            let technicalBars = days.map(TechnicalBar.init)

            let analysisTask = Task.detached(priority: .userInitiated) {
                TechnicalSnapshot.analyzing(
                    symbol: normalized,
                    bars: technicalBars,
                    completedCount: completedCount
                )
            }
            let snapshot = await withTaskCancellationHandler {
                await analysisTask.value
            } onCancel: {
                analysisTask.cancel()
            }

            guard !Task.isCancelled,
                  self.technicalRefreshGenerations[normalized] == generation else { return }

            self.technicalSnapshots[normalized] = CachedTechnicalSnapshot(snapshot: snapshot, loadedAt: fetchedAt)
            while self.technicalSnapshots.count > Self.technicalCacheLimit,
                  let oldest = self.technicalSnapshots
                      .filter({ $0.key != normalized })
                      .min(by: { $0.value.loadedAt < $1.value.loadedAt })?.key {
                self.technicalSnapshots[oldest] = nil
            }
        }
        inFlightTechnicalTasks[normalized] = (generation, task)
        await task.value
    }

    static func settlementCutoff(for day: String, calendar: [AlpacaCalendarDay]) -> Date? {
        if let entry = calendar.first(where: { $0.date == day }),
           let coreEnd = AlpacaDateParser.date(entry.coreEnd) {
            return coreEnd.addingTimeInterval(settlementBuffer)
        }
        let parts = day.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let dayOfMonth = Int(parts[2]) else { return nil }
        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = SignalDateParser.timeZone
        return nyCalendar.date(from: DateComponents(
            timeZone: SignalDateParser.timeZone,
            year: year,
            month: month,
            day: dayOfMonth,
            hour: regularCloseHour,
            minute: regularCloseMinute,
            second: 0
        ))
    }

    static func completedTechnicalBarCount(
        for days: [SignalBar],
        at now: Date,
        calendar: [AlpacaCalendarDay]
    ) -> Int {
        guard let lastDay = days.last?.day,
              lastDay == SignalDateParser.day(of: now),
              let cutoff = settlementCutoff(for: lastDay, calendar: calendar),
              now < cutoff else {
            return days.count
        }
        return max(days.count - 1, 0)
    }

    static func isTechnicalSnapshotFresh(
        loadedAt: Date,
        at now: Date,
        ttl: TimeInterval = technicalFreshness,
        calendar: [AlpacaCalendarDay]
    ) -> Bool {
        guard now >= loadedAt, now.timeIntervalSince(loadedAt) < ttl else { return false }
        let today = SignalDateParser.day(of: now)
        guard SignalDateParser.day(of: loadedAt) == today else { return false }
        if let cutoff = settlementCutoff(for: today, calendar: calendar),
           loadedAt < cutoff, now >= cutoff {
            return false
        }
        return true
    }
}

struct CachedTechnicalSnapshot {
    let snapshot: TechnicalSnapshot
    let loadedAt: Date
}

private extension TechnicalBar {
    init(_ bar: SignalBar) {
        self.init(
            date: bar.date,
            open: bar.open,
            high: bar.high,
            low: bar.low,
            close: bar.close,
            volume: bar.volume
        )
    }
}
