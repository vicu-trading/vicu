import SwiftUI

struct HomeAnalysisCard: View {
    @Environment(AppModel.self) private var app

    let snapshot: PortfolioIntelligenceSnapshot
    var showsInitialSkeleton = false
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
                AppSectionHeader(L10n.HomeAI.analysisTitle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                if showsInitialSkeleton {
                    skeletonCard
                        .redacted(reason: .placeholder)
                } else {
                    card
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(showsInitialSkeleton)
    }

    private var card: some View {
        let findings = Array(snapshot.actions.prefix(2))

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(snapshot.briefing.headline)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(snapshot.briefing.summary)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if snapshot.health.grade != .empty {
                Divider()

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(L10n.HomeAI.healthTitle)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)

                    Text("\(snapshot.health.score)")
                        .font(.system(.title2, design: .rounded, weight: .bold).monospacedDigit())
                        .foregroundStyle(.primary)

                    Text(L10n.HomeAI.healthGrade(snapshot.health.grade, locale: locale))
                        .font(AppTypography.detail)
                        .foregroundStyle(.primary)

                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }

            if !findings.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(findings) { finding in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle()
                                .fill(PortfolioAnalysisStyle.tint(for: finding.severity))
                                .frame(width: 7, height: 7)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                                .accessibilityHidden(true)

                            Text(finding.title)
                                .font(AppTypography.rowMeta.monospacedDigit())
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Portfolio balance placeholder")
                    .font(.headline)
                    .foregroundStyle(.primary)

                Text("Summary line one placeholder text\nSummary line two placeholder text")
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Divider()

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.HomeAI.healthTitle)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)

                Text("82")
                    .font(.system(.title2, design: .rounded, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)

                Text("Balanced")
                    .font(AppTypography.detail)
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<2, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 7, height: 7)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }

                        Text(index == 0 ? "Primary concentration finding placeholder" : "Secondary cash liquidity finding")
                            .font(AppTypography.rowMeta.monospacedDigit())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private var locale: Locale {
        app.appLanguage.locale
    }
}

enum PortfolioAnalysisStyle {
    static func tint(for severity: PortfolioActionSeverity) -> Color {
        switch severity {
        case .critical, .attention:
            AppTheme.ColorToken.warning
        case .opportunity, .insight:
            Color(.systemGray2)
        }
    }
}
