import CoreImage.CIFilterBuiltins
import CoreTransferable
import Photos
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct AssetRenderedShareImage {
    let image: UIImage
    let pngData: Data

    init?(image: UIImage) {
        guard let pngData = image.pngData() else {
            return nil
        }

        self.image = image
        self.pngData = pngData
    }
}

enum AssetSharePhotoLibraryWriter {
    static func requestAddAuthorization() async -> PHAuthorizationStatus {
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch currentStatus {
        case .authorized, .limited:
            return currentStatus
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                    continuation.resume(returning: status)
                }
            }
        case .denied, .restricted:
            return currentStatus
        @unknown default:
            return currentStatus
        }
    }

    static func writePNGData(_ imageData: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = UTType.png.identifier
                request.addResource(with: .photo, data: imageData, options: options)
            } completionHandler: { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: AssetShareSaveError.failed)
                }
            }
        }
    }
}

struct AssetShareSaveAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let showsSettingsButton: Bool

    static func photoAuthorization(status: PHAuthorizationStatus, locale: Locale) -> AssetShareSaveAlert {
        switch status {
        case .denied:
            AssetShareSaveAlert(
                title: L10n.AssetPositionShare.photoAccessOffTitle(locale: locale),
                message: L10n.AssetPositionShare.photoAccessOffMessage(locale: locale),
                showsSettingsButton: true
            )
        case .restricted:
            AssetShareSaveAlert(
                title: L10n.AssetPositionShare.photoAccessRestrictedTitle(locale: locale),
                message: L10n.AssetPositionShare.photoAccessRestrictedMessage(locale: locale),
                showsSettingsButton: false
            )
        default:
            AssetShareSaveAlert(
                title: L10n.AssetPositionShare.photoAccessNeededTitle(locale: locale),
                message: L10n.AssetPositionShare.photoAccessNeededMessage(locale: locale),
                showsSettingsButton: false
            )
        }
    }
}

enum AssetShareSaveError: LocalizedError {
    case failed

    var errorDescription: String? {
        L10n.AssetPositionShare.saveFailed(locale: AppLocale.current)
    }
}

struct AssetShareImage: Transferable {
    let pngData: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { image in
            image.pngData
        }
    }
}

enum AssetShareButtonProminence {
    case primary
    case secondary
}

struct AssetShareButtonLabel: View {
    let title: String
    let systemImage: String
    let isEnabled: Bool
    var prominence: AssetShareButtonProminence = .secondary

