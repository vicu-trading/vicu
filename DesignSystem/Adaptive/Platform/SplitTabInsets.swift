import SwiftUI

struct SplitTabInsets: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Observer {
        Observer()
    }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.view.setNeedsLayout()
        DispatchQueue.main.async { [weak observer] in observer?.updateInsets() }
    }

    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) {
        observer.restore()
    }

    final class Observer: UIViewController {
        private weak var adjusted: UIViewController?
        private var correction: CGFloat = 0
        private weak var supplemented: UISplitViewController?
        private var supplement: CGFloat = 0

        override func viewWillLayoutSubviews() {
            super.viewWillLayoutSubviews()
            updateInsets()
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            updateInsets()
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            updateInsets()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        func restore() {
            if let supplemented, supplement != 0 {
                let amount = supplement
                supplement = 0
                self.supplemented = nil
                supplemented.additionalSafeAreaInsets.top -= amount
            }
            guard let adjusted, correction != 0 else { return }
            let amount = correction
            correction = 0
            self.adjusted = nil
            adjusted.additionalSafeAreaInsets.top += amount
        }

        func updateInsets() {
            guard let split = splitViewController,
                  let container = split.parent, let tabs = split.tabBarController,
                  container !== tabs, let navigation = navigationController,
                  view.window != nil else {
                restore()
                return
            }
            if adjusted != nil && adjusted !== container || supplemented != nil && supplemented !== split {
                restore()
            }
            let top = split.view.safeAreaInsets.top
            let inherited = container.view.safeAreaInsets.top + correction - tabs.view.safeAreaInsets.top
            let reserved = navigation.view.safeAreaInsets.top - top
            let hasNavigationInset = split.isCollapsed || reserved > 0
            let amount = hasNavigationInset && (top > 0 || tabs.view.safeAreaInsets.top == 0) ? max(0, inherited) : 0
            let missing = !hasNavigationInset && inherited <= 0 && top > 0
                ? navigation.navigationBar.bounds.height : 0
            guard amount != correction || missing != supplement else { return }
            let delta = correction - amount
            let extra = missing - supplement
            correction = amount
            adjusted = container
            supplement = missing
            supplemented = split
            UIView.performWithoutAnimation {
                if delta != 0 { container.additionalSafeAreaInsets.top += delta }
                if extra != 0 { split.additionalSafeAreaInsets.top += extra }
                container.view.layoutIfNeeded()
            }
        }
    }
}

@MainActor
final class SplitDetailNavigation {
    private weak var root: UIViewController?
    private var selection: AnyHashable?

    func register(_ observer: UIViewController, for selection: AnyHashable) {
        guard let navigation = observer.navigationController else { return }
        var controller = observer
        while let parent = controller.parent, parent !== navigation {
            controller = parent
        }
        guard navigation.viewControllers.contains(controller) else { return }
        root = controller
        self.selection = selection
    }

    func returnToRoot(for previous: AnyHashable) {
        guard previous == selection, let root, let navigation = root.navigationController,
              navigation.splitViewController?.isCollapsed == false,
              navigation.viewControllers.contains(root),
              navigation.topViewController !== root else { return }
        navigation.popToViewController(root, animated: false)
    }
}

struct SplitDetailRoot: UIViewControllerRepresentable {
    let navigation: SplitDetailNavigation
    let selection: AnyHashable

    func makeUIViewController(context: Context) -> Observer {
        Observer()
    }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.register = { navigation.register($0, for: selection) }
    }

    final class Observer: UIViewController {
        var register: ((UIViewController) -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            register?(self)
        }
    }
}
