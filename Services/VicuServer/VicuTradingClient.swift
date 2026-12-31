import Foundation

enum BrokerError: LocalizedError, Equatable, Sendable {
    case oauthReconnectRequired(environment: TradeEnvironment, identityID: String?, reason: VicuTradingErrorReason)
    case brokerRejected(message: String)
    case outcomeUnknown
    case unsupportedCapability(String)

    var errorDescription: String? {
        switch self {
        case .oauthReconnectRequired(let environment, _, _):
            L10n.VicuOAuth.reconnectRequiredError(
                environment: environment.titleText(locale: AppLocale.current),
                locale: AppLocale.current
            )
        case .brokerRejected(let message):
            message
        case .outcomeUnknown:
            L10n.VicuOAuth.outcomeUnknownError(locale: AppLocale.current)
        case .unsupportedCapability(let message):
            message
        }
    }
}

extension BrokerProvider {
    var protoName: String {
        switch self {
        case .alpaca:
            "BROKER_PROVIDER_ALPACA"
        case .longbridge:
            "BROKER_PROVIDER_LONGBRIDGE"
        case .webull:
            "BROKER_PROVIDER_WEBULL"
        }
    }
}

struct VicuAccountTargetDTO: Encodable, Sendable, Equatable {
    let provider: String
    let env: String
    let identityId: String?

    init(provider: BrokerProvider = .alpaca, environment: TradeEnvironment, identityID: String?) {
        self.provider = provider.protoName
        self.env = switch environment {
        case .paper:
            "ACCOUNT_ENV_PAPER"
        case .live:
            "ACCOUNT_ENV_LIVE"
        }
        let trimmedIdentity = identityID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.identityId = (trimmedIdentity?.isEmpty == false) ? trimmedIdentity : nil
    }
}

protocol VicuTradingServicing: Sendable {
    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount
    func getPortfolioHistory(
        target: VicuAccountTargetDTO,
        range: PortfolioHistoryRange,
        accountCreatedAt: String?
    ) async throws -> [PortfolioHistoryPoint]
    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?) async throws -> AlpacaOrder
    func listOrders(
        target: VicuAccountTargetDTO,
        status: String,
        limit: Int,
        symbols: [String]?,
        after: Date?,
        nested: Bool
    ) async throws -> [AlpacaOrder]
    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder
    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder
    func replaceOrder(
        target: VicuAccountTargetDTO,
        orderID: String,
        request: AlpacaReplaceOrderRequest
    ) async throws -> AlpacaOrder
    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws
    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset
    func getMarketSchedule(
        target: VicuAccountTargetDTO,
        startDate: String?,
        endDate: String?
    ) async throws -> BrokerMarketSchedule
}

struct VicuTradingClient: VicuTradingServicing {
    let connect: VicuConnectTransport
    let sessionCoordinator: VicuSessionCoordinator

    init(
        connect: VicuConnectTransport,
        sessionCoordinator: VicuSessionCoordinator
    ) {
        self.connect = connect
        self.sessionCoordinator = sessionCoordinator
    }

