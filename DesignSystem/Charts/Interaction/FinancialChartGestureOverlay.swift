import SwiftUI
import UIKit

struct FinancialChartGestureOverlay: UIViewRepresentable {
    let allowsZoomAndPan: Bool
    let isZoomed: Bool
    let onScrubChanged: (CGPoint) -> Void
    let onScrubEnded: () -> Void
    let onPinchChanged: (Double, Double) -> Void
    let onPanChanged: (Double) -> Void
    let onDoubleTapReset: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let coordinator = context.coordinator

        let longPress = UILongPressGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleScrub(_:))
        )
        longPress.minimumPressDuration = 0.10
        longPress.allowableMovement = 24
        longPress.delegate = coordinator
        view.addGestureRecognizer(longPress)
        coordinator.longPressGesture = longPress

        let pan = UIPanGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleScrub(_:))
        )
        pan.maximumNumberOfTouches = 1
        pan.delegate = coordinator
        view.addGestureRecognizer(pan)
        coordinator.panGesture = pan

        let pinch = UIPinchGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handlePinch(_:))
        )
        pinch.delegate = coordinator
        view.addGestureRecognizer(pinch)
        coordinator.pinchGesture = pinch

        let doubleTap = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = coordinator
        view.addGestureRecognizer(doubleTap)
        coordinator.doubleTapGesture = doubleTap

        return view
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.feedback.end()
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pinchGesture?.isEnabled = allowsZoomAndPan
        context.coordinator.doubleTapGesture?.isEnabled = allowsZoomAndPan && isZoomed
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: FinancialChartGestureOverlay
        let feedback = ChartScrubFeedback()
        weak var longPressGesture: UILongPressGestureRecognizer?
        weak var panGesture: UIPanGestureRecognizer?
        weak var pinchGesture: UIPinchGestureRecognizer?
        weak var doubleTapGesture: UITapGestureRecognizer?

        private var isLongPressScrubbing = false
        private var lastPanX: CGFloat = 0
        private var lastPinchScale: CGFloat = 1.0

        init(parent: FinancialChartGestureOverlay) {
            self.parent = parent
        }

        @objc func handleScrub(_ gesture: UIGestureRecognizer) {
            if gesture === panGesture && parent.allowsZoomAndPan && parent.isZoomed && !isLongPressScrubbing {
                guard let view = gesture.view, view.bounds.width > 1 else { return }
                let location = gesture.location(in: view)
                switch gesture.state {
                case .began:
                    lastPanX = location.x
                case .changed:
                    let deltaX = location.x - lastPanX
                    lastPanX = location.x
                    let deltaFraction = Double(deltaX / view.bounds.width)
                    parent.onPanChanged(deltaFraction)
                default:
                    break
                }
                return
            }

            switch gesture.state {
            case .began, .changed:
                guard let view = gesture.view, view.bounds.width > 1 else { return }
                let location = gesture.location(in: view)
                isLongPressScrubbing = gesture === longPressGesture
                parent.onScrubChanged(location)
                feedback.move(to: location.x)
            case .ended, .cancelled, .failed:
                isLongPressScrubbing = false
                feedback.end()
                parent.onScrubEnded()
            default:
                break
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard parent.allowsZoomAndPan, let view = gesture.view, view.bounds.width > 1 else {
                return
            }

            switch gesture.state {
            case .began:
                lastPinchScale = 1.0
                feedback.end()
                parent.onScrubEnded()
            case .changed:
                let currentScale = max(gesture.scale, 0.01)
                let deltaFactor = Double(currentScale / max(lastPinchScale, 0.01))
                lastPinchScale = currentScale
                let anchorX = gesture.location(in: view).x
                let anchorFraction = Double(min(max(anchorX / view.bounds.width, 0), 1))
                parent.onPinchChanged(deltaFactor, anchorFraction)
            case .ended, .cancelled, .failed:
                lastPinchScale = 1.0
            default:
                break
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended else { return }
            feedback.end()
            parent.onScrubEnded()
            parent.onDoubleTapReset()
        }

        private static let leadingEdgeBackSwipeExclusionWidth: CGFloat = 24

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panGesture,
               let pan = gestureRecognizer as? UIPanGestureRecognizer,
               let view = pan.view {
                if isLongPressScrubbing {
                    return false
                }
                let velocity = pan.velocity(in: view)
                if pan.location(in: view).x < Self.leadingEdgeBackSwipeExclusionWidth && velocity.x > 0 {
                    return false
                }
                return abs(velocity.x) > abs(velocity.y) * 1.05
            }

            if gestureRecognizer === pinchGesture {
                return parent.allowsZoomAndPan
            }

            if gestureRecognizer === doubleTapGesture {
                return parent.allowsZoomAndPan && parent.isZoomed
            }

            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            return false
        }
    }
}
