import SwiftUI
import UIKit

extension MarketColorMode {
    func title(locale: Locale) -> String {
        switch self {
        case .greenUp: L10n.string("settings.appearance.green_up", locale: locale)
        case .redUp: L10n.string("settings.appearance.red_up", locale: locale)
        }
    }
}

struct AppearanceSettingsView: View {
    @UserPreference(AppConfigurationKeys.App.loadingStyle) private var loadingStyle
    @UserPreference(AppConfigurationKeys.App.refreshStyle) private var refreshStyle
    @UserPreference(AppConfigurationKeys.App.marketColors) private var marketColors
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale

    var body: some View {
        @Bindable var app = app

        Form {
            Section {
                AppearanceModeGrid(selection: $app.appearanceMode)
                    .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
            } header: {
                Text("settings.appearance.display_mode")
            }

            Section {
                VStack(spacing: 18) {
                    Picker("settings.appearance.market_colors", selection: $marketColors) {
                        ForEach(MarketColorMode.allCases, id: \.self) { mode in
                            Text(verbatim: mode.title(locale: locale)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    MarketColorPreview(mode: marketColors)
                }
                .padding(.vertical, 4)
                .formPositionMarker("colors")
            } header: {
                Text("settings.appearance.market_colors")
            } footer: {
                Text("settings.appearance.market_footer")
            }

            Section("settings.appearance.loading") {
                VStack(spacing: 8) {
                    stylePicker("settings.appearance.data_loading", selection: $loadingStyle)
                    VicuParticleMark()
                        .environment(\.vicuLoadingStyle, loadingStyle)
                        .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 4)
                .formPositionMarker("loading")
                VStack(spacing: 12) {
                    stylePicker("settings.appearance.pull_refresh", selection: $refreshStyle)
                    VicuBrandMark(style: refreshStyle)
                        .frame(width: 32, height: 32)
                        .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 4)
                .formPositionMarker("refresh")
            }

            Section("settings.appearance.app_icon") {
                AppIconPicker()
                    .formEndMarker()
            }
        }
        .preservesFormPosition()
        .globalNotice()
        .navigationTitle(L10n.Settings.appearance)
        .detailListMargins()
        .adaptiveDetailTitle()
        .appFeedback(.selection, trigger: app.appearanceMode)
        .appFeedback(.selection, trigger: marketColors)
    }

    private func stylePicker(_ title: LocalizedStringKey, selection: Binding<VicuLoadingStyle>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(AppTypography.rowTitle)
                .accessibilityHidden(true)
            Picker(title, selection: selection.withFeedback(.selection)) {
                Text("settings.appearance.loading_mono").tag(VicuLoadingStyle.monochrome)
                Text("settings.appearance.loading_color").tag(VicuLoadingStyle.color)
            }
            .pickerStyle(.segmented)
        }
    }
}

struct MarketColorPreview: View {
    let mode: MarketColorMode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                example(rising: true)
                Divider().frame(height: 60)
                example(rising: false)
            }
            VStack(spacing: 16) {
                example(rising: true)
                example(rising: false)
            }
        }
    }

    private func example(rising: Bool) -> some View {
        let direction: MarketDirection = rising ? .rising : .falling
        let caption = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 2))
            : AnyLayout(HStackLayout(spacing: 4))
        return VStack(spacing: 8) {
            MarketCandleSample(mode: mode, rising: rising)
                .frame(maxWidth: 176)
                .frame(height: 62)
                .accessibilityHidden(true)

            caption {
                HStack(spacing: 4) {
                    Image(systemName: direction.symbolName)
                        .accessibilityHidden(true)
                    Text(rising ? "settings.appearance.rising" : "settings.appearance.falling")
                }
                Text(verbatim: rising ? "+1.28%" : "−1.28%")
                    .monospacedDigit()
            }
            .font(AppTypography.control)
            .foregroundStyle(mode.color(for: direction))
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct MarketCandleSample: View {
    let mode: MarketColorMode
    let rising: Bool

    private static let candles: [(open: CGFloat, close: CGFloat, low: CGFloat, high: CGFloat)] = [
        (10, 26, 2, 34), (25, 44, 18, 49), (44, 33, 27, 53),
        (34, 59, 28, 64), (59, 69, 50, 80), (69, 61, 55, 74), (61, 89, 57, 98)
    ]

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(Self.candles.count)
            let width = min(12, step * 0.56)
            func y(_ price: CGFloat) -> CGFloat {
                (rising ? 100 - price : price) * size.height / 100
            }
            for (index, bar) in Self.candles.enumerated() {
                let x = (CGFloat(index) + 0.5) * step
                let open = y(bar.open)
                let close = y(bar.close)
                let tint = GraphicsContext.Shading.color(close < open ? mode.up : mode.down)
                var wick = Path()
                wick.move(to: CGPoint(x: x, y: y(bar.high)))
                wick.addLine(to: CGPoint(x: x, y: y(bar.low)))
                context.stroke(wick, with: tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                let body = CGRect(x: x - width / 2, y: min(open, close), width: width, height: abs(close - open))
                context.fill(Path(roundedRect: body, cornerRadius: 1.5), with: tint)
            }
        }
    }
}

