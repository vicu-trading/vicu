import Foundation

protocol VicuSignalsServicing: Sendable {
    func fetchSymbolSignals(symbol: String) async throws -> SymbolSignals
    func fetchBuySignals(symbols: [String], horizon: SignalHorizon) async throws -> BuySignalList
}

struct VicuSignalsClient: VicuSignalsServicing {
    private static let buySignalsBatchSize = 50

    let connect: VicuConnectTransport

    func fetchSymbolSignals(symbol: String) async throws -> SymbolSignals {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let response: GetSymbolSignalsResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.Signals.getSymbolSignals,
            body: GetSymbolSignalsRequestDTO(symbol: normalized),
            auth: .optionalSession,
            retryPolicy: .onStaleConnection
        )
        return response.toDomain(fallbackSymbol: normalized)
    }

    func fetchBuySignals(symbols: [String], horizon: SignalHorizon) async throws -> BuySignalList {
        var parts: [BuySignalList] = []
        for start in stride(from: 0, to: symbols.count, by: Self.buySignalsBatchSize) {
            let batch = Array(symbols[start..<min(start + Self.buySignalsBatchSize, symbols.count)])
            let response: ListBuySignalsResponseDTO = try await connect.post(
                path: APIPaths.VicuServer.Signals.listBuySignals,
                body: ListBuySignalsRequestDTO(symbols: batch, horizon: SignalWire.name(horizon)),
                auth: .requiredAppSession,
                retryPolicy: .onStaleConnection
            )
            parts.append(response.toDomain())
        }
        return .merging(parts)
    }
}

struct NoopVicuSignalsClient: VicuSignalsServicing {
    func fetchSymbolSignals(symbol: String) async throws -> SymbolSignals {
        SymbolSignals(symbol: symbol, asOfDate: "", signals: [])
    }

    func fetchBuySignals(symbols: [String], horizon: SignalHorizon) async throws -> BuySignalList {
        BuySignalList(signals: [], unavailableSymbols: [])
    }
}

private struct ListBuySignalsRequestDTO: Encodable, Sendable {
    let symbols: [String]
    let horizon: String
}

private struct ListBuySignalsResponseDTO: Decodable, Sendable {
    let signals: [BuySignalDTO]?
    let unavailableSymbols: [String]?

    func toDomain() -> BuySignalList {
        BuySignalList(
            signals: (signals ?? []).compactMap { $0.toDomain() },
            unavailableSymbols: unavailableSymbols ?? []
        )
    }
}

private struct BuySignalDTO: Decodable, Sendable {
    let symbol: String?
    let sinceDate: String?
    let sincePrice: Double?
    let barsHeld: Int?
    let weekly: Bool?
    let lastClose: Double?
    let asOfDate: String?
    let trendStrength: Double?
    let trend: String?
    let entryLimitPrice: Double?
    let modelScore: Double?

    func toDomain() -> BuySignal? {
        guard let symbol, !symbol.isEmpty else { return nil }
        let trend: SignalTrend? = switch self.trend {
        case "SIGNAL_TREND_STRONG": .strong
        case "SIGNAL_TREND_RISING": .rising
        case "SIGNAL_TREND_FALLING": .falling
        default: nil
        }
        return BuySignal(
            symbol: symbol,
            sinceDate: sinceDate ?? "",
            sincePrice: SignalWire.decimal(sincePrice),
            barsHeld: barsHeld ?? 0,
            isWeekly: weekly ?? false,
            lastClose: SignalWire.decimal(lastClose),
            asOfDate: asOfDate ?? "",
            trendStrength: trendStrength ?? 0,
            trend: trend,
            entryLimitPrice: (entryLimitPrice ?? 0) > 0 ? SignalWire.decimal(entryLimitPrice) : nil,
            modelScore: modelScore.flatMap { $0 > 0 ? $0 : nil }
        )
    }
}

private struct GetSymbolSignalsRequestDTO: Encodable, Sendable {
    let symbol: String
}

