import SwiftUI

struct NoticeRow: View {
    let notice: AppNotice

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 10) {
            NoticeIcon(severity: notice.severity)
                .font(.body)

            Text(verbatim: notice.title.text(locale: locale))
                .font(AppTypography.control)
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

struct SurfaceNoticeRow: View {
    let notice: AppNotice
    var fill = AppTheme.ColorToken.plainSurface

    @State private var presented: AppNotice?

    var body: some View {
        Button {
            presented = notice
        } label: {
            NoticeRow(notice: notice)
                .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .noticeDetail($presented)
    }
}
