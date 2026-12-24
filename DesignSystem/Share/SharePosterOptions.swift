import SwiftUI

enum SharePosterAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    func resolvedColorScheme(system: ColorScheme) -> ColorScheme {
        switch self {
        case .system: system
        case .light: .light
        case .dark: .dark
        }
    }
}

enum SharePosterFormat: String, CaseIterable, Identifiable, Sendable {
    case portrait
    case landscape

    var id: String { rawValue }

    var title: String {
        switch self {
        case .portrait: "3:4"
        case .landscape: "16:9"
        }
    }

    var renderSize: CGSize {
        switch self {
        case .portrait: CGSize(width: 600, height: 800)
        case .landscape: CGSize(width: 960, height: 540)
        }
    }

    var aspectRatio: CGFloat {
        renderSize.width / renderSize.height
    }

    var previewMaxWidth: CGFloat {
        switch self {
        case .portrait: 370
        case .landscape: 420
        }
    }

    var cardPadding: CGFloat {
        switch self {
        case .portrait: 36
        case .landscape: 32
        }
    }

    static let landscapeSummaryWidth: CGFloat = 390
    static let landscapeColumnSpacing: CGFloat = 26

    var detailWidth: CGFloat {
        let contentWidth = renderSize.width - cardPadding * 2
        return switch self {
        case .portrait: contentWidth
        case .landscape: contentWidth - Self.landscapeSummaryWidth - Self.landscapeColumnSpacing
        }
    }
}

struct SharePosterOptions: Hashable, Sendable {
    var appearance: SharePosterAppearance = .system
    var format: SharePosterFormat = .portrait
    var showsQRCode = true
}

extension EnvironmentValues {
    @Entry var sharePosterFormat: SharePosterFormat = .portrait
    @Entry var sharePosterQRCodeURL: URL?
    @Entry var shareCardIsSplit = false

    var shareCardStyle: ShareCardStyle {
        ShareCardStyle(colorScheme: colorScheme)
    }
}
