import SwiftUI

struct MarketDynamicsCard: View {
    let pulse: MarketPulseSnapshot
    let cloud: CloudMarketPulse?
    let temperature: CloudMarketTemperature?
    let updatedAt: Date?
    let onSelectTheme: (String) -> Void
    let onAskCopilot: () -> Void
    let onOpenDetail: () -> Void

    @Environment(\.locale) private var locale

    private var detailedPulse: CloudMarketPulse? {
        cloud.flatMap { $0.hasDetail ? $0 : nil }
    }

    var body: some View {
        if detailedPulse != nil || temperature != nil {
            Button(action: onOpenDetail) {
                dynamicsCard
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text(L10n.Markets.dynamicsOpenHint))
        } else {
            summaryCard
        }
    }

    private var dynamicsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            let meta = MarketDynamicsMeta.resolve(pulse: cloud, temperature: temperature)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    titleLabel
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ThemeBriefMetaLine(slot: meta.slot, generatedAt: meta.generatedAt)
                        .lineLimit(1)
                    headerChevron
                }

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        titleLabel
                        ThemeBriefMetaLine(slot: meta.slot, generatedAt: meta.generatedAt)
                    }
                    Spacer(minLength: 8)
                    headerChevron
                }
            }

            let summary = cloud?.localizedSummary(locale: locale) ?? ""
            if !summary.isEmpty {
                Text(summary)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let temperature {
                MarketTemperatureReadout(temperature: temperature)
            } else if let marketRead = detailedPulse?.localizedMarketRead(locale: locale) {
                Text(marketRead)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    private var headerChevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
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
        .foregroundStyle(AppTheme.ColorToken.brandText)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                titleLabel

                Spacer(minLength: 8)

                Text(metaLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Text(pulse.summaryText)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            if pulse.leadingTheme != nil || pulse.laggingTheme != nil {
                Divider()
                    .opacity(0.6)

                HStack(spacing: 0) {
                    if let leader = pulse.leadingTheme {
                        moverColumn(
                            label: L10n.Markets.pulseLeader,
                            mover: leader,
                            alignment: .leading
                        )
                        .padding(.trailing, 12)
                    }

                    if pulse.leadingTheme != nil && pulse.laggingTheme != nil {
                        Divider()
                            .frame(height: 32)
                            .opacity(0.6)
                    }

                    if let laggard = pulse.laggingTheme {
                        moverColumn(
                            label: L10n.Markets.pulseLaggard,
                            mover: laggard,
                            alignment: .leading
                        )
                        .padding(.leading, pulse.leadingTheme != nil ? 12 : 0)
                    }
                }
            }

            Divider()
                .opacity(0.6)

            Button(action: onAskCopilot) {
                HStack(spacing: 6) {
                    Text(L10n.Markets.pulseAskCopilot)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private var metaLabel: String {
        guard let updatedAt else {
            return pulse.breadthSummary
        }
        let timeText = updatedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        return "\(pulse.breadthSummary) · \(timeText)"
    }

    private func moverColumn(
        label: LocalizedStringKey,
        mover: MarketPulseMover,
        alignment: HorizontalAlignment
    ) -> some View {
        Button {
            onSelectTheme(mover.slug)
        } label: {
            VStack(alignment: alignment, spacing: 3) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(mover.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(AppFormatter.signedPercent(mover.changeFraction))
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(mover.isPositive ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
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
