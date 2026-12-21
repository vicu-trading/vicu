import SwiftUI
import UIKit

@MainActor
final class DevToolkitWindowController {
    private static var _shared: DevToolkitWindowController?

    static var shared: DevToolkitWindowController {
        if let existing = _shared { return existing }
        let created = DevToolkitWindowController()
        _shared = created
        return created
    }

    static var existing: DevToolkitWindowController? { _shared }

    private var window: DevPassthroughWindow?
    private var rootController: DevToolkitRootViewController?
    private var appearanceMode: AppearanceMode = .system
    private var sceneObserver: NSObjectProtocol?
    private var isDismissingForTearDown = false

    var isPresentingToolkit: Bool {
        rootController?.presentedViewController != nil
    }

    private init() {}

    func applyAppearance(_ mode: AppearanceMode) {
        appearanceMode = mode
        window?.overrideUserInterfaceStyle = Self.interfaceStyle(for: mode)
    }

    func refresh() {
        let store = DevToolkitStore.shared
        guard store.isVisible else {
            tearDown()
            return
        }
        if let mode = store.app?.appearanceMode {
            appearanceMode = mode
        }
        ensureSceneObserver()
        if window == nil { install() }
        window?.overrideUserInterfaceStyle = Self.interfaceStyle(for: appearanceMode)
        rootController?.capsule.isHidden = false
        updateCapsule()
    }

    private func ensureSceneObserver() {
        guard sceneObserver == nil else { return }
        sceneObserver = NotificationCenter.default.addObserver(
            forName: UIScene.didActivateNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                DevToolkitWindowController.existing?.sceneDidActivate()
            }
        }
    }

    private func removeSceneObserver() {
        guard let sceneObserver else { return }
        NotificationCenter.default.removeObserver(sceneObserver)
        self.sceneObserver = nil
    }

    private func sceneDidActivate() {
        let store = DevToolkitStore.shared
        guard store.isVisible else {
            tearDown()
            return
        }
        guard let activeScene = activeWindowScene() else { return }
        if let window {
            if window.windowScene !== activeScene, window.rootViewController?.presentedViewController == nil {
                window.windowScene = activeScene
                rootController?.repositionIfNeeded()
            }
        } else {
            install()
            updateCapsule()
        }
    }

    private func updateCapsule() {
        #if DEBUG
        rootController?.capsule.update(title: capsuleTitle, ruleCount: capsuleRuleCount)
        #else
        rootController?.capsule.update(title: capsuleTitle)
        #endif
    }

    private var capsuleTitle: String {
        #if DEBUG
        let endpoint = DevToolkitStore.shared.activeEndpoint
        return endpoint.id == DevEndpointRegistry.defaultID ? "Dev" : endpoint.name
        #else
        return "Dev"
        #endif
    }

    #if DEBUG
    private var capsuleRuleCount: Int {
        DevToolkitStore.shared.activeRuleCount
    }
    #endif

    private func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
    }

    private func install() {
        guard let scene = activeWindowScene() else { return }
        let window = DevPassthroughWindow(windowScene: scene)
        window.windowLevel = .normal + 10
        window.overrideUserInterfaceStyle = Self.interfaceStyle(for: appearanceMode)
        let root = DevToolkitRootViewController { [weak self] in
            self?.presentToolkit()
        }
        window.rootViewController = root
        window.isHidden = false
        self.window = window
        self.rootController = root
    }

    private func tearDown() {
        guard window != nil, let root = rootController else {
            finalizeTearDownIfDisabled()
            return
        }
        root.capsule.isHidden = true
        root.capsule.stopIdleTimer()
        guard let presented = root.presentedViewController else {
            finalizeTearDownIfDisabled()
            return
        }
        if DevToolkitStore.shared.isEnabled {
            return
        }
        guard !isDismissingForTearDown else { return }
        isDismissingForTearDown = true
        dismissPresentedForTearDown(root: root, presented: presented)
    }

    private func dismissPresentedForTearDown(root: UIViewController, presented: UIViewController) {
        if let inner = presented.presentedViewController, let coordinator = inner.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.continueTearDownDismiss(root: root)
                }
            }
            return
        }
        if presented.isBeingDismissed {
            if let coordinator = presented.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.isDismissingForTearDown = false
                        self?.finalizeTearDownIfDisabled()
                    }
                }
            } else {
                Task { @MainActor [weak self] in
                    await Task.yield()
                    self?.isDismissingForTearDown = false
                    self?.continueTearDownDismiss(root: root)
                }
            }
            return
        }
        continueTearDownDismiss(root: root)
    }

    private func continueTearDownDismiss(root: UIViewController) {
        guard root === rootController, !DevToolkitStore.shared.isVisible else {
            isDismissingForTearDown = false
            if DevToolkitStore.shared.isVisible {
                rootController?.capsule.isHidden = false
            }
            return
        }
        guard root.presentedViewController != nil else {
            isDismissingForTearDown = false
            finalizeTearDownIfDisabled()
            return
        }
        root.dismiss(animated: true) { [weak self] in
            MainActor.assumeIsolated {
                self?.isDismissingForTearDown = false
                self?.finalizeTearDownIfDisabled()
            }
        }
    }

    private func finalizeTearDownIfDisabled() {
        guard !DevToolkitStore.shared.isVisible else {
            rootController?.capsule.isHidden = false
            return
        }
        removeSceneObserver()
        restoreMainKeyWindow()
        rootController?.capsule.stopIdleTimer()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        rootController = nil
    }

    func presentToolkit() {
        let store = DevToolkitStore.shared
        guard store.isVisible else {
            tearDown()
            return
        }
        guard let window, let root = rootController, root.presentedViewController == nil else { return }
        var content = AnyView(DevToolkitView())
        if let app = store.app {
            content = AnyView(content.environment(app))
        }
        if let toast = store.toastCenter {
            content = AnyView(content.overlay { AppToastOverlay() }.environment(toast))
        }
        let host = DevToolkitHostingController(rootView: content) { [weak self] in
            self?.handleToolkitDismissed()
        }
        host.sheetPresentationController?.detents = [.large()]
        window.makeKey()
        root.present(host, animated: true)
    }

    func dismissToolkit() {
        rootController?.dismiss(animated: true) { [weak self] in
            MainActor.assumeIsolated {
                self?.handleToolkitDismissed()
            }
        }
    }

    private func handleToolkitDismissed() {
        restoreMainKeyWindow()
        if !DevToolkitStore.shared.isVisible {
            finalizeTearDownIfDisabled()
        }
    }

    private func restoreMainKeyWindow() {
        guard let scene = window?.windowScene ?? activeWindowScene() else { return }
        if let main = scene.windows.first(where: { $0 !== window && !$0.isHidden && $0.windowLevel == .normal }) {
            main.makeKey()
        }
    }

    private static func interfaceStyle(for mode: AppearanceMode) -> UIUserInterfaceStyle {
        switch mode {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

private final class DevToolkitHostingController<Content: View>: UIHostingController<Content> {
    private let onDismiss: @MainActor () -> Void
    private var didNotifyDismiss = false

    init(rootView: Content, onDismiss: @escaping @MainActor () -> Void) {
        self.onDismiss = onDismiss
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        nil
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !didNotifyDismiss, isBeingDismissed || presentingViewController == nil {
            didNotifyDismiss = true
            onDismiss()
        }
    }
}

private final class DevToolkitRootViewController: UIViewController {
    let capsule: DevCapsuleView
    private var hasRestoredPosition = false
    private var lastContainerSize: CGSize = .zero

    init(onTap: @escaping () -> Void) {
        self.capsule = DevCapsuleView(onTap: onTap)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.addSubview(capsule)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        repositionIfNeeded()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        repositionIfNeeded()
    }

    func repositionIfNeeded() {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if !hasRestoredPosition {
            hasRestoredPosition = true
            lastContainerSize = size
            capsule.restorePosition()
        } else if size != lastContainerSize {
            lastContainerSize = size
            capsule.reclampInContainer()
        } else {
            capsule.reclampInContainer()
        }
    }
}

final class DevPassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return hit === rootViewController?.view ? nil : hit
    }
}

