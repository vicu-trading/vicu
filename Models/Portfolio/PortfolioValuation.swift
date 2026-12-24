import Foundation

struct LivePriceQuote: Equatable, Sendable {
    let price: Decimal
    let receivedAt: Date
}

struct PortfolioReport: Sendable {
    var account: AlpacaAccount?
    var accountFetchedAt: Date?
    var accountPositions: [Holding] = []
    var positions: [Holding] = []
}

extension PortfolioState {
    func valuedPositions(asOf cutoff: Date?) -> [Holding] {
        guard let cutoff else { return positions }
        return report.positions.map { base in
            guard let quote = livePrices[base.symbol], quote.receivedAt <= cutoff else { return base }
            return base.valued(at: quote.price) ?? base
        }
    }

    mutating func applyPrices(_ prices: [String: Decimal] = [:], at timestamp: Date = Date()) {
        for (symbol, price) in prices {
            livePrices[symbol] = LivePriceQuote(price: price, receivedAt: timestamp)
        }

        var didChange = false
        if !report.positions.isEmpty {
            let valued: [Holding] = livePrices.isEmpty
                ? report.positions
                : report.positions.map { base in
                    livePrices[base.symbol].flatMap { base.valued(at: $0.price) } ?? base
                }
            if valued != positions {
                replacePositionsPreservingOrders(valued)
                didChange = true
            }
        }
        if var account = report.account {
            account.apply(MarketValueChange(from: report.accountPositions, to: positions, currency: account.currency ?? "USD"))
            if account != self.account {
                self.account = account
                didChange = true
            }
        }
        if didChange {
            recordValuationChange()
        }
    }

    mutating func pruneLivePrices(olderThan cutoff: Date) {
        livePrices = livePrices.filter { $0.value.receivedAt >= cutoff }
    }

    mutating func forgetPrices() {
        livePrices = [:]
    }
}

private struct MarketValueChange {
    private(set) var long: Decimal = 0
    private(set) var short: Decimal = 0

    var net: Decimal { long - short }

    init(from old: [Holding], to new: [Holding], currency: String) {
        let oldBySymbol = Dictionary(old.map { ($0.symbol, $0) }, uniquingKeysWith: { first, _ in first })
        for holding in new where holding.currencyCode.caseInsensitiveCompare(currency) == .orderedSame {
            guard let previous = oldBySymbol[holding.symbol],
                  previous.quantity == holding.quantity,
                  previous.side == holding.side,
                  let oldValue = NumberParser.decimal(from: previous.marketValue),
                  let newValue = NumberParser.decimal(from: holding.marketValue) else { continue }
            long += max(newValue, 0) - max(oldValue, 0)
            short += max(-newValue, 0) - max(-oldValue, 0)
        }
    }
}

private extension AlpacaAccount {
    mutating func apply(_ change: MarketValueChange) {
        portfolioValue = portfolioValue.adding(change.net)
        equity = equity.adding(change.net)
        longMarketValue = longMarketValue.adding(change.long)
        let shortSign: Decimal = (NumberParser.decimal(from: shortMarketValue) ?? 0) < 0 ? -1 : 1
        shortMarketValue = shortMarketValue.adding(change.short * shortSign)
        positionMarketValue = positionMarketValue.adding(change.net)
    }
}

private extension Holding {
    func valued(at price: Decimal) -> Holding? {
        guard price > 0, let quantity = signedQuantity, quantity != 0,
              NumberParser.decimal(from: currentPrice) != price else { return nil }
        let units = quantity * (assetCategory == .option ? 100 : 1)
        let value = units * price
        var valued = self
        valued.currentPrice = price.plainString
        valued.marketValue = value.plainString
        valued.changeToday = NumberParser.decimal(from: lastDayPrice).flatMap { (price - $0).ratio(to: $0) } ?? changeToday
        guard let change = NumberParser.decimal(from: marketValue).map({ value - $0 }) else { return valued }
        if let profit = NumberParser.decimal(from: unrealizedPL) {
            valued.unrealizedPL = (profit + change).plainString
            valued.unrealizedPLPC = NumberParser.decimal(from: costBasis).flatMap { (profit + change).ratio(to: abs($0)) } ?? unrealizedPLPC
        }
        if let profit = NumberParser.decimal(from: unrealizedIntradayPL) {
            valued.unrealizedIntradayPL = (profit + change).plainString
            valued.unrealizedIntradayPLPC = (profit + change).ratio(to: abs(value - profit - change)) ?? unrealizedIntradayPLPC
        }
        return valued
    }

    private var signedQuantity: Decimal? {
        guard let quantity = NumberParser.decimal(from: quantity) else { return nil }
        return side?.lowercased() == "short" ? -abs(quantity) : quantity
    }
}

private extension String? {
    func adding(_ change: Decimal) -> String? {
        guard change != 0, let value = NumberParser.decimal(from: self) else { return self }
        return (value + change).plainString
    }
}

private extension Decimal {
    var plainString: String {
        NSDecimalNumber(decimal: self).stringValue
    }

    func ratio(to base: Decimal) -> String? {
        guard base != 0 else { return nil }
        var result = Decimal()
        var quotient = self / base
        NSDecimalRound(&result, &quotient, 6, .plain)
        return result.plainString
    }
}
