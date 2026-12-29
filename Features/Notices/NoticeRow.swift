import SwiftUI

struct NoticeRow: View {
    let notice: AppNotice

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 8) {
            NoticeIcon(severity: notice.severity)
                .font(.subheadline)

            Text(verbatim: notice.title.text(locale: locale))
                .font(AppTypography.rowMeta)
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .multilineTextAlignment(.leading)

            Image(systemName: "chevron.forward")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .frame(minWidth: 44, minHeight: 36)
        .accessibilityElement(children: .combine)
    }
}

struct SurfaceNoticeRow: View {
    let notice: AppNotice
    var open: (() -> Void)? = nil

    @State private var presented: AppNotice?

    var body: some View {
        Button {
            if let open {
                open()
            } else {
                presented = notice
            }
        } label: {
            NoticeRow(notice: notice)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.ColorToken.groupedSurface)
                .shadow(color: .black.opacity(0.07), radius: 6, y: 2)
                .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity)
        .noticeDetail($presented)
    }
}

struct NoticeCard: View {
    let notice: AppNotice

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @State private var presented: AppNotice?

    var body: some View {
        Button {
            presented = notice
        } label: {
            HStack(spacing: 10) {
                NoticeIcon(severity: notice.severity)
                    .font(.body)
                    .frame(minWidth: 24)

                Text(verbatim: notice.title.text(locale: locale))
                    .font(AppTypography.control)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .background(
                AppTheme.ColorToken.groupedSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
            )
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(AppSheetPressButtonStyle())
        .noticeDetail($presented)
    }
}