enum AppIconChoice: CaseIterable {
    case original
    case reversed

    @MainActor static var current: Self {
        Self(alternateName: UIApplication.shared.alternateIconName)
    }

    init(alternateName: String?) {
        self = alternateName == Self.reversed.alternateName ? .reversed : .original
    }

    var alternateName: String? {
        guard self == .reversed else { return nil }
        #if DEBUG
        return "AppIconDevReversed"
        #else
        return "AppIconReversed"
        #endif
    }

    var title: LocalizedStringKey {
        self == .original ? "settings.appearance.red_left" : "settings.appearance.green_left"
    }

    var previewImage: ImageResource {
        self == .original ? .appIconPreview : .appIconReversedPreview
    }
}

private struct AppIconPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppToastCenter.self) private var toastCenter
    @State private var current = AppIconChoice.current
    @State private var pending: AppIconChoice?
    @State private var failed = false

    var body: some View {
        let supported = UIApplication.shared.supportsAlternateIcons
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        VStack(spacing: 12) {
            layout {
                ForEach(AppIconChoice.allCases, id: \.self) { choice in
                    option(choice)
                }
            }
            .disabled(!supported)
            .allowsHitTesting(pending == nil)
            if !supported {
                Text("settings.appearance.icon_unavailable")
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
            } else if failed {
                Text("settings.appearance.icon_error")
                    .font(AppTypography.detail)
                    .foregroundStyle(AppTheme.ColorToken.error)
            }
        }
        .padding(.vertical, 6)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, pending == nil else { return }
            let resolved = AppIconChoice.current
            if resolved != current {
                current = resolved
                failed = false
            }
        }
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != current, pending == nil else { return }
        pending = choice
        failed = false
        Task { @MainActor in
            do {
                try await AppIconChangeHost.change(to: choice.alternateName)
                let message = L10n.string("settings.appearance.icon_changed", locale: locale)
                AppFeedback.play(.selection)
                toastCenter.show(message)
                AccessibilityNotification.Announcement(message).post()
            } catch {
                failed = true
                AppFeedback.play(.error)
                AccessibilityNotification.Announcement(
                    L10n.string("settings.appearance.icon_error", locale: locale)
                ).post()
            }
            current = .current
            pending = nil
        }
    }

    private func option(_ choice: AppIconChoice) -> some View {
        let isSelected = current == choice
        let stacks = typeSize.isAccessibilitySize
        let layout = stacks ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 10))
        return Button {
            select(choice)
        } label: {
            layout {
                Image(choice.previewImage)
                    .resizable()
                    .frame(width: 60, height: 60)
                    .overlay {
                        RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                            .strokeBorder(Color(.separator), lineWidth: 0.5)
                    }
                Text(choice.title)
                    .font(AppTypography.detail.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .multilineTextAlignment(stacks ? .leading : .center)
                    .frame(maxWidth: stacks ? .infinity : nil, alignment: .leading)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color(.tertiaryLabel))
                    .opacity(pending == choice ? 0 : 1)
                    .overlay {
                        if pending == choice { ProgressView() }
                    }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private final class AppIconChangeHost: UIViewController {
    private var continuation: CheckedContinuation<Void, any Error>?

    static func change(to name: String?) async throws {
        let host = AppIconChangeHost()
        host.modalPresentationStyle = .overFullScreen
        topViewController?.present(host, animated: false)
        defer { host.presentingViewController?.dismiss(animated: false) }

        try await withCheckedThrowingContinuation { continuation in
            host.continuation = continuation
            UIApplication.shared.setAlternateIconName(name) { error in
                Task { @MainActor in host.finish(error) }
            }
        }
    }

    override func present(
        _ viewControllerToPresent: UIViewController,
        animated flag: Bool,
        completion: (() -> Void)? = nil
    ) {
        guard continuation != nil,
              let alert = viewControllerToPresent as? UIAlertController,
              alert.title == nil, alert.message == nil else {
            super.present(viewControllerToPresent, animated: flag, completion: completion)
            return
        }
        completion?()
        finish(nil)
    }

    private func finish(_ error: (any Error)?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    private static var topViewController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive }
        var controller = scene?.keyWindow?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}

private struct AppearanceModeGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var selection: AppearanceMode

    private static let displayOrder: [AppearanceMode] = [.system, .light, .dark]

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            ForEach(Self.displayOrder) { mode in
                AppearanceModeOption(
                    mode: mode,
                    isSelected: selection == mode
                ) {
                    withAnimation(.snappy(duration: 0.22)) {
                        selection = mode
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AppearanceModeOption: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let mode: AppearanceMode
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let stacks = typeSize.isAccessibilitySize
        let layout = stacks ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 8))
        Button(action: action) {
            layout {
                AppearancePreviewTile(mode: mode, isSelected: isSelected)
                    .frame(maxWidth: stacks ? 84 : .infinity)

                Text(mode.title)
                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .multilineTextAlignment(stacks ? .leading : .center)
                    .lineLimit(stacks ? 2 : 1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: stacks ? .infinity : nil, alignment: .leading)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color(.tertiaryLabel))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct AppearancePreviewTile: View {
    let mode: AppearanceMode
    let isSelected: Bool

    private let cornerRadius: CGFloat = 13

    var body: some View {
        Group {
            switch mode {
            case .light:
                AppearanceMiniScreen(isDark: false)
            case .dark:
                AppearanceMiniScreen(isDark: true)
            case .system:
                GeometryReader { proxy in
                    ZStack {
                        AppearanceMiniScreen(isDark: false)
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(width: proxy.size.width / 2)
                            }

                        AppearanceMiniScreen(isDark: true)
                            .mask(alignment: .trailing) {
                                Rectangle()
                                    .frame(width: proxy.size.width / 2)
                            }

                        Rectangle()
                            .fill(Color(.separator).opacity(0.45))
                            .frame(width: 0.75)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 80)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.primary : Color(.separator).opacity(0.45),
                    lineWidth: isSelected ? 2.2 : 0.75
                )
        }
        .accessibilityHidden(true)
    }
}

private struct AppearanceMiniScreen: View {
    let isDark: Bool

    private var canvasColor: Color {
        isDark ? Color(red: 0.08, green: 0.09, blue: 0.11) : Color(red: 0.95, green: 0.95, blue: 0.97)
    }

    private var surfaceColor: Color {
        isDark ? Color(red: 0.16, green: 0.17, blue: 0.20) : Color.white
    }

    private var primaryBarColor: Color {
        isDark ? Color.white.opacity(0.82) : Color.black.opacity(0.72)
    }

    private var secondaryBarColor: Color {
        isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.16)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            canvasColor

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(primaryBarColor)
                        .frame(width: 8, height: 8)

                    Capsule()
                        .fill(primaryBarColor)
                        .frame(width: 26, height: 4)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Capsule()
                        .fill(primaryBarColor)
                        .frame(width: 30, height: 4)

                    Capsule()
                        .fill(secondaryBarColor)
                        .frame(maxWidth: .infinity)
                        .frame(height: 3.5)

                    Capsule()
                        .fill(primaryBarColor)
                        .frame(width: 22, height: 3.5)
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surfaceColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(surfaceColor)
                        .frame(height: 12)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(surfaceColor)
                        .frame(height: 12)
                }
            }
            .padding(8)
        }
    }
}

#Preview {
    NavigationStack {
        AppearanceSettingsView()
            .environment(AppModel())
            .environment(AppToastCenter())
    }
}
