import SwiftUI

struct GlobalNoticeStrip: View {
    var bottomSpacing: CGFloat = 8
    var followsTradeBar = false

    @Environment(\.isExpandedSidebar) private var isExpandedSidebar
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presented: AppNotice?

    var body: some View {
        let notice = isExpandedSidebar || app?.noticeStore.showsKeyboard == true ? nil : app?.notice(on: .global)
        ZStack {
            if let notice {
                TrailingColumn(requiresVerticalFold: !followsTradeBar) {
                    Button {
                        presented = notice
                    } label: {
                        NoticeRow(notice: notice)
                            .modifier(FloatingNoticeSurface())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pagePadding()
                    .padding(.top, 4)
                    .padding(.bottom, max(0, bottomSpacing - 4))
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("notice.global")
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: notice?.id)
        .noticeDetail($presented)
    }
}

struct NoticeTradeBar<Bar: View>: View {
    let scrollChrome: AssetDetailScrollChromeState
    @ViewBuilder let bar: Bar
    @State private var barHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let visible = scrollChrome.isTradeBarVisible
        VStack(spacing: 0) {
            GlobalNoticeStrip(bottomSpacing: barHeight > 0 ? 0 : 8, followsTradeBar: true)
                .offset(y: visible ? 0 : max(0, barHeight - 8))
                .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82), value: visible)

            ZStack { bar }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
        }
    }
}

private struct FloatingNoticeSurface: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .contentShape(shape)
                .glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .contentShape(shape)
                .background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(0.07), radius: 6, y: 2)
        }
    }
}

extension View {
    func globalNotice() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            GlobalNoticeStrip()
        }
    }
}