    func getAccount(target: VicuAccountTargetDTO) async throws -> AlpacaAccount {
        let response: GetAccountResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.getAccount,
            body: TargetOnlyRequestDTO(target: target),
            target: target,
            retryPolicy: .onStaleConnection
        )
        guard let account = response.account else {
            throw APIClientError.invalidResponse
        }
        return account.toAlpacaAccount()
    }

    func getPortfolioHistory(
        target: VicuAccountTargetDTO,
        range: PortfolioHistoryRange,
        accountCreatedAt: String?
    ) async throws -> [PortfolioHistoryPoint] {
        let request = Self.makePortfolioHistoryRequest(target: target, range: range, now: connect.signer.clock.serverNow())
        let response: GetPortfolioHistoryResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.getPortfolioHistory,
            body: request,
            target: target,
            retryPolicy: .onStaleConnection
        )
        return response.toPortfolioHistoryPoints()
    }

    func closePosition(target: VicuAccountTargetDTO, symbolOrAssetID: String, clientOrderID: String, limits: PositionCloseLimits?) async throws -> AlpacaOrder {
        let request = ClosePositionRequestDTO(
            target: target,
            symbolOrAssetId: symbolOrAssetID,
            cancelOrders: false,
            clientOrderId: clientOrderID,
            expectedSide: limits?.expectedSide,
            maxQty: limits?.maxQty,
            positionKey: limits?.positionKey
        )
        let response: OrderEnvelopeResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.closePosition,
            body: request,
            target: target
        )
        guard let order = response.order else {
            throw APIClientError.invalidResponse
        }
        return order.toAlpacaOrder()
    }

    func listOrders(
        target: VicuAccountTargetDTO,
        status: String,
        limit: Int,
        symbols: [String]?,
        after: Date?,
        nested: Bool
    ) async throws -> [AlpacaOrder] {
        let protoStatus: String = switch status.lowercased() {
        case "open":
            "ORDER_STATUS_FILTER_OPEN"
        case "closed":
            "ORDER_STATUS_FILTER_CLOSED"
        default:
            "ORDER_STATUS_FILTER_ALL"
        }

        let normalizedSymbols = (symbols ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }

        let request = ListOrdersRequestDTO(
            target: target,
            status: protoStatus,
            limit: min(max(limit, 1), 500),
            symbols: normalizedSymbols.isEmpty ? nil : normalizedSymbols,
            after: after.map(VicuProtoJSON.formatTimestamp),
            nested: nested ? true : nil
        )

        let response: ListOrdersResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.listOrders,
            body: request,
            target: target,
            retryPolicy: .onStaleConnection
        )
        return response.orders.map { $0.toAlpacaOrder() }
    }

    func getOrder(target: VicuAccountTargetDTO, orderID: String, nested: Bool) async throws -> AlpacaOrder {
        let request = GetOrderRequestDTO(target: target, orderId: orderID, nested: nested)
        let response: OrderEnvelopeResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.getOrder,
            body: request,
            target: target,
            retryPolicy: .onStaleConnection
        )
        guard let order = response.order else {
            throw APIClientError.invalidResponse
        }
        return order.toAlpacaOrder()
    }

    func placeOrder(target: VicuAccountTargetDTO, draft: OrderDraft, clientOrderID: String?) async throws -> AlpacaOrder {
        let alpacaPayload = try draft.requestPayload(clientOrderID: clientOrderID)
        if alpacaPayload.order_class != nil || alpacaPayload.take_profit != nil || alpacaPayload.stop_loss != nil {
            throw BrokerError.unsupportedCapability(
                L10n.VicuOAuth.bracketUnsupportedInManaged(locale: AppLocale.current)
            )
        }

        let request = try PlaceOrderRequestDTO(target: target, payload: alpacaPayload, positionKey: draft.positionKey)
        let response: OrderEnvelopeResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.placeOrder,
            body: request,
            target: target
        )
        guard let order = response.order else {
            throw APIClientError.invalidResponse
        }
        return order.toAlpacaOrder()
    }

    func replaceOrder(
        target: VicuAccountTargetDTO,
        orderID: String,
        request: AlpacaReplaceOrderRequest
    ) async throws -> AlpacaOrder {
        let dto = try ReplaceOrderRequestDTO(target: target, orderID: orderID, payload: request)
        let response: OrderEnvelopeResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.replaceOrder,
            body: dto,
            target: target
        )
        guard let order = response.order else {
            throw APIClientError.invalidResponse
        }
        return order.toAlpacaOrder()
    }

    func cancelOrder(target: VicuAccountTargetDTO, orderID: String) async throws {
        let _: EmptyAPIResponse = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.cancelOrder,
            body: CancelOrderRequestDTO(target: target, orderId: orderID),
            target: target
        )
    }

    func getAsset(target: VicuAccountTargetDTO, symbolOrAssetID: String) async throws -> AlpacaAsset {
        let normalized = symbolOrAssetID.trimmingCharacters(in: .whitespacesAndNewlines)
        let response: GetAssetResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.getAsset,
            body: GetAssetRequestDTO(target: target, symbolOrAssetId: normalized),
            target: target,
            retryPolicy: .onStaleConnection
        )
        guard let asset = response.asset else {
            throw APIClientError.invalidResponse
        }
        return asset.toAlpacaAsset()
    }

    func getMarketSchedule(
        target: VicuAccountTargetDTO,
        startDate: String?,
        endDate: String?
    ) async throws -> BrokerMarketSchedule {
        let response: GetMarketScheduleResponseDTO = try await sendTradingRPC(
            path: APIPaths.VicuServer.Trading.getMarketSchedule,
            body: GetMarketScheduleRequestDTO(
                target: target,
                startDate: VicuProtoJSON.nonEmptyString(startDate),
                endDate: VicuProtoJSON.nonEmptyString(endDate)
            ),
            target: target,
            retryPolicy: .onStaleConnection
        )
        guard let clock = response.clock else {
            throw APIClientError.invalidResponse
        }
        return BrokerMarketSchedule(
            clock: clock.toAlpacaMarketClock(),
            calendar: response.calendar.map { $0.toAlpacaCalendarDay() },
            overnightCalendar: response.overnightCalendar.map { $0.toAlpacaCalendarDay() }
        )
    }

    private func sendTradingRPC<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Request,
        target: VicuAccountTargetDTO,
        retryPolicy: VicuConnectTransport.RetryPolicy = .never
    ) async throws -> Response {
        try await connect.postBrokerRPC(
            path: path,
            body: body,
            environment: target.env == "ACCOUNT_ENV_PAPER" ? .paper : .live,
            identityID: target.identityId,
            sessionCoordinator: sessionCoordinator,
            retryPolicy: retryPolicy
        )
    }

    static func makePortfolioHistoryRequest(
        target: VicuAccountTargetDTO,
        range: PortfolioHistoryRange,
        now: Date = Date()
    ) -> GetPortfolioHistoryRequestDTO {
        switch range {
        case .oneDay:
            return GetPortfolioHistoryRequestDTO(
                target: target,
                period: "1D",
                timeframe: "5Min",
                start: nil,
                end: nil,
                intradayReporting: "continuous",
                pnlReset: nil
            )
        case .oneWeek:
            let intraday = BrokerProvider.allCases.first { $0.protoName == target.provider }.map {
                BrokerCatalog.app.isEnabled(.intradayPortfolioHistory, for: $0)
            } ?? false
            return GetPortfolioHistoryRequestDTO(
                target: target,
                period: "1W",
                timeframe: intraday ? "1H" : "1D",
                start: nil,
                end: nil,
                intradayReporting: intraday ? "continuous" : nil,
                pnlReset: "no_reset"
            )
        case .oneMonth, .threeMonths, .oneYear, .yearToDate:
            let window = range.calendarWindow(now: now)
            return GetPortfolioHistoryRequestDTO(
                target: target,
                period: nil,
                timeframe: "1D",
                start: VicuProtoJSON.formatTimestamp(window.lowerBound),
                end: VicuProtoJSON.formatTimestamp(window.upperBound),
                intradayReporting: nil,
                pnlReset: "no_reset"
            )
        }
    }
}

