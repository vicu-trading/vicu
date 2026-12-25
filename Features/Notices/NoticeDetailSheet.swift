import SwiftUI

extension EnvironmentValues {
    @Entry var noticeSourceDismiss: DismissAction?
}

extension View {
    func noticeDetail(_ presented: Binding<AppNotice?>) -> some View {
        modifier(NoticePresentation(presented: presented))
    }
}

private struct NoticePresentation: ViewModifier {
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.noticeSourceDismiss) private var dismissSource
    @Binding var presented: AppNotice?
    @State private var pending: (URL, NoticeScope, AppNotice)?

    func body(content: Content) -> some View {
        content
            .sheet(item: $presented, onDismiss: {
                defer { pending = nil }
                guard let (url, scope, notice) = pending, let app,
                      app.noticeScope == scope, app.notices.contains(notice), !app.isOAuthAuthorizing else { return }
                dismissSource?()
                app.showsBrokerManager = false
                app.handleDeepLink(url)
            }) { notice in
                NoticeDetailSheet(notice: notice) { url in
                    guard let scope = app?.noticeScope else { return }
                    pending = (url, scope, notice)
                    presented = nil
                }
                .onChange(of: app?.noticeScope) { _, _ in presented = nil }
                .onChange(of: app?.notices.first { $0.id == notice.id }, initial: true) { _, current in
                    if presented != nil { presented = current }
                }
            }
    }
}

private struct NoticeDetailSheet: View {
    let notice: AppNotice
    let navigate: (URL) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Notices.title,
            minHeight: 260,
            fallbackHeight: 360,
            allowsLargeDetent: true
        ) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: notice.title.text(locale: locale))
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                if let publishedAt = notice.publishedAt {
                    Text(verbatim: L10n.Notices.published(publishedAt.noticeTime(locale: locale), locale: locale))
                        .font(AppTypography.detail)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }

                let message = notice.body.text(locale: locale)
                if !message.isEmpty {
                    Text(verbatim: message)
                        .font(.body)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                }

                NoticeLinkButton(notice: notice, navigate: navigate)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .inAppWebSheet()
    }
}

struct NoticeLinkButton: View {
    let notice: AppNotice
    var navigate: ((URL) -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale

    var body: some View {
        if let link = notice.link(locale: locale, opensAppPages: app.credentialGateState == .unlocked) {
            Button {
                guard app.notices.contains(notice) else { return }
                switch link {
                case .web(let url):
                    openURL(url)
                case .app(let url):
                    if let navigate { navigate(url) } else { app.handleDeepLink(url) }
                }
            } label: {
                let title = Text(verbatim: notice.linkTitle.text(locale: locale))
                    .fixedSize(horizontal: false, vertical: true)
                if navigate == nil {
                    title
                        .font(AppTypography.control)
                        .foregroundStyle(.primary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                } else {
                    title
                        .font(.headline)
                        .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(AppTheme.ColorToken.actionPrimary, in: RoundedRectangle(cornerRadius: 26))
                        .contentShape(Rectangle())
                }
            }
            .padding(.top, navigate == nil ? 0 : 20)
            .buttonStyle(AppSheetPressButtonStyle())
            .accessibilityIdentifier("notice.link")
        }
    }
}

struct NoticeIcon: View {
    let severity: AppNotice.Severity

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(tint)
            .accessibilityLabel(severity == .critical ? Text("notices.critical") : Text("notices.warning"))
            .accessibilityHidden(severity == .info)
    }

    private var symbol: String {
        switch severity {
        case .info: AppIcon.Notice.info
        case .warning: AppIcon.Notice.warning
        case .critical: AppIcon.Notice.critical
        }
    }

    private var tint: Color {
        switch severity {
        case .info: AppTheme.ColorToken.noticeInfo
        case .warning: AppTheme.ColorToken.noticeWarning
        case .critical: AppTheme.ColorToken.noticeCritical
        }
    }
}

extension Date {
    func noticeTime(locale: Locale) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute().locale(locale)
        if !Calendar.current.isDate(self, equalTo: .now, toGranularity: .year) {
            style = style.year()
        }
        return formatted(style)
    }
}
