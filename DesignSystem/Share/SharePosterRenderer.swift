import CoreTransferable
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RenderedShareImage {
    let image: UIImage
    let pngData: Data

    init(image: UIImage, pngData: Data) {
        self.image = image
        self.pngData = pngData
    }

    init?(image: UIImage) {
        guard let pngData = image.pngData() else {
            return nil
        }

        self.init(image: image, pngData: pngData)
    }
}

enum SharePosterRenderer {
    private static let renderScale: CGFloat = 2

    @MainActor
    static func image<Card: View>(
        options: SharePosterOptions = SharePosterOptions(),
        link: URL? = nil,
        locale: Locale,
        colorScheme: ColorScheme,
        @ViewBuilder card: () -> Card
    ) -> RenderedShareImage? {
        renderUIImage(
            options: options,
            link: link,
            locale: locale,
            colorScheme: colorScheme,
            card: card
        ).flatMap(RenderedShareImage.init(image:))
    }

    @MainActor
    static func render<Card: View>(
        options: SharePosterOptions = SharePosterOptions(),
        link: URL? = nil,
        locale: Locale,
        colorScheme: ColorScheme,
        @ViewBuilder card: () -> Card
    ) async -> RenderedShareImage? {
        guard !Task.isCancelled,
              let uiImage = renderUIImage(
                  options: options,
                  link: link,
                  locale: locale,
                  colorScheme: colorScheme,
                  card: card
              ),
              let cgImage = uiImage.cgImage else {
            return nil
        }

        guard !Task.isCancelled else {
            return nil
        }

        let scale = renderScale
        let pngData = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard !Task.isCancelled else { return nil }
            return UIImage(cgImage: cgImage, scale: scale, orientation: .up).pngData()
        }.value

        guard !Task.isCancelled, let pngData else {
            return nil
        }

        return RenderedShareImage(image: uiImage, pngData: pngData)
    }

    @MainActor
    private static func renderUIImage<Card: View>(
        options: SharePosterOptions,
        link: URL?,
        locale: Locale,
        colorScheme: ColorScheme,
        @ViewBuilder card: () -> Card
    ) -> UIImage? {
        let size = options.format.renderSize
        let content = card()
            .frame(width: size.width, height: size.height)
            .environment(\.sharePosterFormat, options.format)
            .environment(\.sharePosterQRCodeURL, options.showsQRCode ? link : nil)
            .environment(\.colorScheme, options.appearance.resolvedColorScheme(system: colorScheme))
            .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(size)
        renderer.scale = renderScale
        return renderer.uiImage
    }
}

struct ShareImageFile: Transferable {
    let pngData: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { image in
            image.pngData
        }
    }
}

enum SharePhotoLibraryWriter {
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
                    continuation.resume(throwing: ShareImageSaveError.failed)
                }
            }
        }
    }
}

struct ShareImageSaveAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let showsSettingsButton: Bool

    static func photoAuthorization(status: PHAuthorizationStatus, locale: Locale) -> ShareImageSaveAlert {
        switch status {
        case .denied:
            ShareImageSaveAlert(
                title: L10n.SharePoster.photoAccessOffTitle(locale: locale),
                message: L10n.SharePoster.photoAccessOffMessage(locale: locale),
                showsSettingsButton: true
            )
        case .restricted:
            ShareImageSaveAlert(
                title: L10n.SharePoster.photoAccessRestrictedTitle(locale: locale),
                message: L10n.SharePoster.photoAccessRestrictedMessage(locale: locale),
                showsSettingsButton: false
            )
        default:
            ShareImageSaveAlert(
                title: L10n.SharePoster.photoAccessNeededTitle(locale: locale),
                message: L10n.SharePoster.photoAccessNeededMessage(locale: locale),
                showsSettingsButton: false
            )
        }
    }
}

enum ShareImageSaveError: LocalizedError {
    case failed

    var errorDescription: String? {
        L10n.SharePoster.saveFailed(locale: AppLocale.current)
    }
}
