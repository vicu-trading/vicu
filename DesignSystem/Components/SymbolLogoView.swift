import Nuke
import NukeUI
import SwiftUI

struct SymbolLogoView: View {
    let symbol: String
    let size: CGFloat
    var assetClass: String? = nil
    var assetCategory: PositionAssetCategory? = nil

    private static let imageProcessors: [any ImageProcessing] = [
        ImageProcessors.Resize(
            size: CGSize(width: 120, height: 120),
            unit: .pixels,
            contentMode: .aspectFit
        )
    ]

    private struct LogoLoadKey: Equatable {
        let symbol: String?
        let canBrowse: Bool
    }

    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let logoSymbol = SymbolLogoStore.logoSymbol(
            for: symbol,
            assetClass: assetClass,
            assetCategory: assetCategory
        )

        Group {
            if let logoSymbol, let logo = app.symbolLogos.logo(for: logoSymbol) {
                logoImage(symbol: logoSymbol, url: logo.url(for: colorScheme))
            } else {
                generatedBadge
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: LogoLoadKey(symbol: logoSymbol, canBrowse: app.canBrowseMarkets)) {
            if let logoSymbol, app.canBrowseMarkets {
                app.symbolLogos.load(logoSymbol)
            }
        }
    }

    private func logoImage(symbol: String, url: URL) -> some View {
        LazyImage(request: ImageRequest(url: url, processors: Self.imageProcessors)) { state in
            if let image = state.image {
                logoContainer {
                    image
                        .resizable()
                        .scaledToFill()
                }
            } else {
                generatedBadge
            }
        }
        .onCompletion { result in
            if case .success(let response) = result, response.request.url == url {
                SymbolBrandColorStore.shared.ingestAsync(
                    symbol: symbol,
                    image: response.image,
                    source: url.absoluteString
                )
            }
        }
    }

    private func logoContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: size, height: size)
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(logoShape)
    }

    private var generatedBadge: some View {
        ZStack {
            logoShape
                .fill(materialBacking)

            Text(symbolMark)
                .font(.system(size: symbolMarkFontSize, weight: .black, design: .rounded))
                .foregroundStyle(.primary.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .padding(.horizontal, symbolMarkHorizontalPadding)
        }
        .frame(width: size, height: size)
        .overlay {
            logoShape
                .strokeBorder(Color(.separator).opacity(borderOpacity), lineWidth: max(0.7, size * 0.014))
        }
    }

    private var logoShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
    }

    private var materialBacking: Color {
        colorScheme == .light ? Color(.systemFill).opacity(0.46) : Color(.secondarySystemFill).opacity(0.70)
    }

    private var borderOpacity: Double {
        colorScheme == .light ? 0.22 : 0.16
    }

    private var normalizedSymbol: String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var symbolMark: String {
        let primarySymbol = normalizedSymbol
            .split { character in
                character == "." || character == "/" || character == "-"
            }
            .first
            .map(String.init) ?? normalizedSymbol
        let compactSymbol = primarySymbol.filter { character in
            character.isLetter || character.isNumber
        }
        let fallbackSymbol = normalizedSymbol.filter { character in
            character.isLetter || character.isNumber
        }
        let mark = compactSymbol.isEmpty ? fallbackSymbol : compactSymbol

        guard !mark.isEmpty else {
            return "?"
        }

        return mark.count <= 4 ? mark : String(mark.prefix(4))
    }

    private var symbolMarkFontSize: CGFloat {
        switch symbolMark.count {
        case 0...2:
            max(10, size * 0.34)
        case 3:
            max(9, size * 0.29)
        default:
            max(8, size * 0.26)
        }
    }

    private var symbolMarkHorizontalPadding: CGFloat {
        switch symbolMark.count {
        case 0...2:
            max(3, size * 0.10)
        case 3:
            max(3, size * 0.08)
        default:
            max(2, size * 0.06)
        }
    }
}
