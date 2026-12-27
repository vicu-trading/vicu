import XCTest
import SwiftUI
@testable import vicu

@MainActor
final class VicuMotionTests: XCTestCase {
    func testLoginMarkUsesIconColorsThroughoutReveal() throws {
        for icon in AppIconChoice.allCases {
            for progress in [0.4, 1.0] {
                let renderer = ImageRenderer(content: VicuBrandMark(icon: icon, progress: progress)
                    .frame(width: 200, height: 200))
                let image = try XCTUnwrap(renderer.cgImage)
                func pixel(at x: Int) throws -> [UInt8] {
                    let sample = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: 72, width: 1, height: 1)))
                    var rgba = [UInt8](repeating: 0, count: 4)
                    try rgba.withUnsafeMutableBytes { bytes in
                        let context = try XCTUnwrap(CGContext(
                            data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        ))
                        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    }
                    return rgba
                }
                let left = try pixel(at: 40)
                let right = try pixel(at: 146)
                XCTAssertGreaterThan(left[3], 240)
                XCTAssertGreaterThan(left[icon == .original ? 0 : 1], left[icon == .original ? 1 : 0])
                if progress == 1 {
                    XCTAssertGreaterThan(right[3], 240)
                    XCTAssertGreaterThan(right[icon == .original ? 1 : 0], right[icon == .original ? 0 : 1])
                } else {
                    XCTAssertEqual(right[3], 0)
                }
            }
        }
    }

    func testBothPalettesAndParticleSampling() throws {
        for style in [VicuLoadingStyle.color, .monochrome] {
            XCTAssertNotNil(UIImage(named: style.dip))
            XCTAssertNotNil(UIImage(named: style.rally))
        }
        let grains = VicuGrain.samples
        XCTAssertGreaterThan(grains.count, 400)
        for direction in [-1.0, 1.0] {
            let arm = grains.filter { $0.direction == direction }
            XCTAssertTrue(arm.contains { $0.y < -0.15 && $0.x * direction > 0.13 })
            XCTAssertTrue(arm.contains { $0.y > 0.12 && abs($0.x) < 0.16 })
        }
    }

    func testStrokeHandoffAndParticleLoop() {
        XCTAssertEqual(VicuMotion.strokes(0).dip, 0)
        XCTAssertEqual(VicuMotion.strokes(1).rally, 1)
        XCTAssertLessThan(VicuMotion.strokes(0.49).dip, 1)
        XCTAssertGreaterThan(VicuMotion.strokes(0.49).rally, 0)
        XCTAssertEqual(VicuMotion.solidFraction(at: 2.2), 1)
        XCTAssertEqual(VicuMotion.solidFraction(at: 2.6), VicuMotion.solidFraction(at: 0))
    }

    func testLoadingStyleIsIndependentAndPersistent() {
        let store = MemoryAppConfigurationStore()
        let prefs = UserPreferences(storage: store)
        let loading = AppConfigurationKeys.App.loadingStyle
        let refresh = AppConfigurationKeys.App.refreshStyle
        XCTAssertEqual(prefs[loading], .monochrome)
        XCTAssertEqual(prefs[refresh], .color)
        XCTAssertEqual(EnvironmentValues().vicuLoadingStyle, prefs[loading])
        XCTAssertEqual(EnvironmentValues().vicuRefreshStyle, prefs[refresh])
        prefs[loading] = .color
        XCTAssertEqual(prefs[refresh], .color)
        prefs[refresh] = .monochrome
        prefs[AppConfigurationKeys.App.marketColors] = .redUp
        let reopened = UserPreferences(storage: store)
        XCTAssertEqual(reopened[loading], .color)
        XCTAssertEqual(reopened[refresh], .monochrome)
    }

    func testPreviousMonochromePreferenceOnlyAppliesToRefresh() {
        let store = MemoryAppConfigurationStore()
        let legacy = AppConfigurationKey<VicuLoadingStyle>(namespace: "app", name: "loading_style", defaultValue: .color)
        store.setValue(.monochrome, for: legacy)
        let prefs = UserPreferences(storage: store)
        XCTAssertEqual(prefs[AppConfigurationKeys.App.loadingStyle], .monochrome)
        XCTAssertEqual(prefs[AppConfigurationKeys.App.refreshStyle], .monochrome)
    }

    func testShimmerEntersAndLeavesOutsideTheStroke() throws {
        func brightness(_ shimmer: Double) throws -> Int {
            let renderer = ImageRenderer(content: VicuBrandMark(style: .monochrome, shimmer: shimmer)
                .frame(width: 80, height: 80))
            let image = try XCTUnwrap(renderer.cgImage)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return bytes.reduce(0) { $0 + Int($1) }
        }
        let rest = try brightness(-1)
        XCTAssertGreaterThan(try brightness(0.25), rest + rest / 100)
        for edge in [0.001, VicuMotion.sweepEnd * 0.45, 0.36 + VicuMotion.sweepEnd * 0.6] {
            for side in [-0.001, 0.001] {
                let other = try brightness(edge - side)
                XCTAssertEqual(Double(try brightness(edge + side)), Double(other), accuracy: Double(rest) / 200)
            }
        }
    }

    func testOnlyADragPastTheThresholdRefreshes() async {
        let state = VicuRefreshState()
        var runs = 0
        let action: @MainActor @Sendable () async -> Void = { runs += 1 }
        state.update(VicuRefreshState.threshold * 2)
        XCTAssertEqual(state.distance, 0)
        state.endDrag(at: VicuRefreshState.threshold * 2, action: action)
        XCTAssertEqual(state.phase, .idle)

        state.beginDrag(at: 0)
        state.update(VicuRefreshState.threshold * 2)
        XCTAssertGreaterThan(state.distance, 0)
        state.update(VicuRefreshState.threshold - 1)
        state.endDrag(at: VicuRefreshState.threshold - 1, action: action)
        XCTAssertEqual(state.phase, .idle)
        state.update(0)
        state.update(40)
        XCTAssertEqual(state.distance, 0)

        for _ in 0..<2 {
            state.beginDrag(at: 0)
            state.endDrag(at: VicuRefreshState.threshold, action: action)
        }
        await settle { state.hasReturned }
        XCTAssertEqual(runs, 1)
        XCTAssertFalse(state.isReady(isLoading: true))
        XCTAssertTrue(state.isReady(isLoading: false))
        await state.finish(animated: false)

        state.beginDrag(at: 0)
        state.update(VicuRefreshState.threshold * 2)
        state.cancelDrag(at: VicuRefreshState.threshold * 2)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(runs, 1)
    }

    func testFinishingDoesNotRevealTheMarkAgain() async {
        let state = VicuRefreshState()
        state.beginDrag(at: 0)
        state.endDrag(at: VicuRefreshState.threshold) {}
        await settle { state.hasReturned }
        state.update(12)
        await state.finish(animated: false)
        XCTAssertEqual(state.distance, 0)
        state.update(30)
        XCTAssertEqual(state.distance, 0)
    }

    func testInstantRefreshStillPlaysTheWholeBurst() async {
        let state = VicuRefreshState()
        state.begin {}
        await settle { state.hasReturned }
        let start = Date.now
        let finish = Task { await state.finish(animated: true) }
        await settle { if case .bursting = state.phase { true } else { false } }
        XCTAssertTrue(state.isReady(isLoading: true))
        state.update(0)
        await finish.value
        XCTAssertEqual(state.phase, .idle)
        XCTAssertGreaterThanOrEqual(Date.now.timeIntervalSince(start), VicuRefreshState.burstDuration)

        state.begin {}
        await settle { state.hasReturned }
        await state.finish(animated: false)
        XCTAssertEqual(state.phase, .idle)
    }

    func testLeavingTheScreenKeepsTheRequestButDropsTheAnimation() async {
        let state = VicuRefreshState()
        let gate = AsyncStream<Void>.makeStream()
        var finished = false
        state.begin {
            for await _ in gate.stream { break }
            finished = !Task.isCancelled
        }
        state.hide()
        XCTAssertNotEqual(state.phase, .idle)
        gate.continuation.yield()
        await settle { finished }
        await settle { state.phase == .idle }
        XCTAssertTrue(finished)
        XCTAssertEqual(state.phase, .idle)

        state.show()
        state.begin {}
        await settle { state.hasReturned }
        state.hide()
        XCTAssertEqual(state.phase, .idle)
    }

    func testRemovingTheScreenCancelsTheRequest() async {
        var state: VicuRefreshState? = VicuRefreshState()
        var started = false
        var cancelled = false
        state?.begin {
            started = true
            try? await Task.sleep(for: .seconds(20))
            cancelled = Task.isCancelled
        }
        await settle { started }
        state = nil
        await settle { cancelled }
        XCTAssertTrue(cancelled)
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func testRefreshSurfacesDoNotInstallSystemSpinner() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        func scroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.compactMap { scroll($0) }.first
        }
        for layout in 0..<3 {
            let controller = UIHostingController(rootView: NavigationStack {
                Group {
                    switch layout {
                    case 0: List { Text("Test") }
                    case 1: Form { Text("Test") }
                    default: ScrollView { Text("Test") }
                    }
                }
                .vicuRefreshable { XCTFail("Layout alone must not refresh") }
            })
            window.rootViewController = controller
            window.isHidden = false
            try await Task.sleep(for: .milliseconds(120))
            let view = try XCTUnwrap(scroll(controller.view))
            let control = try XCTUnwrap(view.refreshControl)
            XCTAssertTrue(control is VicuRefreshControl)
            XCTAssertFalse(control.isEnabled)
            XCTAssertEqual(control.tintColor, .clear)
        }
    }

    func testCollapseReturnsToTheTopWithoutHidingTheLargeTitle() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        for layout in 0..<4 {
            let controller = UIHostingController(rootView: NavigationStack {
                Group {
                    if layout < 2 {
                        List { ForEach(0..<30, id: \.self) { Text("Row \($0)") } }
                    } else {
                        ScrollView { VStack(spacing: 30) { ForEach(0..<30, id: \.self) { Text("Row \($0)") } } }
                    }
                }
                .navigationTitle("Test")
                .navigationBarTitleDisplayMode(layout.isMultiple(of: 2) ? .large : .inline)
                .vicuRefreshable { }
            })
            window.rootViewController = controller
            window.isHidden = false
            await settle { find(controller.view)?.refreshControl != nil }
            try await Task.sleep(for: .milliseconds(300))
            let scroll = try XCTUnwrap(find(controller.view))
            let control = try XCTUnwrap(scroll.refreshControl as? VicuRefreshControl)
            let rest = scroll.contentOffset.y
            for held: CGFloat in layout.isMultiple(of: 2) ? [60] : [60, 30] {
                scroll.setContentOffset(CGPoint(x: 0, y: rest - 140), animated: false)
                control.hold(true)
                for step in [60, held] {
                    try await Task.sleep(for: .milliseconds(150))
                    scroll.setContentOffset(CGPoint(x: 0, y: rest - step), animated: false)
                }
                try await Task.sleep(for: .milliseconds(150))
                XCTAssertEqual(scroll.contentOffset.y, rest - held, accuracy: 1, "layout \(layout)")
                control.hold(false)
                try await Task.sleep(for: .milliseconds(700))
                XCTAssertFalse(control.isRefreshing)
                XCTAssertEqual(scroll.contentOffset.y, rest, accuracy: 1, "layout \(layout) held \(held)")
            }
        }
    }

    func testPullInsideASheetScrollsInsteadOfDraggingTheSheet() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }
        func scroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.lazy.compactMap { scroll($0) }.first
        }
        for isList in [true, false] {
            let sheet = UIHostingController(rootView: NavigationStack {
                Group {
                    if isList { List { Text("Test") } } else { ScrollView { Text("Test") } }
                }
                .vicuRefreshable { XCTFail("Layout alone must not refresh") }
            })
            window.rootViewController?.present(sheet, animated: false)
            await settle { scroll(sheet.view)?.refreshControl != nil }
            let control = try XCTUnwrap(scroll(sheet.view)?.refreshControl)
            XCTAssertTrue(control is VicuRefreshControl)
            XCTAssertFalse(control.isEnabled)
            await withCheckedContinuation { done in sheet.dismiss(animated: false) { done.resume() } }
        }
    }

    func testLoadingSheetLeavesThePresenterRefreshAlone() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        func scroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.lazy.compactMap { scroll($0) }.first
        }
        let presenter = UIHostingController(rootView: NavigationStack {
            ScrollView { Color.clear.frame(height: 200) }.vicuRefreshable {}
        })
        window.rootViewController = presenter
        window.isHidden = false
        await settle { scroll(presenter.view)?.refreshControl != nil }
        let below = try XCTUnwrap(scroll(presenter.view))
        let control = try XCTUnwrap(below.refreshControl)
        let page = RefreshSheetModel()
        let sheet = UIHostingController(rootView: RefreshSheet(page: page))
        presenter.present(sheet, animated: false)
        try await Task.sleep(for: .milliseconds(150))
        page.isLoading = true
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(below.refreshControl === control)
        page.isLoaded = true
        await settle { scroll(sheet.view)?.refreshControl != nil }
        XCTAssertTrue(scroll(sheet.view)?.refreshControl is VicuRefreshControl)
        await withCheckedContinuation { done in sheet.dismiss(animated: false) { done.resume() } }
        XCTAssertTrue(below.refreshControl === control)
    }

    func testRefreshFollowsAReplacedScrollView() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        let scrolls = (0..<2).map { _ in UIScrollView(frame: root.view.bounds) }
        for scroll in scrolls {
            scroll.alwaysBounceVertical = true
            root.view.addSubview(scroll)
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let state = VicuRefreshState()
        let controls = (0..<2).map { _ in VicuRefreshControl(state: state, style: .color) }
        controls[0].install(in: scrolls[0])
        XCTAssertFalse(controls[0].isRefreshing)
        let rest = scrolls[1].adjustedContentInset.top
        state.begin { try? await Task.sleep(for: .seconds(20)) }
        controls[0].hold(true)
        XCTAssertGreaterThan(scrolls[0].adjustedContentInset.top, rest)
        controls[0].uninstall()
        XCTAssertFalse(controls[0].isRefreshing)
        controls[1].install(in: scrolls[1])
        XCTAssertTrue(controls[1].isRefreshing)
        XCTAssertGreaterThan(scrolls[1].adjustedContentInset.top, rest)
        controls[1].hold(false)
        await settle { !controls[1].isRefreshing && abs(scrolls[1].adjustedContentInset.top - rest) < 1 }
        XCTAssertNil(scrolls[0].refreshControl)
        XCTAssertEqual(scrolls[0].adjustedContentInset.top, rest, accuracy: 1)
        XCTAssertEqual(scrolls[1].adjustedContentInset.top, rest, accuracy: 1)
    }
}

@MainActor @Observable
private final class RefreshSheetModel {
    var isLoading = false
    var isLoaded = false
}

private struct RefreshSheet: View {
    let page: RefreshSheetModel

    var body: some View {
        NavigationStack {
            Group {
                if page.isLoaded {
                    ScrollView { Color.clear.frame(height: 200) }
                } else {
                    VicuLoadingView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .vicuRefreshable(isLoading: page.isLoading) {}
        }
    }
}
