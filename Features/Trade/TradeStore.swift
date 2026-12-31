import Foundation
import Observation
import RxSwift

struct TradeContext: Sendable {
    let account: AlpacaAccount
    let asset: AlpacaAsset
    let position: Holding?
    let snapshot: AlpacaStockSnapshot?
    let feed: AlpacaMarketDataFeed
    let activeSession: MarketSessionKind?
}

struct TradeSignalSeed: Sendable, Hashable {
    let limitPrice: Decimal
    let timeInForce: TimeInForce
}

struct TradeSeedContext: Sendable {
    let account: AlpacaAccount?
    let asset: AlpacaAsset?
    let position: Holding?
    let latestQuote: AlpacaRealtimeQuote?
    let latestTrade: AlpacaRealtimeTrade?
    let feed: AlpacaMarketDataFeed
    let signal: TradeSignalSeed?

    init(
        account: AlpacaAccount? = nil,
        asset: AlpacaAsset? = nil,
        position: Holding? = nil,
        latestQuote: AlpacaRealtimeQuote? = nil,
        latestTrade: AlpacaRealtimeTrade? = nil,
        feed: AlpacaMarketDataFeed = .iex,
        signal: TradeSignalSeed? = nil
    ) {
        self.signal = signal
        self.account = account
        self.asset = asset
        self.position = position
        self.latestQuote = latestQuote
        self.latestTrade = latestTrade
        self.feed = feed
    }
}

enum TradeSizingMode: String, CaseIterable, Identifiable {
    case shares
    case notional

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shares:
            "Shares"
        case .notional:
            "Amount"
        }
    }
}

enum TradeExecutionPriceSource: Equatable {
    case limit
    case ask
    case bid
    case last
}

enum TradeValidationIssueKind: Equatable {
    case generic
    case missingInput
    case missingTakeProfitOrStopLoss
    case invalidTakeProfitStopLoss
    case notionalBelowMinimum
    case notionalBelowOneShare
    case buyExceedsBuyingPower
    case sellExceedsPosition
    case shortExceedsBuyingPower
    case fractionalShortSaleUnsupported
}

struct TradeValidationIssue: Equatable {
    let kind: TradeValidationIssueKind
    let message: String

    static func generic(_ message: String) -> TradeValidationIssue {
        TradeValidationIssue(kind: .generic, message: message)
    }
}

struct TradeValidationResult: Equatable {
    let issues: [TradeValidationIssue]
    let warnings: [String]

    static let empty = TradeValidationResult(issues: [], warnings: [])

    var errors: [String] {
        issues.map(\.message)
    }

    var firstIssue: TradeValidationIssue? {
        issues.first
    }

    var canSubmit: Bool {
        issues.isEmpty
    }

    var exceedsAvailableSize: Bool {
        issues.contains { issue in
            switch issue.kind {
            case .buyExceedsBuyingPower, .sellExceedsPosition, .shortExceedsBuyingPower:
                true
            default:
                false
            }
        }
    }
}

private enum TradeQuoteStreamUpdate {
    case connection(AssetRealtimeConnectionStatus)
    case trade(AlpacaRealtimeTrade)
    case quote(AlpacaRealtimeQuote)
}

private struct TradeContextRequest: Equatable {
    let symbol: String
    let feed: AlpacaMarketDataFeed
    let force: Bool
}

private struct TradeSizingConversion {
    let symbol: String
    let side: OrderSide
    let sourceMode: TradeSizingMode
    let sourceText: String
    let convertedText: String
}

private enum TradeContextLoadEvent {
    case success(symbol: String, context: TradeContext)
    case snapshot(symbol: String, snapshot: AlpacaResolvedStockSnapshot)
    case failure(symbol: String, error: Error)
}

@MainActor
@Observable
final class TradeStore {
    let review = TradeReviewState<TradeOrderConfirmationSnapshot>()
    static let minimumNotionalOrderAmount = Decimal(1)
    static let minimumFractionalBuyAmount = Decimal(5)
    static let marketBuySharesCollar = Decimal(103) / Decimal(100)
    static let marketSellCollar = Decimal(97) / Decimal(100)

    var draft: OrderDraft {
        didSet {
            if !isApplyingSizingConversion,
               draft.normalizedSymbol != oldValue.normalizedSymbol
                || draft.side != oldValue.side
                || draft.orderType != oldValue.orderType
                || draft.quantityText != oldValue.quantityText
                || draft.notionalText != oldValue.notionalText {
                sizingConversion = nil
            }
            refreshDerivedState()
        }
    }
    var sizingMode: TradeSizingMode
    private(set) var isMarginEnabled = false {
        didSet {
            if isMarginEnabled != oldValue {
                refreshDerivedState()
            }
        }
    }
    private(set) var orderLimits: BrokerOrderLimits? {
        didSet {
            if orderLimits != oldValue {
                refreshDerivedState()
            }
        }
    }
    private var orderLimitsRequestServed: TradeOrderLimitsRequest?
    private var orderLimitsAccountID: String?
    private var activeAccountID: String?
    @ObservationIgnored private var orderLimitsGeneration: UInt64 = 0
    private(set) var orderLimitsRefreshToken: UInt64 = 0
    private(set) var allowsFractionalShares = true {
        didSet {
            if allowsFractionalShares != oldValue {
                refreshDerivedState()
            }
        }
    }
    private(set) var supportsBracketOrders = true {
        didSet {
            if supportsBracketOrders != oldValue {
                refreshDerivedState()
            }
        }
    }
    private(set) var supportsDollarSizing = true {
        didSet {
            if supportsDollarSizing != oldValue {
                refreshDerivedState()
            }
        }
    }
    private(set) var supportsExtendedHoursFractionalShares = true {
        didSet {
            if supportsExtendedHoursFractionalShares != oldValue {
                refreshDerivedState()
            }
        }
    }
    private(set) var sendsStockSellIntent = false
    private(set) var requiresCashBuyingPower = false
    private(set) var limitsFractionalOrders = false {
        didSet {
            if limitsFractionalOrders != oldValue {
                refreshDerivedState()
            }
        }
    }
    private(set) var supportsExtendedHoursTrading = true {
        didSet {
            if supportsExtendedHoursTrading != oldValue {
                refreshDerivedState()
            }
        }
    }
    private(set) var precision: BrokerPrecision = AppPrecision.current {
        didSet {
            if precision != oldValue {
                refreshDerivedState()
            }
        }
    }
    var context: TradeContext? {
        didSet { refreshDerivedState() }
    }
    var realtimeQuote: AlpacaRealtimeQuote? {
        didSet { refreshDerivedState() }
    }
    var realtimeTrade: AlpacaRealtimeTrade? {
        didSet { refreshDerivedState() }
    }
    var feed: AlpacaMarketDataFeed = .iex
    var quoteConnectionStatus: AssetRealtimeConnectionStatus = .disconnected
    var isLoadingContext = false {
        didSet { refreshDerivedState() }
    }
    var isSubmitting = false
    var message: String?
    var activeQuickFillPercent: Decimal?
    private(set) var contextErrorMessage: String?
    var submittedOrder: AlpacaOrder?
    private var locale = AppLocale.current
    private var optimisticAccount: AlpacaAccount?
    private var optimisticAsset: AlpacaAsset?
    private var optimisticPosition: Holding?
    private var resolvedPositionSymbol: String?

    var hasResolvedPosition: Bool {
        currentPosition != nil || resolvedPositionSymbol == normalizedSymbol
    }

    var isCryptoAsset: Bool {
        currentPosition?.assetCategory == .crypto
            || PositionAssetCategory(symbol: currentAsset?.symbol ?? normalizedSymbol, assetClass: currentAsset?.assetClass) == .crypto
    }

    var quantityScale: Int {
        precision.quantityDecimals(for: isCryptoAsset ? .crypto : .stock)
    }

    private var allowsFractionalQuantity: Bool {
        isCryptoAsset || allowsFractionalShares
    }

    private var requiresWholeShareLimitOrders: Bool {
        limitsFractionalOrders && !isCryptoAsset && draft.orderType == .limit
    }

    private func supportsFractionalQuantity(for timeInForce: TimeInForce) -> Bool {
        guard !requiresWholeShareLimitOrders else { return false }
        return timeInForce == .day || (isCryptoAsset && timeInForce == .gtc)
    }

    private var estimatedNotionalSnapshot: Decimal?
    private var estimatedQuantitySnapshot: Decimal?
    private var estimatedExecutionPriceSnapshot: Decimal?
    private var estimatedExecutionPriceSourceSnapshot: TradeExecutionPriceSource?
    private var validationSnapshot: TradeValidationResult = .empty

    @ObservationIgnored private var sizingConversion: TradeSizingConversion?
    @ObservationIgnored private var isApplyingSizingConversion = false
    @ObservationIgnored private var contextSymbol: String?
    @ObservationIgnored private var contextDisposeBag = DisposeBag()
    @ObservationIgnored private let contextRequestSubject = PublishSubject<TradeContextRequest>()
    @ObservationIgnored private var isContextPipelineBound = false
    @ObservationIgnored private var quoteDisposeBag = DisposeBag()
    @ObservationIgnored private var quoteSymbol: String?
    @ObservationIgnored private var quoteFeed: AlpacaMarketDataFeed?
    @ObservationIgnored private let quoteScheduler = SerialDispatchQueueScheduler(qos: .userInitiated)

    init(
        symbol: String? = nil,
        side: OrderSide = .buy,
        orderType: OrderType = .market,
        extendedHours: Bool? = nil,
        sizingMode: TradeSizingMode? = nil,
        allowsFractionalShares: Bool = true,
        supportsExtendedHoursTrading: Bool = true,
        precision: BrokerPrecision = AppPrecision.current,
        seed: TradeSeedContext? = nil
    ) {
        self.allowsFractionalShares = allowsFractionalShares
        self.supportsExtendedHoursTrading = supportsExtendedHoursTrading
        self.precision = precision.normalized()
        var draft = OrderDraft()
        if let symbol {
            draft.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        draft.side = side
        draft.orderType = orderType
        draft.extendedHours = supportsExtendedHoursTrading ? (extendedHours ?? false) : false
        if let signal = seed?.signal, signal.limitPrice > 0 {
            draft.orderType = .limit
            draft.extendedHours = false
            draft.timeInForce = signal.timeInForce
            let scale = precision.normalized().priceDecimals(for: signal.limitPrice, category: .stock)
            draft.limitPriceText = AppPrecision.plainDecimalString(AppPrecision.truncate(signal.limitPrice, scale: scale), scale: scale)
        }
        feed = seed?.feed ?? .iex
        optimisticAccount = seed?.account
        optimisticAsset = seed?.asset
        optimisticPosition = seed?.position
        realtimeQuote = seed?.latestQuote
        realtimeTrade = seed?.latestTrade
        if let account = seed?.account, let asset = seed?.asset {
            context = TradeContext(
                account: account,
                asset: asset,
                position: seed?.position,
                snapshot: nil,
                feed: seed?.feed ?? .iex,
                activeSession: nil
            )
        }
        self.draft = draft
        self.sizingMode = sizingMode ?? (draft.notionalText.isEmpty ? .shares : .notional)
        refreshDerivedState()
    }

    func updateLocale(_ locale: Locale) {
        let resolvedLocale = AppLocale.resolvedLocale(for: locale)
        guard self.locale.identifier != resolvedLocale.identifier else {
            return
        }

        self.locale = resolvedLocale
        refreshDerivedState()
    }

    func setPrecision(_ nextPrecision: BrokerPrecision) {
        let normalized = nextPrecision.normalized()
        guard precision != normalized else {
            return
        }
        precision = normalized
        var nextDraft = draft
        let allowedScale = maxShareInputScale
        if let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText) {
            let truncated = AppPrecision.truncate(qty, scale: allowedScale)
            if truncated != qty {
                nextDraft.quantityText = truncated > 0 ? AppPrecision.plainDecimalString(truncated, scale: allowedScale) : ""
            }
        }
        let moneyScale = max(0, normalized.moneyDecimals)
        if let notional = Self.positiveSizeDecimal(from: nextDraft.notionalText) {
            let truncated = AppPrecision.truncate(notional, scale: moneyScale)
            if truncated != notional {
                nextDraft.notionalText = truncated > 0 ? AppPrecision.plainDecimalString(truncated, scale: moneyScale) : ""
            }
        }
        func clampPriceField(_ text: String) -> String {
            guard let price = NumberParser.decimal(from: NumberText.trimTrailingZeros(text)), price > 0 else {
                return text
            }
            let scale = normalized.priceDecimals(for: price, category: .stock)
            let truncated = AppPrecision.truncate(price, scale: scale)
            guard truncated != price else {
                return text
            }
            return truncated > 0 ? AppPrecision.plainDecimalString(truncated, scale: scale) : ""
        }
        nextDraft.limitPriceText = clampPriceField(nextDraft.limitPriceText)
        nextDraft.takeProfitPriceText = clampPriceField(nextDraft.takeProfitPriceText)
        nextDraft.stopLossPriceText = clampPriceField(nextDraft.stopLossPriceText)
        if nextDraft != draft {
            draft = nextDraft
        }
    }

