import SwiftUI

extension View {
    func vicuRefreshable(isLoading: Bool = false, action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        modifier(VicuRefreshModifier(isLoading: isLoading, action: action))
    }
}

extension EnvironmentValues {
    @Entry var isPullRefreshing = false
}

@MainActor @Observable
final class VicuRefreshState {
    enum Phase: Equatable {
        case idle
        case refreshing(since: Date)
        case bursting(since: Date)
    }

    private enum Pull {
        case none, dragging, settling
    }

    static let threshold: CGFloat = 78
    static let height: CGFloat = 64
    static let burstDuration: TimeInterval = 0.66
    static let minimumDisplay: TimeInterval = 0.22

    private(set) var distance: CGFloat = 0
    private(set) var phase = Phase.idle
    private(set) var hasReturned = false
    @ObservationIgnored var onHold: (Bool) -> Void = { _ in }
    @ObservationIgnored private var pull = Pull.none
    @ObservationIgnored private var isVisible = true
    @ObservationIgnored private var work: Task<Void, Never>?

    deinit {
        work?.cancel()
    }

    func update(_ distance: CGFloat) {
        let next = pull == .none ? 0 : max(0, distance)
        if self.distance != next { self.distance = next }
        if pull == .settling && next == 0 { pull = .none }
    }

    func beginDrag(at distance: CGFloat) {
        pull = .dragging
        update(distance)
    }

    func endDrag(at distance: CGFloat, action: @escaping @MainActor @Sendable () async -> Void) {
        guard pull == .dragging else { return }
        pull = .settling
        update(distance)
        if distance >= Self.threshold { begin(action) }
    }

    func cancelDrag(at distance: CGFloat) {
        guard pull == .dragging else { return }
        pull = .settling
        update(distance)
    }

    func begin(_ action: @escaping @MainActor @Sendable () async -> Void) {
        guard phase == .idle else { return }
        phase = .refreshing(since: .now)
        onHold(true)
        AppFeedback.play(.pullRefresh)
        work = Task { [weak self] in
            await action()
            guard !Task.isCancelled else { return }
            self?.actionReturned()
        }
    }

    func isReady(isLoading: Bool) -> Bool {
        switch phase {
        case .idle: false
        case .refreshing: hasReturned && !isLoading
        case .bursting: true
        }
    }

    func finish(animated: Bool) async {
        if animated, case .refreshing(let start) = phase {
            let remaining = Self.minimumDisplay - Date.now.timeIntervalSince(start)
            if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            guard !Task.isCancelled else { return }
            phase = .bursting(since: .now)
            try? await Task.sleep(for: .seconds(Self.burstDuration))
        }
        guard !Task.isCancelled else { return }
        reset()
    }

    func show() {
        isVisible = true
    }

    func hide() {
        isVisible = false
        clearPull()
        if hasReturned { reset() }
    }

    private func actionReturned() {
        hasReturned = true
        if !isVisible { reset() }
    }

    private func clearPull() {
        pull = .none
        distance = 0
    }

    private func reset() {
        clearPull()
        phase = .idle
        hasReturned = false
        work = nil
        onHold(false)
    }
}