final class DevCapsuleView: UIView {
    private let iconView: UIImageView
    private let label = UILabel()
    #if DEBUG
    private let badge = UILabel()
    private var badgeWidthConstraint: NSLayoutConstraint!
    private var badgeHeightConstraint: NSLayoutConstraint!
    #endif
    private let stack = UIStackView()
    private let onTap: () -> Void
    private var idleTask: Task<Void, Never>?
    private var isDragging = false
    private var hasPositioned = false
    private static let margin: CGFloat = 8
    private static let minimumHitSize: CGFloat = 44

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
        self.iconView = Self.makeIcon()
        super.init(frame: .zero)
        backgroundColor = .label
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)
        isAccessibilityElement = true
        accessibilityTraits = .button
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .systemBackground
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        #if DEBUG
        badge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        badge.textColor = .white
        badge.backgroundColor = .systemOrange
        badge.textAlignment = .center
        badge.layer.cornerRadius = 9
        badge.layer.masksToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeWidthConstraint = badge.widthAnchor.constraint(equalToConstant: 0)
        badgeHeightConstraint = badge.heightAnchor.constraint(equalToConstant: 18)
        NSLayoutConstraint.activate([badgeWidthConstraint, badgeHeightConstraint])
        #endif
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(label)
        #if DEBUG
        stack.addArrangedSubview(badge)
        #endif
        addSubview(stack)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(panned(_:))))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let dx = min(0, (bounds.width - Self.minimumHitSize) / 2)
        let dy = min(0, (bounds.height - Self.minimumHitSize) / 2)
        return bounds.insetBy(dx: dx, dy: dy).contains(point)
    }

    override func removeFromSuperview() {
        stopIdleTimer()
        super.removeFromSuperview()
    }

    private static func makeIcon() -> UIImageView {
        let view = UIImageView(image: UIImage(systemName: "hammer.fill"))
        view.tintColor = .systemBackground
        view.preferredSymbolConfiguration = .init(pointSize: 11, weight: .medium)
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        return view
    }

    func stopIdleTimer() {
        idleTask?.cancel()
        idleTask = nil
    }

    #if DEBUG
    func update(title: String, ruleCount: Int) {
        label.text = title
        badge.text = "\(ruleCount)"
        badge.isHidden = ruleCount == 0
        accessibilityLabel = ruleCount == 0 ? "开发者选项，\(title)" : "开发者选项，\(title)，\(ruleCount) 条请求头规则"
        layoutCapsule()
        wake()
    }
    #else
    func update(title: String) {
        label.text = title
        accessibilityLabel = "开发者选项，\(title)"
        layoutCapsule()
        wake()
    }
    #endif

    private func layoutCapsule() {
        #if DEBUG
        let badgeWidth = badge.isHidden ? 0 : max(18, ceil(badge.intrinsicContentSize.width) + 10)
        badgeWidthConstraint.constant = badgeWidth
        let extra = badge.isHidden ? 0 : 6 + badgeWidth
        #else
        let extra: CGFloat = 0
        #endif
        let iconWidth = max(14, ceil(iconView.intrinsicContentSize.width))
        let labelWidth = ceil(label.intrinsicContentSize.width)
        let content = iconWidth + 6 + labelWidth + extra
        let maxWidth = max(120, (superview?.bounds.width ?? 320) * 0.55)
        let width = min(max(content + 28, 64), maxWidth)
        let height: CGFloat = 36
        let oldCenter = center
        bounds.size = CGSize(width: width, height: height)
        center = oldCenter
        layer.cornerRadius = height / 2
        stack.frame = bounds.insetBy(dx: 14, dy: 0)
        reclampInContainer()
    }

    func restorePosition() {
        guard let container = superview,
              container.bounds.width > 0,
              container.bounds.height > 0,
              bounds.width > 0
        else { return }
        let defaults = UserDefaults.standard
        let leading = defaults.object(forKey: DevToolkitKeys.capsuleLeading) as? Bool ?? false
        let savedY = defaults.object(forKey: DevToolkitKeys.capsuleY) as? Double
        let y = savedY.map { CGFloat($0) } ?? container.bounds.height * 0.62
        center = snappedCenter(CGPoint(x: leading ? 0 : container.bounds.width, y: y), in: container)
        hasPositioned = true
    }

    func reclampInContainer() {
        guard !isDragging,
              let container = superview,
              container.bounds.width > 0,
              container.bounds.height > 0,
              bounds.width > 0
        else { return }
        guard hasPositioned else {
            restorePosition()
            return
        }
        let defaults = UserDefaults.standard
        let leading = defaults.object(forKey: DevToolkitKeys.capsuleLeading) as? Bool ?? (center.x < container.bounds.midX)
        center = snappedCenter(CGPoint(x: leading ? 0 : container.bounds.width, y: center.y), in: container)
    }

    private func snappedCenter(_ point: CGPoint, in container: UIView) -> CGPoint {
        let insets = container.safeAreaInsets
        let halfW = bounds.width / 2
        let halfH = bounds.height / 2
        let leading = point.x < container.bounds.midX
        let minX = insets.left + Self.margin + halfW
        let maxX = max(minX, container.bounds.width - insets.right - Self.margin - halfW)
        let x = leading ? minX : maxX
        let minY = insets.top + Self.margin + halfH
        let maxY = max(minY, container.bounds.height - insets.bottom - Self.margin - halfH - 60)
        return CGPoint(x: x, y: min(max(point.y, minY), maxY))
    }

    @objc private func tapped() {
        wake()
        UISelectionFeedbackGenerator().selectionChanged()
        onTap()
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        guard let container = superview else { return }
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        switch gesture.state {
        case .began:
            isDragging = true
            wake(keepAwake: true)
            UIView.animate(withDuration: reduceMotion ? 0 : 0.15) {
                self.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
            }
        case .changed:
            let delta = gesture.translation(in: container)
            center = CGPoint(x: center.x + delta.x, y: center.y + delta.y)
            gesture.setTranslation(.zero, in: container)
        default:
            isDragging = false
            let target = snappedCenter(center, in: container)
            UIView.animate(withDuration: reduceMotion ? 0 : 0.25, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                self.transform = .identity
                self.center = target
            }
            UserDefaults.standard.set(Double(target.y), forKey: DevToolkitKeys.capsuleY)
            UserDefaults.standard.set(target.x < container.bounds.midX, forKey: DevToolkitKeys.capsuleLeading)
            wake()
        }
    }

    private func wake(keepAwake: Bool = false) {
        idleTask?.cancel()
        alpha = 1
        guard !keepAwake else { return }
        idleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.3
            UIView.animate(withDuration: duration) { self.alpha = 0.45 }
        }
    }
}
