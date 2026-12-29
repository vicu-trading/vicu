import SwiftUI

struct AdaptiveColumns<Content: View>: View {
    var spacing: CGFloat = AppTheme.Spacing.section
    @ViewBuilder let content: Content

    @Environment(\.adaptiveProfile) private var profile
    @State private var foldX: CGFloat?

    var body: some View {
        AdaptiveColumnsLayout(spacing: spacing, foldX: foldX, strategy: profile.columns) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onFoldChange { foldX = $0 }
    }
}

struct AdaptiveCardGrid<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder let content: Content

    @Environment(\.adaptiveProfile) private var profile
    @State private var window = AdaptiveWindow(width: 0)

    var body: some View {
        LazyVGrid(columns: columns, spacing: spacing) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: AdaptiveWindow.self) { $0.adaptiveWindow } action: { window = $0 }
    }

    private var columns: [GridItem] {
        guard let split = profile.columns.split(in: window) else {
            return [GridItem(.flexible(), alignment: .top)]
        }
        return [
            GridItem(.fixed(split.leadingWidth), spacing: split.spacing, alignment: .top),
            GridItem(.flexible(minimum: 0), alignment: .top)
        ]
    }
}

enum AdaptiveColumn {
    case leading
    case trailing
    case full
}

extension View {
    func adaptiveColumn(_ column: AdaptiveColumn) -> some View {
        layoutValue(key: AdaptiveColumnKey.self, value: column)
    }
}

private struct AdaptiveColumnKey: LayoutValueKey {
    static let defaultValue: AdaptiveColumn = .full
}

private struct AdaptiveColumnsLayout: Layout {
    var spacing: CGFloat
    var foldX: CGFloat?
    var strategy: any AdaptiveColumnStrategy

    private struct Slot {
        var origin: CGPoint
        var width: CGFloat
        var height: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = resolvedWidth(proposal, subviews: subviews)
        let slots = slots(width: width, subviews: subviews)
        return CGSize(width: width, height: slots.map { $0.origin.y + $0.height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for (subview, slot) in zip(subviews, slots(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + slot.origin.x, y: bounds.minY + slot.origin.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: slot.width, height: slot.height)
            )
        }
    }

    private func resolvedWidth(_ proposal: ProposedViewSize, subviews: Subviews) -> CGFloat {
        if let width = proposal.width, width.isFinite {
            return width
        }
        return subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
    }

    private func slots(width: CGFloat, subviews: Subviews) -> [Slot] {
        let columns = Set(subviews.map { $0[AdaptiveColumnKey.self] })
        guard columns.contains(.leading), columns.contains(.trailing),
              let split = strategy.split(in: AdaptiveWindow(width: width, foldX: foldX)) else {
            return stackedSlots(width: width, subviews: subviews)
        }

        var leadingY: CGFloat = 0
        var trailingY: CGFloat = 0

        return subviews.map { subview in
            switch subview[AdaptiveColumnKey.self] {
            case .leading:
                return slot(subview, x: 0, width: split.leadingWidth, y: &leadingY)
            case .trailing:
                return slot(subview, x: split.trailingX, width: split.trailingWidth, y: &trailingY)
            case .full:
                var y = max(leadingY, trailingY)
                let result = slot(subview, x: 0, width: width, y: &y)
                leadingY = y
                trailingY = y
                return result
            }
        }
    }

    private func stackedSlots(width: CGFloat, subviews: Subviews) -> [Slot] {
        var y: CGFloat = 0
        return subviews.map { slot($0, x: 0, width: width, y: &y) }
    }

    private func slot(_ subview: LayoutSubview, x: CGFloat, width: CGFloat, y: inout CGFloat) -> Slot {
        let height = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let top = y > 0 ? y + spacing : 0
        y = top + height
        return Slot(origin: CGPoint(x: x, y: top), width: width, height: height)
    }
}

struct AdaptiveDetailScroll<Content: View>: View {
    let layout: AdaptiveProfile.FormContent
    @ViewBuilder let content: () -> Content

    @Environment(\.adaptiveProfile) private var profile

    var body: some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                content()
                    .frame(maxWidth: profile.detailWidth(for: layout, in: proxy))
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

struct AdaptiveFormColumns<Primary: View, Secondary: View>: View {
    var content: AdaptiveProfile.FormContent = .brief
    @ViewBuilder let primary: () -> Primary
    @ViewBuilder let secondary: () -> Secondary
    var refresh: (@MainActor @Sendable () async -> Void)? = nil

    @Environment(\.adaptiveProfile) private var profile
    @Environment(\.isListDetailExpanded) private var isExpanded
    @State private var detailViewport = FormViewport()
    @State private var refreshing = false

    var body: some View {
        GeometryReader { proxy in
            let split = isExpanded ? nil : profile.formSplit(for: content, in: proxy)
            HStack(alignment: .top, spacing: split?.spacing ?? 0) {
                form {
                    primary()
                    if split == nil { secondary() }
                }
                .preservesFormPosition(in: split == nil ? detailViewport : nil)
                .frame(width: split?.leadingWidth)

                if let split {
                    form { secondary() }
                        .preservesFormPosition(in: detailViewport)
                        .frame(width: split.trailingWidth)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
    }

    @ViewBuilder
    private func form<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
        let list = List { rows() }
            .listStyle(.insetGrouped)
            .readableFormMargins()
        if let refresh {
            list.vicuRefreshable {
                guard !refreshing else { return }
                refreshing = true
                defer { refreshing = false }
                await refresh()
            }
        } else {
            list
        }
    }
}

struct AdaptiveLabelValue<Label: View, Value: View>: View {
    @ViewBuilder let label: () -> Label
    @ViewBuilder let value: () -> Value

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                label().fixedSize()
                Spacer(minLength: 0)
                value().fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                label()
                value()
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
