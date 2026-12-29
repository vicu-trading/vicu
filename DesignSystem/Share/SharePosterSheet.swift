import SwiftUI
import UIKit

@Observable
final class SharePosterSession: Identifiable {
    var options = SharePosterOptions()
    var blockedPermission: AppPermission?
    var isSavingImage = false
    var savedKey: AnyHashable?
}

struct SharePosterSheet<Card: View, ContentOptions: View, Header: View>: View {
    @Environment(\.marketColors) private var market
    private struct RenderKey: Hashable {
        let contentID: AnyHashable
        let options: SharePosterOptions
        let localeID: String
        let market: MarketColorMode
        let resolvedColorScheme: ColorScheme
    }

    private struct RenderAttempt: Hashable {
        let key: RenderKey
        let count: Int
    }

    private struct RenderedPoster {
        let key: RenderKey
        let image: RenderedShareImage
    }

    private struct SelectionFeedbackKey: Hashable {
        let contentID: AnyHashable
        let options: SharePosterOptions
    }

    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(AppPermissionCenter.self) private var permissions
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale

    private let title: LocalizedStringKey
    private let previewAccessibility: LocalizedStringKey
    private let sharePreviewTitle: String
    private let contentID: AnyHashable
    private let showsHeader: Bool
    private let link: (Locale) -> URL?
    private let card: @MainActor () async -> Card?
    private let contentOptions: ContentOptions
    private let header: Header

    @Bindable private var session: SharePosterSession

    private var options: SharePosterOptions { session.options }
    private var didSaveImage: Bool { session.savedKey == AnyHashable(renderKey) }

    @State private var renderedPoster: RenderedPoster?
    @State private var hasRenderFailed = false
    @State private var renderAttempt = 0
    @State private var copiedLinkCount = 0
    @State private var showsCopiedLink = false
    @State private var showsPhotosRestricted = false
    @State private var headerHeight: CGFloat = 0

    init(
        session: SharePosterSession,
        title: LocalizedStringKey,
        previewAccessibility: LocalizedStringKey,
        sharePreviewTitle: String,
        contentID: some Hashable,
        showsHeader: Bool = Header.self != EmptyView.self,
        link: @escaping (Locale) -> URL? = VicuDeepLink.webHomeURL(locale:),
        card: @escaping @MainActor () async -> Card?,
        @ViewBuilder contentOptions: () -> ContentOptions = { EmptyView() },
        @ViewBuilder header: () -> Header = { EmptyView() }
    ) {
        self.session = session
        self.title = title
        self.previewAccessibility = previewAccessibility
        self.sharePreviewTitle = sharePreviewTitle
        self.contentID = AnyHashable(contentID)
        self.showsHeader = showsHeader
        self.link = link
        self.card = card
        self.contentOptions = contentOptions()
        self.header = header()
    }

    private var renderKey: RenderKey {
        RenderKey(
            contentID: contentID,
            options: options,
            localeID: locale.identifier,
            market: market,
            resolvedColorScheme: options.appearance.resolvedColorScheme(system: colorScheme)
        )
    }

    private var currentRenderedImage: RenderedShareImage? {
        renderedPoster?.key == renderKey ? renderedPoster?.image : nil
    }

    private var displayedStaleImage: UIImage? {
        guard !hasRenderFailed,
              let renderedPoster,
              renderedPoster.key.market == market,
              renderedPoster.key.options.format == options.format else {
            return nil
        }
        return renderedPoster.image.image
    }

    private var contentMaxWidth: CGFloat {
        options.format.previewMaxWidth
    }

    private var sheetHeight: CGFloat {
        showsHeader ? 768 : 720
    }

