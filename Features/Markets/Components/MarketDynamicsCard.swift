import SwiftUI

struct MarketDynamicsCard: View {
    let pulse: CloudMarketPulse?
    let temperature: CloudMarketTemperature?
    let isPulsePending: Bool
    let isTemperaturePending: Bool
    let onOpenDetail: () -> Void
    let onRetry: () async -> Void

    @Environment(\.locale) private var locale
    @Environment(\.redactionReasons) private var redactionReasons
    @State private var isRetrying = false

    static var placeholder: MarketDynamicsCard {
        MarketDynamicsCard(
            pulse: nil,
            temperature: nil,
            isPulsePending: true,
            isTemperaturePending: true,
            onOpenDetail: {},
            onRetry: {}
        )
    }

    private var summary: String {
        pulse?.localizedSummary(locale: locale) ?? ""
    }

    private var hasPulseContent: Bool {
        !summary.isEmpty || pulse?.hasDetail == true
    }

    private var canOpenDetail: Bool {
        pulse?.hasDetail == true || temperature != nil
    }

    private var showsPulsePlaceholder: Bool {
        !hasPulseContent && (isPulsePending || isRetrying)
    }

    private var showsTemperaturePlaceholder: Bool {
        temperature == nil && (isTemperaturePending || isRetrying)
    }

    var body: some View {
        if canOpenDetail {
            Button(action: onOpenDetail) {
                contentCard
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text(L10n.Markets.dynamicsOpenHint))
        } else if !summary.isEmpty {
            contentCard
                .accessibilityElement(children: .combine)
        } else if showsPulsePlaceholder || showsTemperaturePlaceholder {
            contentCard
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(L10n.Markets.dynamicsTitle))
                .accessibilityValue(Text("common.loading"))
        } else {
            unavailableCard
        }
    }

    private var contentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    titleLabel
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    metaLine
                        .lineLimit(1)
                    headerChevron
                }

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        titleLabel
                        metaLine
                    }
                    Spacer(minLength: 8)
                    headerChevron
                }
            }

            summarySection
            readingSection
        }
        .modifier(MarketDynamicsCardSurface())
    }

    @ViewBuilder
    private var metaLine: some View {
        let meta = MarketDynamicsMeta.resolve(pulse: pulse, temperature: temperature)
        if meta.generatedAt != nil {
            ThemeBriefMetaLine(slot: meta.slot, generatedAt: meta.generatedAt)
        } else if showsPulsePlaceholder || showsTemperaturePlaceholder {
            ThemeBriefMetaLine(slot: .intraday, generatedAt: Date(timeIntervalSinceNow: -300))
                .modifier(MarketDynamicsPlaceholder())
        }
    }

    @ViewBuilder
    private var summarySection: some View {
        if showsPulsePlaceholder {
            Text(verbatim: String(repeating: "000 ", count: 16))
                .font(.headline)
                .lineLimit(2, reservesSpace: true)
                .modifier(MarketDynamicsPlaceholder())
        } else if !summary.isEmpty {
            Text(summary)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var readingSection: some View {
        if let temperature {
            MarketTemperatureReadout(temperature: temperature)
        } else if showsTemperaturePlaceholder {
            MarketTemperatureReadout(temperature: .placeholder)
                .modifier(MarketDynamicsPlaceholder())
        } else if let marketRead = pulse?.localizedMarketRead(locale: locale) {
            Text(marketRead)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var unavailableCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleLabel

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(L10n.Markets.dynamicsUnavailable)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    retryButton(alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.Markets.dynamicsUnavailable)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    retryButton(alignment: .leading)
                }
            }
        }
        .modifier(MarketDynamicsCardSurface())
    }

    private func retryButton(alignment: Alignment) -> some View {
        Button {
            guard !isRetrying else { return }
            isRetrying = true
            Task {
                await onRetry()
                isRetrying = false
            }
        } label: {
            Text(L10n.Markets.retry)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .frame(minWidth: 44, minHeight: 44, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var headerChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .opacity(canOpenDetail ? 1 : 0)
            .accessibilityHidden(true)
    }

    private var titleLabel: some View {
        Label {
            Text(L10n.Markets.dynamicsTitle)
                .font(.caption.weight(.semibold))
        } icon: {
            Image(systemName: AppIcon.Intelligence.copilot)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(redactionReasons.contains(.placeholder) ? AnyShapeStyle(.secondary) : AnyShapeStyle(AppTheme.ColorToken.brandText))
    }
}

private struct MarketDynamicsPlaceholder: ViewModifier {
    func body(content: Content) -> some View {
        content
            .redacted(reason: .placeholder)
            .accessibilityHidden(true)
    }
}

private struct MarketDynamicsCardSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.ColorToken.groupedSurface, in: shape)
            .contentShape(shape)
    }
}

private extension CloudMarketTemperature {
    static let placeholder = CloudMarketTemperature(
        sessionDateISO: nil,
        score: 50,
        level: .mild,
        previousScore: 50,
        components: [],
        readingEn: "",
        readingZh: "",
        slot: nil,
        generatedAt: nil,
        history: []
    )
}

struct MarketDynamicsMeta {
    let slot: ThemeBriefSlot?
    let generatedAt: Date?

    static func resolve(
        pulse: CloudMarketPulse?,
        temperature: CloudMarketTemperature?
    ) -> MarketDynamicsMeta {
        if let pulse, pulse.generatedAt != nil {
            return MarketDynamicsMeta(slot: pulse.slot, generatedAt: pulse.generatedAt)
        }
        if let temperature, temperature.generatedAt != nil {
            return MarketDynamicsMeta(slot: temperature.slot, generatedAt: temperature.generatedAt)
        }
        return MarketDynamicsMeta(
            slot: pulse?.slot ?? temperature?.slot,
            generatedAt: nil
        )
    }
}