    var body: some View {
        label
            .modifier(AssetShareButtonSurface(isEnabled: isEnabled, prominence: prominence))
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

private struct AssetShareButtonSurface: ViewModifier {
    let isEnabled: Bool
    let prominence: AssetShareButtonProminence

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

struct ShareCardStyle {
    let backgroundColors: [Color]
    let primaryText: Color
    let secondaryText: Color
    let tertiaryText: Color
    let badgeText: Color
    let badgeBackground: Color
    let pillBackground: Color
    let metricTitleText: Color
    let metricBackground: Color
    let metricBorder: Color
    let divider: Color
    let ambientGlowOpacity: Double
    let dotGridColor: Color
    let dotGridOpacity: Double
    let chartGrid: Color
    let chartHighlight: Color
    let chartFillOpacity: Double

    init(colorScheme: ColorScheme) {
        switch colorScheme {
        case .light:
            self.init(
                backgroundColors: [
                    Color(red: 0.992, green: 0.993, blue: 0.996),
                    Color(red: 0.957, green: 0.961, blue: 0.969)
                ],
                primaryText: Color(red: 0.060, green: 0.065, blue: 0.075),
                secondaryText: Color(red: 0.310, green: 0.330, blue: 0.360),
                tertiaryText: Color(red: 0.480, green: 0.500, blue: 0.530),
                badgeText: Color(red: 0.250, green: 0.270, blue: 0.300),
                badgeBackground: Color.black.opacity(0.055),
                pillBackground: Color.white.opacity(0.76),
                metricTitleText: Color(red: 0.450, green: 0.470, blue: 0.505),
                metricBackground: Color.white.opacity(0.78),
                metricBorder: Color.black.opacity(0.065),
                divider: Color.black.opacity(0.075),
                ambientGlowOpacity: 0.085,
                dotGridColor: Color.black,
                dotGridOpacity: 0.055,
                chartGrid: Color.black.opacity(0.055),
                chartHighlight: Color.white.opacity(0.82),
                chartFillOpacity: 0.16
            )
        case .dark:
            self.init(
                backgroundColors: [
                    Color(red: 0.072, green: 0.076, blue: 0.086),
                    Color(red: 0.024, green: 0.026, blue: 0.032)
                ],
                primaryText: .white,
                secondaryText: .white.opacity(0.76),
                tertiaryText: .white.opacity(0.42),
                badgeText: .white.opacity(0.76),
                badgeBackground: .white.opacity(0.09),
                pillBackground: .white.opacity(0.075),
                metricTitleText: .white.opacity(0.48),
                metricBackground: .white.opacity(0.065),
                metricBorder: .white.opacity(0.085),
                divider: .white.opacity(0.09),
                ambientGlowOpacity: 0.14,
                dotGridColor: .white,
                dotGridOpacity: 0.07,
                chartGrid: .white.opacity(0.055),
                chartHighlight: .white.opacity(0.22),
                chartFillOpacity: 0.18
            )
        @unknown default:
            self.init(colorScheme: .dark)
        }
    }

    private init(
        backgroundColors: [Color],
        primaryText: Color,
        secondaryText: Color,
        tertiaryText: Color,
        badgeText: Color,
        badgeBackground: Color,
        pillBackground: Color,
        metricTitleText: Color,
        metricBackground: Color,
        metricBorder: Color,
        divider: Color,
        ambientGlowOpacity: Double,
        dotGridColor: Color,
        dotGridOpacity: Double,
        chartGrid: Color,
        chartHighlight: Color,
        chartFillOpacity: Double
    ) {
        self.backgroundColors = backgroundColors
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.tertiaryText = tertiaryText
        self.badgeText = badgeText
        self.badgeBackground = badgeBackground
        self.pillBackground = pillBackground
        self.metricTitleText = metricTitleText
        self.metricBackground = metricBackground
        self.metricBorder = metricBorder
        self.divider = divider
        self.ambientGlowOpacity = ambientGlowOpacity
        self.dotGridColor = dotGridColor
        self.dotGridOpacity = dotGridOpacity
        self.chartGrid = chartGrid
        self.chartHighlight = chartHighlight
        self.chartFillOpacity = chartFillOpacity
    }
}

struct ShareCardBackground: View {
    let accentTint: Color
    let style: ShareCardStyle

    var body: some View {
        ZStack {
            LinearGradient(
                colors: style.backgroundColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    accentTint.opacity(style.ambientGlowOpacity),
                    accentTint.opacity(style.ambientGlowOpacity * 0.32),
                    .clear
                ],
                center: UnitPoint(x: 0.92, y: 0.14),
                startRadius: 10,
                endRadius: 360
            )

            Canvas { context, size in
                let spacing: CGFloat = 24
                let radius: CGFloat = 1.25
                let focal = CGPoint(x: size.width * 0.88, y: size.height * 0.22)
                let maxDistance = hypot(size.width * 0.72, size.height * 0.56)

                var y = spacing * 0.5
                while y < size.height {
                    var x = spacing * 0.5
                    while x < size.width {
                        let distance = hypot(x - focal.x, y - focal.y)
                        let normalized = max(0, 1 - distance / maxDistance)
                        let falloff = normalized * normalized
                        if falloff > 0.02 {
                            let rect = CGRect(
                                x: x - radius,
                                y: y - radius,
                                width: radius * 2,
                                height: radius * 2
                            )
                            context.fill(
                                Path(ellipseIn: rect),
                                with: .color(style.dotGridColor.opacity(style.dotGridOpacity * falloff))
                            )
                        }
                        x += spacing
                    }
                    y += spacing
                }
            }
        }
    }
}

enum ShareQRCodeRenderer {
    private static let context = CIContext()

    static func moduleImage(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return context.createCGImage(output, from: output.extent)
    }

    static func moduleSide(moduleCount: Int, size: CGFloat, displayScale: CGFloat) -> CGFloat {
        guard moduleCount > 0, displayScale > 0 else { return 0 }
        let modulesWithQuietZone = CGFloat(moduleCount + 4)
        return (size * displayScale / modulesWithQuietZone).rounded(.down) / displayScale
    }
}

struct ShareQRCodeView: View {
    let url: URL
    var size: CGFloat = 60
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let image = ShareQRCodeRenderer.moduleImage(for: url) {
            let side = ShareQRCodeRenderer.moduleSide(
                moduleCount: image.width,
                size: size,
                displayScale: displayScale
            ) * CGFloat(image.width)
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: side, height: side)
                .frame(width: size, height: size)
                .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct ShareCardFooter: View {
    let timestampText: String
    let style: ShareCardStyle
    var qrURL: URL? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 7) {
                VicuBrandMark()
                    .frame(width: 19, height: 19)

                Text(verbatim: "@Vicu")
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .foregroundStyle(style.primaryText)
            }

            Spacer()

            Text(timestampText)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(style.tertiaryText)
                .lineLimit(1)

            if let qrURL {
                ShareQRCodeView(url: qrURL)
            }
        }
    }
}

