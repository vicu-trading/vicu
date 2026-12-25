import SwiftUI

struct PortfolioThemeLensCard: View {
    @Environment(\.marketColors) private var market
    let exposures: [PortfolioThemeExposure]
    let onSelectTheme: (InvestmentTheme) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        let topExposures = Array(exposures.prefix(3))
        if !topExposures.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L10n.Markets.portfolioExposureTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    Text(L10n.Markets.portfolioExposureSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                VStack(spacing: 0) {
                    ForEach(Array(topExposures.enumerated()), id: \.element.id) { index, exposure in
                        Button {
                            onSelectTheme(exposure.theme)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(exposure.theme.localizedName(locale: locale))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Text(AppFormatter.percent(exposure.portfolioWeightFraction))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }

                                    Text(exposure.matchedSymbols.prefix(4).joined(separator: " · "))
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                HStack(spacing: 6) {
                                    if let quote = exposure.theme.quote {
                                        Text(AppFormatter.signedPercent(quote.changeFraction))
                                            .font(.subheadline.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(market.percentRatio(quote.changeFraction))
                                    } else {
                                        Text(AppFormatter.placeholder)
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)

                        if index < topExposures.count - 1 {
                            Divider()
                                .opacity(0.6)
                        }
                    }
                }
            }
            .padding(16)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
        }
    }
}