    var body: some View {
        let activeKey = renderKey

        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    if showsHeader {
                        header
                            .frame(maxWidth: contentMaxWidth)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                            .disabled(session.isSavingImage)
                    }
                    preview
                        .containerRelativeFrame(.vertical) { height, _ in
                            let headerSpace = showsHeader ? headerHeight + 16 : 0
                            return max(200, height - headerSpace - 28)
                        }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.clear)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                shareActions
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }
            .task(id: RenderAttempt(key: activeKey, count: renderAttempt)) {
                await Task.yield()
                guard !Task.isCancelled else {
                    return
                }

                await renderShareImage(for: activeKey)
            }
            .permissionSheet($session.blockedPermission)
            .alert(
                L10n.SharePoster.photoAccessRestrictedTitle(locale: locale),
                isPresented: $showsPhotosRestricted
            ) {
                Button(L10n.SharePoster.ok(locale: locale), role: .cancel) {}
            } message: {
                Text(L10n.SharePoster.photoAccessRestrictedMessage(locale: locale))
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .verticalBarsDisabled()
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if let url = link(locale) {
                        copyLinkButton(url)
                    }
                    optionsMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton()
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .presentationBackground(.thinMaterial)
            .appFeedback(.selection, trigger: SelectionFeedbackKey(contentID: contentID, options: options))
            .appFeedback(.copied, trigger: copiedLinkCount)
            .task(id: copiedLinkCount) {
                guard showsCopiedLink else { return }
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                showsCopiedLink = false
            }
        }
        .presentationDetents([.height(sheetHeight)])
        .presentationDragIndicator(.visible)
    }

    private func copyLinkButton(_ url: URL) -> some View {
        Button {
            UIPasteboard.general.string = url.absoluteString
            copiedLinkCount += 1
            showsCopiedLink = true
            AccessibilityNotification.Announcement(L10n.SharePoster.linkCopied(locale: locale)).post()
        } label: {
            Label(L10n.SharePoster.copyLink(locale: locale), systemImage: showsCopiedLink ? "checkmark" : "link")
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(L10n.SharePoster.copyLink(locale: locale))
    }

    private var optionsMenu: some View {
        Menu {
            Picker(selection: $session.options.appearance) {
                ForEach(SharePosterAppearance.allCases) { appearance in
                    Text(L10n.SharePoster.appearance(appearance, locale: locale)).tag(appearance)
                }
            } label: {
                Label(L10n.SharePoster.appearanceMenu(locale: locale), systemImage: "circle.lefthalf.filled")
            }
            .pickerStyle(.menu)

            Picker(selection: $session.options.format) {
                ForEach(SharePosterFormat.allCases) { format in
                    Text(verbatim: format.title).tag(format)
                }
            } label: {
                Label(L10n.SharePoster.formatMenu(locale: locale), systemImage: "aspectratio")
            }
            .pickerStyle(.menu)

            contentOptions

            if link(locale) != nil {
                Section {
                    SharePosterToggle(
                        title: L10n.SharePoster.qrCode(locale: locale),
                        systemImage: "qrcode",
                        isOn: $session.options.showsQRCode
                    )
                }
            }
        } label: {
            Label(L10n.SharePoster.optionsMenu(locale: locale), systemImage: "slider.horizontal.3")
                .foregroundStyle(.primary)
        }
        .disabled(session.isSavingImage)
    }

    @ViewBuilder
    private var preview: some View {
        if let renderedImage = currentRenderedImage {
            previewImage(renderedImage.image)
                .accessibilityLabel(previewAccessibility)
        } else if let staleImage = displayedStaleImage {
            previewImage(staleImage)
                .opacity(0.55)
                .overlay {
                    ProgressView()
                }
                .accessibilityLabel(L10n.SharePoster.preparingImage(locale: locale))
        } else if hasRenderFailed {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .aspectRatio(options.format.aspectRatio, contentMode: .fit)
                .overlay {
                    ContentUnavailableView {
                        Label(L10n.SharePoster.renderFailed, systemImage: "photo.badge.exclamationmark")
                    } actions: {
                        Button(L10n.Common.retry) {
                            renderAttempt += 1
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: options.format.renderSize.width)
        } else {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .aspectRatio(options.format.aspectRatio, contentMode: .fit)
                .overlay {
                    ProgressView()
                }
                .frame(maxWidth: options.format.renderSize.width)
                .accessibilityLabel(L10n.SharePoster.preparingImage(locale: locale))
        }
    }

    private func previewImage(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.16))
            }
            .frame(maxWidth: options.format.renderSize.width)
    }

    @ViewBuilder
    private var shareActions: some View {
        Group {
            if let renderedImage = currentRenderedImage {
                HStack(spacing: 12) {
                    Button {
                        saveImage(renderedImage)
                    } label: {
                        SharePosterButtonLabel(
                            title: saveButtonTitle,
                            systemImage: didSaveImage ? "checkmark" : "square.and.arrow.down",
                            isEnabled: !session.isSavingImage,
                            prominence: .secondary
                        )
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(session.isSavingImage || didSaveImage)

                    ShareLink(
                        item: ShareImageFile(pngData: renderedImage.pngData),
                        preview: SharePreview(
                            sharePreviewTitle,
                            image: Image(uiImage: renderedImage.image)
                        )
                    ) {
                        SharePosterButtonLabel(
                            title: L10n.SharePoster.share(locale: locale),
                            systemImage: "square.and.arrow.up",
                            isEnabled: true,
                            prominence: .primary
                        )
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                }
            } else if hasRenderFailed {
                Button {
                    renderAttempt += 1
                } label: {
                    SharePosterButtonLabel(
                        title: L10n.string("common.retry", locale: locale),
                        systemImage: "arrow.clockwise",
                        isEnabled: true,
                        prominence: .primary
                    )
                }
                .buttonStyle(AppSheetPressButtonStyle())
            } else {
                SharePosterButtonLabel(
                    title: L10n.SharePoster.preparingImage(locale: locale),
                    systemImage: "photo",
                    isEnabled: false
                )
            }
        }
        .frame(maxWidth: contentMaxWidth)
    }

    @MainActor
    private func renderShareImage(for key: RenderKey) async {
        hasRenderFailed = false
        if renderedPoster?.key.options.format != key.options.format {
            renderedPoster = nil
        }

        let currentLink = link(locale)
        let currentLocale = locale
        let currentScheme = colorScheme
        let content = await card()
        guard !Task.isCancelled, key == renderKey else { return }

        guard let content else {
            renderedPoster = nil
            hasRenderFailed = true
            return
        }

        let rendered = await SharePosterRenderer.render(
            options: key.options,
            link: currentLink,
            locale: currentLocale,
            colorScheme: currentScheme,
            market: key.market
        ) { content }

        guard !Task.isCancelled, key == renderKey else { return }

        if let rendered {
            renderedPoster = RenderedPoster(key: key, image: rendered)
            hasRenderFailed = false
        } else {
            renderedPoster = nil
            hasRenderFailed = true
        }
    }

    @MainActor
    private func saveImage(_ renderedImage: RenderedShareImage) {
        guard !session.isSavingImage, !didSaveImage else {
            return
        }

        let savingKey = renderKey
        session.isSavingImage = true

        Task {
            await saveImageToPhotoLibrary(renderedImage, savingKey: savingKey)
        }
    }

    @MainActor
    private func saveImageToPhotoLibrary(_ renderedImage: RenderedShareImage, savingKey: RenderKey) async {
        defer { session.isSavingImage = false }

        switch await permissions.request(.photos) {
        case .granted:
            break
        case .declined:
            return
        case .blocked:
            session.blockedPermission = .photos
            return
        case .restricted:
            showsPhotosRestricted = true
            return
        }

        do {
            try await SharePhotoLibraryWriter.writePNGData(renderedImage.pngData)
            session.savedKey = AnyHashable(savingKey)
            AppFeedback.play(.saved)
        } catch {
            AppFeedback.play(.error)
            toastCenter.showErrorMessage(L10n.SharePoster.saveFailed(locale: locale))
        }
    }

    private var saveButtonTitle: String {
        if session.isSavingImage {
            return L10n.SharePoster.saving(locale: locale)
        }

        if didSaveImage {
            return L10n.SharePoster.saved(locale: locale)
        }

        return L10n.SharePoster.save(locale: locale)
    }
}

struct SharePosterToggle: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Label(title, systemImage: systemImage)
        }
        .menuActionDismissBehavior(.disabled)
    }
}

