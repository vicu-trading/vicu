import SwiftUI

enum AppRangePickerLayout {
    case fill
    case compact

    static let controlHeight: CGFloat = 44

    var spacing: CGFloat {
        switch self {
        case .fill:
            4
        case .compact:
            2
        }
    }

    var height: CGFloat {
        switch self {
        case .fill:
            34
        case .compact:
            32
        }
    }

    var font: Font {
        switch self {
        case .fill:
            .subheadline.weight(.semibold)
        case .compact:
            .footnote.weight(.semibold)
        }
    }
}

struct AppRangePicker<Option: Identifiable & Equatable>: View {
    let options: [Option]
    let selection: Option
    let layout: AppRangePickerLayout
    let isDisabled: Bool
    let title: (Option) -> String
    let accessibilityLabel: (Option) -> String
    let select: (Option) -> Void

    @Namespace private var pillNamespace

    init(
        options: [Option],
        selection: Option,
        layout: AppRangePickerLayout = .fill,
        isDisabled: Bool = false,
        title: @escaping (Option) -> String,
        accessibilityLabel: ((Option) -> String)? = nil,
        select: @escaping (Option) -> Void
    ) {
        self.options = options
        self.selection = selection
        self.layout = layout
        self.isDisabled = isDisabled
        self.title = title
        self.accessibilityLabel = accessibilityLabel ?? title
        self.select = select
    }

    var body: some View {
        HStack(spacing: layout.spacing) {
            ForEach(options) { option in
                button(for: option)
            }
        }
        .opacity(isDisabled ? 0.55 : 1)
        .animation(.snappy(duration: 0.22, extraBounce: 0.04), value: selection.id)
    }

    private func button(for option: Option) -> some View {
        let isSelected = selection == option

        return Button {
            if !isSelected { AppFeedback.play(.selection) }
            select(option)
        } label: {
            Text(title(option))
                .font(layout.font)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(isSelected ? Color.primary : Color(.secondaryLabel))
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: layout.height)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color(.secondarySystemFill))
                            .matchedGeometryEffect(id: "app-range-picker-pill", in: pillNamespace)
                    }
                }
                .frame(minHeight: AppRangePickerLayout.controlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(accessibilityLabel(option))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
