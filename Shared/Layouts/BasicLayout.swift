import SwiftUI

enum BasicLayoutStyle {
    case scroll(spacing: CGFloat = AppTheme.Spacing.section, holdsLiveUpdates: Bool = false)
    case reading(spacing: CGFloat)
    case form
    case list
}

enum BasicLayoutTitle {
    case localized(LocalizedStringKey)
    case verbatim(String)
}

struct BasicLayout<TitleAccessory: View, Content: View>: View {
    private let title: BasicLayoutTitle?
    private let titleDisplayMode: NavigationBarItem.TitleDisplayMode
    private let style: BasicLayoutStyle
    private let hasTitleAccessory: Bool
    private let titleAccessory: TitleAccessory
    private let content: Content

    fileprivate init(
        title: BasicLayoutTitle?,
        titleDisplayMode: NavigationBarItem.TitleDisplayMode = .large,
        style: BasicLayoutStyle = .scroll(),
        @ViewBuilder titleAccessory: () -> TitleAccessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.titleDisplayMode = titleDisplayMode
        self.style = style
        self.hasTitleAccessory = TitleAccessory.self != EmptyView.self
        self.titleAccessory = titleAccessory()
        self.content = content()
    }

    init(
        _ title: LocalizedStringKey,
        titleDisplayMode: NavigationBarItem.TitleDisplayMode = .large,
        style: BasicLayoutStyle = .scroll(),
        @ViewBuilder titleAccessory: () -> TitleAccessory,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: .localized(title),
            titleDisplayMode: titleDisplayMode,
            style: style,
            titleAccessory: titleAccessory,
            content: content
        )
    }

    var body: some View {
        contentBody
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .globalNotice()
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .modifier(
                BasicLayoutNavigationTitleModifier(
                    title: title,
                    titleDisplayMode: titleDisplayMode
                )
            )
            .toolbar {
                if hasTitleAccessory {
                    ToolbarItem(placement: .topBarTrailing) {
                        titleAccessory
                    }
                }
            }
    }

    private func scrollContent(spacing: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pagePadding()
            .padding(.top, AppTheme.Spacing.pageTop)
            .padding(.bottom, AppTheme.Spacing.pageBottom)
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch style {
        case .scroll(let spacing, let holdsLiveUpdates):
            Group {
                if holdsLiveUpdates {
                    scrollContent(spacing: spacing)
                        .holdsLiveUpdatesWhileScrolling()
                } else {
                    scrollContent(spacing: spacing)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollContentBackground(.hidden)

        case .reading(let spacing):
            scrollContent(spacing: spacing)
                .preservesFormPosition(anchorsEndOnResize: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollContentBackground(.hidden)

        case .form:
            Form {
                content
            }
            .formStyle(.grouped)
            .readableFormMargins()
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .list:
            content
                .scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct BasicLayoutNavigationTitleModifier: ViewModifier {
    let title: BasicLayoutTitle?
    let titleDisplayMode: NavigationBarItem.TitleDisplayMode

    @ViewBuilder
    func body(content: Content) -> some View {
        switch title {
        case .localized(let key):
            content
                .navigationTitle(key)
                .adaptiveDetailTitle(titleDisplayMode)
        case .verbatim(let text):
            content
                .navigationTitle(Text(verbatim: text))
                .adaptiveDetailTitle(titleDisplayMode)
        case nil:
            content
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

extension BasicLayout where TitleAccessory == EmptyView {
    init(
        style: BasicLayoutStyle = .scroll(),
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: nil,
            titleDisplayMode: .inline,
            style: style,
            titleAccessory: { EmptyView() },
            content: content
        )
    }

    init(
        _ title: LocalizedStringKey,
        titleDisplayMode: NavigationBarItem.TitleDisplayMode = .large,
        style: BasicLayoutStyle = .scroll(),
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: .localized(title),
            titleDisplayMode: titleDisplayMode,
            style: style,
            titleAccessory: { EmptyView() },
            content: content
        )
    }

    init(
        verbatim title: String,
        titleDisplayMode: NavigationBarItem.TitleDisplayMode = .large,
        style: BasicLayoutStyle = .scroll(),
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: .verbatim(title),
            titleDisplayMode: titleDisplayMode,
            style: style,
            titleAccessory: { EmptyView() },
            content: content
        )
    }
}
