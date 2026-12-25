import SwiftUI

struct InteractiveThemeHeatmap: View {
    @Environment(\.marketColors) private var market
    @Environment(\.colorScheme) private var colorScheme
    let members: [ThemeMember]
    let heldSymbols: Set<String>
    let buySignalSymbols: Set<String>
    let onSelectSymbol: (String) -> Void

    @Environment(\.locale) private var locale

    static func height(tileCount: Int) -> CGFloat {
        min(320 + CGFloat(max(tileCount - 12, 0)) * 16, 640)
    }

    private func accessibilityLabel(for tile: ThemeShareTile) -> String {
        var parts = [tile.label, ThemeSharePayload.formattedPercent(tile.changePercent)]
        if tile.isHeld {
            parts.append(L10n.string("markets.theme.held_badge", locale: locale))
        }
        if buySignalSymbols.contains(tile.label.uppercased()) {
            parts.append(L10n.string("markets.theme.buy_signal_badge", locale: locale))
        }
        return parts.joined(separator: ", ")
    }

    private var tiles: [ThemeShareTile] {
        members.compactMap { member in
            guard let quote = member.quote, quote.changePercent.isFinite else {
                return nil
            }
            return ThemeShareTile(
                label: member.symbol,
                changePercent: quote.changePercent,
                isHeld: heldSymbols.contains(member.symbol.uppercased())
            )
        }
        .sorted { lhs, rhs in
            let lhsMove = abs(lhs.changePercent ?? 0)
            let rhsMove = abs(rhs.changePercent ?? 0)
            if lhsMove == rhsMove {
                return lhs.label < rhs.label
            }
            return lhsMove > rhsMove
        }
    }

    var body: some View {
        let activeTiles = tiles
        if !activeTiles.isEmpty {
            GeometryReader { proxy in
                let size = proxy.size
                let rects = SquarifiedTreemapLayout.rects(
                    weights: ThemeSharePayload.weights(for: activeTiles, sizingMode: .byMove),
                    in: size
                )
                let smallest = ThemeSharePayload.smallestMove(in: activeTiles)
                let largest = ThemeSharePayload.largestMove(in: activeTiles)
                let palette = MarketHeatPalette(colorScheme: colorScheme, market: market)

                ZStack(alignment: .topLeading) {
                    ForEach(Array(zip(activeTiles, rects).enumerated()), id: \.element.0.id) { _, pair in
                        let (tile, rect) = pair
                        if rect.width > 1 && rect.height > 1 {
                            Button {
                                onSelectSymbol(tile.label)
                            } label: {
                                ZStack {
                                    Rectangle()
                                        .fill(palette.fill(
                                            changePercent: tile.changePercent,
                                            smallestMove: smallest,
                                            largestMove: largest
                                        ))
                                        .overlay {
                                            Rectangle()
                                                .strokeBorder(palette.separator, lineWidth: 0.75)
                                        }

                                    if rect.width >= 38 && rect.height >= 28 {
                                        VStack(spacing: 1) {
                                            Text(verbatim: tile.label)
                                                .font(.system(size: min(max(rect.width / 5.2, 11), 16), weight: .heavy, design: .rounded))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.82)

                                            if rect.height >= 42 {
                                                Text(ThemeSharePayload.formattedPercent(tile.changePercent))
                                                    .font(.system(size: min(max(rect.width / 6.8, 11), 12), weight: .bold, design: .rounded).monospacedDigit())
                                                    .foregroundStyle(.white.opacity(0.92))
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.82)
                                            }
                                        }
                                        .padding(4)
                                    }

                                    if tile.isHeld || buySignalSymbols.contains(tile.label.uppercased()) {
                                        VStack {
                                            HStack(spacing: 3) {
                                                Spacer()
                                                if buySignalSymbols.contains(tile.label.uppercased()) {
                                                    Circle()
                                                        .fill(Color.white)
                                                        .frame(width: 5, height: 5)
                                                }
                                                if tile.isHeld {
                                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                        .fill(Color.white.opacity(0.92))
                                                        .frame(width: 6, height: 6)
                                                }
                                            }
                                            .padding(5)
                                            Spacer()
                                        }
                                    }
                                }
                                .frame(width: rect.width, height: rect.height)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .position(x: rect.midX, y: rect.midY)
                            .accessibilityLabel(accessibilityLabel(for: tile))
                        }
                    }
                }
            }
            .frame(height: Self.height(tileCount: activeTiles.count))
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
        }
    }
}
