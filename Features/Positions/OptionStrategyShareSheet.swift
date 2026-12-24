import SwiftUI

struct OptionStrategySharePayload: Identifiable {
    let id = UUID()
    let group: OptionStrategyGroup
    let underlyingPrice: Double?
    let capturedAt: Date

    init(group: OptionStrategyGroup, underlyingPrice: Double?, capturedAt: Date = .now) {
        self.group = group
        self.underlyingPrice = underlyingPrice
        self.capturedAt = capturedAt
    }
}

struct OptionStrategyShareSheet: View {
    @Environment(\.locale) private var locale
    let payload: OptionStrategySharePayload

    var body: some View {
        SharePosterSheet(
            title: L10n.AssetPositionShare.title,
            previewAccessibility: L10n.AssetPositionShare.previewAccessibility,
            sharePreviewTitle: L10n.AssetPositionShare.sharePreviewTitle(
                symbol: OptionStrategyDisplay.title(payload.group, locale: locale),
                locale: locale
            ),
            contentID: payload.id,
            card: { OptionStrategyShareCard(payload: payload) }
        )
    }
}

private enum OptionShareLayout {
    static let panelInset: CGFloat = 20

    static func plotWidth(for format: SharePosterFormat) -> CGFloat {
        format.detailWidth - panelInset * 2
    }
}