struct ShareCardMetricColumn: View {
    let title: String
    let value: String
    var valueTint: Color? = nil
    let style: ShareCardStyle
    var verticalPadding: CGFloat = 13
    var horizontalPadding: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(style.metricTitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(value)
                .font(.system(size: 17, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueTint ?? style.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.56)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, horizontalPadding)
    }
}

struct SharePosterSheet<Header: View, ToolbarActions: View>: View {
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    let title: LocalizedStringKey
    let previewAccessibility: LocalizedStringKey
    let sharePreviewTitle: String
    let aspectRatio: CGFloat
    let contentMaxWidth: CGFloat
    let topPadding: CGFloat
    let renderTriggerID: String
    let copyURL: URL?
    let render: @MainActor () async -> AssetRenderedShareImage?
    @ViewBuilder let header: (_ isSavingImage: Bool) -> Header
    @ViewBuilder let toolbarActions: (_ isSavingImage: Bool) -> ToolbarActions

    @State private var renderedImage: AssetRenderedShareImage?
    @State private var hasRenderFailed = false
    @State private var renderAttempt = 0
    @State private var isSavingImage = false
    @State private var didSaveImage = false
    @State private var copiedLinkCount = 0
    @State private var showsCopiedLink = false
    @State private var saveAlert: AssetShareSaveAlert?

    init(
        title: LocalizedStringKey,
        previewAccessibility: LocalizedStringKey,
        sharePreviewTitle: String,
        aspectRatio: CGFloat,
        contentMaxWidth: CGFloat = 370,
        topPadding: CGFloat = 12,
        renderTriggerID: String,
        copyURL: URL? = nil,
        render: @escaping @MainActor () async -> AssetRenderedShareImage?,
        @ViewBuilder header: @escaping (_ isSavingImage: Bool) -> Header,
        @ViewBuilder toolbarActions: @escaping (_ isSavingImage: Bool) -> ToolbarActions
    ) {
        self.title = title
        self.previewAccessibility = previewAccessibility
        self.sharePreviewTitle = sharePreviewTitle
        self.aspectRatio = aspectRatio
        self.contentMaxWidth = contentMaxWidth
        self.topPadding = topPadding
        self.renderTriggerID = renderTriggerID
        self.copyURL = copyURL
        self.render = render
        self.header = header
        self.toolbarActions = toolbarActions
    }