struct TargetOnlyRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
}

struct GetPortfolioHistoryRequestDTO: Encodable, Sendable, Equatable {
    let target: VicuAccountTargetDTO
    let period: String?
    let timeframe: String?
    let start: String?
    let end: String?
    let intradayReporting: String?
    let pnlReset: String?
}

private struct ClosePositionRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
    let symbolOrAssetId: String
    let cancelOrders: Bool
    let clientOrderId: String
    let expectedSide: String?
    let maxQty: String?
    let positionKey: String?
}

private struct ListOrdersRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
    let status: String
    let limit: Int
    let symbols: [String]?
    let after: String?
    let nested: Bool?
}

private struct GetOrderRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
    let orderId: String
    let nested: Bool
}

private struct CancelOrderRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
    let orderId: String
}

private struct GetAssetRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
    let symbolOrAssetId: String
}

private struct GetMarketScheduleRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
    let startDate: String?
    let endDate: String?
}

struct PlaceOrderRequestDTO: Encodable, Sendable, Equatable {
    let target: VicuAccountTargetDTO
    let symbol: String
    let side: String
    let orderType: String
    let timeInForce: String
    let qty: String?
    let notional: String?
    let limitPrice: String?
    let stopPrice: String?
    let trailPrice: String?
    let trailPercent: String?
    let extendedHours: Bool?
    let clientOrderId: String?
    let positionIntent: String?
    let positionKey: String?

    init(target: VicuAccountTargetDTO, payload: AlpacaOrderRequest, positionKey: String? = nil) throws {
        let orderClass = payload.order_class?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if (orderClass != nil && orderClass != "" && orderClass != "simple")
            || payload.take_profit != nil
            || payload.stop_loss != nil {
            throw BrokerError.unsupportedCapability(
                L10n.VicuOAuth.featureUnsupportedInManaged(locale: AppLocale.current)
            )
        }

        let validQty = try VicuProtoJSON.requestDecimalString(payload.qty)
        let validNotional = try VicuProtoJSON.requestDecimalString(payload.notional)
        guard (validQty != nil) != (validNotional != nil) else {
            throw OrderDraftError.conflictingSize
        }

        guard let side = Self.protoSide(payload.side),
              let orderType = Self.protoOrderType(payload.type),
              let timeInForce = Self.protoTimeInForce(payload.time_in_force)
        else {
            throw APIClientError.underlying(L10n.API.unexpected(locale: AppLocale.current))
        }

        self.target = target
        self.symbol = payload.symbol
        self.positionKey = VicuProtoJSON.nonEmptyString(positionKey)
        self.side = side
        self.orderType = orderType
        self.timeInForce = timeInForce
        self.qty = validQty
        self.notional = validNotional
        self.limitPrice = try VicuProtoJSON.requestDecimalString(payload.limit_price)
        self.stopPrice = try VicuProtoJSON.requestDecimalString(payload.stop_price)
        self.trailPrice = try VicuProtoJSON.requestDecimalString(payload.trail_price)
        self.trailPercent = try VicuProtoJSON.requestDecimalString(payload.trail_percent)
        self.extendedHours = payload.extended_hours == true ? true : nil
        self.clientOrderId = VicuProtoJSON.nonEmptyString(payload.client_order_id)
        if let rawIntent = VicuProtoJSON.nonEmptyString(payload.position_intent) {
            guard let intent = Self.protoPositionIntent(rawIntent) else {
                throw APIClientError.underlying(L10n.API.unexpected(locale: AppLocale.current))
            }
            self.positionIntent = intent
        } else {
            self.positionIntent = nil
        }
    }

