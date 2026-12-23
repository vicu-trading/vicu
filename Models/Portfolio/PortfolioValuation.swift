import Foundation

struct PortfolioReport: Sendable {
    var account: AlpacaAccount?
    var positions: [Holding] = []
}

extension PortfolioState {
    mutating func applyPrices(_ prices: [String: Decimal] = [:]) {
        livePrices.merge(prices) { _, new in new }
        guard !livePrices.isEmpty else { return }

        let valued = positions.map { holding in
            livePrices[holding.symbol].flatMap(holding.valued) ?? holding
        }
        if valued != positions {
            positions = valued
        }
        guard var account = report.account else { return }
        account.apply(MarketValueChange(from: report.positions, to: positions, currency: account.currency ?? "USD"))
        if account != self.account {
            self.account = account
        }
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
        for (old, new) in zip(old, new) where new.currencyCode.caseInsensitiveCompare(currency) == .orderedSame {
            guard let old = NumberParser.decimal(from: old.marketValue),
                  let new = NumberParser.decimal(from: new.marketValue) else { continue }
            long += max(new, 0) - max(old, 0)
            short += max(-new, 0) - max(-old, 0)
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