    init(
        title: LocalizedStringKey,
        previewAccessibility: LocalizedStringKey,
        sharePreviewTitle: String,
        aspectRatio: CGFloat,
        contentMaxWidth: CGFloat = 370,
        topPadding: CGFloat = 12,
        renderTriggerID: String,
        copyURL: URL? = nil,
        render: @escaping @MainActor () async -> AssetRenderedShareImage?,
        @ViewBuilder header: @escaping (_ isSavingImage: Bool) -> Header
    ) where ToolbarActions == EmptyView {
        self.init(
            title: title,
            previewAccessibility: previewAccessibility,
            sharePreviewTitle: sharePreviewTitle,
            aspectRatio: aspectRatio,
            contentMaxWidth: contentMaxWidth,
            topPadding: topPadding,
            renderTriggerID: renderTriggerID,
            copyURL: copyURL,
            render: render,
            header: header,
            toolbarActions: { _ in EmptyView() }
        )
    }

    init(
        title: LocalizedStringKey,
        previewAccessibility: LocalizedStringKey,
        sharePreviewTitle: String,
        aspectRatio: CGFloat,
        contentMaxWidth: CGFloat = 370,
        topPadding: CGFloat = 12,
        renderTriggerID: String,
        copyURL: URL? = nil,
        render: @escaping @MainActor () async -> AssetRenderedShareImage?,
        @ViewBuilder toolbarActions: @escaping (_ isSavingImage: Bool) -> ToolbarActions
    ) where Header == EmptyView {
        self.init(
            title: title,
            previewAccessibility: previewAccessibility,
            sharePreviewTitle: sharePreviewTitle,
            aspectRatio: aspectRatio,
            contentMaxWidth: contentMaxWidth,
            topPadding: topPadding,
            renderTriggerID: renderTriggerID,
            copyURL: copyURL,
            render: render,
            header: { _ in EmptyView() },
            toolbarActions: toolbarActions
        )
    }