    static func protoSide(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "buy":
            "ORDER_SIDE_BUY"
        case "sell":
            "ORDER_SIDE_SELL"
        default:
            nil
        }
    }

    static func protoOrderType(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "market":
            "ORDER_TYPE_MARKET"
        case "limit":
            "ORDER_TYPE_LIMIT"
        case "stop":
            "ORDER_TYPE_STOP"
        case "stop_limit":
            "ORDER_TYPE_STOP_LIMIT"
        case "trailing_stop":
            "ORDER_TYPE_TRAILING_STOP"
        default:
            nil
        }
    }

    static func protoTimeInForce(_ raw: String?) -> String? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty
        else {
            return nil
        }
        return switch normalized {
        case "day": "TIME_IN_FORCE_DAY"
        case "gtc": "TIME_IN_FORCE_GTC"
        case "opg": "TIME_IN_FORCE_OPG"
        case "cls": "TIME_IN_FORCE_CLS"
        case "ioc": "TIME_IN_FORCE_IOC"
        case "fok": "TIME_IN_FORCE_FOK"
        default: nil
        }
    }

    static func protoPositionIntent(_ raw: String?) -> String? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty
        else {
            return nil
        }
        return switch normalized {
        case "buy_to_open": "POSITION_INTENT_BUY_TO_OPEN"
        case "buy_to_close": "POSITION_INTENT_BUY_TO_CLOSE"
        case "sell_to_open": "POSITION_INTENT_SELL_TO_OPEN"
        case "sell_to_close": "POSITION_INTENT_SELL_TO_CLOSE"
        default: nil
        }
    }
}

private struct ReplaceOrderRequestDTO: Encodable, Sendable {
    let target: VicuAccountTargetDTO
    let orderId: String
    let qty: String?
    let timeInForce: String?
    let limitPrice: String?
    let stopPrice: String?
    let trail: String?
    let clientOrderId: String?

    init(target: VicuAccountTargetDTO, orderID: String, payload: AlpacaReplaceOrderRequest) throws {
        if VicuProtoJSON.nonEmptyString(payload.notional) != nil {
            throw APIClientError.underlying(L10n.API.unexpected(locale: AppLocale.current))
        }
        self.target = target
        self.orderId = orderID
        self.qty = try VicuProtoJSON.requestDecimalString(payload.qty)
        if VicuProtoJSON.nonEmptyString(payload.time_in_force) != nil {
            guard let timeInForce = PlaceOrderRequestDTO.protoTimeInForce(payload.time_in_force) else {
                throw APIClientError.underlying(L10n.API.unexpected(locale: AppLocale.current))
            }
            self.timeInForce = timeInForce
        } else {
            self.timeInForce = nil
        }
        self.limitPrice = try VicuProtoJSON.requestDecimalString(payload.limit_price)
        self.stopPrice = try VicuProtoJSON.requestDecimalString(payload.stop_price)
        self.trail = try VicuProtoJSON.requestDecimalString(payload.trail)
        self.clientOrderId = VicuProtoJSON.nonEmptyString(payload.client_order_id)
    }
}

struct GetAccountResponseDTO: Decodable, Sendable {
    let account: VicuTradingAccountDTO?
}

