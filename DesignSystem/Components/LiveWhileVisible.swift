import SwiftUI

struct LiveWhileVisible<Value, Content: View>: View {
    private final class Snapshot {
        var value: Value?
        var generation = 0
    }

    let isVisible: Bool
    let value: () -> Value
    let content: (Value) -> Content

    @Environment(\.scrollActivity) private var scrollActivity
    @State private var snapshot = Snapshot()

    init(
        _ isVisible: Bool,
        value: @escaping () -> Value,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.isVisible = isVisible
        self.value = value
        self.content = content
    }

    var body: some View {
        content(displayed)
    }

    private var displayed: Value {
        if let held = snapshot.value,
           !isVisible || scrollActivity?.holds(updatesSince: snapshot.generation) == true {
            return held
        }
        let current = value()
        snapshot.value = current
        snapshot.generation = scrollActivity?.generation ?? 0
        return current
    }
}