private struct GetSymbolSignalsResponseDTO: Decodable, Sendable {
    let symbol: String?
    let asOfDate: String?
    let signals: [SymbolSignalDTO]?

    func toDomain(fallbackSymbol: String) -> SymbolSignals {
        SymbolSignals(
            symbol: symbol ?? fallbackSymbol,
            asOfDate: asOfDate ?? "",
            signals: (signals ?? []).compactMap { $0.toDomain() }
        )
    }
}

private struct SymbolSignalDTO: Decodable, Sendable {
    let horizon: String?
    let availability: String?
    let signalId: String?
    let action: String?
    let sinceDate: String?
    let sincePrice: Double?
    let barsHeld: Int?
    let gauge: Double?
    let lockRemainingBars: Int?
    let pendingAction: String?
    let pendingBars: Int?
    let confirmBars: Int?
    let riskLine: Double?
    let weakening: Bool?
    let positionLimit: Double?
    let entryLimitPrice: Double?
    let reasons: [SignalReasonDTO]?
    let history: [SignalPeriodDTO]?
    let stats: SignalStatsDTO?
    let analysisState: String?
    let analysis: SignalAnalysisDTO?
    let weekly: Bool?
    let lastClose: Double?
    let modelId: String?

    func toDomain() -> SymbolSignal? {
        guard let horizon = SignalWire.horizon(horizon) else { return nil }
        let analysisState: SignalAnalysisState = switch self.analysisState {
        case "SIGNAL_ANALYSIS_STATE_READY": .ready
        case "SIGNAL_ANALYSIS_STATE_PENDING": .pending
        default: .unavailable
        }
        let pending = SignalWire.action(pendingAction)
        return SymbolSignal(
            horizon: horizon,
            isAvailable: availability == "SIGNAL_AVAILABILITY_AVAILABLE",
            signalID: signalId ?? "",
            action: SignalWire.action(action) ?? .hold,
            sinceDate: sinceDate ?? "",
            sincePrice: SignalWire.decimal(sincePrice),
            barsHeld: barsHeld ?? 0,
            gauge: min(max(gauge ?? 0, 0), 1),
            lockRemainingBars: lockRemainingBars ?? 0,
            pendingAction: pending,
            pendingBars: pendingBars ?? 0,
            confirmBars: confirmBars ?? 0,
            riskLine: (riskLine ?? 0) > 0 ? SignalWire.decimal(riskLine) : nil,
            isWeakening: weakening ?? false,
            positionLimit: positionLimit.flatMap { $0 > 0 ? min($0, 1) : nil },
            entryLimitPrice: (entryLimitPrice ?? 0) > 0 ? SignalWire.decimal(entryLimitPrice) : nil,
            reasons: (reasons ?? []).compactMap { $0.toDomain() },
            history: (history ?? []).compactMap { $0.toDomain() },
            signalCount: stats?.signalCount ?? 0,
            averageBars: stats?.averageBars ?? 0,
            windowStartDate: stats?.windowStartDate ?? "",
            analysisState: analysisState,
            analysis: analysis?.toDomain(),
            isWeekly: weekly ?? false,
            lastClose: SignalWire.decimal(lastClose),
            modelID: modelId.flatMap { $0.isEmpty ? nil : $0 }
        )
    }
}

private struct SignalReasonDTO: Decodable, Sendable {
    let factor: String?
    let positive: Bool?
    let weight: Double?

    func toDomain() -> SignalReason? {
        guard let factor = factor.flatMap(SignalFactor.init(rawValue:)) else { return nil }
        return SignalReason(factor: factor, positive: positive ?? false, weight: weight ?? 0)
    }
}

private struct SignalPeriodDTO: Decodable, Sendable {
    let action: String?
    let trigger: String?
    let startDate: String?
    let endDate: String?
    let startPrice: Double?
    let endPrice: Double?
    let bars: Int?