struct VicuTradingAccountDTO: Decodable, Sendable {
    let id: String
    let accountNumber: String?
    let status: String?
    let cryptoStatus: String?
    let currency: String?
    let cash: String?
    let buyingPower: String?
    let equity: String?
    let lastEquity: String?
    let portfolioValue: String?
    let longMarketValue: String?
    let shortMarketValue: String?
    let daytradeCount: Int?
    let patternDayTrader: Bool
    let tradingBlocked: Bool
    let transfersBlocked: Bool
    let accountBlocked: Bool
    let createdAt: String?
    let shortingEnabled: Bool
    let multiplier: String?
    let nonMarginableBuyingPower: String?
    let tradeSuspendedByUser: Bool
    let optionsBuyingPower: String?
    let optionsApprovedLevel: Int?
    let optionsTradingLevel: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case accountNumber
        case status
        case cryptoStatus
        case currency
        case cash
        case buyingPower
        case equity
        case lastEquity
        case portfolioValue
        case longMarketValue
        case shortMarketValue
        case daytradeCount
        case patternDayTrader
        case tradingBlocked
        case transfersBlocked
        case accountBlocked
        case createdAt
        case shortingEnabled
        case multiplier
        case nonMarginableBuyingPower
        case tradeSuspendedByUser
        case optionsBuyingPower
        case optionsApprovedLevel
        case optionsTradingLevel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        accountNumber = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .accountNumber))
        status = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .status))
        cryptoStatus = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .cryptoStatus))
        currency = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .currency))
        cash = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .cash))
        buyingPower = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .buyingPower))
        equity = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .equity))
        lastEquity = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .lastEquity))
        portfolioValue = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .portfolioValue))
        longMarketValue = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .longMarketValue))
        shortMarketValue = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .shortMarketValue))
        daytradeCount = try c.decodeIfPresent(Int.self, forKey: .daytradeCount) ?? 0
        patternDayTrader = try c.decodeIfPresent(Bool.self, forKey: .patternDayTrader) ?? false
        tradingBlocked = try c.decodeIfPresent(Bool.self, forKey: .tradingBlocked) ?? false
        transfersBlocked = try c.decodeIfPresent(Bool.self, forKey: .transfersBlocked) ?? false
        accountBlocked = try c.decodeIfPresent(Bool.self, forKey: .accountBlocked) ?? false
        createdAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .createdAt))
        shortingEnabled = try c.decodeIfPresent(Bool.self, forKey: .shortingEnabled) ?? false
        multiplier = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .multiplier))
        nonMarginableBuyingPower = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .nonMarginableBuyingPower))
        tradeSuspendedByUser = try c.decodeIfPresent(Bool.self, forKey: .tradeSuspendedByUser) ?? false
        optionsBuyingPower = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .optionsBuyingPower))
        optionsApprovedLevel = try c.decodeIfPresent(Int.self, forKey: .optionsApprovedLevel)
        optionsTradingLevel = try c.decodeIfPresent(Int.self, forKey: .optionsTradingLevel)
    }

    func toAlpacaAccount() -> AlpacaAccount {
        AlpacaAccount(
            id: id,
            accountNumber: accountNumber,
            createdAt: createdAt,
            status: status,
            currency: currency ?? "USD",
            buyingPower: buyingPower,
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: buyingPower,
            nonMarginableBuyingPower: nonMarginableBuyingPower,
            optionsBuyingPower: optionsBuyingPower,
            bodDtbp: nil,
            cash: cash,
            accruedFees: nil,
            portfolioValue: portfolioValue,
            patternDayTrader: patternDayTrader,
            tradingBlocked: tradingBlocked,
            transfersBlocked: transfersBlocked,
            accountBlocked: accountBlocked,
            tradeSuspendedByUser: tradeSuspendedByUser,
            multiplier: multiplier,
            shortingEnabled: shortingEnabled,
            equity: equity,
            lastEquity: lastEquity,
            longMarketValue: longMarketValue,
            shortMarketValue: shortMarketValue,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: daytradeCount,
            balanceAsOf: nil,
            cryptoStatus: cryptoStatus,
            optionsApprovedLevel: optionsApprovedLevel,
            optionsTradingLevel: optionsTradingLevel,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
    }
}

struct GetPortfolioHistoryResponseDTO: Decodable, Sendable {
    struct PointDTO: Decodable, Sendable {
        let timestamp: Int64?
        let equity: Double?
        let profitLoss: Double?
        let profitLossPct: Double?

        enum CodingKeys: String, CodingKey {
            case timestamp
            case equity
            case profitLoss
            case profitLossPct
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            timestamp = c.decodeProtoInt64IfPresent(forKey: .timestamp)
            equity = c.decodeProtoDoubleIfPresent(forKey: .equity)
            profitLoss = c.decodeProtoDoubleIfPresent(forKey: .profitLoss)
            profitLossPct = c.decodeProtoDoubleIfPresent(forKey: .profitLossPct)
        }
    }

    let points: [PointDTO]

    enum CodingKeys: String, CodingKey {
        case points
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decodeIfPresent([PointDTO].self, forKey: .points) ?? []
    }

