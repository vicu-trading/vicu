import SwiftUI

struct SignalPriceLadder: Equatable {
    enum LevelKind: Hashable {
        case support
        case risk
        case entry
        case resistance

        var sortOrder: Int {
            switch self {
            case .support: 0
            case .risk: 1
            case .entry: 2
            case .resistance: 3
            }
        }
    }

    struct Level: Equatable, Identifiable {
        let kind: LevelKind
        let price: Decimal
        let position: Double

        var id: LevelKind { kind }
    }

    let levels: [Level]
    let entryPosition: Double
    let latestPosition: Double
    let latestPrice: Decimal

    init?(interval: SignalInterval, riskLine: Decimal?, keyLevels: [SignalKeyLevel]) {
        let entry = interval.entryPrice
        let latest = interval.exitPrice
        guard entry > 0, latest > 0 else { return nil }

        var prices: [(kind: LevelKind, price: Decimal)] = [(.entry, entry)]
        let validRiskLine = riskLine.flatMap { $0 > 0 ? $0 : nil }
        if let validRiskLine {
            prices.append((.risk, validRiskLine))
        }
        let innerLow = min(prices.map(\.price).min() ?? entry, latest)
        let innerHigh = max(prices.map(\.price).max() ?? entry, latest)
        if validRiskLine == nil,
           let support = keyLevels
            .filter({ $0.kind == .support && $0.price > 0 && $0.price < innerLow })
            .max(by: { $0.price < $1.price }) {
            prices.append((.support, support.price))
        }
        if let resistance = keyLevels
            .filter({ $0.kind == .resistance && $0.price > innerHigh })
            .min(by: { $0.price < $1.price }) {
            prices.append((.resistance, resistance.price))
        }
        prices.sort {
            if $0.price != $1.price { return $0.price < $1.price }
            return $0.kind.sortOrder < $1.kind.sortOrder
        }

        let low = min(prices.first?.price ?? entry, latest)
        let high = max(prices.last?.price ?? entry, latest)
        let padding = (high - low) * 12 / 100
        let start = low == latest || low == entry ? low - padding : low
        let end = high == latest || high == entry ? high + padding : high
        let position = { (price: Decimal) -> Double in
            guard end > start else { return 0.5 }
            return NSDecimalNumber(decimal: (price - start) / (end - start)).doubleValue
        }

        levels = prices.map { Level(kind: $0.kind, price: $0.price, position: position($0.price)) }
        entryPosition = position(entry)
        latestPosition = position(latest)
        latestPrice = latest
    }
}

struct ActiveSignalCard: View {
    @Environment(\.marketColors) private var market
    let signal: SymbolSignal
    let interval: SignalInterval
    let locale: Locale
    let showChart: () -> Void

    private var riskLine: Decimal? {
        interval.direction == .long ? signal.riskLine.flatMap { $0 > 0 ? $0 : nil } : nil
    }

    private var ladder: SignalPriceLadder? {
        SignalPriceLadder(
            interval: interval,
            riskLine: riskLine,
            keyLevels: signal.analysisState == .ready ? signal.analysis?.keyLevels ?? [] : []
        )
    }

    var body: some View {
        SignalCard(title: nil) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(L10n.Signals.text("active", locale: locale))
                    .font(AppTypography.sectionHeader)
                Spacer(minLength: 0)
                Text(L10n.Signals.format(
                    signal.isWeekly ? "active.weeks" : "active.days",
                    locale: locale,
                    interval.bars
                ))
                .font(AppTypography.detail)
                .monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)

            headline

            if let ladder {
                SignalPriceLadderView(
                    ladder: ladder,
                    direction: interval.direction,
                    tint: interval.returnFraction.map { SignalStyle.returnTint(market, $0) } ?? .primary,
                    locale: locale
                )
            }

            let metrics = metrics
            if !metrics.isEmpty {
                AppSheetDivider()
                SignalMetricGrid(metrics: metrics)
            }

