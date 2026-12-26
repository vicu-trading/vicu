import Observation
import SwiftUI

@MainActor
@Observable
final class ScrollActivity {
    static let maximumHold: Duration = .seconds(2)

    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    @ObservationIgnored private var hasHeldUpdate = false
    private var releases = 0

    private var isMoving: Bool { releaseTask != nil }

    func holds(updatesSince generation: Int) -> Bool {
        guard isMoving, generation == self.generation else { return false }
        _ = releases
        hasHeldUpdate = true
        return true
    }

    func update(_ phase: ScrollPhase) {
        let moving = phase == .interacting || phase == .decelerating
        guard moving != isMoving else { return }
        if moving {
            releaseTask = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: Self.maximumHold)
                    } catch {
                        return
                    }
                    guard let self, !Task.isCancelled else { return }
                    self.generation &+= 1
                    self.release()
                }
            }
        } else {
            releaseTask?.cancel()
            releaseTask = nil
            release()
        }
    }

    private func release() {
        guard hasHeldUpdate else { return }
        hasHeldUpdate = false
        releases &+= 1
    }

    deinit {
        releaseTask?.cancel()
    }
}

private struct ScrollActivityModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var activity = ScrollActivity()

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                activity.update(scenePhase == .active ? phase : .idle)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { activity.update(.idle) }
            }
            .onDisappear {
                activity.update(.idle)
            }
            .environment(\.scrollActivity, activity)
    }
}

extension EnvironmentValues {
    @Entry var scrollActivity: ScrollActivity?
}

extension View {
    func holdsLiveUpdatesWhileScrolling() -> some View {
        modifier(ScrollActivityModifier())
    }
}