    func toPortfolioHistoryPoints() -> [PortfolioHistoryPoint] {
        var byTimestamp: [Int64: PortfolioHistoryPoint] = [:]
        byTimestamp.reserveCapacity(points.count)
        for p in points {
            guard let ts = p.timestamp, ts > 0 else { continue }
            let equityValue = p.equity ?? 0
            guard equityValue.isFinite else { continue }
            byTimestamp[ts] = PortfolioHistoryPoint(
                date: Date(timeIntervalSince1970: TimeInterval(ts)),
                equity: equityValue,
                profitLoss: p.profitLoss ?? 0,
                profitLossPercent: p.profitLossPct ?? 0
            )
        }
        return byTimestamp.values.sorted { $0.date < $1.date }
    }
}

struct ListOrdersResponseDTO: Decodable, Sendable {
    let orders: [VicuOrderDTO]

    enum CodingKeys: String, CodingKey {
        case orders
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        orders = try c.decodeIfPresent([VicuOrderDTO].self, forKey: .orders) ?? []
    }
}

struct OrderEnvelopeResponseDTO: Decodable, Sendable {
    let order: VicuOrderDTO?
}

struct VicuOrderDTO: Decodable, Sendable {
    let id: String
    let clientOrderId: String?
    let symbol: String
    let assetId: String?
    let assetClass: String?
    let side: String?
    let orderType: String?
    let timeInForce: String?
    let status: String?
    let qty: String?
    let notional: String?
    let filledQty: String?
    let filledAvgPrice: String?
    let limitPrice: String?
    let stopPrice: String?
    let extendedHours: Bool
    let createdAt: String?
    let submittedAt: String?
    let updatedAt: String?
    let filledAt: String?
    let canceledAt: String?
    let expiredAt: String?
    let trailPrice: String?
    let trailPercent: String?
    let positionIntent: String?
    let replacedBy: String?
    let replaces: String?
    let orderClass: String?
    let legs: [VicuOrderDTO]?
    let failedAt: String?
    let replacedAt: String?
    let highWaterMark: String?
    let readOnly: Bool
    let nonstandard: Bool
    let contractMultiplier: String?