    init(
        title: LocalizedStringKey,
        previewAccessibility: LocalizedStringKey,
        sharePreviewTitle: String,
        aspectRatio: CGFloat,
        contentMaxWidth: CGFloat = 370,
        topPadding: CGFloat = 12,
        renderTriggerID: String,
        copyURL: URL? = nil,
        render: @escaping @MainActor () async -> AssetRenderedShareImage?
    ) where Header == EmptyView, ToolbarActions == EmptyView {
        self.init(
            title: title,
            previewAccessibility: previewAccessibility,
            sharePreviewTitle: sharePreviewTitle,
            aspectRatio: aspectRatio,
            contentMaxWidth: contentMaxWidth,
            topPadding: topPadding,
            renderTriggerID: renderTriggerID,
            copyURL: copyURL,
            render: render,
            header: { _ in EmptyView() },
            toolbarActions: { _ in EmptyView() }
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    header(isSavingImage)
                    preview
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, topPadding)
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
            .task(id: "\(renderTriggerID)-\(renderAttempt)") {
                await Task.yield()
                guard !Task.isCancelled else {
                    return
                }

                await renderShareImage()
            }
            .alert(item: $saveAlert) { alert in
                if alert.showsSettingsButton {
                    Alert(
                        title: Text(alert.title),
                        message: Text(alert.message),
                        primaryButton: .default(Text(L10n.AssetPositionShare.openSettings(locale: locale))) {
                            openAppSettings()
                        },
                        secondaryButton: .cancel()
                    )
                } else {
                    Alert(
                        title: Text(alert.title),
                        message: Text(alert.message),
                        dismissButton: .default(Text(L10n.AssetPositionShare.ok(locale: locale)))
                    )
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if copyURL != nil || ToolbarActions.self != EmptyView.self {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        if let copyURL {
                            Button {
                                UIPasteboard.general.string = copyURL.absoluteString
                                copiedLinkCount += 1
                                showsCopiedLink = true
                                AccessibilityNotification.Announcement(
                                    L10n.string("theme_share.link_copied", locale: locale)
                                ).post()
                            } label: {
                                Image(systemName: showsCopiedLink ? "checkmark" : "link")
                                    .foregroundStyle(.primary)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .tint(.primary)
                            .accessibilityLabel(L10n.string("theme_share.copy_link", locale: locale))
                        }
                        if ToolbarActions.self != EmptyView.self {
                            toolbarActions(isSavingImage)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton()
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .presentationBackground(.thinMaterial)
            .sensoryFeedback(.success, trigger: didSaveImage) { _, saved in saved }
            .sensoryFeedback(.success, trigger: copiedLinkCount)
            .task(id: copiedLinkCount) {
                guard showsCopiedLink else { return }
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                showsCopiedLink = false
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let renderedImage {
            Image(uiImage: renderedImage.image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.16))
                }
                .frame(maxWidth: contentMaxWidth)
                .accessibilityLabel(previewAccessibility)
        } else if hasRenderFailed {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .aspectRatio(aspectRatio, contentMode: .fit)
                .overlay {
                    ContentUnavailableView {
                        Label(L10n.AssetPositionShare.renderFailed, systemImage: "photo.badge.exclamationmark")
                    } actions: {
                        Button(L10n.Common.retry) {
                            renderAttempt += 1
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: contentMaxWidth)
        } else {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .aspectRatio(aspectRatio, contentMode: .fit)
                .overlay {
                    ProgressView()
                }
                .frame(maxWidth: contentMaxWidth)
        }
    }

    @ViewBuilder
    private var shareActions: some View {
        Group {
            if let renderedImage {
                HStack(spacing: 12) {
                    Button {
                        saveImage(renderedImage)
                    } label: {
                        AssetShareButtonLabel(
                            title: saveButtonTitle,
                            systemImage: didSaveImage ? "checkmark" : "square.and.arrow.down",
                            isEnabled: !isSavingImage,
                            prominence: .secondary
                        )
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(isSavingImage)

                    ShareLink(
                        item: AssetShareImage(pngData: renderedImage.pngData),
                        preview: SharePreview(
                            sharePreviewTitle,
                            image: Image(uiImage: renderedImage.image)
                        )
                    ) {
                        AssetShareButtonLabel(
                            title: L10n.AssetPositionShare.share(locale: locale),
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
                    AssetShareButtonLabel(
                        title: L10n.string("common.retry", locale: locale),
                        systemImage: "arrow.clockwise",
                        isEnabled: true,
                        prominence: .primary
                    )
                }
                .buttonStyle(AppSheetPressButtonStyle())
            } else {
                AssetShareButtonLabel(
                    title: L10n.AssetPositionShare.preparingImage(locale: locale),
                    systemImage: "photo",
                    isEnabled: false
                )
            }
        }
        .frame(maxWidth: contentMaxWidth)
    }

    @MainActor
    private func renderShareImage() async {
        didSaveImage = false
        hasRenderFailed = false
        renderedImage = nil
        let image = await render()
        guard !Task.isCancelled else { return }
        if let image {
            renderedImage = image
        } else {
            hasRenderFailed = true
        }
    }

    private func saveImage(_ renderedImage: AssetRenderedShareImage) {
        Task {
            await saveImageToPhotoLibrary(renderedImage)
        }
    }

    @MainActor
    private func saveImageToPhotoLibrary(_ renderedImage: AssetRenderedShareImage) async {
        guard !isSavingImage else {
            return
        }

        let savingTrigger = renderTriggerID
        isSavingImage = true
        didSaveImage = false
        defer { isSavingImage = false }

        let authorizationStatus = await AssetSharePhotoLibraryWriter.requestAddAuthorization()
        guard authorizationStatus == .authorized || authorizationStatus == .limited else {
            saveAlert = .photoAuthorization(status: authorizationStatus, locale: locale)
            return
        }

        do {
            try await AssetSharePhotoLibraryWriter.writePNGData(renderedImage.pngData)
            didSaveImage = renderTriggerID == savingTrigger
        } catch {
            toastCenter.showErrorMessage(L10n.AssetPositionShare.saveFailed(locale: locale))
        }
    }

    private var saveButtonTitle: String {
        if isSavingImage {
            return L10n.AssetPositionShare.saving(locale: locale)
        }

        if didSaveImage {
            return L10n.AssetPositionShare.saved(locale: locale)
        }

        return L10n.AssetPositionShare.save(locale: locale)
    }

    private func openAppSettings() {
        guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else {
            return
        }

        UIApplication.shared.open(settingsURL)
    }
}