struct OptionStrategyShareCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.shareCardStyle) private var style
    @Environment(\.sharePosterFormat) private var format
    let payload: OptionStrategySharePayload

    private var group: OptionStrategyGroup { payload.group }
    private var baseSymbol: String { OCCOptionSymbol.baseUnderlying(from: group.underlying) }

    private var tint: Color {
        guard let pl = group.unrealizedProfitLoss else {
            return style.secondaryText
        }
        return OptionStrategyDisplay.tint(for: pl)
    }

    private var timestampText: String {
        ShareCardFooter.timestamp(payload.capturedAt, locale: locale)
    }

    var body: some View {
        let spec = OptionStrategyDisplay.payoffSpec(group, underlyingPrice: payload.underlyingPrice)

        if spec == nil, group.hasSingleExpiration || format == .portrait {
            ShareCardStatement(
                accentTint: tint,
                timestampText: timestampText,
                title: title(showsContract: true, emphasis: .large),
                hero: hero(emphasis: .large)
            ) {
                if group.hasSingleExpiration {
                    ShareCardMetricStrip(metrics: summaryMetrics, emphasis: .large)
                } else {
                    timelinePanel
                }
            }
        } else {
            ShareCardScaffold(accentTint: tint, timestampText: timestampText) {
                VStack(alignment: .leading, spacing: 0) {
                    title(showsContract: group.stock == nil || spec == nil, emphasis: .standard)
                    ShareCardSummaryGap(spacing: 16)
                    hero(emphasis: .standard)
                }
            } detail: {
                if let spec {
                    OptionSharePayoffPanel(
                        group: group,
                        spec: spec,
                        baseSymbol: baseSymbol,
                        locale: locale,
                        style: style
                    )
                    .shareCardSurface()
                } else {
                    timelinePanel
                }
            }
        }
    }

    private func title(showsContract: Bool, emphasis: ShareCardEmphasis) -> ShareCardTitle {
        ShareCardTitle(
            title: baseSymbol,
            badges: [L10n.OptionStrategy.kind(group.kind, locale: locale)],
            subtitle: subtitle(showsContract: showsContract),
            emphasis: emphasis
        )
    }

    private func hero(emphasis: ShareCardEmphasis) -> ShareCardHero {
        ShareCardHero(
            caption: L10n.string("position_detail.unrealized_pl", locale: locale),
            value: OptionStrategyDisplay.signedMoney(group.unrealizedProfitLoss),
            valueTint: tint,
            pills: pills,
            emphasis: emphasis
        )
    }

    private var pills: [ShareCardPill] {
        guard let ratio = group.unrealizedProfitLossRatio else {
            return []
        }
        let text = AppFormatter.signedPercent(ratio)
        return [.change(text, isPositive: AppPrecision.truncatePercentRatio(ratio) >= 0)]
    }

    private var summaryMetrics: [ShareCardMetric] {
        [
            ShareCardMetric(
                title: OptionStrategyDisplay.netPremiumTitle(group, locale: locale),
                value: OptionStrategyDisplay.netPremiumText(group)
            ),
            ShareCardMetric(
                title: L10n.string("position_detail.market_value", locale: locale),
                value: AppFormatter.money(group.marketValue)
            ),
            ShareCardMetric(
                title: L10n.OptionStrategy.unitsTitle(locale: locale),
                value: "\(group.units)"
            )
        ]
    }

    private func subtitle(showsContract: Bool) -> String {
        var parts: [String] = []
        let contracts = Set(group.legs.map { "\($0.input.right.rawValue)|\($0.input.strike)" })
        if showsContract, contracts.count == 1, let leg = group.legs.first {
            parts.append(OptionStrategyDisplay.contractText(leg, showsExpiration: false))
        }
        parts.append(OptionStrategyDisplay.summaryText(group, locale: locale, compact: true, now: payload.capturedAt))
        if group.kind.isSingleLeg, let leg = group.legs.first {
            let magnitude = abs(leg.quantity)
            let count = NSDecimalNumber(decimal: magnitude).stringValue
            let unit = magnitude == 1
                ? L10n.PositionDetail.quantityUnitContract(locale: locale)
                : L10n.PositionDetail.quantityUnitContracts(locale: locale)
            parts.append("\(count) \(unit)")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var timelinePanel: some View {
        OptionShareTimelinePanel(
            group: group,
            baseSymbol: baseSymbol,
            underlyingPrice: payload.underlyingPrice,
            capturedAt: payload.capturedAt,
            locale: locale,
            style: style
        )
        .shareCardSurface()
    }
}

private struct OptionSharePayoffPanel: View {
    let group: OptionStrategyGroup
    let spec: OptionPayoffSpec
    let baseSymbol: String
    let locale: Locale
    let style: ShareCardStyle

    var body: some View {
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)

        VStack(spacing: 0) {
            GeometryReader { proxy in
                OptionSharePayoffChart(
                    spec: spec,
                    metrics: metrics,
                    marks: strikeMarks,
                    spotLabel: spec.underlyingPrice.map { "\(baseSymbol) \(Self.priceText($0))" },
                    style: style,
                    width: proxy.size.width,
                    plotHeight: max(proxy.size.height - OptionSharePayoffChart.labelArea, 0)
                )
            }
            .padding(.horizontal, OptionShareLayout.panelInset)
            .padding(.top, 18)
            .padding(.bottom, 14)

            ShareCardDivider()

            ShareCardMetricRow(metrics: columns(metrics: metrics))
        }
    }

    private func columns(metrics: OptionPayoffMetrics) -> [ShareCardMetric] {
        let breakeven = ShareCardMetric(
            title: L10n.Trade.optionPayoffBreakeven(locale: locale),
            value: OptionStrategyDisplay.breakevenText(metrics)
        )

        if group.kind.isSingleLeg, let leg = group.legs.first {
            return [
                ShareCardMetric(
                    title: L10n.string(leg.isLong ? "orders.detail.avg_buy_price" : "orders.detail.avg_sell_price", locale: locale),
                    value: OptionStrategyDisplay.optionPrice(leg.input.averageCost)
                ),
                ShareCardMetric(
                    title: L10n.AssetPositionShare.latestPrice(locale: locale),
                    value: OptionStrategyDisplay.optionPrice(leg.input.price)
                ),
                breakeven
            ]
        }

        return [
            ShareCardMetric(
                title: L10n.Trade.optionPayoffMaxProfit(locale: locale),
                value: OptionStrategyDisplay.boundText(metrics.maxProfitDecimal, locale: locale),
                tint: Self.boundTint(metrics.maxProfitDecimal, unlimitedIsProfit: true)
            ),
            breakeven,
            ShareCardMetric(
                title: L10n.Trade.optionPayoffMaxLoss(locale: locale),
                value: OptionStrategyDisplay.boundText(metrics.maxLossDecimal, locale: locale),
                tint: Self.boundTint(metrics.maxLossDecimal, unlimitedIsProfit: false)
            )
        ]
    }

    private var strikeMarks: [OptionShareStrikeMark] {
        let byStrike = Dictionary(grouping: group.legs, by: \.input.strike)
        return byStrike.keys.sorted().map { strike in
            let legs = byStrike[strike] ?? []
            let detail = legs.map { leg -> String in
                let right = leg.input.right == .call ? "Call" : "Put"
                let ratio = group.units > 0
                    ? NSDecimalNumber(decimal: abs(leg.quantity) / Decimal(group.units)).intValue
                    : 1
                let ratioText = ratio > 1 ? " ×\(ratio)" : ""
                return "\(OptionStrategyDisplay.sideText(leg, locale: locale)) \(right)\(ratioText)"
            }
            .joined(separator: " / ")

            let tint: Color = if legs.allSatisfy(\.isLong) {
                AppTheme.ColorToken.positive
            } else if legs.allSatisfy({ !$0.isLong }) {
                AppTheme.ColorToken.negative
            } else {
                style.secondaryText
            }

            return OptionShareStrikeMark(
                strike: OptionStrategyDisplay.double(strike),
                strikeText: NSDecimalNumber(decimal: strike).stringValue,
                detail: detail,
                tint: tint
            )
        }
    }

    private static func boundTint(_ bound: OptionPayoffBoundDecimal, unlimitedIsProfit: Bool) -> Color? {
        switch bound {
        case .unlimited:
            return unlimitedIsProfit ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        case .finite(let value):
            let truncated = AppPrecision.truncateMoney(value)
            if truncated == 0 {
                return nil
            }
            return truncated > 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
        }
    }

    static func priceText(_ value: Double) -> String {
        guard let decimal = AppPrecision.decimal(from: value) else {
            return AppFormatter.placeholder
        }
        let precision = AppPrecision.current
        let initialScale = precision.priceDecimals(for: decimal, category: .stock)
        let truncated = AppPrecision.truncate(decimal, scale: initialScale)
        let resolvedScale = precision.priceDecimals(for: truncated, category: .stock)
        return truncated.formatted(
            .number
                .precision(.fractionLength(resolvedScale))
                .grouping(.never)
                .locale(Locale(identifier: "en_US_POSIX"))
        )
    }
}