private enum SharePosterButtonProminence {
    case primary
    case secondary
}

private struct SharePosterButtonLabel: View {
    let title: String
    let systemImage: String
    let isEnabled: Bool
    var prominence: SharePosterButtonProminence = .secondary

    var body: some View {
        label
            .modifier(SharePosterButtonSurface(isEnabled: isEnabled, prominence: prominence))
    }

    private var label: some View {
        Label(title, systemImage: systemImage)
            .font(.headline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .foregroundStyle(foregroundColor)
            .contentShape(Capsule())
    }

    private var foregroundColor: Color {
        guard isEnabled else {
            return Color(.tertiaryLabel)
        }
        switch prominence {
        case .primary:
            return AppTheme.ColorToken.actionPrimaryForeground
        case .secondary:
            return .primary
        }
    }
}

private struct SharePosterButtonSurface: ViewModifier {
    let isEnabled: Bool
    let prominence: SharePosterButtonProminence

    func body(content: Content) -> some View {
        switch prominence {
        case .primary:
            content
                .background(
                    isEnabled ? AppTheme.ColorToken.actionPrimary : Color(.tertiarySystemFill),
                    in: Capsule()
                )
        case .secondary:
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(
                        isEnabled ? .regular.interactive() : .regular,
                        in: .capsule
                    )
            } else {
                content
                    .background(Color(.secondarySystemFill), in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color(.separator).opacity(0.22), lineWidth: 0.75)
                    }
            }
        }
    }
}
