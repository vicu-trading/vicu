import SwiftUI

struct AssetPriceChangeLine: View {
    @Environment(\.marketColors) private var market
    let change: Double?
    let percent: Double?
    let label: String?

    private var direction: MarketDirection? {
        guard change != nil || percent != nil else { return nil }
        return .priceChange(amount: change, ratio: percent)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let direction {
                Image(systemName: direction.symbolName)
                    .font(.system(size: 12, weight: .bold))
                    .accessibilityHidden(true)
            }

            Text(AppFormatter.signedMoney(change))
            Text("(\(AppFormatter.signedPercent(percent)))")
            if let label {
                Text(label)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
        .font(.callout.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(market.color(for: direction ?? .flat))
        .lineLimit(1)
        .minimumScaleFactor(0.76)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AssetDetailSection<Content: View, Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing
    let content: Content

    init(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.group) {
            AssetDetailSectionHeader(title) { trailing }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AssetDetailSectionHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let alignment: VerticalAlignment
    let trailing: Trailing

    init(
        _ title: LocalizedStringKey,
        alignment: VerticalAlignment = .firstTextBaseline,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.alignment = alignment
        self.trailing = trailing()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: alignment, spacing: 8) {
                titleText
                Spacer(minLength: 8)
                trailing
            }

            VStack(alignment: .leading, spacing: 2) {
                titleText
                trailing
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    func assetDetailCard() -> some View {
        background(
            AppTheme.ColorToken.plainSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }
}

enum AssetDetailGrid {
    static let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]
}

struct AssetMetricTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(AppTypography.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(value)
                .font(AppTypography.rowValue.monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.ColorToken.plainSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
