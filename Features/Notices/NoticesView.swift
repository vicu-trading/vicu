import SwiftUI

struct NoticesView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale
    @State private var presented: AppNotice?

    var body: some View {
        let notices = app.notices
        List {
            if !notices.isEmpty {
                Section {
                    ForEach(notices) { notice in
                        Button {
                            presented = notice
                        } label: {
                            row(notice)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if notices.isEmpty {
                unavailable
            }
        }
        .globalNotice()
        .navigationTitle(L10n.Notices.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            do {
                try await app.loadNotices()
            } catch where !error.isRequestCancellation {
                if !app.notices.isEmpty {
                    toastCenter.showError(error, locale: locale)
                }
            } catch {}
        }
        .noticeDetail($presented)
    }

    @ViewBuilder
    private var unavailable: some View {
        switch app.noticeStore.phase {
        case .loading:
            ProgressView()
        case .loaded:
            ContentUnavailableView(L10n.Notices.empty, systemImage: "megaphone")
        case .failed:
            ContentUnavailableView {
                Label(L10n.Notices.loadFailed, systemImage: "exclamationmark.triangle")
            } actions: {
                Button(L10n.Common.retry) {
                    Task { try? await app.loadNotices() }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func row(_ notice: AppNotice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            NoticeIcon(severity: notice.severity)
                .font(.body)
                .frame(minWidth: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: notice.title.text(locale: locale))
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                if let publishedAt = notice.publishedAt {
                    Text(verbatim: publishedAt.noticeTime(locale: locale))
                        .font(AppTypography.detail)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