    var normalizedSymbol: String {
        draft.normalizedSymbol
    }

    var assetDisplayName: String {
        currentAsset?.name?.displayAssetName ?? AppFormatter.placeholder
    }

    var bidPrice: Decimal? {
        Self.positivePriceDecimal(realtimeQuote?.bidPrice)
            ?? Self.positivePriceDecimal(context?.snapshot?.latestQuote?.bidPrice)
    }

    var askPrice: Decimal? {
        Self.positivePriceDecimal(realtimeQuote?.askPrice)
            ?? Self.positivePriceDecimal(context?.snapshot?.latestQuote?.askPrice)
    }

    var lastPrice: Decimal? {
        Self.positivePriceDecimal(realtimeTrade?.price)
            ?? Self.positivePriceDecimal(context?.snapshot?.latestTrade?.price)
            ?? Self.positivePriceDecimal(context?.snapshot?.minuteBar?.close)
            ?? Self.positivePriceDecimal(context?.snapshot?.dailyBar?.close)
            ?? Self.positivePriceDecimal(context?.snapshot?.previousDailyBar?.close)
            ?? positionCurrentPrice
    }

    private var positionCurrentPrice: Decimal? {
        guard let price = NumberParser.decimal(from: currentPosition?.currentPrice), price > 0 else {
            return nil
        }
        return price
    }

    var defaultLimitReferencePrice: Decimal? {
        if let bidPrice, let askPrice, bidPrice > 0, askPrice > 0, bidPrice <= askPrice {
            let mid = (bidPrice + askPrice) / 2
            if isReasonableQuote(mid, relativeTo: lastPrice) {
                return mid
            }
        }
        return lastPrice ?? askPrice ?? bidPrice
    }

    var bidSize: Double? {
        realtimeQuote?.bidSize
            ?? context?.snapshot?.latestQuote?.bidSize
    }

    var askSize: Double? {
        realtimeQuote?.askSize
            ?? context?.snapshot?.latestQuote?.askSize
    }

    var currencyCode: String {
        currentAccount?.currency ?? "USD"
    }

    var cashBuyingPower: Decimal? {
        guard let account = currentAccount else {
            return nil
        }

        let nonMarginable = NumberParser.decimal(from: account.nonMarginableBuyingPower)
        let accountCash = NumberParser.decimal(from: account.cash)
        let totalBP = NumberParser.decimal(from: account.buyingPower)

        guard !requiresCashBuyingPower || nonMarginable != nil else { return nil }
        let cashBounds = [nonMarginable, accountCash].compactMap { $0 }
        if let minCashBound = cashBounds.min() {
            if let totalBP {
                return max(min(minCashBound, totalBP), 0)
            }
            return max(minCashBound, 0)
        }

        return totalBP.map { max($0, 0) }
    }

    var accountBuyingPower: Decimal? {
        if currentAsset?.marginable == false,
           let nonMarginable = NumberParser.decimal(from: currentAccount?.nonMarginableBuyingPower) {
            return max(nonMarginable, 0)
        }
        guard let raw = NumberParser.decimal(from: currentAccount?.buyingPower) else {
            return nil
        }
        return max(raw, 0)
    }

    var accountSupportsMargin: Bool {
        if requiresCashBuyingPower, cashBuyingPower == nil {
            return currentAsset?.marginable == true && (accountBuyingPower ?? 0) > 0
        }
        if let multiplier = NumberParser.decimal(from: currentAccount?.multiplier), multiplier > 1 {
            return true
        }
        if let accountBP = accountBuyingPower, let cashBP = cashBuyingPower, accountBP > cashBP {
            return true
        }
        return false
    }

    var canToggleMarginMode: Bool {
        switch draft.side {
        case .buy:
            guard accountSupportsMargin, currentAsset?.marginable != false,
                  !requiresCashBuyingPower || currentAsset?.marginable == true else {
                return false
            }
            guard let accountBP = accountBuyingPower else {
                return false
            }
            return accountBP > (cashBuyingPower ?? 0)
        case .sell:
            return availableSellQuantity <= 0 && canOpenShortPosition && (accountBuyingPower ?? 0) > 0
        }
    }

    var isShortSellModeActive: Bool {
        draft.side == .sell && isMarginEnabled && availableSellQuantity <= 0 && canOpenShortPosition
    }

    var effectiveBuyingPower: Decimal? {
        isMarginEnabled ? (accountBuyingPower ?? cashBuyingPower) : cashBuyingPower
    }

    var buyingPower: Decimal? {
        effectiveBuyingPower
    }

