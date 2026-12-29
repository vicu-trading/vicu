import SwiftUI

struct AssetInsightPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    let symbol: String
    let isAwaiting: Bool
    let openDetail: () -> Void

    private var snapshot: StockInsightSnapshot? {
        app.stockInsight(for: symbol)?.snapshot(locale: locale)
    }

    var body: some View {
        AssetDetailSection(L10n.Markets.insightTitle) {
            if let snapshot {
                Button(action: openDetail) {
                    AssetInsightCard(snapshot: snapshot, showsDisclosure: true)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text(L10n.Markets.insightOpenHint))
            } else if isAwaiting {
                AssetInsightCard(snapshot: .placeholder, showsDisclosure: false)
                    .redacted(reason: .placeholder)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(L10n.Markets.insightPending))
            }
        } trailing: {
            if let snapshot {
                ThemeBriefMetaLine(slot: snapshot.slot, generatedAt: snapshot.generatedAt)
            }
        }
    }
}

private struct AssetInsightCard: View {
    let snapshot: StockInsightSnapshot
    let showsDisclosure: Bool

    private var levels: [StockInsightLevel] { snapshot.metrics.keyLevels() }

    private var figures: [AssetInsightFigure] {
        let m = snapshot.metrics
        func ratio(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }
        let all: [AssetInsightFigure?] = [
            m.marketCap.map { .init(id: "cap", title: L10n.Markets.insightFigureMarketCap, value: AppFormatter.compactMoney($0)) },
            m.peTtm.map { .init(id: "pe", title: L10n.Markets.insightFigurePE, value: ratio($0)) },
            m.pb.map { .init(id: "pb", title: L10n.Markets.insightFigurePB, value: ratio($0)) },
            m.netInflow.map { .init(id: "net", title: L10n.Markets.insightFigureNetInflow, value: AppFormatter.signedCompactMoney($0)) },
            m.largeNetInflow.map { .init(id: "large", title: L10n.Markets.insightFigureLargeNetInflow, value: AppFormatter.signedCompactMoney($0)) },
            m.turnoverRatePercent.map { .init(id: "turnover", title: L10n.Markets.insightFigureTurnoverRate, value: AppFormatter.percent($0 / 100)) },
            m.dividendYieldPercent.map { .init(id: "yield", title: L10n.Markets.insightFigureDividendYield, value: AppFormatter.percent($0 / 100)) },
            m.volumeRatio.map { .init(id: "volume", title: L10n.Markets.insightFigureVolumeRatio, value: ratio($0)) }
        ]
        return Array(all.compactMap { $0 }.prefix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                StockInsightHeadline(text: snapshot.headline)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if showsDisclosure {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }

            if !levels.isEmpty {
                section(L10n.Markets.insightSectionLevels) {
                    AssetInsightLevelLadder(levels: levels)
                }
            } else if let text = snapshot.levels {
                section(L10n.Markets.insightSectionLevels) { prose(text) }
            }

            if !figures.isEmpty {
                section(L10n.Markets.insightSectionValuation) {
                    AssetInsightFigureGrid(figures: figures)
                }
            } else if let text = snapshot.valuation {
                section(L10n.Markets.insightSectionValuation) { prose(text) }
            }

            if let text = snapshot.drivers {
                section(L10n.Markets.insightSectionDrivers) { prose(text) }
            }

        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .assetDetailCard()
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func prose(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AssetInsightLevelLadder: View {
    let levels: [StockInsightLevel]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ladder(font: .subheadline, spacing: 12)
            ladder(font: .footnote, spacing: 8)
            ladder(font: .caption, spacing: 6)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ladder(font: Font, spacing: CGFloat) -> some View {
        Grid(alignment: .leading, horizontalSpacing: spacing, verticalSpacing: 8) {
            ForEach(levels) { level in
                let isPrice = level.kind == .price
                GridRow {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(isPrice ? Color.primary : Color.clear)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)

                        Text(title(level.kind))
                            .font(font.weight(isPrice ? .semibold : .regular))
                            .foregroundStyle(isPrice ? .primary : .secondary)
                    }

                    Text(AppFormatter.price(level.value, category: .stock))
                        .font(font.monospacedDigit().weight(isPrice ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .gridColumnAlignment(.trailing)

                    Text(level.distancePercent.map { AppFormatter.signedPercent($0 / 100) } ?? "")
                        .font(font.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func title(_ kind: StockInsightLevel.Kind) -> LocalizedStringKey {
        switch kind {
        case .high60d: L10n.Markets.insightLevelHigh60
        case .high20d: L10n.Markets.insightLevelHigh20
        case .ma50: L10n.Markets.insightLevelMA50
        case .ma20: L10n.Markets.insightLevelMA20
        case .price: L10n.Markets.insightLevelPrice
        case .low20d: L10n.Markets.insightLevelLow20
        case .low60d: L10n.Markets.insightLevelLow60
        }
    }
}

private struct AssetInsightFigure: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let value: String
}

private struct AssetInsightFigureGrid: View {
    let figures: [AssetInsightFigure]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid(columns: 3)
            grid(columns: 2)
            VStack(spacing: 10) {
                ForEach(figures) { figure in
                    AdaptiveLabelValue {
                        label(figure)
                    } value: {
                        amount(figure)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func label(_ figure: AssetInsightFigure) -> some View {
        Text(figure.title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
    }

    private func amount(_ figure: AssetInsightFigure) -> some View {
        Text(verbatim: figure.value)
            .font(.callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.76)
    }

    private func grid(columns: Int) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 14) {
            ForEach(Array(stride(from: 0, to: figures.count, by: columns)), id: \.self) { start in
                let row = figures[start..<min(start + columns, figures.count)]
                GridRow {
                    ForEach(row) { figure in
                        VStack(alignment: .leading, spacing: 4) {
                            label(figure)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            amount(figure)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                    ForEach(row.count..<columns, id: \.self) { _ in
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }
}

struct StockInsightHeadline: View {
    let text: String

    var body: some View {
        if text.contains("$"), text.allSatisfy({ $0.isASCII && !$0.isNewline }) {
            HeadlineWords {
                Text(verbatim: "\u{00A0}").hidden()
                ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in
                    Text(verbatim: String(word))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
        } else {
            Text(verbatim: text)
        }
    }

    private struct HeadlineWords: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            arrange(in: proposal.width ?? .infinity, subviews: subviews)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            _ = arrange(in: bounds.width, subviews: subviews, origin: bounds.origin)
        }

        private func arrange(in width: CGFloat, subviews: Subviews, origin: CGPoint? = nil) -> CGSize {
            let space = subviews.first?.sizeThatFits(.unspecified).width ?? 0
            var line = CGSize.zero
            var result = CGSize.zero
            for word in subviews.dropFirst() {
                let size = word.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
                if line.width > 0, line.width + space + size.width > width {
                    result.height += line.height
                    line = .zero
                }
                if line.width > 0 { line.width += space }
                if let origin {
                    word.place(at: CGPoint(x: origin.x + line.width, y: origin.y + result.height), proposal: ProposedViewSize(size))
                }
                line.width += size.width
                line.height = max(line.height, size.height)
                result.width = max(result.width, line.width)
            }
            result.height += line.height
            return result
        }
    }
}

private extension StockInsightSnapshot {
    static let placeholder = StockInsightSnapshot(
        symbol: "",
        headline: "AI stock insight summary headline",
        drivers: "Recent trading session drivers and relative price action summary.",
        valuation: "Market valuation multiples and recent net capital flow summary.",
        levels: "Key moving averages and recent trading range levels.",
        metrics: StockInsightMetrics(),
        sources: [],
        slot: nil,
        generatedAt: nil
    )
}