private struct OptionShareStrikeMark {
    let strike: Double
    let strikeText: String
    let detail: String
    let tint: Color
}

private struct OptionSharePayoffChart: View {
    let spec: OptionPayoffSpec
    let metrics: OptionPayoffMetrics
    let marks: [OptionShareStrikeMark]
    let spotLabel: String?
    let style: ShareCardStyle
    let width: CGFloat
    let plotHeight: CGFloat

    private static let labelGap: CGFloat = 8
    private static let labelHeight: CGFloat = 36
    static let labelArea = labelGap + labelHeight

    private var priceSpan: Double { max(metrics.priceMax - metrics.priceMin, 0.01) }
    private var pnlSpan: Double { max(metrics.pnlMax - metrics.pnlMin, 0.01) }
    private var haloColor: Color { style.backgroundColors.first ?? .clear }

    var body: some View {
        let labels = strikeLabelLayout()

        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                draw(in: &context)
            }
            .frame(width: width, height: plotHeight)

            if let spotLabel, let spot = spec.underlyingPrice, spot >= metrics.priceMin, spot <= metrics.priceMax {
                spotLabelView(spotLabel, spot: spot)
            }

            if let labels {
                ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
                    strikeLabel(mark, alignment: labels[index])
                        .anchored(x: x(mark.strike), y: plotHeight + Self.labelGap, alignment: labels[index])
                }
            } else {
                Text(compactLegend)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: width, alignment: .center)
                    .offset(y: plotHeight + Self.labelGap + 6)
            }
        }
        .frame(width: width, height: plotHeight + Self.labelArea, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func x(_ price: Double) -> CGFloat {
        CGFloat((price - metrics.priceMin) / priceSpan) * width
    }

    private func y(_ pnl: Double) -> CGFloat {
        let inset: CGFloat = 4
        return inset + CGFloat((metrics.pnlMax - pnl) / pnlSpan) * (plotHeight - inset * 2)
    }

    private func draw(in context: inout GraphicsContext) {
        let height = plotHeight
        let zeroY = min(max(y(0), 0), height)
        let positive = AppTheme.ColorToken.positive
        let negative = AppTheme.ColorToken.negative

        for mark in marks {
            var grid = Path()
            grid.move(to: CGPoint(x: x(mark.strike), y: 0))
            grid.addLine(to: CGPoint(x: x(mark.strike), y: height))
            context.stroke(grid, with: .color(style.chartGrid), lineWidth: 1)
        }

        let vertices = OptionPayoffEngine.exactVertices(spec: spec, metrics: metrics)
        let points = vertices.map { CGPoint(x: x($0.price), y: y($0.pnl)) }
        guard let first = points.first, let last = points.last else {
            return
        }

        var area = Path()
        area.move(to: CGPoint(x: first.x, y: zeroY))
        for point in points {
            area.addLine(to: point)
        }
        area.addLine(to: CGPoint(x: last.x, y: zeroY))
        area.closeSubpath()

        let profitRect = CGRect(x: 0, y: -8, width: width, height: zeroY + 8)
        let lossRect = CGRect(x: 0, y: zeroY, width: width, height: height - zeroY + 8)

        context.drawLayer { layer in
            layer.clip(to: Path(profitRect))
            layer.fill(area, with: .color(positive.opacity(style.chartFillOpacity)))
        }
        context.drawLayer { layer in
            layer.clip(to: Path(lossRect))
            layer.fill(area, with: .color(negative.opacity(style.chartFillOpacity)))
        }

        enum SegmentTone: Equatable {
            case positive
            case negative
            case neutral

            var color: Color {
                switch self {
                case .positive: AppTheme.ColorToken.positive
                case .negative: AppTheme.ColorToken.negative
                case .neutral: Color.primary
                }
            }
        }

        let strokeStyle = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        var currentTone: SegmentTone?
        var currentPath = Path()

        func flushCurrentPath() {
            guard let tone = currentTone, !currentPath.isEmpty else {
                return
            }
            let color = tone == .neutral ? style.secondaryText.opacity(0.6) : tone.color
            context.stroke(currentPath, with: .color(color), style: strokeStyle)
            currentPath = Path()
        }

        for index in 0..<(points.count - 1) {
            let v0 = vertices[index].pnl
            let v1 = vertices[index + 1].pnl
            let tone: SegmentTone = if abs(v0) < 1e-6 && abs(v1) < 1e-6 {
                .neutral
            } else if (v0 + v1) >= 0 {
                .positive
            } else {
                .negative
            }

            if tone != currentTone {
                flushCurrentPath()
                currentTone = tone
                currentPath.move(to: points[index])
            }
            currentPath.addLine(to: points[index + 1])
        }
        flushCurrentPath()

        var zeroLine = Path()
        zeroLine.move(to: CGPoint(x: 0, y: zeroY))
        zeroLine.addLine(to: CGPoint(x: width, y: zeroY))
        context.stroke(zeroLine, with: .color(style.primaryText.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

        if let spot = spec.underlyingPrice, spot >= metrics.priceMin, spot <= metrics.priceMax {
            let spotPoint = CGPoint(x: x(spot), y: y(OptionPayoffEngine.expirationPnL(spec: spec, at: spot)))
            var spotLine = Path()
            spotLine.move(to: CGPoint(x: spotPoint.x, y: 0))
            spotLine.addLine(to: CGPoint(x: spotPoint.x, y: height))
            context.stroke(spotLine, with: .color(style.primaryText.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

            let dot = CGRect(x: spotPoint.x - 6, y: spotPoint.y - 6, width: 12, height: 12)
            context.fill(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)), with: .color(haloColor))
            context.fill(Path(ellipseIn: dot), with: .color(style.primaryText))
        }
    }

    private func spotLabelView(_ text: String, spot: Double) -> some View {
        let dotY = y(OptionPayoffEngine.expirationPnL(spec: spec, at: spot))
        let labelHeight: CGFloat = 20
        let rawLabelY = dotY < plotHeight / 2 ? dotY + 12 : dotY - 12 - labelHeight
        let labelY = min(max(rawLabelY, 0), max(plotHeight - labelHeight, 0))
        let halfWidth = estimatedShareLabelWidth(text, digitWidth: 7.4, letterWidth: 7.6) / 2 + 7
        let centerX = min(max(x(spot), halfWidth), width - halfWidth)

        return Text(text)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(style.secondaryText)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(height: labelHeight)
            .background(haloColor.opacity(0.92), in: Capsule())
            .anchored(x: centerX, y: labelY, alignment: .center)
    }

    private func strikeLabel(_ mark: OptionShareStrikeMark, alignment: HorizontalAlignment) -> some View {
        let inset: Edge.Set = alignment == .leading ? .leading : (alignment == .trailing ? .trailing : [])

        return VStack(alignment: alignment, spacing: 2) {
            Text(mark.strikeText)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.primaryText)

            Text(mark.detail)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(mark.tint)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(inset, 5)
    }

    private func strikeLabelLayout() -> [HorizontalAlignment]? {
        guard !marks.isEmpty else {
            return []
        }

        let alignments: [HorizontalAlignment] = marks.indices.map { index in
            if marks.count == 1 { return .center }
            if marks.count == 3, index == 1 { return .center }
            if index == 0 { return .trailing }
            if index == marks.count - 1 { return .leading }
            return index.isMultiple(of: 2) ? .trailing : .leading
        }

        var previousMaxX: CGFloat = -.infinity
        for (index, mark) in marks.enumerated() {
            let alignment = alignments[index]
            let padding: CGFloat = alignment == .center ? 0 : 5
            let labelWidth = max(
                estimatedShareLabelWidth(mark.strikeText, digitWidth: 9.4, letterWidth: 9.4),
                estimatedShareLabelWidth(mark.detail, digitWidth: 6.8, letterWidth: 7)
            ) + padding
            let anchor = x(mark.strike)
            let minX: CGFloat = switch alignment {
            case .trailing: anchor - labelWidth
            case .leading: anchor
            default: anchor - labelWidth / 2
            }
            let maxX = minX + labelWidth
            guard minX >= -OptionShareLayout.panelInset + 4,
                  maxX <= width + OptionShareLayout.panelInset - 4,
                  minX >= previousMaxX + 6 else {
                return nil
            }
            previousMaxX = maxX
        }
        return alignments
    }

    private var compactLegend: String {
        marks.map { "\($0.detail) \($0.strikeText)" }.joined(separator: " · ")
    }
}

private func estimatedShareLabelWidth(_ text: String, digitWidth: CGFloat, letterWidth: CGFloat) -> CGFloat {
    text.reduce(CGFloat.zero) { total, character in
        if !character.isASCII {
            return total + letterWidth * 1.55
        }
        return total + (character.isNumber ? digitWidth : letterWidth)
    }
}

private struct OptionShareTimelinePanel: View {
    @Environment(\.sharePosterFormat) private var format
    let group: OptionStrategyGroup
    let baseSymbol: String
    let underlyingPrice: Double?
    let capturedAt: Date
    let locale: Locale
    let style: ShareCardStyle

    private static let trackY: CGFloat = 58
    private static let legsY: CGFloat = trackY + 22
    private static let legHeight: CGFloat = 34
    private static let legSpacing: CGFloat = 6
    private static let legLimit = 2
    private static let trackInset: CGFloat = 10

    private var width: CGFloat { OptionShareLayout.plotWidth(for: format) }

    var body: some View {
        VStack(spacing: 0) {
            timeline
                .padding(.horizontal, OptionShareLayout.panelInset)
                .padding(.vertical, 20)
                .frame(maxHeight: format == .landscape ? .infinity : nil)

            ShareCardDivider()

            switch format {
            case .portrait:
                ShareCardMetricRow(metrics: metrics)
            case .landscape:
                ShareCardMetricList(metrics: metrics)
            }
        }
    }

    private var metrics: [ShareCardMetric] {
        [
            ShareCardMetric(
                title: OptionStrategyDisplay.netPremiumTitle(group, locale: locale),
                value: OptionStrategyDisplay.netPremiumText(group)
            ),
            ShareCardMetric(
                title: L10n.string("position_detail.market_value", locale: locale),
                value: AppFormatter.money(group.marketValue)
            ),
            ShareCardMetric(
                title: baseSymbol,
                value: AppFormatter.price(underlyingPrice, category: .stock)
            )
        ]
    }

    private var timelineHeight: CGFloat {
        let legCount = expirations.map { min(legs(at: $0).count, Self.legLimit) }.max() ?? 0
        return Self.legsY + CGFloat(legCount) * Self.legHeight + CGFloat(max(legCount - 1, 0)) * Self.legSpacing
    }

    private var expirations: [Int] { group.expirations }

    private var nodeXs: [CGFloat] {
        let start = Self.trackInset
        let end = width - Self.trackInset
        let days = expirations.map { CGFloat(OptionStrategyDisplay.daysToExpiration($0, now: capturedAt) ?? 0) }
        let maxDays = days.max() ?? 0
        let evenly: [CGFloat]
        if expirations.count >= 3 {
            let firstFraction: CGFloat = 0.24
            let step = (1 - firstFraction) / CGFloat(expirations.count - 1)
            evenly = expirations.indices.map { start + (end - start) * (firstFraction + step * CGFloat($0)) }
        } else {
            evenly = expirations.indices.map { start + (end - start) * CGFloat($0 + 1) / CGFloat(expirations.count) }
        }
        guard maxDays > 0 else {
            return evenly
        }

        let proportional = days.map { start + (end - start) * $0 / maxDays }
        return fitsWithoutOverlap(proportional) ? proportional : evenly
    }

    private func fitsWithoutOverlap(_ xs: [CGFloat]) -> Bool {
        let minBoundsX = -OptionShareLayout.panelInset + 4
        let maxBoundsX = width + OptionShareLayout.panelInset - 4

        let todayTitle = L10n.string("position_detail.today", locale: locale)
        let todayDate = Self.todayText(now: capturedAt)
        let todayWidth = max(
            estimatedShareLabelWidth(todayTitle, digitWidth: 7.4, letterWidth: 7.6),
            estimatedShareLabelWidth(todayDate, digitWidth: 9.4, letterWidth: 9.4)
        )

        var previousNodeX = Self.trackInset
        var previousDateMaxX = todayWidth
        var previousLegsMaxX: CGFloat = -.infinity

        for (index, expiration) in expirations.enumerated() {
            let x = xs[index]
            guard x - previousNodeX >= 24 else {
                return false
            }
            previousNodeX = x

            let align = alignment(forNodeAt: index, x: x)
            let anchor = anchorX(x, alignment: align)

            let days = OptionStrategyDisplay.daysToExpiration(expiration, now: capturedAt).map { L10n.OptionStrategy.days($0, locale: locale) }
                ?? AppFormatter.placeholder
            let date = OptionStrategyDisplay.shortExpiration(expiration)
            let dateWidth = max(
                estimatedShareLabelWidth(days, digitWidth: 7.4, letterWidth: 7.6),
                estimatedShareLabelWidth(date, digitWidth: 9.4, letterWidth: 9.4)
            )
            let dateSpan = horizontalSpan(anchor: anchor, width: dateWidth, alignment: align)
            guard dateSpan.minX >= minBoundsX,
                  dateSpan.maxX <= maxBoundsX,
                  dateSpan.minX >= previousDateMaxX + 10 else {
                return false
            }
            previousDateMaxX = dateSpan.maxX

            let legsWidth = legs(at: expiration).prefix(Self.legLimit).reduce(CGFloat.zero) { currentMax, leg in
                let line1 = "\(OptionStrategyDisplay.sideText(leg, locale: locale)) \(OptionStrategyDisplay.contractText(leg, showsExpiration: false))"
                let line2 = "\(OptionStrategyDisplay.signedQuantity(leg)) · \(L10n.OptionStrategy.averageCost(OptionStrategyDisplay.optionPrice(leg.input.averageCost), locale: locale))"
                let width = max(
                    estimatedShareLabelWidth(line1, digitWidth: 8.2, letterWidth: 8.4),
                    estimatedShareLabelWidth(line2, digitWidth: 7.4, letterWidth: 7.6)
                )
                return max(currentMax, width)
            }
            let legsSpan = horizontalSpan(anchor: anchor, width: legsWidth, alignment: align)
            guard legsSpan.minX >= minBoundsX,
                  legsSpan.maxX <= maxBoundsX,
                  legsSpan.minX >= previousLegsMaxX + 10 else {
                return false
            }
            previousLegsMaxX = legsSpan.maxX
        }
        return true
    }

    private func horizontalSpan(anchor: CGFloat, width: CGFloat, alignment: HorizontalAlignment) -> (minX: CGFloat, maxX: CGFloat) {
        let minX: CGFloat = switch alignment {
        case .trailing: anchor - width
        case .leading: anchor
        default: anchor - width / 2
        }
        return (minX, minX + width)
    }

    private var timeline: some View {
        let xs = nodeXs

        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                let y = Self.trackY
                let start = Self.trackInset
                let end = width - Self.trackInset

                var track = Path()
                track.move(to: CGPoint(x: start, y: y))
                track.addLine(to: CGPoint(x: end, y: y))
                context.stroke(track, with: .color(style.primaryText.opacity(0.12)), style: StrokeStyle(lineWidth: 4, lineCap: .round))

                if let firstX = xs.first {
                    var elapsed = Path()
                    elapsed.move(to: CGPoint(x: start, y: y))
                    elapsed.addLine(to: CGPoint(x: firstX, y: y))
                    context.stroke(elapsed, with: .color(style.primaryText), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }

                let halo = style.backgroundColors.first ?? .clear
                let today = CGRect(x: start - 6, y: y - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: today.insetBy(dx: -3, dy: -3)), with: .color(halo))
                context.fill(Path(ellipseIn: today), with: .color(style.primaryText))

                for (index, expiration) in expirations.enumerated() {
                    let node = CGRect(x: xs[index] - 8, y: y - 8, width: 16, height: 16)
                    context.fill(Path(ellipseIn: node), with: .color(halo))
                    context.stroke(Path(ellipseIn: node), with: .color(tint(for: legs(at: expiration))), lineWidth: 4)
                }
            }
            .frame(width: width, height: timelineHeight)

            dateLabel(
                title: L10n.string("position_detail.today", locale: locale),
                date: Self.todayText(now: capturedAt),
                alignment: .leading
            )
            .anchored(x: 0, y: 0, alignment: .leading)

            ForEach(Array(expirations.enumerated()), id: \.element) { index, expiration in
                let alignment = alignment(forNodeAt: index, x: xs[index])
                let days = OptionStrategyDisplay.daysToExpiration(expiration, now: capturedAt).map { L10n.OptionStrategy.days($0, locale: locale) }

                dateLabel(
                    title: days ?? AppFormatter.placeholder,
                    date: OptionStrategyDisplay.shortExpiration(expiration),
                    alignment: alignment
                )
                .anchored(x: anchorX(xs[index], alignment: alignment), y: 0, alignment: alignment)

                legsLabel(
                    legs(at: expiration),
                    alignment: alignment,
                    maxWidth: maxLegLabelWidth(at: index, xs: xs, alignment: alignment)
                )
                    .anchored(x: anchorX(xs[index], alignment: alignment), y: Self.legsY, alignment: alignment)
            }
        }
        .frame(width: width, height: timelineHeight, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func legs(at expiration: Int) -> [OptionStrategyLeg] {
        group.legs.filter { $0.input.expiration == expiration }
    }

    private func tint(for legs: [OptionStrategyLeg]) -> Color {
        if legs.allSatisfy(\.isLong) { return AppTheme.ColorToken.positive }
        if legs.allSatisfy({ !$0.isLong }) { return AppTheme.ColorToken.negative }
        return style.primaryText
    }

    private func alignment(forNodeAt index: Int, x: CGFloat) -> HorizontalAlignment {
        if index == expirations.count - 1, x > width - 60 {
            return .trailing
        }
        return .center
    }

    private func anchorX(_ x: CGFloat, alignment: HorizontalAlignment) -> CGFloat {
        alignment == .trailing ? width : x
    }

    private func dateLabel(title: String, date: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.metricTitleText)

            Text(date)
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.primaryText)
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func maxLegLabelWidth(at index: Int, xs: [CGFloat], alignment: HorizontalAlignment) -> CGFloat {
        let minBoundsX = -OptionShareLayout.panelInset + 4
        let maxBoundsX = width + OptionShareLayout.panelInset - 4
        let gap: CGFloat = 10
        let anchor = anchorX(xs[index], alignment: alignment)

        let leftLimit: CGFloat = index > 0
            ? (xs[index - 1] + xs[index]) / 2 + gap / 2
            : minBoundsX
        let rightLimit: CGFloat = index + 1 < xs.count
            ? (xs[index] + xs[index + 1]) / 2 - gap / 2
            : maxBoundsX

        switch alignment {
        case .trailing:
            return max(anchor - leftLimit, 40)
        case .leading:
            return max(rightLimit - anchor, 40)
        default:
            let half = min(anchor - leftLimit, rightLimit - anchor)
            return max(half * 2, 40)
        }
    }

    private func legsLabel(_ legs: [OptionStrategyLeg], alignment: HorizontalAlignment, maxWidth: CGFloat) -> some View {
        VStack(alignment: alignment, spacing: Self.legSpacing) {
            ForEach(legs.prefix(Self.legLimit), id: \.id) { leg in
                VStack(alignment: alignment, spacing: 3) {
                    Text("\(OptionStrategyDisplay.sideText(leg, locale: locale)) \(OptionStrategyDisplay.contractText(leg, showsExpiration: false))")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(OptionStrategyDisplay.sideTint(leg))

                    Text("\(OptionStrategyDisplay.signedQuantity(leg)) · \(L10n.OptionStrategy.averageCost(OptionStrategyDisplay.optionPrice(leg.input.averageCost), locale: locale))")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(style.metricTitleText)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .frame(width: maxWidth, alignment: Alignment(horizontal: alignment, vertical: .top))
    }

    private static func todayText(now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let parts = calendar.dateComponents([.month, .day], from: now)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }
}

private extension View {
    func anchored(x: CGFloat, y: CGFloat, alignment: HorizontalAlignment) -> some View {
        frame(width: 0, alignment: Alignment(horizontal: alignment, vertical: .top))
            .offset(x: x, y: y)
    }
}