    enum CodingKeys: String, CodingKey {
        case id
        case clientOrderId
        case symbol
        case assetId
        case assetClass
        case side
        case orderType
        case timeInForce
        case status
        case qty
        case notional
        case filledQty
        case filledAvgPrice
        case limitPrice
        case stopPrice
        case extendedHours
        case createdAt
        case submittedAt
        case updatedAt
        case filledAt
        case canceledAt
        case expiredAt
        case trailPrice
        case trailPercent
        case positionIntent
        case replacedBy
        case replaces
        case orderClass
        case legs
        case failedAt
        case replacedAt
        case highWaterMark
        case readOnly
        case nonstandard
        case contractMultiplier
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        clientOrderId = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .clientOrderId))
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        assetId = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .assetId))
        assetClass = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .assetClass))
        side = Self.domainSide(try c.decodeIfPresent(String.self, forKey: .side))
        orderType = Self.domainOrderType(try c.decodeIfPresent(String.self, forKey: .orderType))
        timeInForce = Self.domainTimeInForce(try c.decodeIfPresent(String.self, forKey: .timeInForce))
        status = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .status))
        qty = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .qty))
        notional = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .notional))
        filledQty = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .filledQty))
        filledAvgPrice = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .filledAvgPrice))
        limitPrice = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .limitPrice))
        stopPrice = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .stopPrice))
        extendedHours = try c.decodeIfPresent(Bool.self, forKey: .extendedHours) ?? false
        createdAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .createdAt))
        submittedAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .submittedAt))
        updatedAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .updatedAt))
        filledAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .filledAt))
        canceledAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .canceledAt))
        expiredAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .expiredAt))
        trailPrice = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .trailPrice))
        trailPercent = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .trailPercent))
        positionIntent = Self.domainPositionIntent(try c.decodeIfPresent(String.self, forKey: .positionIntent))
        replacedBy = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .replacedBy))
        replaces = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .replaces))
        orderClass = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .orderClass))
        legs = try c.decodeIfPresent([VicuOrderDTO].self, forKey: .legs)
        failedAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .failedAt))
        replacedAt = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .replacedAt))
        highWaterMark = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .highWaterMark))
        readOnly = try c.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
        nonstandard = try c.decodeIfPresent(Bool.self, forKey: .nonstandard) ?? false
        contractMultiplier = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .contractMultiplier))
    }

    func toAlpacaOrder(inheritsReadOnly: Bool = false) -> AlpacaOrder {
        let isReadOnly = readOnly || nonstandard || inheritsReadOnly
        return AlpacaOrder(
            id: id,
            clientOrderID: clientOrderId,
            createdAt: createdAt,
            updatedAt: updatedAt,
            submittedAt: submittedAt,
            filledAt: filledAt,
            expiredAt: expiredAt,
            canceledAt: canceledAt,
            failedAt: failedAt,
            replacedAt: replacedAt,
            replacedBy: replacedBy,
            replaces: replaces,
            assetID: assetId,
            symbol: symbol,
            assetClass: assetClass,
            quantity: qty,
            filledQuantity: filledQty,
            filledAveragePrice: filledAvgPrice,
            notional: notional,
            orderClass: orderClass,
            orderType: orderType,
            side: side,
            type: orderType,
            positionIntent: positionIntent,
            timeInForce: timeInForce,
            limitPrice: limitPrice,
            stopPrice: stopPrice,
            status: status,
            extendedHours: extendedHours,
            legs: legs.flatMap { $0.isEmpty ? nil : $0.map { $0.toAlpacaOrder(inheritsReadOnly: isReadOnly) } },
            trailPercent: trailPercent,
            trailPrice: trailPrice,
            highWaterMark: highWaterMark,
            subtag: nil,
            source: nil,
            expiresAt: expiredAt,
            readOnly: isReadOnly,
            nonstandard: nonstandard,
            contractMultiplier: contractMultiplier
        )
    }

    private static func domainSide(_ raw: String?) -> String? {
        switch raw {
        case "ORDER_SIDE_BUY", "buy":
            "buy"
        case "ORDER_SIDE_SELL", "sell":
            "sell"
        default:
            nil
        }
    }

    private static func domainOrderType(_ raw: String?) -> String? {
        switch raw {
        case "ORDER_TYPE_MARKET", "market":
            "market"
        case "ORDER_TYPE_LIMIT", "limit":
            "limit"
        case "ORDER_TYPE_STOP", "stop":
            "stop"
        case "ORDER_TYPE_STOP_LIMIT", "stop_limit":
            "stop_limit"
        case "ORDER_TYPE_TRAILING_STOP", "trailing_stop":
            "trailing_stop"
        default:
            nil
        }
    }

    private static func domainTimeInForce(_ raw: String?) -> String? {
        switch raw {
        case "TIME_IN_FORCE_DAY", "day":
            "day"
        case "TIME_IN_FORCE_GTC", "gtc":
            "gtc"
        case "TIME_IN_FORCE_OPG", "opg":
            "opg"
        case "TIME_IN_FORCE_CLS", "cls":
            "cls"
        case "TIME_IN_FORCE_IOC", "ioc":
            "ioc"
        case "TIME_IN_FORCE_FOK", "fok":
            "fok"
        default:
            nil
        }
    }

    private static func domainPositionIntent(_ raw: String?) -> String? {
        switch raw {
        case "POSITION_INTENT_BUY_TO_OPEN", "buy_to_open":
            "buy_to_open"
        case "POSITION_INTENT_BUY_TO_CLOSE", "buy_to_close":
            "buy_to_close"
        case "POSITION_INTENT_SELL_TO_OPEN", "sell_to_open":
            "sell_to_open"
        case "POSITION_INTENT_SELL_TO_CLOSE", "sell_to_close":
            "sell_to_close"
        default:
            nil
        }
    }
}

struct GetAssetResponseDTO: Decodable, Sendable {
    let asset: VicuAssetDTO?
}

struct VicuAssetDTO: Decodable, Sendable {
    let id: String
    let assetClass: String?
    let exchange: String?
    let symbol: String
    let name: String?
    let status: String?
    let tradable: Bool
    let closeOnly: Bool
    let marginable: Bool
    let maintenanceMarginRequirement: Double?
    let marginRequirementLong: String?
    let marginRequirementShort: String?
    let shortable: Bool
    let easyToBorrow: Bool
    let borrowStatus: String?
    let fractionable: Bool
    let attributes: [String]?