private struct VicuRefreshModifier: ViewModifier {
    let isLoading: Bool
    let action: @MainActor @Sendable () async -> Void
    @State private var state = VicuRefreshState()
    @State private var probe = VicuPullProbe()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.locale) private var locale
    @Environment(\.vicuRefreshStyle) private var style
    @Environment(\.scenePhase) private var scene

    func body(content: Content) -> some View {
        content
            .environment(\.isPullRefreshing, state.phase != .idle)
            .scrollBounceBehavior(.always, axes: .vertical)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, -geometry.contentOffset.y - geometry.contentInsets.top)
            } action: { _, distance in
                if distance > 0 { probe.attach() }
                state.update(distance)
            }
            .background {
                VicuPullProbeView(probe: probe, state: state, style: style) { [state, scene, action] event, distance in
                    switch event {
                    case .began: state.beginDrag(at: distance)
                    case .ended where scene == .active: state.endDrag(at: distance, action: action)
                    case .ended, .cancelled: state.cancelDrag(at: distance)
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityAction(named: Text("acct.refresh")) {
                state.begin(action)
                AccessibilityNotification.Announcement(L10n.string("common.loading", locale: locale)).post()
            }
            .task(id: state.isReady(isLoading: isLoading)) {
                guard state.isReady(isLoading: isLoading) else { return }
                await state.finish(animated: scene == .active && !reduced)
            }
            .onAppear { state.show() }
            .onDisappear { state.hide() }
    }
}

private enum VicuPullEvent {
    case began, ended, cancelled
}

@MainActor
private final class VicuPullProbe {
    weak var view: UIView?
    var onEvent: (VicuPullEvent, CGFloat) -> Void = { _, _ in }
    private weak var scroll: UIScrollView?
    private weak var control: VicuRefreshControl?
    private var state: VicuRefreshState?
    private var style = VicuLoadingStyle.color

    func attach() {
        if let scroll, scroll.window != nil { return }
        guard let state, let view, let match = view.nearestScrollView, match !== scroll else { return }
        detach()
        scroll = match
        let pan = match.panGestureRecognizer
        pan.addTarget(self, action: #selector(panned))
        let control = VicuRefreshControl(state: state, style: style)
        state.onHold = { [weak control] in control?.hold($0) }
        control.install(in: match)
        self.control = control
        if pan.state == .began || pan.state == .changed { onEvent(.began, match.pullDistance) }
    }

    func detach() {
        scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned))
        state?.onHold = { _ in }
        control?.uninstall()
        control = nil
        scroll = nil
    }

    func update(state: VicuRefreshState, style: VicuLoadingStyle) {
        self.state = state
        self.style = style
        control?.style = style
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard let scroll else { return }
        switch pan.state {
        case .began: onEvent(.began, scroll.pullDistance)
        case .ended: onEvent(.ended, scroll.pullDistance)
        case .cancelled, .failed: onEvent(.cancelled, scroll.pullDistance)
        default: break
        }
    }
}

final class VicuRefreshControl: UIRefreshControl {
    var style: VicuLoadingStyle {
        didSet { if style != oldValue { host.rootView = VicuRefreshIndicator(state: pull, style: style) } }
    }
    private weak var scroll: UIScrollView?
    private var restingInset: CGFloat = 0
    private var collapse: Task<Void, Never>?
    private let pull: VicuRefreshState
    private let host: UIHostingController<VicuRefreshIndicator>

    init(state: VicuRefreshState, style: VicuLoadingStyle) {
        pull = state
        self.style = style
        host = UIHostingController(rootView: VicuRefreshIndicator(state: state, style: style))
        super.init()
        tintColor = .clear
        isEnabled = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        layer.zPosition = 1
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        addSubview(host.view)
    }

    required init?(coder: NSCoder) { nil }

    func install(in target: UIScrollView) {
        target.refreshControl = self
        scroll = target
        hold()
    }

    func uninstall() {
        collapse?.cancel()
        collapse = nil
        guard let target = scroll, target.refreshControl === self else { return }
        scroll = nil
        UIView.performWithoutAnimation {
            if isRefreshing { endRefreshing() }
            target.refreshControl = nil
        }
    }

    func hold(_ active: Bool? = nil) {
        if active ?? (pull.phase != .idle) {
            collapse?.cancel()
            collapse = nil
            guard !isRefreshing else { return }
            restingInset = scroll?.adjustedContentInset.top ?? 0
            beginRefreshing()
        } else if isRefreshing, collapse == nil {
            endHolding()
        }
    }

    private func endHolding() {
        guard let scroll, scroll.window != nil, !scroll.isTracking else { return endRefreshing() }
        guard scroll.contentOffset.y < -restingInset else { return endRefreshing() }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -restingInset), animated: true)
        collapse = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            collapse = nil
            UIView.performWithoutAnimation { self.endRefreshing() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        host.view.frame = bounds
        bringSubviewToFront(host.view)
    }
}