            AppSheetDivider()
            Button(action: showChart) {
                HStack {
                    Text(L10n.Signals.text("view_chart", locale: locale))
                        .font(AppTypography.rowMeta)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -12)
        }
    }

    private var headline: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                returnText
                Spacer(minLength: 0)
                startText(singleLine: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                returnText
                startText(singleLine: false)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var returnText: some View {
        Text(interval.returnFraction.map(SignalStyle.signedReturn) ?? AppFormatter.placeholder)
            .font(.system(.largeTitle, design: .rounded).weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(interval.returnFraction.map { SignalStyle.returnTint(market, $0) } ?? .primary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func startText(singleLine: Bool) -> some View {
        Text(L10n.Signals.format(
            "active.since.\(interval.direction.rawValue)",
            locale: locale,
            SignalStyle.date(interval.entryDate, locale: locale)
        ))
        .font(AppTypography.rowMeta)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(singleLine ? 1 : nil)
        .fixedSize(horizontal: false, vertical: !singleLine)
    }

    private var metrics: [SignalMetric] {
        var result: [SignalMetric] = []
        if interval.direction == .long, let entryLimit = signal.nextSessionEntryLimit {
            result.append(SignalMetric(
                title: L10n.Signals.text("entry_limit", locale: locale),
                value: SignalStyle.price(entryLimit)
            ))
        }
        let latest = interval.exitPrice
        if latest > 0 {
            if let riskLine {
                result.append(SignalMetric(
                    title: L10n.Signals.text("distance.risk", locale: locale),
                    value: SignalStyle.distance((latest - riskLine) / latest)
                ))
            } else if let support = ladder?.levels.first(where: { $0.kind == .support }) {
                result.append(SignalMetric(
                    title: L10n.Signals.text("distance.support", locale: locale),
                    value: SignalStyle.distance((latest - support.price) / latest)
                ))
            }
        }
        if interval.direction == .long, let limit = signal.positionLimit {
            result.append(SignalMetric(
                title: L10n.Signals.text("position_limit", locale: locale),
                value: limit.formatted(.percent.precision(.fractionLength(0...1)))
            ))
        }
        if signal.lockRemainingBars > 0 {
            result.append(SignalMetric(
                title: L10n.Signals.text("lock_remaining", locale: locale),
                value: L10n.Signals.format(
                    signal.isWeekly ? "history.weeks" : "history.days",
                    locale: locale,
                    signal.lockRemainingBars
                )
            ))
        }
        return result
    }
}

struct SignalMetric: Identifiable {
    let title: String
    let value: String
    var tint: Color = .primary

    var id: String { title }
}

struct SignalMetricGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let metrics: [SignalMetric]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(metrics) { metric in
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric.title)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                    Text(metric.value)
                        .font(AppTypography.rowValue)
                        .monospacedDigit()
                        .foregroundStyle(metric.tint)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 12, alignment: .bottomLeading),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 3
        )
    }
}

