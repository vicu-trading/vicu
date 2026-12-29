import SwiftUI

struct HomeNoticeToolbar: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.usesPhoneNavigationBar) private var usesPhoneNavigationBar
    @State private var isAtTop = true
    @State private var availableWidth: CGFloat = 0
    @State private var presented: AppNotice?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < 16
            } action: { _, atTop in
                isAtTop = atTop
            }
            .toolbar {
                if isAtTop, let notice = app.homeNotice, notice.severity == .info {
                    if usesPhoneNavigationBar {
                        ToolbarItem(placement: .topBarLeading) {
                            phoneNotice(notice)
                        }
                    } else {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            Button {
                                presented = notice
                            } label: {
                                let label = Label {
                                    Text(verbatim: notice.title.text(locale: locale))
                                } icon: {
                                    NoticeIcon(severity: notice.severity)
                                }
                                if sizeClass == .compact {
                                    label.labelStyle(.iconOnly)
                                } else {
                                    label
                                        .labelStyle(.titleAndIcon)
                                        .font(AppTypography.detail)
                                        .lineLimit(1)
                                }
                            }
                            .accessibilityLabel(Text(verbatim: notice.title.text(locale: locale)))
                            .accessibilityIdentifier("notice.home")

                            if notice.isDismissible {
                                Button {
                                    app.noticeStore.dismiss(notice)
                                } label: {
                                    Label(L10n.Notices.dismiss, systemImage: "xmark")
                                        .labelStyle(.iconOnly)
                                }
                                .accessibilityIdentifier("notice.home.dismiss")
                            }
                        }
                    }
                }
            }
            .noticeDetail($presented)
    }

    private func phoneNotice(_ notice: AppNotice) -> some View {
        HStack(spacing: 0) {
            Button {
                presented = notice
            } label: {
                HStack(spacing: 7) {
                    NoticeIcon(severity: notice.severity)
                    Text(verbatim: notice.title.text(locale: locale))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                }
                .font(AppTypography.detail)
                .padding(.leading, 6)
                .padding(.trailing, notice.isDismissible ? 0 : 6)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("notice.home")

            if notice.isDismissible {
                Button {
                    app.noticeStore.dismiss(notice)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.Notices.dismiss)
                .accessibilityIdentifier("notice.home.dismiss")
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: max(88, availableWidth - 132))
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct HomeNoticeCard: View {
    let notice: AppNotice

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @State private var presented: AppNotice?

    private var hasLink: Bool {
        notice.link(locale: locale, opensAppPages: true) != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    presented = notice
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        NoticeIcon(severity: notice.severity)
                            .font(.body)
                            .frame(minWidth: 24)
                        copy
                    }
                    .padding(.top, 14)
                    .padding(.bottom, hasLink ? 0 : 14)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .accessibilityIdentifier("notice.home")

                NoticeLinkButton(notice: notice)
                    .padding(.leading, 36)
                    .padding(.bottom, 2)
            }

            if notice.isDismissible {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AppSheetPressButtonStyle())
                .accessibilityLabel(L10n.Notices.dismiss)
                .accessibilityIdentifier("notice.home.dismiss")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, notice.isDismissible ? 4 : 16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .noticeDetail($presented)
        .inAppWebSheet()
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: notice.title.text(locale: locale))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)

            let message = notice.body.text(locale: locale)
            if !message.isEmpty {
                Text(verbatim: message)
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dismiss() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            app.noticeStore.dismiss(notice)
        }
    }
}