    func setMarginEnabled(_ enabled: Bool) {
        let nextValue = enabled && canToggleMarginMode
        guard isMarginEnabled != nextValue else {
            return
        }

        message = nil
        activeQuickFillPercent = nil
        isMarginEnabled = nextValue

        if isShortSellModeActive, sizingMode == .notional {
            sizingMode = .shares
            sizingConversion = nil
            var nextDraft = draft
            nextDraft.notionalText = ""
            if draft != nextDraft {
                draft = nextDraft
            }
        }

        if !canUseTakeProfitStopLoss, draft.takeProfitStopLossEnabled {
            var nextDraft = draft
            nextDraft.takeProfitStopLossEnabled = false
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    var cash: Decimal? {
        NumberParser.decimal(from: currentAccount?.cash)
    }

    var ledgerPositionQuantity: Decimal {
        guard currentPosition?.isTradableBySymbol == true,
              let raw = currentPosition?.signedQuantity else {
            return 0
        }
        return AppPrecision.truncate(raw, scale: BrokerPrecision.maxShareQuantityDecimals)
    }

    var ledgerAvailableSellQuantity: Decimal {
        let pos = ledgerPositionQuantity
        guard pos > 0 else {
            return 0
        }
        if let rawAvailable = NumberParser.decimal(from: currentPosition?.quantityAvailable) {
            let available = AppPrecision.truncate(rawAvailable, scale: BrokerPrecision.maxShareQuantityDecimals)
            return max(min(available, pos), 0)
        }
        return pos
    }

    var positionQuantity: Decimal {
        AppPrecision.truncate(ledgerPositionQuantity, scale: quantityScale)
    }

    var isClosingShortPosition: Bool {
        draft.side == .buy
            && positionQuantity < 0
            && estimatedQuantity.map { $0 <= abs(positionQuantity) } == true
    }

    var availableSellQuantity: Decimal {
        AppPrecision.truncate(ledgerAvailableSellQuantity, scale: quantityScale)
    }

    var positionMarketValue: Decimal {
        NumberParser.decimal(from: currentPosition?.marketValue) ?? 0
    }

    var availableSellMarketValue: Decimal {
        guard availableSellQuantity > 0 else {
            return 0
        }
        if let price = estimatedExecutionPrice, price > 0 {
            return availableSellQuantity * price
        }
        if positionQuantity > 0, positionMarketValue > 0 {
            return positionMarketValue * (availableSellQuantity / positionQuantity)
        }
        return 0
    }

    var assetSupportsFractionalShares: Bool {
        currentAsset?.fractionable ?? true
    }

    var assetSupportsExtendedHoursFractionalShares: Bool {
        guard supportsExtendedHoursFractionalShares, assetSupportsFractionalShares else { return false }
        guard let attributes = currentAsset?.attributes else { return true }
        return attributes.contains("fractional_eh_enabled")
    }

    var canLiquidateFractionalPositionOnSellMax: Bool {
        guard quantityScale > 0,
              draft.side == .sell,
              availableSellQuantity > 0,
              ledgerAvailableSellQuantity.isFractional,
              assetSupportsFractionalShares,
              !draft.takeProfitStopLossEnabled,
              supportsFractionalQuantity(for: draft.timeInForce) else {
            return false
        }
        if draft.extendedHours {
            return assetSupportsExtendedHoursFractionalShares
        }
        return true
    }

    func setAllowsFractionalShares(_ enabled: Bool) {
        guard allowsFractionalShares != enabled else {
            return
        }
        allowsFractionalShares = enabled
        if !allowsFractionalQuantity {
            activeQuickFillPercent = nil
            var nextDraft = draft
            if let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText),
               qty.isFractional,
               !(canLiquidateFractionalPositionOnSellMax && qty == availableSellQuantity) {
                let floored = Self.rounded(qty, scale: 0, mode: .down)
                nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
            }
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    var maxShareInputScale: Int {
        allowsFractionalQuantity ? orderShareInputScale : 0
    }

    var manualShareInputScale: Int {
        orderShareInputScale
    }

    var canEnableFractionalSharesByInput: Bool {
        !allowsFractionalQuantity && orderShareInputScale > 0
    }

    private var orderShareInputScale: Int {
        guard quantityScale > 0, assetSupportsFractionalShares else { return 0 }
        if draft.takeProfitStopLossEnabled {
            return 0
        }
        if !supportsFractionalQuantity(for: draft.timeInForce) {
            return 0
        }
        if draft.extendedHours && !assetSupportsExtendedHoursFractionalShares {
            return 0
        }
        return quantityScale
    }

    func setSupportsBracketOrders(_ supported: Bool) {
        guard supportsBracketOrders != supported else { return }
        supportsBracketOrders = supported
        if !supported, draft.takeProfitStopLossEnabled {
            var nextDraft = draft
            nextDraft.takeProfitStopLossEnabled = false
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    func setSupportsDollarSizing(_ supported: Bool) {
        guard supportsDollarSizing != supported else { return }
        supportsDollarSizing = supported
        if !supported, sizingMode == .notional {
            setSizingMode(.shares, preserveValue: true)
        }
    }

    func setSupportsExtendedHoursFractionalShares(_ supported: Bool) {
        guard supportsExtendedHoursFractionalShares != supported else { return }
        supportsExtendedHoursFractionalShares = supported
    }

    func setSendsStockSellIntent(_ enabled: Bool) {
        guard sendsStockSellIntent != enabled else { return }
        sendsStockSellIntent = enabled
        refreshDerivedState()
    }

    func setRequiresCashBuyingPower(_ required: Bool) {
        guard requiresCashBuyingPower != required else { return }
        requiresCashBuyingPower = required
        refreshDerivedState()
    }

    func setLimitsFractionalOrders(_ limited: Bool) {
        guard limitsFractionalOrders != limited else { return }
        limitsFractionalOrders = limited
        floorLimitOrderShares()
    }

    private func floorLimitOrderShares() {
        guard requiresWholeShareLimitOrders,
              let quantity = Self.positiveSizeDecimal(from: draft.quantityText), quantity.isFractional else { return }
        activeQuickFillPercent = nil
        let floored = Self.rounded(quantity, scale: 0, mode: .down)
        draft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
    }

    func setSupportsExtendedHoursTrading(_ supported: Bool) {
        guard supportsExtendedHoursTrading != supported else { return }
        supportsExtendedHoursTrading = supported
        if !supported, draft.extendedHours {
            var nextDraft = draft
            nextDraft.extendedHours = false
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    var canUseTakeProfitStopLoss: Bool {
        guard supportsBracketOrders, draft.orderType == .limit else {
            return false
        }
        switch draft.side {
        case .buy:
            return !isClosingShortPosition
        case .sell:
            return isShortSellModeActive
        }
    }

    var limitPriceDecimal: Decimal? {
        NumberParser.decimal(from: NumberText.trimTrailingZeros(draft.limitPriceText)).flatMap { $0 > 0 ? $0 : nil }
    }

    var takeProfitPriceDecimal: Decimal? {
        NumberParser.decimal(from: NumberText.trimTrailingZeros(draft.takeProfitPriceText)).flatMap { $0 > 0 ? $0 : nil }
    }

    var stopLossPriceDecimal: Decimal? {
        NumberParser.decimal(from: NumberText.trimTrailingZeros(draft.stopLossPriceText)).flatMap { $0 > 0 ? $0 : nil }
    }

    var takeProfitReturnFraction: Double? {
        guard let limit = limitPriceDecimal, limit > 0,
              let tp = takeProfitPriceDecimal else {
            return nil
        }
        let delta = draft.side == .buy ? (tp - limit) : (limit - tp)
        return NSDecimalNumber(decimal: delta / limit).doubleValue
    }

    var stopLossReturnFraction: Double? {
        guard let limit = limitPriceDecimal, limit > 0,
              let sl = stopLossPriceDecimal else {
            return nil
        }
        let delta = draft.side == .buy ? (sl - limit) : (limit - sl)
        return NSDecimalNumber(decimal: delta / limit).doubleValue
    }

    var estimatedTakeProfitPnL: Decimal? {
        guard let qty = estimatedQuantity, qty > 0,
              let limit = limitPriceDecimal, limit > 0,
              let tp = takeProfitPriceDecimal else {
            return nil
        }
        return (draft.side == .buy ? (tp - limit) : (limit - tp)) * qty
    }

    var estimatedStopLossPnL: Decimal? {
        guard let qty = estimatedQuantity, qty > 0,
              let limit = limitPriceDecimal, limit > 0,
              let sl = stopLossPriceDecimal else {
            return nil
        }
        return (draft.side == .buy ? (sl - limit) : (limit - sl)) * qty
    }

    var takeProfitStopLossRiskRewardRatio: Decimal? {
        guard let limit = limitPriceDecimal, limit > 0,
              let tp = takeProfitPriceDecimal,
              let sl = stopLossPriceDecimal else {
            return nil
        }
        let reward = draft.side == .buy ? (tp - limit) : (limit - tp)
        let risk = draft.side == .buy ? (limit - sl) : (sl - limit)
        guard reward > 0, risk > 0 else {
            return nil
        }
        return reward / risk
    }

    var usesMarketExtendedHoursExecution: Bool {
        supportsExtendedHoursTrading && draft.orderType == .market && draft.extendedHours
    }

    var marketExtendedHoursLimitPrice: Decimal? {
        guard usesMarketExtendedHoursExecution else {
            return nil
        }
        return Self.protectiveMarketLimitPrice(
            referencePrice: estimatedExecutionPrice,
            side: draft.side,
            precision: precision
        )
    }

    var usesWholeShareNotionalConversion: Bool {
        (!allowsFractionalQuantity || quantityScale == 0)
            && draft.orderType == .market
            && Self.positiveSizeDecimal(from: draft.notionalText) != nil
    }

    private func shouldSweepLedgerDust(for orderDraft: OrderDraft) -> Bool {
        guard !limitsFractionalOrders,
              precision.shareQuantityDecimals > 0,
              orderDraft.side == .sell,
              activeQuickFillPercent.map({ $0 >= 1 }) == true,
              availableSellQuantity > 0,
              ledgerAvailableSellQuantity > availableSellQuantity,
              assetSupportsFractionalShares,
              !orderDraft.takeProfitStopLossEnabled,
              orderDraft.timeInForce == .day else {
            return false
        }
        if orderDraft.extendedHours, !assetSupportsExtendedHoursFractionalShares {
            return false
        }
        if let qty = Self.positiveSizeDecimal(from: orderDraft.quantityText) {
            return qty == availableSellQuantity
        }
        return false
    }

    private func applyingLedgerDustSweepIfNeeded(_ wire: OrderDraft, sourceDraft: OrderDraft) -> OrderDraft {
        guard shouldSweepLedgerDust(for: sourceDraft) || shouldSweepLedgerDust(for: wire) else {
            return wire
        }
        var swept = wire
        swept.notionalText = ""
        swept.quantityText = AppPrecision.plainDecimalString(
            ledgerAvailableSellQuantity,
            scale: BrokerPrecision.maxShareQuantityDecimals
        )
        swept.allowsLedgerDustSweep = true
        return swept
    }

    func resolvedSubmissionDraft(for orderDraft: OrderDraft) -> OrderDraft {
        var orderDraft = orderDraft
        orderDraft.usesCryptoQuantity = isCryptoAsset
        if sendsStockSellIntent, !isCryptoAsset {
            let intent: OrderPositionIntent = switch orderDraft.side {
            case .sell: isShortSellModeActive ? .sellToOpen : .sellToClose
            case .buy: isClosingShortPosition ? .buyToClose : .buyToOpen
            }
            orderDraft.positionIntent = intent
            orderDraft.positionKey = intent.isClosing ? currentPosition?.positionKey : nil
        }
        if !supportsExtendedHoursTrading, orderDraft.extendedHours {
            orderDraft.extendedHours = false
        }
        if orderDraft.orderType == .market, orderDraft.extendedHours {
            var wire = orderDraft
            wire.orderType = .limit
            wire.timeInForce = .day
            wire.extendedHours = true

            guard let limitPrice = Self.protectiveMarketLimitPrice(
                referencePrice: estimatedExecutionPrice,
                side: orderDraft.side,
                precision: precision
            ) else {
                wire.limitPriceText = ""
                return wire
            }

            wire.limitPriceText = Self.apiPriceNumber(limitPrice, precision: precision)

            if let notional = Self.positiveSizeDecimal(from: orderDraft.notionalText) {
                let scale = (allowsFractionalShares && assetSupportsExtendedHoursFractionalShares)
                    ? max(0, precision.shareQuantityDecimals)
                    : 0
                let conversionPrice = orderDraft.side == .buy ? limitPrice : (estimatedExecutionPrice ?? limitPrice)
                var qty = conversionPrice > 0 ? AppPrecision.truncate(notional / conversionPrice, scale: scale) : 0
                if orderDraft.side == .buy, qty * limitPrice > notional {
                    qty = max(qty - Self.decimalStep(scale: scale), 0)
                }
                wire.notionalText = ""
                wire.quantityText = qty > 0 ? AppPrecision.plainDecimalString(qty, scale: scale) : ""
            }

            return applyingLedgerDustSweepIfNeeded(wire, sourceDraft: orderDraft)
        }

        if (!allowsFractionalQuantity || quantityScale == 0),
           orderDraft.orderType == .market,
           let notional = Self.positiveSizeDecimal(from: orderDraft.notionalText) {
            var wire = orderDraft
            wire.notionalText = ""
            let conversionPrice = orderDraft.side == .buy
                ? Self.protectiveMarketLimitPrice(referencePrice: estimatedExecutionPrice, side: .buy, precision: precision)
                : estimatedExecutionPrice
            if let price = conversionPrice, price > 0 {
                let qty = AppPrecision.truncate(notional / price, scale: 0)
                wire.quantityText = qty > 0 ? AppPrecision.plainDecimalString(qty, scale: 0) : ""
            } else {
                wire.quantityText = ""
            }
            return wire
        }

        return applyingLedgerDustSweepIfNeeded(orderDraft, sourceDraft: orderDraft)
    }

    var marketReferencePrice: Decimal? {
        lastPrice ?? defaultLimitReferencePrice
    }

    var limitPriceDeltaFraction: Double? {
        guard draft.orderType.requiresLimitPrice,
              let limitPrice = NumberParser.decimal(from: draft.limitPriceText),
              limitPrice > 0,
              let reference = marketReferencePrice,
              reference > 0 else {
            return nil
        }

        let delta = (limitPrice - reference) / reference
        return NSDecimalNumber(decimal: delta).doubleValue
    }

    var canUseNotionalSizing: Bool {
        guard supportsDollarSizing, supportsNotionalOrder else { return false }
        if draft.extendedHours {
            return assetSupportsExtendedHoursFractionalShares
        }
        return assetSupportsFractionalShares
    }

    var canOpenShortPosition: Bool {
        currentAccount?.shortingEnabled == true
            && currentAsset?.shortable == true
            && currentPosition?.isSideUnknown != true
    }

    var buyQuickFillSharePrice: Decimal? {
        if draft.orderType.requiresLimitPrice {
            guard let limitPrice = NumberParser.decimal(from: draft.limitPriceText), limitPrice > 0 else {
                return nil
            }
            return limitPrice
        }

        if let protectiveLimit = marketExtendedHoursLimitPrice {
            return protectiveLimit
        }

        guard let price = estimatedExecutionPrice, price > 0 else {
            return nil
        }
        return price * Self.marketBuySharesCollar
    }

    var sellQuickFillQuantityBase: Decimal? {
        if availableSellQuantity > 0 {
            return availableSellQuantity
        }

        guard isShortSellModeActive else {
            return nil
        }
        if let maxShort = activeOrderLimits?.maxShortQuantity {
            if let buyingPower = accountBuyingPower,
               buyingPower > 0,
               let price = shortOrderReferencePrice,
               price > 0 {
                return min(maxShort, buyingPower / price)
            }
            return maxShort
        }
        guard let buyingPower = accountBuyingPower,
              buyingPower > 0,
              let price = shortOrderReferencePrice,
              price > 0 else {
            return nil
        }

        return buyingPower / price
    }

    var orderLimitsRequest: TradeOrderLimitsRequest? {
        guard !normalizedSymbol.isEmpty else { return nil }
        let price: Decimal?
        switch draft.side {
        case .buy:
            guard !isClosingShortPosition else { return nil }
            price = buyQuickFillSharePrice
        case .sell:
            guard positionQuantity <= 0, availableSellQuantity <= 0, canOpenShortPosition else { return nil }
            price = shortOrderReferencePrice
        }
        guard let price, price > 0 else { return nil }
        return TradeOrderLimitsRequest(
            symbol: normalizedSymbol,
            side: draft.side,
            price: Self.significantDigits(price, 3)
        )
    }

    var activeOrderLimits: BrokerOrderLimits? {
        guard let served = orderLimitsRequestServed,
              orderLimitsAccountID == activeAccountID,
              served.symbol == normalizedSymbol,
              served.side == draft.side,
              let currentRequest = orderLimitsRequest,
              currentRequest.price <= served.price else {
            return nil
        }
        return orderLimits
    }

    private var rawMaxBuyQuantityFromLimits: Decimal? {
        guard draft.side == .buy, let limits = activeOrderLimits else { return nil }
        return isMarginEnabled ? limits.maxMarginBuyQuantity : limits.maxCashBuyQuantity
    }

    var maxBuyQuantityFromLimits: Decimal? {
        guard !isClosingShortPosition else { return nil }
        return rawMaxBuyQuantityFromLimits
    }

    private func effectiveBuyMaxShares(buyingPower: Decimal, price: Decimal) -> Decimal {
        let bpMax = buyingPower / price
        guard let maxBuy = rawMaxBuyQuantityFromLimits else {
            return bpMax
        }
        if positionQuantity < 0 {
            let coverCap = min(bpMax, abs(positionQuantity))
            return min(bpMax, max(maxBuy, coverCap))
        }
        return min(bpMax, maxBuy)
    }

    private func effectiveBuyMaxNotional(buyingPower: Decimal, price: Decimal?) -> Decimal {
        guard rawMaxBuyQuantityFromLimits != nil, let price, price > 0 else {
            return buyingPower
        }
        let maxShares = effectiveBuyMaxShares(buyingPower: buyingPower, price: price)
        return min(buyingPower, maxShares * price)
    }

    func setActiveAccountID(_ accountID: String?) {
        guard activeAccountID != accountID else { return }
        activeAccountID = accountID
        invalidateOrderLimits(forAccountID: accountID)
    }

    func invalidateOrderLimits(forAccountID accountID: String? = nil, refresh: Bool = false) {
        orderLimitsGeneration &+= 1
        orderLimitsRequestServed = nil
        orderLimits = nil
        orderLimitsAccountID = accountID ?? activeAccountID
        if refresh {
            orderLimitsRefreshToken &+= 1
        }
    }

    func loadOrderLimits(for request: TradeOrderLimitsRequest?, app: AppModel) async {
        await loadOrderLimits(
            for: request,
            accountID: app.activeAccountContext?.identityID,
            isEnabled: app.isBrokerFeatureEnabled(.orderLimits),
            session: app.brokerRuntime.session,
            currentAccountID: { app.activeAccountContext?.identityID }
        )
    }

    func loadOrderLimits(
        for request: TradeOrderLimitsRequest?,
        accountID: String?,
        isEnabled: Bool,
        session: (any BrokerSession)?,
        debounce: Duration = .milliseconds(400),
        currentAccountID: () -> String?
    ) async {
        orderLimitsGeneration &+= 1
        let generation = orderLimitsGeneration
        activeAccountID = accountID
        guard let request, isEnabled, let session else {
            orderLimitsRequestServed = nil
            orderLimits = nil
            orderLimitsAccountID = accountID
            return
        }
        let priceIncreased = orderLimitsRequestServed.map { request.price > $0.price } ?? false
        if orderLimitsAccountID != accountID
            || orderLimitsRequestServed?.symbol != request.symbol
            || orderLimitsRequestServed?.side != request.side
            || priceIncreased {
            orderLimitsRequestServed = nil
            orderLimits = nil
            orderLimitsAccountID = accountID
        }
        if debounce > .zero {
            try? await Task.sleep(for: debounce)
        }
        guard !Task.isCancelled, orderLimitsGeneration == generation else { return }
        do {
            let limits = try await session.orderLimits(symbol: request.symbol, side: request.side, price: request.price)
            guard !Task.isCancelled,
                  orderLimitsGeneration == generation,
                  currentAccountID() == accountID,
                  self.orderLimitsRequest == request else { return }
            orderLimitsAccountID = accountID
            orderLimitsRequestServed = request
            orderLimits = limits
        } catch {
            guard !Task.isCancelled, orderLimitsGeneration == generation else { return }
            orderLimitsRequestServed = nil
            orderLimits = nil
        }
    }

    func setOrderLimits(_ limits: BrokerOrderLimits?, for request: TradeOrderLimitsRequest?) {
        orderLimitsGeneration &+= 1
        orderLimitsAccountID = activeAccountID
        orderLimitsRequestServed = request
        orderLimits = limits
    }

    static func significantDigits(_ value: Decimal, _ digits: Int) -> Decimal {
        guard value > 0 else { return value }
        var exponent = 0
        var scaled = value
        while scaled >= 10 { scaled /= 10; exponent += 1 }
        while scaled < 1 { scaled *= 10; exponent -= 1 }
        var input = value
        var result = Decimal()
        NSDecimalRound(&result, &input, digits - 1 - exponent, .up)
        return result
    }

    var sellQuickFillNotionalBase: Decimal? {
        guard availableSellQuantity > 0 else {
            return nil
        }
        let value = availableSellMarketValue
        return value > 0 ? value : nil
    }

    var quickFillAvailable: Bool {
        switch sizingMode {
        case .notional:
            guard canUseNotionalSizing else { return false }
            switch draft.side {
            case .buy:
                guard let buyBP = effectiveBuyingPower else { return false }
                let maxNotional = effectiveBuyMaxNotional(
                    buyingPower: buyBP,
                    price: buyNotionalConversionPrice(executionPrice: estimatedExecutionPrice)
                )
                return Self.rounded(maxNotional, scale: 2, mode: .down) >= Self.minimumNotionalOrderAmount
            case .sell:
                guard availableSellQuantity > 0 else { return false }
                if let base = sellQuickFillNotionalBase,
                   Self.rounded(base, scale: 2, mode: .down) >= Self.minimumNotionalOrderAmount {
                    return true
                }
                return Self.rounded(availableSellQuantity, scale: maxShareInputScale, mode: .down) > 0
            }
        case .shares:
            switch draft.side {
            case .buy:
                guard let buyBP = effectiveBuyingPower,
                      buyBP > 0,
                      let price = buyQuickFillSharePrice,
                      price > 0 else {
                    return false
                }
                let maxShares = effectiveBuyMaxShares(buyingPower: buyBP, price: price)
                return Self.rounded(maxShares, scale: maxShareInputScale, mode: .down) > 0
            case .sell:
                guard let base = sellQuickFillQuantityBase else { return false }
                let scale: Int
                if availableSellQuantity > 0 {
                    scale = canLiquidateFractionalPositionOnSellMax ? quantityScale : maxShareInputScale
                } else {
                    scale = 0
                }
                return Self.rounded(base, scale: scale, mode: .down) > 0
            }
        }
    }

    var activeInputText: String {
        switch sizingMode {
        case .shares:
            draft.quantityText
        case .notional:
            draft.notionalText
        }
    }

    var estimatedNotional: Decimal? {
        estimatedNotionalSnapshot
    }

    var estimatedQuantity: Decimal? {
        estimatedQuantitySnapshot
    }

    var estimatedExecutionPrice: Decimal? {
        estimatedExecutionPriceSnapshot
    }

    var estimatedExecutionPriceSource: TradeExecutionPriceSource? {
        estimatedExecutionPriceSourceSnapshot
    }

    var validation: TradeValidationResult {
        validationSnapshot
    }

    var hasRequiredInputs: Bool {
        switch draft.orderType {
        case .market:
            Self.positiveSizeDecimal(from: activeInputText) != nil
        case .limit:
            Self.positiveSizeDecimal(from: draft.quantityText) != nil
                && limitPriceDecimal != nil
        }
    }

    func showsSizeError(canUseAPI: Bool) -> Bool {
        canUseAPI && !isLoadingContext && hasRequiredInputs && validation.exceedsAvailableSize
    }

    var supportsNotionalOrder: Bool {
        draft.orderType == .market && draft.timeInForce == .day
    }

    private var currentAccount: AlpacaAccount? {
        context?.account ?? optimisticAccount
    }

    private var currentAsset: AlpacaAsset? {
        context?.asset ?? optimisticAsset
    }

    private var currentPosition: Holding? {
        if let context { return context.position }
        return optimisticPosition
    }

    private func refreshDerivedState() {
        let resolvedExecution = calculateEstimatedExecutionPrice()
        let executionPrice = resolvedExecution.price
        let notional = calculateEstimatedNotional(executionPrice: executionPrice)
        let quantity = calculateEstimatedQuantity(executionPrice: executionPrice)

        if estimatedExecutionPriceSnapshot != executionPrice {
            estimatedExecutionPriceSnapshot = executionPrice
        }
        if estimatedExecutionPriceSourceSnapshot != resolvedExecution.source {
            estimatedExecutionPriceSourceSnapshot = resolvedExecution.source
        }
        if estimatedNotionalSnapshot != notional {
            estimatedNotionalSnapshot = notional
        }
        if estimatedQuantitySnapshot != quantity {
            estimatedQuantitySnapshot = quantity
        }

        let nextValidation = makeValidation(
            estimatedNotional: notional,
            estimatedQuantity: quantity,
            estimatedExecutionPrice: executionPrice
        )
        if validationSnapshot != nextValidation {
            validationSnapshot = nextValidation
        }
    }

    private func calculateEstimatedNotional(executionPrice: Decimal?) -> Decimal? {
        if let notional = Self.positiveSizeDecimal(from: draft.notionalText) {
            return notional
        }

        guard let quantity = Self.positiveSizeDecimal(from: draft.quantityText),
              let executionPrice,
              executionPrice > 0 else {
            return nil
        }

        return quantity * executionPrice
    }

    private func buyNotionalConversionPrice(executionPrice: Decimal?) -> Decimal? {
        guard let executionPrice, executionPrice > 0 else {
            return nil
        }
        let scale = allowsFractionalQuantity ? quantityScale : 0
        if (scale == 0 || usesMarketExtendedHoursExecution),
           draft.orderType == .market,
           let protectiveLimit = Self.protectiveMarketLimitPrice(referencePrice: executionPrice, side: .buy, precision: precision) {
            return protectiveLimit
        }
        return executionPrice
    }

    private func calculateEstimatedQuantity(executionPrice: Decimal?) -> Decimal? {
        if let quantity = Self.positiveSizeDecimal(from: draft.quantityText) {
            return quantity
        }

        guard let notional = Self.positiveSizeDecimal(from: draft.notionalText),
              let executionPrice,
              executionPrice > 0 else {
            return nil
        }

        let scale = (allowsFractionalQuantity && (!usesMarketExtendedHoursExecution || assetSupportsExtendedHoursFractionalShares))
            ? quantityScale
            : 0
        let conversionPrice = draft.side == .buy
            ? (buyNotionalConversionPrice(executionPrice: executionPrice) ?? executionPrice)
            : executionPrice
        var qty = AppPrecision.truncate(notional / conversionPrice, scale: scale)
        if draft.side == .buy,
           usesMarketExtendedHoursExecution,
           qty * conversionPrice > notional {
            qty = max(qty - Self.decimalStep(scale: scale), 0)
        }
        return qty
    }

    private func calculateEstimatedExecutionPrice() -> (price: Decimal?, source: TradeExecutionPriceSource?) {
        if draft.orderType.requiresLimitPrice,
           let limitPrice = NumberParser.decimal(from: draft.limitPriceText),
           limitPrice > 0 {
            return (limitPrice, .limit)
        }

        let referenceLast = lastPrice
        switch draft.side {
        case .buy:
            if let ask = askPrice, isReasonableQuote(ask, relativeTo: referenceLast) {
                return (ask, .ask)
            }
            if let referenceLast {
                return (referenceLast, .last)
            }
            if let bid = bidPrice {
                return (bid, .bid)
            }
            if let ask = askPrice {
                return (ask, .ask)
            }
            return (nil, nil)
        case .sell:
            if let bid = bidPrice, isReasonableQuote(bid, relativeTo: referenceLast) {
                return (bid, .bid)
            }
            if let referenceLast {
                return (referenceLast, .last)
            }
            if let ask = askPrice {
                return (ask, .ask)
            }
            if let bid = bidPrice {
                return (bid, .bid)
            }
            return (nil, nil)
        }
    }

    private func makeValidation(
        estimatedNotional: Decimal?,
        estimatedQuantity: Decimal?,
        estimatedExecutionPrice: Decimal?
    ) -> TradeValidationResult {
        var issues: [TradeValidationIssue] = []
        var warnings: [String] = []

        let submissionDraft = resolvedSubmissionDraft(for: draft)

        do {
            _ = try submissionDraft.requestPayload(precision: precision)
        } catch let error as OrderDraftError {
            if usesMarketExtendedHoursExecution, error == .missingLimitPrice {
                issues.append(.generic(L10n.Trade.executionPriceUnavailable(locale: locale)))
            } else if usesWholeShareNotionalConversion, error == .missingSize {
                if estimatedExecutionPrice == nil {
                    issues.append(.generic(L10n.Trade.executionPriceUnavailable(locale: locale)))
                } else {
                    issues.append(TradeValidationIssue(
                        kind: .notionalBelowOneShare,
                        message: L10n.Trade.notionalBelowOneShare(locale: locale)
                    ))
                }
            } else {
                issues.append(TradeValidationIssue(
                    kind: error.tradeValidationIssueKind,
                    message: error.errorDescription(locale: locale)
                ))
            }
        } catch {
            issues.append(.generic(error.localizedDescription))
        }

        guard let context else {
            if !isLoadingContext || requiresCashBuyingPower {
                issues.append(.generic(L10n.Trade.contextNotLoaded(locale: locale)))
            }
            return TradeValidationResult(issues: Self.unique(issues), warnings: Self.unique(warnings))
        }

        if context.account.tradingBlocked == true || context.account.accountBlocked == true || context.account.tradeSuspendedByUser == true {
            issues.append(.generic(L10n.Trade.accountTradingBlocked(locale: locale)))
        }

        if context.asset.tradable != true || context.asset.status?.lowercased() != "active" {
            issues.append(.generic(L10n.Trade.assetNotTradable(locale: locale)))
        }

        let requestedQuantity = estimatedQuantity
        let wireQuantity = Self.positiveSizeDecimal(from: submissionDraft.quantityText)
        let usesFractionalQuantity = (wireQuantity ?? requestedQuantity ?? Self.positiveSizeDecimal(from: draft.quantityText) ?? 0).isFractional
        let requestedNotional = Self.positiveSizeDecimal(from: draft.notionalText)
        let usesNotional = requestedNotional != nil
        if (usesFractionalQuantity || usesNotional), context.asset.fractionable != true {
            issues.append(.generic(L10n.Trade.assetNotFractionable(locale: locale)))
        }

        if draft.extendedHours, (usesFractionalQuantity || usesNotional), !assetSupportsExtendedHoursFractionalShares {
            issues.append(.generic(L10n.Trade.assetNotFractionable(locale: locale)))
        }

        if let requestedNotional, requestedNotional < Self.minimumNotionalOrderAmount {
            issues.append(TradeValidationIssue(
                kind: .notionalBelowMinimum,
                message: L10n.Trade.notionalBelowMinimum(locale: locale)
            ))
        }

        if usesFractionalQuantity, !supportsFractionalQuantity(for: draft.timeInForce) {
            issues.append(.generic(requiresWholeShareLimitOrders
                ? L10n.Trade.fractionalRequiresMarket(locale: locale)
                : L10n.Trade.fractionalRequiresDay(locale: locale)))
        }

        if usesNotional, draft.timeInForce != .day {
            issues.append(.generic(L10n.Trade.notionalRequiresDay(locale: locale)))
        }

        if context.asset.closeOnly == true && !isClosingShortPosition &&
            !(draft.side == .sell && positionQuantity > 0 && (requestedQuantity ?? 0) <= availableSellQuantity) {
            issues.append(.generic(L10n.string("trade.asset.close_only", locale: locale)))
        }

        if requiresCashBuyingPower, draft.side == .buy, !isMarginEnabled, !isClosingShortPosition,
           cashBuyingPower == nil || estimatedNotional == nil {
            issues.append(.generic(L10n.string("trade.cash.unavailable", locale: locale)))
        }

        if sendsStockSellIntent, draft.side == .buy, positionQuantity < 0 {
            let free = NumberParser.decimal(from: currentPosition?.quantityAvailable).map(abs) ?? abs(positionQuantity)
            if !isClosingShortPosition || (wireQuantity ?? 0) > free {
                issues.append(.generic(L10n.string("trade.cover.exceeds_short", locale: locale)))
            }
        }
        if draft.side == .sell || sendsStockSellIntent, currentPosition?.isTradableBySymbol == false {
            issues.append(.generic(L10n.PositionDetail.managedByBroker(locale: locale)))
        }

        if limitsFractionalOrders, !isCryptoAsset, let shares = wireQuantity, shares.isFractional {
            if shares > 1 {
                issues.append(.generic(L10n.Trade.fractionalAboveOneShare(locale: locale)))
            } else if draft.side == .buy, let estimatedNotional, estimatedNotional < Self.minimumFractionalBuyAmount {
                issues.append(.generic(L10n.Trade.fractionalBuyBelowMinimum(locale: locale)))
            }
        }

        if draft.side == .buy {
            let maxAllowedBuyingPower = (isMarginEnabled || isClosingShortPosition)
                ? (accountBuyingPower ?? cashBuyingPower)
                : cashBuyingPower
            let requiredBuyNotional: Decimal? = {
                if usesMarketExtendedHoursExecution,
                   let wireQuantity,
                   let protectiveLimit = marketExtendedHoursLimitPrice {
                    return wireQuantity * protectiveLimit
                }
                return estimatedNotional
            }()
            let buyQuantity = wireQuantity ?? requestedQuantity
            let exceedsBrokerLimit = maxBuyQuantityFromLimits.map { maxBuy in
                if let buyQuantity {
                    return buyQuantity > maxBuy
                }
                return requestedNotional != nil && maxBuy <= 0
            } ?? false
            if exceedsBrokerLimit
                || (requiredBuyNotional.flatMap { required in maxAllowedBuyingPower.map { required > $0 } } ?? false) {
                issues.append(TradeValidationIssue(
                    kind: .buyExceedsBuyingPower,
                    message: L10n.Trade.buyExceedsBuyingPower(locale: locale)
                ))
            }
        } else if let requestedQuantity, requestedQuantity > availableSellQuantity {
            if positionQuantity > 0 || !isMarginEnabled {
                issues.append(TradeValidationIssue(
                    kind: .sellExceedsPosition,
                    message: L10n.Trade.sellExceedsPosition(locale: locale)
                ))
            } else {
                let shortQuantity = requestedQuantity - max(positionQuantity, 0)
                let maxShortBuyingPower = accountBuyingPower ?? cashBuyingPower

                if context.account.shortingEnabled != true || context.asset.shortable != true {
                    issues.append(TradeValidationIssue(
                        kind: .sellExceedsPosition,
                        message: L10n.Trade.sellExceedsPosition(locale: locale)
                    ))
                } else if usesFractionalQuantity || usesNotional || shortQuantity.isFractional {
                    issues.append(TradeValidationIssue(
                        kind: .fractionalShortSaleUnsupported,
                        message: L10n.Trade.fractionalShortUnsupported(locale: locale)
                    ))
                } else {
                    let exceedsShortLimit = activeOrderLimits?.maxShortQuantity.map { shortQuantity > $0 } ?? false
                    let exceedsShortBuyingPower = {
                        guard let shortOrderValue = estimatedShortOrderValue(shortQuantity: shortQuantity),
                              let maxShortBuyingPower else {
                            return false
                        }
                        return shortOrderValue > maxShortBuyingPower
                    }()
                    if exceedsShortLimit || exceedsShortBuyingPower {
                        issues.append(TradeValidationIssue(
                            kind: .shortExceedsBuyingPower,
                            message: L10n.Trade.shortExceedsBuyingPower(locale: locale)
                        ))
                    }
                }
            }
        }

        if estimatedExecutionPrice == nil {
            warnings.append(L10n.Trade.executionPriceUnavailable(locale: locale))
        }

        return TradeValidationResult(issues: Self.unique(issues), warnings: Self.unique(warnings))
    }

    private var shortOrderReferencePrice: Decimal? {
        let validAsk = askPrice.flatMap { isReasonableQuote($0, relativeTo: lastPrice) ? $0 : nil }
        let askWithBuffer = (validAsk ?? lastPrice).map { $0 * Decimal(103) / Decimal(100) }

        if draft.orderType.requiresLimitPrice {
            let limitPrice = NumberParser.decimal(from: draft.limitPriceText)
            if let limitPrice, let askWithBuffer {
                return max(limitPrice, askWithBuffer)
            }
            return limitPrice ?? askWithBuffer ?? estimatedExecutionPrice
        }

        return askWithBuffer ?? estimatedExecutionPrice
    }

    private func estimatedShortOrderValue(shortQuantity: Decimal) -> Decimal? {
        guard shortQuantity > 0,
              let referencePrice = shortOrderReferencePrice,
              referencePrice > 0 else {
            return nil
        }

        return shortQuantity * referencePrice
    }

    func loadContext(app: AppModel, force: Bool = false) {
        updateLocale(app.appLanguage.locale)

        guard !normalizedSymbol.isEmpty else {
            resolvedPositionSymbol = nil
            context = nil
            stopQuotes()
            return
        }

        bindContextPipeline(app: app)
        startQuoteStream(app: app)

        if contextSymbol == normalizedSymbol, !force, context != nil {
            return
        }

        message = nil
        contextErrorMessage = nil

        let symbol = normalizedSymbol
        contextSymbol = symbol
        let currentAssetSymbol = (context?.asset.symbol ?? optimisticAsset?.symbol)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if currentAssetSymbol != symbol {
            sizingConversion = nil
            resolvedPositionSymbol = nil
            context = nil
            optimisticAccount = nil
            optimisticAsset = nil
            optimisticPosition = nil
            realtimeQuote = nil
            realtimeTrade = nil
            if draft.orderType.requiresLimitPrice {
                draft.limitPriceText = ""
            }
            draft.takeProfitPriceText = ""
            draft.stopLossPriceText = ""
        }

        isLoadingContext = true
        contextRequestSubject.onNext(TradeContextRequest(symbol: symbol, feed: feed, force: force))
    }

    func stopQuotes() {
        contextDisposeBag = DisposeBag()
        isContextPipelineBound = false
        contextSymbol = nil
        quoteDisposeBag = DisposeBag()
        quoteSymbol = nil
        quoteFeed = nil
        realtimeQuote = nil
        realtimeTrade = nil
        quoteConnectionStatus = .disconnected
        isLoadingContext = false
    }

    private func bindContextPipeline(app: AppModel) {
        guard !isContextPipelineBound else {
            return
        }

        isContextPipelineBound = true
        contextRequestSubject
            .filter { !$0.symbol.isEmpty }
            .distinctUntilChanged { lhs, rhs in
                lhs.symbol == rhs.symbol
                    && lhs.feed == rhs.feed
                    && !lhs.force
                    && !rhs.force
            }
            .flatMapLatest { request in
                tradeContextLoadEvents(for: request, app: app)
            }
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self, weak app] event in
                guard let self, let app else { return }
                self.applyContextLoadEvent(event, app: app)
            })
            .disposed(by: contextDisposeBag)
    }

    private func applyContextLoadEvent(_ event: TradeContextLoadEvent, app: AppModel) {
        switch event {
        case .success(let symbol, let context):
            guard normalizedSymbol == symbol else {
                return
            }

            let previousCashBP = cashBuyingPower
            let previousSellQty = availableSellQuantity
            let previousFeed = feed
            feed = context.feed
            optimisticAccount = context.account
            optimisticAsset = context.asset
            optimisticPosition = context.position
            resolvedPositionSymbol = symbol
            self.context = context
            if !canToggleMarginMode, isMarginEnabled {
                isMarginEnabled = false
            }
            if !canUseTakeProfitStopLoss, draft.takeProfitStopLossEnabled {
                draft.takeProfitStopLossEnabled = false
            }
            if previousCashBP != cashBuyingPower || previousSellQty != availableSellQuantity {
                activeQuickFillPercent = nil
            }
            if previousFeed != feed {
                startQuoteStream(app: app)
            }
            applySnapshotQuote(context.snapshot, symbol: symbol)
            if draft.orderType == .market,
               sizingMode == .notional,
               draft.notionalText.isEmpty,
               draft.quantityText.isEmpty,
               (context.asset.fractionable == false || (draft.side == .sell && availableSellQuantity <= 0)) {
                sizingMode = .shares
                sizingConversion = nil
            }
            fillDefaultLimitPriceIfNeeded()
            isLoadingContext = false
            message = nil
            contextErrorMessage = nil
        case .snapshot(let symbol, let snapshot):
            guard normalizedSymbol == symbol else {
                return
            }

            let previousFeed = feed
            feed = snapshot.feed
            if let context {
                self.context = TradeContext(
                    account: context.account,
                    asset: context.asset,
                    position: context.position,
                    snapshot: snapshot.snapshot,
                    feed: snapshot.feed,
                    activeSession: snapshot.activeSession
                )
            }
            if previousFeed != feed {
                startQuoteStream(app: app)
            }
            applySnapshotQuote(snapshot.snapshot, symbol: symbol)
            fillDefaultLimitPriceIfNeeded()
        case .failure(let symbol, let error):
            guard normalizedSymbol == symbol else {
                return
            }

            self.message = nil
            contextErrorMessage = APIErrorDisplayMessage.message(for: error, locale: app.appLanguage.locale)
            isLoadingContext = false
        }
    }

    private func startQuoteStream(app: AppModel) {
        let symbol = normalizedSymbol
        let streamFeed = feed
        guard quoteSymbol != symbol || quoteFeed != streamFeed else {
            return
        }

        quoteDisposeBag = DisposeBag()
        realtimeQuote = nil
        realtimeTrade = nil
        quoteConnectionStatus = .connecting
        quoteSymbol = symbol
        quoteFeed = streamFeed

        do {
            let source = try app.streamTradeQuoteEvents(symbol: symbol, feed: streamFeed)
            tradeQuoteStreamUpdates(from: source, scheduler: quoteScheduler)
                .observe(on: MainScheduler.instance)
                .subscribe(onNext: { [weak self] update in
                    guard let self, self.normalizedSymbol == symbol else { return }
                    self.applyQuoteStreamUpdate(update)
                }, onError: { [weak self] error in
                    guard let self, self.normalizedSymbol == symbol else { return }
                    self.quoteConnectionStatus = .failed(error.localizedDescription)
                })
                .disposed(by: quoteDisposeBag)
        } catch {
            quoteConnectionStatus = .failed(error.localizedDescription)
        }
    }

    private func applySnapshotQuote(_ snapshot: AlpacaStockSnapshot?, symbol: String) {
        guard realtimeQuote == nil,
              let latestQuote = snapshot?.latestQuote else {
            return
        }

        realtimeQuote = AlpacaRealtimeQuote(
            symbol: symbol,
            askExchange: latestQuote.askExchange,
            askPrice: latestQuote.askPrice,
            askSize: latestQuote.askSize,
            bidExchange: latestQuote.bidExchange,
            bidPrice: latestQuote.bidPrice,
            bidSize: latestQuote.bidSize,
            conditions: latestQuote.conditions,
            timestamp: latestQuote.timestamp,
            tape: latestQuote.tape
        )
        fillDefaultLimitPriceIfNeeded()
    }

    private func applyQuoteStreamUpdate(_ update: TradeQuoteStreamUpdate) {
        switch update {
        case .connection(let status):
            if quoteConnectionStatus != status {
                quoteConnectionStatus = status
            }
        case .trade(let trade):
            if realtimeTrade != trade {
                realtimeTrade = trade
                fillDefaultLimitPriceIfNeeded()
            }
            if quoteConnectionStatus != .live {
                quoteConnectionStatus = .live
            }
        case .quote(let quote):
            if realtimeQuote != quote {
                realtimeQuote = quote
                fillDefaultLimitPriceIfNeeded()
            }
            if quoteConnectionStatus != .live {
                quoteConnectionStatus = .live
            }
        }
    }

    func setSizingMode(_ mode: TradeSizingMode, preserveValue: Bool = false) {
        if sizingMode == mode {
            return
        }

        message = nil
        activeQuickFillPercent = nil
        let previousNotional = estimatedNotional
        let previousQuantity = estimatedQuantity
        let previousMode = sizingMode
        let previousText = activeInputText
        let hadInput = !previousText.isEmpty
        var restoredText: String?

        sizingMode = mode
        switch mode {
        case .shares:
            var nextDraft = draft
            nextDraft.notionalText = ""
            if preserveValue {
                if hadInput {
                    let scale = (draft.side == .sell && availableSellQuantity <= 0) ? 0 : maxShareInputScale
                    restoredText = restoredSizingText(for: .shares, from: previousText, scale: scale)
                    if let restoredText {
                        nextDraft.quantityText = restoredText
                    } else if let previousQuantity, previousQuantity > 0 {
                        let roundedQty = Self.rounded(previousQuantity, scale: scale, mode: .down)
                        nextDraft.quantityText = roundedQty > 0 ? Self.apiNumber(roundedQty, scale: scale, mode: .down) : ""
                    } else {
                        nextDraft.quantityText = ""
                    }
                } else {
                    nextDraft.quantityText = ""
                }
            }
            sizingConversion = preserveValue && hadInput && restoredText == nil && !nextDraft.quantityText.isEmpty
                ? TradeSizingConversion(
                    symbol: normalizedSymbol,
                    side: draft.side,
                    sourceMode: previousMode,
                    sourceText: previousText,
                    convertedText: nextDraft.quantityText
                )
                : nil
            if draft != nextDraft {
                isApplyingSizingConversion = true
                defer { isApplyingSizingConversion = false }
                draft = nextDraft
            }
        case .notional:
            var nextDraft = draft
            nextDraft.quantityText = ""
            let moneyScale = max(0, precision.moneyDecimals)
            if preserveValue {
                if hadInput {
                    restoredText = restoredSizingText(for: .notional, from: previousText, scale: moneyScale)
                    if let restoredText {
                        nextDraft.notionalText = restoredText
                    } else if let previousNotional, previousNotional > 0 {
                        let roundedNotional = AppPrecision.truncate(previousNotional, scale: moneyScale)
                        nextDraft.notionalText = roundedNotional > 0 ? AppPrecision.plainDecimalString(roundedNotional, scale: moneyScale) : ""
                    } else {
                        nextDraft.notionalText = ""
                    }
                } else {
                    nextDraft.notionalText = ""
                }
            }
            sizingConversion = preserveValue && hadInput && restoredText == nil && !nextDraft.notionalText.isEmpty
                ? TradeSizingConversion(
                    symbol: normalizedSymbol,
                    side: draft.side,
                    sourceMode: previousMode,
                    sourceText: previousText,
                    convertedText: nextDraft.notionalText
                )
                : nil
            if draft != nextDraft {
                isApplyingSizingConversion = true
                defer { isApplyingSizingConversion = false }
                draft = nextDraft
            }
        }
    }

    private func restoredSizingText(for mode: TradeSizingMode, from currentText: String, scale: Int) -> String? {
        guard let sizingConversion,
              sizingConversion.symbol == normalizedSymbol,
              sizingConversion.side == draft.side,
              sizingConversion.sourceMode == mode,
              sizingConversion.convertedText == currentText,
              let value = Self.positiveSizeDecimal(from: sizingConversion.sourceText) else {
            return nil
        }
        let effectiveScale = (mode == .shares && canLiquidateFractionalPositionOnSellMax && value == availableSellQuantity)
            ? quantityScale
            : scale
        guard Self.rounded(value, scale: effectiveScale, mode: .down) == value else {
            return nil
        }
        return sizingConversion.sourceText
    }

    func toggleSizingMode() {
        let nextMode: TradeSizingMode = sizingMode == .notional ? .shares : .notional
        if nextMode == .notional, !canUseNotionalSizing {
            return
        }
        setSizingMode(nextMode, preserveValue: true)
    }

    func setSimpleInputText(_ sanitizedText: String) {
        message = nil
        activeQuickFillPercent = nil
        sizingConversion = nil

        switch sizingMode {
        case .shares:
            if draft.quantityText != sanitizedText || !draft.notionalText.isEmpty {
                var nextDraft = draft
                nextDraft.quantityText = sanitizedText
                nextDraft.notionalText = ""
                draft = nextDraft
            }
        case .notional:
            if draft.notionalText != sanitizedText || !draft.quantityText.isEmpty {
                var nextDraft = draft
                nextDraft.notionalText = sanitizedText
                nextDraft.quantityText = ""
                draft = nextDraft
            }
        }
    }

    func prepareMarketOrder() {
        message = nil
        activeQuickFillPercent = nil
        sizingConversion = nil
        var nextDraft = draft
        nextDraft.orderType = .market
        nextDraft.timeInForce = .day
        nextDraft.limitPriceText = ""
        nextDraft.takeProfitStopLossEnabled = false
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func prepareLimitOrder() {
        message = nil
        activeQuickFillPercent = nil
        let previousNotional = Self.positiveSizeDecimal(from: draft.notionalText)
        let previousEstimatedQty = estimatedQuantity

        var nextDraft = draft
        nextDraft.orderType = .limit
        if NumberText.trimTrailingZeros(nextDraft.limitPriceText).isEmpty,
           let defaultPrice = defaultLimitReferencePrice {
            nextDraft.limitPriceText = Self.apiPriceNumber(defaultPrice)
        }

        let resolvedLimitPrice = NumberParser.decimal(from: nextDraft.limitPriceText).flatMap { $0 > 0 ? $0 : nil }
        if sizingMode == .notional {
            let scale = (draft.side == .sell && availableSellQuantity <= 0) ? 0 : maxShareInputScale
            if let restoredText = restoredSizingText(for: .shares, from: draft.notionalText, scale: scale) {
                nextDraft.quantityText = restoredText
            } else {
                let rawQty: Decimal?
                if let previousNotional, let resolvedLimitPrice, resolvedLimitPrice > 0 {
                    rawQty = previousNotional / resolvedLimitPrice
                } else {
                    rawQty = previousEstimatedQty
                }

                if let rawQty, rawQty > 0 {
                    let roundedQty = Self.rounded(rawQty, scale: scale, mode: .down)
                    nextDraft.quantityText = roundedQty > 0 ? Self.apiNumber(roundedQty, scale: scale, mode: .down) : ""
                } else {
                    nextDraft.quantityText = ""
                }
            }
            nextDraft.notionalText = ""
            sizingMode = .shares
        }
        sizingConversion = nil
        if draft != nextDraft {
            draft = nextDraft
        }
        floorLimitOrderShares()
        fillDefaultLimitPriceIfNeeded()
    }

    func setLimitPriceText(_ sanitizedText: String) {
        message = nil
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        if draft.limitPriceText != sanitizedText {
            draft.limitPriceText = sanitizedText
        }
    }

    func setLimitQuantityText(_ sanitizedText: String) {
        message = nil
        activeQuickFillPercent = nil
        sizingConversion = nil
        if draft.quantityText != sanitizedText || !draft.notionalText.isEmpty {
            var nextDraft = draft
            nextDraft.quantityText = sanitizedText
            nextDraft.notionalText = ""
            draft = nextDraft
        }
    }

    func stepLimitPrice(steps: Int) {
        guard steps != 0 else { return }
        message = nil
        let current = NumberParser.decimal(from: draft.limitPriceText).flatMap { $0 > 0 ? $0 : nil }
            ?? defaultLimitReferencePrice
            ?? marketReferencePrice
        guard let base = current, base > 0 else { return }

        let tick: Decimal
        if base > 1 || (base == 1 && steps > 0) {
            tick = Decimal(string: "0.01")!
        } else if base == 1 && steps < 0 {
            tick = Decimal(string: "0.01")!
        } else {
            tick = Decimal(string: "0.0001")!
        }

        let minimumPrice = Decimal(string: "0.0001")!
        let next = max(minimumPrice, base + tick * Decimal(steps))
        let formatted = Self.apiPriceNumber(next)

        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = formatted
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func setTimeInForce(_ timeInForce: TimeInForce) {
        message = nil
        var nextDraft = draft
        nextDraft.timeInForce = timeInForce
        if !(timeInForce == .day || timeInForce == .gtc) {
            nextDraft.extendedHours = false
        }
        if !supportsFractionalQuantity(for: timeInForce),
           let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText),
           qty.isFractional {
            let floored = Self.rounded(qty, scale: 0, mode: .down)
            nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
            activeQuickFillPercent = nil
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func setTakeProfitStopLossEnabled(_ enabled: Bool) {
        let nextValue = enabled && canUseTakeProfitStopLoss
        guard draft.takeProfitStopLossEnabled != nextValue else {
            return
        }

        message = nil
        var nextDraft = draft
        nextDraft.takeProfitStopLossEnabled = nextValue
        if nextValue {
            nextDraft.extendedHours = false
            if !(nextDraft.timeInForce == .day || nextDraft.timeInForce == .gtc) {
                nextDraft.timeInForce = .day
            }
            if let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText), qty.isFractional {
                let floored = Self.rounded(qty, scale: 0, mode: .down)
                nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
                activeQuickFillPercent = nil
            }
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func setTakeProfitPriceText(_ sanitizedText: String) {
        message = nil
        if draft.takeProfitPriceText != sanitizedText {
            draft.takeProfitPriceText = sanitizedText
        }
    }

    func setStopLossPriceText(_ sanitizedText: String) {
        message = nil
        if draft.stopLossPriceText != sanitizedText {
            draft.stopLossPriceText = sanitizedText
        }
    }

    func stepTakeProfitPrice(steps: Int) {
        guard steps != 0 else { return }
        message = nil
        let current = takeProfitPriceDecimal
            ?? limitPriceDecimal
            ?? defaultLimitReferencePrice
            ?? marketReferencePrice
        guard let base = current, base > 0 else { return }

        let next = Self.steppedPrice(from: base, steps: steps)
        let formatted = Self.apiPriceNumber(next)
        if draft.takeProfitPriceText != formatted {
            draft.takeProfitPriceText = formatted
        }
    }

    func stepStopLossPrice(steps: Int) {
        guard steps != 0 else { return }
        message = nil
        let current = stopLossPriceDecimal
            ?? limitPriceDecimal
            ?? defaultLimitReferencePrice
            ?? marketReferencePrice
        guard let base = current, base > 0 else { return }

        let next = Self.steppedPrice(from: base, steps: steps)
        let formatted = Self.apiPriceNumber(next)
        if draft.stopLossPriceText != formatted {
            draft.stopLossPriceText = formatted
        }
    }

    func applyTakeProfitPreset(percent: Decimal) {
        guard let target = targetTakeProfitPrice(forPresetPercent: percent) else { return }
        message = nil
        let formatted = Self.apiPriceNumber(target)
        if draft.takeProfitPriceText != formatted {
            draft.takeProfitPriceText = formatted
        }
    }

    func applyStopLossPreset(percent: Decimal) {
        guard let target = targetStopLossPrice(forPresetPercent: percent) else { return }
        message = nil
        let formatted = Self.apiPriceNumber(target)
        if draft.stopLossPriceText != formatted {
            draft.stopLossPriceText = formatted
        }
    }

    func isTakeProfitPresetSelected(_ percent: Decimal) -> Bool {
        guard let target = targetTakeProfitPrice(forPresetPercent: percent),
              let current = takeProfitPriceDecimal else {
            return false
        }
        return current == target
    }

    func isStopLossPresetSelected(_ percent: Decimal) -> Bool {
        guard let target = targetStopLossPrice(forPresetPercent: percent),
              let current = stopLossPriceDecimal else {
            return false
        }
        return current == target
    }

    private func targetTakeProfitPrice(forPresetPercent percent: Decimal) -> Decimal? {
        guard percent > 0,
              let base = limitPriceDecimal ?? defaultLimitReferencePrice ?? marketReferencePrice,
              base > 0 else {
            return nil
        }

        let minimumPrice = AppPrecision.step(forScale: max(precision.equityPriceDecimals, precision.subDollarPriceDecimals))
        switch draft.side {
        case .buy:
            let raw = base * (1 + percent)
            let scale = precision.priceDecimals(for: raw, category: .stock)
            let rounded = Self.rounded(raw, scale: scale, mode: .up)
            return rounded > base ? rounded : Self.steppedPrice(from: base, steps: 1, precision: precision)
        case .sell:
            let raw = max(minimumPrice, base * (1 - percent))
            let scale = precision.priceDecimals(for: raw, category: .stock)
            let rounded = AppPrecision.truncate(raw, scale: scale)
            return rounded < base ? max(minimumPrice, rounded) : Self.steppedPrice(from: base, steps: -1, precision: precision)
        }
    }

    private func targetStopLossPrice(forPresetPercent percent: Decimal) -> Decimal? {
        guard percent > 0,
              let base = limitPriceDecimal ?? defaultLimitReferencePrice ?? marketReferencePrice,
              base > 0 else {
            return nil
        }

        let minimumPrice = AppPrecision.step(forScale: max(precision.equityPriceDecimals, precision.subDollarPriceDecimals))
        switch draft.side {
        case .buy:
            let raw = max(minimumPrice, base * (1 - percent))
            let scale = precision.priceDecimals(for: raw, category: .stock)
            let rounded = AppPrecision.truncate(raw, scale: scale)
            return rounded < base ? max(minimumPrice, rounded) : Self.steppedPrice(from: base, steps: -1, precision: precision)
        case .sell:
            let raw = base * (1 + percent)
            let scale = precision.priceDecimals(for: raw, category: .stock)
            let rounded = Self.rounded(raw, scale: scale, mode: .up)
            return rounded > base ? rounded : Self.steppedPrice(from: base, steps: 1, precision: precision)
        }
    }

    private static func steppedPrice(
        from base: Decimal,
        steps: Int,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Decimal {
        let standardTick = AppPrecision.step(forScale: precision.equityPriceDecimals)
        let subDollarTick = AppPrecision.step(forScale: precision.subDollarPriceDecimals)
        let tick: Decimal
        if base > 1 || (base == 1 && steps > 0) {
            tick = standardTick
        } else if base == 1 && steps < 0 {
            tick = standardTick
        } else {
            tick = subDollarTick
        }

        let minimumPrice = min(standardTick, subDollarTick)
        return max(minimumPrice, base + tick * Decimal(steps))
    }

    func setExtendedHours(_ enabled: Bool) {
        if enabled, (!supportsExtendedHoursTrading || draft.takeProfitStopLossEnabled) {
            return
        }
        message = nil
        activeQuickFillPercent = nil
        var nextDraft = draft
        nextDraft.extendedHours = enabled
        if enabled {
            if nextDraft.orderType == .market {
                nextDraft.timeInForce = .day
            } else if !(nextDraft.timeInForce == .day || nextDraft.timeInForce == .gtc) {
                nextDraft.timeInForce = .day
            }
            if !assetSupportsExtendedHoursFractionalShares {
                if sizingMode == .notional {
                    sizingMode = .shares
                    nextDraft.notionalText = ""
                    sizingConversion = nil
                }
                if let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText), qty.isFractional {
                    let floored = Self.rounded(qty, scale: 0, mode: .down)
                    nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
                }
            }
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func normalizeForOrderType(_ orderType: OrderType) {
        var nextDraft = draft
        if !orderType.requiresLimitPrice {
            nextDraft.limitPriceText = ""
            nextDraft.takeProfitStopLossEnabled = false
        }
        if draft != nextDraft {
            draft = nextDraft
        }
        if orderType.requiresLimitPrice {
            fillDefaultLimitPriceIfNeeded()
        }
    }

    func normalizeForTimeInForce(_ timeInForce: TimeInForce) {
        if !(timeInForce == .day || timeInForce == .gtc), draft.extendedHours {
            draft.extendedHours = false
        }
    }

    func fillLimitFromBid() {
        guard let bidPrice else { return }
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = Self.apiPriceNumber(bidPrice)
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func fillLimitFromAsk() {
        guard let askPrice else { return }
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = Self.apiPriceNumber(askPrice)
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func fillLimitFromMid() {
        guard let referencePrice = defaultLimitReferencePrice else { return }
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = Self.apiPriceNumber(referencePrice)
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func fillDefaultLimitPriceIfNeeded() {
        guard draft.orderType.requiresLimitPrice,
              NumberText.trimTrailingZeros(draft.limitPriceText).isEmpty,
              let price = defaultLimitReferencePrice else {
            return
        }

        let priceText = Self.apiPriceNumber(price)
        if draft.limitPriceText != priceText {
            draft.limitPriceText = priceText
        }
    }

    func fillQuickAmount(percent: Decimal) {
        guard quickFillAvailable else {
            activeQuickFillPercent = nil
            return
        }
        message = nil
        let didFill: Bool
        switch sizingMode {
        case .shares:
            didFill = fillQuantity(percent: percent)
        case .notional:
            didFill = fillNotional(percent: percent)
        }
        activeQuickFillPercent = didFill ? percent : nil
    }

    @discardableResult
    func fillQuantity(percent: Decimal) -> Bool {
        let clampedPercent = min(max(percent, 0), 1)
        let rawQuantity: Decimal
        let scale: Int

        switch draft.side {
        case .buy:
            guard let buyBP = effectiveBuyingPower,
                  buyBP > 0,
                  let price = buyQuickFillSharePrice,
                  price > 0 else {
                return false
            }
            scale = maxShareInputScale
            rawQuantity = effectiveBuyMaxShares(buyingPower: buyBP, price: price) * clampedPercent
        case .sell:
            if availableSellQuantity > 0 {
                if clampedPercent >= 1, canLiquidateFractionalPositionOnSellMax {
                    scale = quantityScale
                    rawQuantity = availableSellQuantity
                } else {
                    scale = maxShareInputScale
                    rawQuantity = clampedPercent >= 1 ? availableSellQuantity : (availableSellQuantity * clampedPercent)
                }
            } else if isShortSellModeActive,
                      let base = sellQuickFillQuantityBase,
                      base > 0 {
                scale = 0
                rawQuantity = base * clampedPercent
            } else {
                return false
            }
        }

        var floored = Self.rounded(rawQuantity, scale: scale, mode: .down)
        if draft.side == .buy,
           let buyBP = effectiveBuyingPower,
           let price = buyQuickFillSharePrice,
           price > 0,
           floored * price > buyBP {
            let step = Self.decimalStep(scale: scale)
            floored = max(floored - step, 0)
        } else if draft.side == .sell, availableSellQuantity > 0, floored > availableSellQuantity {
            floored = Self.rounded(availableSellQuantity, scale: scale, mode: .down)
        }

        guard floored > 0 else {
            return false
        }

        sizingConversion = nil
        sizingMode = .shares
        var nextDraft = draft
        nextDraft.notionalText = ""
        nextDraft.quantityText = Self.apiNumber(floored, scale: scale, mode: .down)
        if draft != nextDraft {
            draft = nextDraft
        }
        return true
    }

    @discardableResult
    func fillNotional(percent: Decimal) -> Bool {
        guard canUseNotionalSizing else {
            return fillQuantity(percent: percent)
        }

        let clampedPercent = min(max(percent, 0), 1)
        if draft.side == .sell, clampedPercent >= 1 {
            return fillQuantity(percent: 1)
        }

        let buyConversionPrice = buyNotionalConversionPrice(executionPrice: estimatedExecutionPrice)
        let base: Decimal?
        switch draft.side {
        case .buy:
            base = effectiveBuyingPower.map { effectiveBuyMaxNotional(buyingPower: $0, price: buyConversionPrice) }
        case .sell:
            base = sellQuickFillNotionalBase
        }

        guard let base, base > 0 else { return false }
        let moneyScale = max(0, precision.moneyDecimals)
        var floored = AppPrecision.truncate(base * clampedPercent, scale: moneyScale)
        if draft.side == .buy, let buyBP = effectiveBuyingPower {
            let maxNotional = effectiveBuyMaxNotional(buyingPower: buyBP, price: buyConversionPrice)
            if floored > maxNotional {
                floored = AppPrecision.truncate(maxNotional, scale: moneyScale)
            }
        } else if draft.side == .sell,
                  availableSellQuantity > 0,
                  let price = estimatedExecutionPrice,
                  price > 0 {
            let maxNotional = AppPrecision.truncate(availableSellQuantity * price, scale: moneyScale)
            if floored > maxNotional {
                floored = maxNotional
            }
        }

        guard floored >= Self.minimumNotionalOrderAmount else {
            return false
        }

        sizingConversion = nil
        sizingMode = .notional
        var nextDraft = draft
        nextDraft.quantityText = ""
        nextDraft.notionalText = AppPrecision.plainDecimalString(floored, scale: moneyScale)
        if draft != nextDraft {
            draft = nextDraft
        }
        return true
    }

    func submit(
        _ orderDraft: OrderDraft,
        submissionOrder: OrderDraft? = nil,
        clientOrderID: String?,
        confirmedEnvironment: TradeEnvironment,
        app: AppModel
    ) async -> TradeSubmitResult {
        updateLocale(app.appLanguage.locale)

        guard !isSubmitting else {
            return .failure(L10n.Trade.simpleSubmitting(locale: locale))
        }
        if requiresCashBuyingPower, context == nil { return .failure(L10n.Trade.contextNotLoaded(locale: locale)) }

        var sanitizedOrder = orderDraft
        if !supportsExtendedHoursTrading, sanitizedOrder.extendedHours {
            sanitizedOrder.extendedHours = false
        }
        if draft != sanitizedOrder {
            draft = sanitizedOrder
        }

        let currentValidation = validation
        guard currentValidation.canSubmit else {
            let errorMessage = currentValidation.errors.first ?? L10n.Trade.simpleOrderUnavailable(locale: locale)
            AppFeedback.play(.warning)
            message = errorMessage
            return .failure(errorMessage)
        }

        var wireDraft: OrderDraft
        if !supportsExtendedHoursTrading, submissionOrder?.extendedHours == true {
            wireDraft = resolvedSubmissionDraft(for: sanitizedOrder)
        } else {
            wireDraft = submissionOrder ?? resolvedSubmissionDraft(for: sanitizedOrder)
        }
        if !supportsExtendedHoursTrading, wireDraft.extendedHours {
            wireDraft.extendedHours = false
        }

        isSubmitting = true
        defer { isSubmitting = false }

        let result = await app.submit(wireDraft, clientOrderID: clientOrderID, confirmedEnvironment: confirmedEnvironment)
        switch result {
        case .success(let order):
            submittedOrder = order
            message = L10n.Trade.orderSubmitted(locale: locale)
            invalidateOrderLimits(refresh: true)
            loadContext(app: app, force: true)
            return .success(order)
        case .failure, .rejected, .uncertain:
            return result
        }
    }

    static func protectiveMarketLimitPrice(
        referencePrice: Decimal?,
        side: OrderSide,
        precision: BrokerPrecision = AppPrecision.current
    ) -> Decimal? {
        guard let referencePrice, referencePrice > 0 else {
            return nil
        }

        let minimumPrice = AppPrecision.step(forScale: max(precision.equityPriceDecimals, precision.subDollarPriceDecimals))
        switch side {
        case .buy:
            let raw = referencePrice * marketBuySharesCollar
            let scale = precision.priceDecimals(for: raw, category: .stock)
            return max(minimumPrice, rounded(raw, scale: scale, mode: .up))
        case .sell:
            let raw = referencePrice * marketSellCollar
            let scale = precision.priceDecimals(for: raw, category: .stock)
            return max(minimumPrice, AppPrecision.truncate(raw, scale: scale))
        }
    }

    private static func positivePriceDecimal(_ value: Double?) -> Decimal? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return Decimal(string: String(value), locale: NumberParser.apiLocale)
    }

    private func isReasonableQuote(_ quotePrice: Decimal, relativeTo reference: Decimal?) -> Bool {
        guard quotePrice > 0 else { return false }
        guard let reference, reference > 0 else { return true }
        let quoteTime = AlpacaDateParser.date(realtimeQuote?.timestamp ?? context?.snapshot?.latestQuote?.timestamp)
        let tradeTime = AlpacaDateParser.date(realtimeTrade?.timestamp ?? context?.snapshot?.latestTrade?.timestamp)
        let quotePredatesTrade = quoteTime.flatMap { quote in tradeTime.map { quote < $0 } } ?? false
        if !quotePredatesTrade, let bid = bidPrice, let ask = askPrice,
           bid <= ask, ask - bid <= bid * Decimal(5) / 100 {
            return true
        }
        let lowerBound = reference * Decimal(85) / Decimal(100)
        let upperBound = reference * Decimal(115) / Decimal(100)
        return quotePrice >= lowerBound && quotePrice <= upperBound
    }

    private static func rounded(
        _ value: Decimal,
        scale: Int,
        mode: NSDecimalNumber.RoundingMode
    ) -> Decimal {
        var mutable = value
        var result = Decimal()
        NSDecimalRound(&result, &mutable, scale, mode)
        return result
    }

    private static func decimalStep(scale: Int) -> Decimal {
        guard scale > 0 else { return 1 }
        return Decimal(sign: .plus, exponent: -scale, significand: 1)
    }

    private static func apiNumber(
        _ value: Decimal,
        scale: Int,
        mode: NSDecimalNumber.RoundingMode = .down
    ) -> String {
        if mode == .down {
            return AppPrecision.plainDecimalString(value, scale: scale)
        }
        let result = rounded(value, scale: scale, mode: mode)
        return NumberText.trimTrailingZeros(NSDecimalNumber(decimal: result).stringValue)
    }

    private static func apiPriceNumber(
        _ value: Decimal,
        precision: BrokerPrecision = AppPrecision.current
    ) -> String {
        let scale = precision.priceDecimals(for: value, category: .stock)
        return AppPrecision.plainDecimalString(value, scale: scale)
    }

    private static func positiveSizeDecimal(from text: String) -> Decimal? {
        NumberParser.decimal(from: OrderDraft.normalizedSizeText(text)).flatMap { $0 > 0 ? $0 : nil }
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func unique(_ values: [TradeValidationIssue]) -> [TradeValidationIssue] {
        var seen = Set<String>()
        return values.filter { seen.insert("\($0.kind)-\($0.message)").inserted }
    }
}

private final class TradeContextLoadObserverBox: @unchecked Sendable {
    private let observer: AnyObserver<TradeContextLoadEvent>

    init(_ observer: AnyObserver<TradeContextLoadEvent>) {
        self.observer = observer
    }

    @MainActor
    func onNext(_ event: TradeContextLoadEvent) {
        observer.onNext(event)
    }
}

private func tradeContextLoadEvents(
    for request: TradeContextRequest,
    app: AppModel
) -> Observable<TradeContextLoadEvent> {
    Observable.create { observer in
        let observerBox = TradeContextLoadObserverBox(observer)
        let task = Task { @MainActor [app, request, observerBox] in
            do {
                async let snapshotRequest: AlpacaResolvedStockSnapshot? = try? app.fetchTradeSnapshot(
                    symbol: request.symbol,
                    feed: request.feed
                )
                let context = try await app.fetchTradeCoreContext(symbol: request.symbol, feed: request.feed)
                try Task.checkCancellation()
                observerBox.onNext(.success(symbol: request.symbol, context: context))

                if let snapshot = await snapshotRequest {
                    try Task.checkCancellation()
                    observerBox.onNext(.snapshot(symbol: request.symbol, snapshot: snapshot))
                }
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled else {
                    return
                }

                observerBox.onNext(.failure(symbol: request.symbol, error: error))
            }
        }

        return Disposables.create {
            task.cancel()
        }
    }
}

private func tradeQuoteStreamUpdates(
    from source: Observable<AssetRealtimeEvent>,
    scheduler: SerialDispatchQueueScheduler
) -> Observable<TradeQuoteStreamUpdate> {
    let shared = source
        .observe(on: scheduler)
        .share(replay: 0, scope: .whileConnected)

    let connectionUpdates = shared
        .compactMap { event -> AssetRealtimeConnectionStatus? in
            if case .connection(let status) = event {
                return status
            }
            return nil
        }
        .distinctUntilChanged()
        .map(TradeQuoteStreamUpdate.connection)

    let quoteUpdates = shared
        .compactMap { event -> TradeQuoteStreamUpdate? in
            if case .quote(let quote) = event {
                return .quote(quote)
            }
            return nil
        }
        .throttle(.milliseconds(120), latest: true, scheduler: scheduler)

    let tradeUpdates = shared
        .compactMap { event -> TradeQuoteStreamUpdate? in
            if case .trade(let trade) = event {
                return .trade(trade)
            }
            return nil
        }
        .throttle(.milliseconds(120), latest: true, scheduler: scheduler)

    return Observable.merge(connectionUpdates, quoteUpdates, tradeUpdates)
}

extension Decimal {
    var isFractional: Bool {
        var magnitude = self < 0 ? -self : self
        var truncated = Decimal()
        NSDecimalRound(&truncated, &magnitude, 0, .down)
        return truncated != magnitude
    }
}

private extension OrderDraftError {
    var tradeValidationIssueKind: TradeValidationIssueKind {
        switch self {
        case .missingSize:
            .missingInput
        case .missingTakeProfitOrStopLoss:
            .missingTakeProfitOrStopLoss
        case .invalidTakeProfitPrice,
             .invalidTakeProfitPriceIncrement,
             .takeProfitMustBeAboveLimitPrice,
             .takeProfitMustBeBelowLimitPrice,
             .invalidStopLossPrice,
             .invalidStopLossPriceIncrement,
             .stopLossMustBeBelowLimitPrice,
             .stopLossMustBeAboveLimitPrice:
            .invalidTakeProfitStopLoss
        default:
            .generic
        }
    }
}

private extension String {
    var displayAssetName: String {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = " Common Stock"

        guard value.range(of: suffix, options: [.caseInsensitive, .anchored, .backwards]) != nil else {
            return value
        }

        return String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct TradeOrderLimitsRequest: Hashable, Sendable {
    let symbol: String
    let side: OrderSide
    let price: Decimal
}