    func toDomain() -> SignalPeriod? {
        guard let action = SignalWire.action(action), let startDate, !startDate.isEmpty else { return nil }
        return SignalPeriod(
            action: action,
            trigger: trigger == "SIGNAL_TRIGGER_STOP" ? .stop : .score,
            startDate: startDate,
            endDate: endDate ?? "",
            startPrice: SignalWire.decimal(startPrice),
            endPrice: SignalWire.decimal(endPrice),
            bars: bars ?? 0
        )
    }
}

private struct SignalStatsDTO: Decodable, Sendable {
    let signalCount: Int?
    let averageBars: Int?
    let windowStartDate: String?
}

private struct BilingualTextDTO: Decodable, Sendable {
    let en: String?
    let zh: String?

    func toDomain() -> SignalBilingualText {
        SignalBilingualText(en: en ?? "", zh: zh ?? "")
    }
}

private struct SignalKeyLevelDTO: Decodable, Sendable {
    let kind: String?
    let price: Double?

    func toDomain() -> SignalKeyLevel? {
        let kind: SignalKeyLevelKind? = switch self.kind {
        case "SIGNAL_KEY_LEVEL_KIND_SUPPORT": .support
        case "SIGNAL_KEY_LEVEL_KIND_RESISTANCE": .resistance
        case "SIGNAL_KEY_LEVEL_KIND_RISK": .risk
        default: nil
        }
        guard let kind, let price, price > 0 else { return nil }
        return SignalKeyLevel(kind: kind, price: SignalWire.decimal(price))
    }
}

private struct SignalAnalysisDTO: Decodable, Sendable {
    let summary: BilingualTextDTO?
    let thesis: [BilingualTextDTO]?
    let risks: [BilingualTextDTO]?
    let invalidation: BilingualTextDTO?
    let keyLevels: [SignalKeyLevelDTO]?
    let conviction: String?
    let generatedAt: String?

    func toDomain() -> SignalAnalysis {
        let conviction: SignalConviction? = switch self.conviction {
        case "SIGNAL_CONVICTION_LOW": .low
        case "SIGNAL_CONVICTION_MEDIUM": .medium
        case "SIGNAL_CONVICTION_HIGH": .high
        default: nil
        }
        return SignalAnalysis(
            summary: summary?.toDomain() ?? SignalBilingualText(en: "", zh: ""),
            thesis: (thesis ?? []).map { $0.toDomain() },
            risks: (risks ?? []).map { $0.toDomain() },
            invalidation: invalidation?.toDomain() ?? SignalBilingualText(en: "", zh: ""),
            keyLevels: (keyLevels ?? []).compactMap { $0.toDomain() },
            conviction: conviction,
            generatedAt: generatedAt.flatMap { SignalWire.timestamp($0) }
        )
    }
}

private enum SignalWire {
    static func name(_ horizon: SignalHorizon) -> String {
        switch horizon {
        case .short: "SIGNAL_HORIZON_SHORT"
        case .medium: "SIGNAL_HORIZON_MEDIUM"
        case .long: "SIGNAL_HORIZON_LONG"
        }
    }

    static func horizon(_ raw: String?) -> SignalHorizon? {
        switch raw {
        case "SIGNAL_HORIZON_SHORT": .short
        case "SIGNAL_HORIZON_MEDIUM": .medium
        case "SIGNAL_HORIZON_LONG": .long
        default: nil
        }
    }

    static func action(_ raw: String?) -> SignalAction? {
        switch raw {
        case "SIGNAL_ACTION_BUY": .buy
        case "SIGNAL_ACTION_SELL": .sell
        case "SIGNAL_ACTION_HOLD": .hold
        default: nil
        }
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    static func decimal(_ value: Double?) -> Decimal {
        guard let value, value.isFinite else { return 0 }
        return Decimal(string: String(format: "%.4f", locale: posixLocale, value)) ?? 0
    }

    static func timestamp(_ raw: String) -> Date? {
        if let date = ISO8601DateFormatter.signalTimestampFractional.date(from: raw) {
            return date
        }
        return ISO8601DateFormatter.signalTimestampWhole.date(from: raw)
    }
}

private extension ISO8601DateFormatter {
    nonisolated(unsafe) static let signalTimestampFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) static let signalTimestampWhole: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
