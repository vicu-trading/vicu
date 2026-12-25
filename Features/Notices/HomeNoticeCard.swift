import SwiftUI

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
                    .padding(.leading, 32)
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