private struct SignalPriceLadderView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let ladder: SignalPriceLadder
    let direction: SignalDirection
    let tint: Color
    let locale: Locale

    private static let trackHeight: CGFloat = 16

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                accessiblePriceRow(latestTitle, ladder.latestPrice)
                ForEach(ladder.levels) { level in
                    accessiblePriceRow(title(level.kind), level.price)
                }
            }
        } else {
            VStack(spacing: 6) {
                SignalPriceLabelLayout {
                    priceLabel(latestTitle, ladder.latestPrice, position: ladder.latestPosition)
                }
                track
                    .frame(height: Self.trackHeight)
                SignalPriceLabelLayout {
                    ForEach(ladder.levels) { level in
                        priceLabel(title(level.kind), level.price, position: level.position)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var latestTitle: String {
        L10n.Signals.text("interval.last_price", locale: locale)
    }

    private func title(_ kind: SignalPriceLadder.LevelKind) -> String {
        switch kind {
        case .support: L10n.Signals.text("level.support", locale: locale)
        case .risk: L10n.Signals.text("risk_line", locale: locale)
        case .entry: L10n.Signals.text("entry_price.\(direction.rawValue)", locale: locale)
        case .resistance: L10n.Signals.text("level.resistance", locale: locale)
        }
    }

    private func accessiblePriceRow(_ title: String, _ price: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
            Text(SignalStyle.price(price))
                .font(AppTypography.detail.weight(.medium))
                .monospacedDigit()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func priceLabel(_ title: String, _ price: Decimal, position: Double) -> some View {
        VStack(alignment: position < 0.05 ? .leading : position > 0.95 ? .trailing : .center, spacing: 0) {
            Text(title)
                .font(AppTypography.caption)
                .foregroundStyle(.secondary)
            Text(SignalStyle.price(price))
                .font(AppTypography.detail.weight(.medium))
                .monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
        .layoutValue(key: SignalPricePositionKey.self, value: position)
    }

    private var track: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let middle = proxy.size.height / 2
            let from = min(ladder.entryPosition, ladder.latestPosition) * width
            let to = max(ladder.entryPosition, ladder.latestPosition) * width

            Capsule()
                .fill(Color(.tertiarySystemFill))
                .frame(width: width, height: 6)
                .overlay {
                    Rectangle()
                        .fill(tint)
                        .frame(width: to - from, height: 6)
                        .position(x: (from + to) / 2, y: 3)
                }
                .clipShape(Capsule())
                .position(x: width / 2, y: middle)
            ForEach(ladder.levels.filter { $0.kind != .entry }) { level in
                let tickWidth: CGFloat = level.kind == .risk ? 4 : 2
                Capsule()
                    .fill(level.kind == .risk ? AppTheme.ColorToken.warning : Color(.tertiaryLabel))
                    .frame(width: tickWidth, height: proxy.size.height)
                    .position(
                        x: min(max(level.position * width, tickWidth / 2), max(width - tickWidth / 2, tickWidth / 2)),
                        y: middle
                    )
            }
            Circle()
                .fill(AppTheme.ColorToken.groupedSurface)
                .strokeBorder(tint, lineWidth: 3)
                .frame(width: 12, height: 12)
                .position(x: min(max(ladder.entryPosition * width, 6), max(width - 6, 6)), y: middle)
            Circle()
                .fill(tint)
                .strokeBorder(AppTheme.ColorToken.groupedSurface, lineWidth: 3)
                .frame(width: 16, height: 16)
                .position(x: min(max(ladder.latestPosition * width, 8), max(width - 8, 8)), y: middle)
        }
        .accessibilityHidden(true)
    }
}

private struct SignalPricePositionKey: LayoutValueKey {
    static let defaultValue: Double = 0
}

private struct SignalPriceLabelLayout: Layout {
    private static let spacing: CGFloat = 8
    private static let rowSpacing: CGFloat = 6

    private struct Row {
        var indices: [Int]
        var height: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let maxWidth = proposal.width ?? .infinity
        let sizes = measuredSizes(for: subviews, maxWidth: maxWidth)
        let singleRowWidth = totalSingleRowWidth(sizes)
        if singleRowWidth <= maxWidth {
            return CGSize(
                width: proposal.width ?? singleRowWidth,
                height: sizes.map(\.height).max() ?? 0
            )
        }
        let rows = wrappedRows(sizes: sizes, maxWidth: maxWidth)
        let height = rows.map(\.height).reduce(0, +) + Self.rowSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: maxWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let sizes = measuredSizes(for: subviews, maxWidth: bounds.width)
        let singleRowWidth = totalSingleRowWidth(sizes)
        if singleRowWidth <= bounds.width {
            let widths = sizes.map(\.width)
            var origins = zip(subviews, widths).map { subview, width in
                min(max(subview[SignalPricePositionKey.self] * bounds.width - width / 2, 0), max(bounds.width - width, 0))
            }
            for index in origins.indices.dropFirst() {
                origins[index] = max(origins[index], origins[index - 1] + widths[index - 1] + Self.spacing)
            }
            var limit = bounds.width
            for index in origins.indices.reversed() {
                origins[index] = min(origins[index], limit - widths[index])
                limit = origins[index] - Self.spacing
            }
            for (index, subview) in subviews.enumerated() {
                subview.place(
                    at: CGPoint(x: bounds.minX + max(origins[index], 0), y: bounds.minY),
                    proposal: ProposedViewSize(width: sizes[index].width, height: sizes[index].height)
                )
            }
            return
        }

        var y = bounds.minY
        for row in wrappedRows(sizes: sizes, maxWidth: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = sizes[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(width: size.width, height: size.height)
                )
                x += size.width + Self.spacing
            }
            y += row.height + Self.rowSpacing
        }
    }

    private func measuredSizes(for subviews: Subviews, maxWidth: CGFloat) -> [CGSize] {
        subviews.map { subview in
            let natural = subview.sizeThatFits(.unspecified)
            guard maxWidth.isFinite, natural.width > maxWidth else { return natural }
            return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }
    }

    private func totalSingleRowWidth(_ sizes: [CGSize]) -> CGFloat {
        sizes.map(\.width).reduce(0, +) + Self.spacing * CGFloat(max(sizes.count - 1, 0))
    }

    private func wrappedRows(sizes: [CGSize], maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var currentIndices: [Int] = []
        var currentWidth: CGFloat = 0
        var currentHeight: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            let needed = currentIndices.isEmpty ? size.width : currentWidth + Self.spacing + size.width
            if !currentIndices.isEmpty && needed > maxWidth {
                rows.append(Row(indices: currentIndices, height: currentHeight))
                currentIndices = [index]
                currentWidth = size.width
                currentHeight = size.height
            } else {
                currentIndices.append(index)
                currentWidth = needed
                currentHeight = max(currentHeight, size.height)
            }
        }
        if !currentIndices.isEmpty {
            rows.append(Row(indices: currentIndices, height: currentHeight))
        }
        return rows
    }
}
