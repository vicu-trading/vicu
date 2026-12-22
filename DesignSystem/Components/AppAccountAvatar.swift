import SwiftUI

struct AppAccountAvatar: View {
    @Environment(\.colorScheme) private var colorScheme

    let size: CGFloat
    let iconSize: CGFloat

    init(size: CGFloat, iconSize: CGFloat) {
        self.size = size
        self.iconSize = iconSize
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.14, green: 0.15, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.11)]
                            : [Color(red: 0.98, green: 0.985, blue: 0.995), Color(red: 0.92, green: 0.935, blue: 0.96)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            VicuBrandMark()
                .frame(width: iconSize * 0.78, height: iconSize * 0.78)
        }
        .frame(width: iconSize, height: iconSize)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                    lineWidth: 0.5
                )
        )
        .frame(width: size, height: size)
    }
}

struct VicuBrandMark: View {
    var dipProgress: CGFloat = 1
    var rallyProgress: CGFloat = 1

    var body: some View {
        ZStack {
            layer("VicuDip", progress: dipProgress, anchor: .top)
            layer("VicuRally", progress: rallyProgress, anchor: .bottom)
        }
        .scaleEffect(1.25)
        .accessibilityHidden(true)
    }

    private func layer(_ name: String, progress: CGFloat, anchor: UnitPoint) -> some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .mask {
                Rectangle().scaleEffect(x: 1, y: progress, anchor: anchor)
            }
    }
}
