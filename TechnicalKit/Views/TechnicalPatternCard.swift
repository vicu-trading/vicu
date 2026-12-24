import SwiftUI

struct TechnicalPatternCard: View {
    @Environment(\.locale) private var locale

    let pattern: TechnicalPattern
    let bars: [TechnicalBar]
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        titleText
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        stageText
                            .lineLimit(1)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        titleText
                            .lineLimit(2)
                        stageText
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                TechnicalPatternPreview(figure: TechnicalPatternFigure(pattern: pattern, bars: bars))
                    .equatable()
                    .frame(height: 112)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(shape.fill(Color(.secondarySystemBackground)))
            .contentShape(shape)
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(TechnicalPatternText.title(pattern.kind, locale: locale))
            .font(.headline)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
    }

    private var stageText: some View {
        Text(TechnicalPatternText.stage(pattern, locale: locale))
            .font(AppTypography.rowMeta)
            .foregroundStyle(.secondary)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }
}