    enum CodingKeys: String, CodingKey {
        case id
        case assetClass
        case exchange
        case symbol
        case name
        case status
        case tradable
        case closeOnly
        case marginable
        case maintenanceMarginRequirement
        case marginRequirementLong
        case marginRequirementShort
        case shortable
        case easyToBorrow
        case borrowStatus
        case fractionable
        case attributes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        assetClass = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .assetClass))
        exchange = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .exchange))
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? ""
        name = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .name))
        status = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .status))
        tradable = try c.decodeIfPresent(Bool.self, forKey: .tradable) ?? false
        closeOnly = try c.decodeIfPresent(Bool.self, forKey: .closeOnly) ?? false
        marginable = try c.decodeIfPresent(Bool.self, forKey: .marginable) ?? false
        maintenanceMarginRequirement = c.decodeProtoDoubleIfPresent(forKey: .maintenanceMarginRequirement)
        marginRequirementLong = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .marginRequirementLong))
        marginRequirementShort = VicuProtoJSON.canonicalDecimalString(try c.decodeIfPresent(String.self, forKey: .marginRequirementShort))
        shortable = try c.decodeIfPresent(Bool.self, forKey: .shortable) ?? false
        easyToBorrow = try c.decodeIfPresent(Bool.self, forKey: .easyToBorrow) ?? false
        borrowStatus = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .borrowStatus))
        fractionable = try c.decodeIfPresent(Bool.self, forKey: .fractionable) ?? false
        let rawAttributes = try c.decodeIfPresent([String].self, forKey: .attributes) ?? []
        let cleanedAttributes = rawAttributes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        attributes = cleanedAttributes.isEmpty ? nil : cleanedAttributes
    }

    func toAlpacaAsset() -> AlpacaAsset {
        AlpacaAsset(
            id: id,
            assetClass: assetClass,
            exchange: exchange,
            symbol: symbol,
            name: name,
            status: status,
            tradable: tradable,
            marginable: marginable,
            maintenanceMarginRequirement: maintenanceMarginRequirement,
            marginRequirementLong: marginRequirementLong,
            marginRequirementShort: marginRequirementShort,
            shortable: shortable,
            easyToBorrow: easyToBorrow,
            borrowStatus: borrowStatus,
            fractionable: fractionable,
            attributes: attributes,
            closeOnly: closeOnly
        )
    }
}

struct GetMarketScheduleResponseDTO: Decodable, Sendable {
    let clock: VicuMarketClockDTO?
    let calendar: [VicuMarketCalendarDayDTO]
    let overnightCalendar: [VicuMarketCalendarDayDTO]

    enum CodingKeys: String, CodingKey {
        case clock
        case calendar
        case overnightCalendar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clock = try c.decodeIfPresent(VicuMarketClockDTO.self, forKey: .clock)
        calendar = try c.decodeIfPresent([VicuMarketCalendarDayDTO].self, forKey: .calendar) ?? []
        overnightCalendar = try c.decodeIfPresent([VicuMarketCalendarDayDTO].self, forKey: .overnightCalendar) ?? []
    }
}

struct VicuMarketClockDTO: Decodable, Sendable {
    let timestamp: String?
    let isMarketDay: Bool
    let isOpen: Bool
    let nextOpen: String?
    let nextClose: String?
    let phase: String?
    let phaseUntil: String?

    enum CodingKeys: String, CodingKey {
        case timestamp
        case isMarketDay
        case isOpen
        case nextOpen
        case nextClose
        case phase
        case phaseUntil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .timestamp))
        isMarketDay = try c.decodeIfPresent(Bool.self, forKey: .isMarketDay) ?? false
        isOpen = try c.decodeIfPresent(Bool.self, forKey: .isOpen) ?? false
        nextOpen = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .nextOpen))
        nextClose = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .nextClose))
        phase = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .phase))
        phaseUntil = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .phaseUntil))
    }

    func toAlpacaMarketClock() -> AlpacaMarketClock {
        AlpacaMarketClock(
            timestamp: timestamp,
            isMarketDay: isMarketDay,
            isOpen: isOpen,
            nextOpen: nextOpen,
            nextClose: nextClose,
            phase: phase,
            phaseUntil: phaseUntil
        )
    }
}

struct VicuMarketCalendarDayDTO: Decodable, Sendable {
    let date: String
    let coreStart: String
    let coreEnd: String
    let preStart: String?
    let preEnd: String?
    let postStart: String?
    let postEnd: String?
    let settlementDate: String?

    enum CodingKeys: String, CodingKey {
        case date
        case coreStart
        case coreEnd
        case preStart
        case preEnd
        case postStart
        case postEnd
        case settlementDate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        coreStart = try c.decodeIfPresent(String.self, forKey: .coreStart) ?? ""
        coreEnd = try c.decodeIfPresent(String.self, forKey: .coreEnd) ?? ""
        preStart = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .preStart))
        preEnd = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .preEnd))
        postStart = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .postStart))
        postEnd = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .postEnd))
        settlementDate = VicuProtoJSON.nonEmptyString(try c.decodeIfPresent(String.self, forKey: .settlementDate))
    }

    func toAlpacaCalendarDay() -> AlpacaCalendarDay {
        AlpacaCalendarDay(
            date: date,
            coreStart: coreStart,
            coreEnd: coreEnd,
            preStart: preStart,
            preEnd: preEnd,
            postStart: postStart,
            postEnd: postEnd,
            settlementDate: settlementDate
        )
    }
}