private struct VicuPullProbeView: UIViewRepresentable {
    let probe: VicuPullProbe
    let state: VicuRefreshState
    let style: VicuLoadingStyle
    let onEvent: (VicuPullEvent, CGFloat) -> Void

    func makeCoordinator() -> VicuPullProbe { probe }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.probe = probe
        probe.view = view
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        probe.onEvent = onEvent
        probe.update(state: state, style: style)
        view.setNeedsLayout()
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: VicuPullProbe) {
        guard coordinator.view === view else { return }
        coordinator.detach()
        coordinator.onEvent = { _, _ in }
        coordinator.view = nil
    }

    final class ProbeView: UIView {
        weak var probe: VicuPullProbe?

        override func layoutSubviews() {
            super.layoutSubviews()
            probe?.attach()
        }
    }
}

private extension UIScrollView {
    var pullDistance: CGFloat { max(0, -contentOffset.y - adjustedContentInset.top) }
}

private extension UIView {
    var nearestScrollView: UIScrollView? {
        guard window != nil else { return nil }
        let area = convert(bounds, to: nil)
        guard area.width > 0, area.height > 0 else { return nil }
        let page = owningPage
        var ancestor = superview
        while let view = ancestor {
            if let match = view.firstScrollView(covering: area) { return match }
            if view === page { return nil }
            ancestor = view.superview
        }
        return nil
    }

    var owningPage: UIView? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller.viewIfLoaded }
            responder = current.next
        }
        return nil
    }

    func firstScrollView(covering area: CGRect) -> UIScrollView? {
        if let scroll = self as? UIScrollView {
            let shared = scroll.convert(scroll.bounds, to: nil).intersection(area)
            if shared.width * shared.height > area.width * area.height / 2 { return scroll }
        }
        for child in subviews {
            if let match = child.firstScrollView(covering: area) { return match }
        }
        return nil
    }
}

struct VicuRefreshIndicator: View {
    let state: VicuRefreshState
    let style: VicuLoadingStyle
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let phase = state.phase
        let isIdle = phase == .idle
        let side: CGFloat = style == .color ? 40 : 36
        let distance = state.distance
        let progress = isIdle ? min(1, distance / VicuRefreshState.threshold) : 1
        if progress > 0 {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: isIdle || reduced)) { tick in
                let burst = Self.burst(phase, at: tick.date)
                ZStack {
                    VicuBrandMark(style: style, progress: progress, shimmer: reduced ? -1 : Self.sweep(phase, at: tick.date))
                        .frame(width: side, height: side)
                        .compositingGroup()
                        .opacity(1 - VicuMotion.smooth(burst / 0.26))
                    if burst > 0 {
                        VicuRefreshParticles(progress: burst, side: side, style: style, dark: scheme == .dark)
                    }
                }
                .frame(width: 204, height: VicuRefreshState.height)
            }
            .opacity(VicuMotion.smooth(progress * 3))
            .transition(.identity)
        }
    }

    private static func sweep(_ phase: VicuRefreshState.Phase, at date: Date) -> Double {
        guard case .refreshing(let start) = phase else { return -1 }
        return max(0, date.timeIntervalSince(start)).truncatingRemainder(dividingBy: 1.12)
    }

    private static func burst(_ phase: VicuRefreshState.Phase, at date: Date) -> Double {
        guard case .bursting(let start) = phase else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / VicuRefreshState.burstDuration))
    }
}

private struct VicuRefreshParticles: View {
    let progress: Double
    let side: CGFloat
    let style: VicuLoadingStyle
    let dark: Bool

    var body: some View {
        let grains = VicuGrain.samples
        Canvas { context, size in
            for grain in grains {
                grain.drawBurst(in: &context, size: size, side: side, progress: progress, style: style, dark: dark)
            }
        }
        .frame(width: 204, height: 110)
        .opacity(VicuMotion.smooth(progress / 0.12) * (1 - VicuMotion.smooth((progress - 0.35) / 0.65)))
    }
}
