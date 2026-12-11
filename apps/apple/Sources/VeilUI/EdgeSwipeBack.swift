#if os(iOS)
import SwiftUI
import UIKit

/// Reliable left-edge swipe-back. A SwiftUI DragGesture on a clear strip was
/// losing the touch race with the message ScrollView, so use the same
/// UIScreenEdgePanGestureRecognizer UIKit apps use.
struct EdgeSwipeBack: UIViewRepresentable {
    let onBack: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onBack: onBack) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isOpaque = false
        let pan = UIScreenEdgePanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handle(_:))
        )
        pan.edges = .left
        pan.cancelsTouchesInView = false
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}

    final class Coordinator: NSObject {
        let onBack: () -> Void
        init(onBack: @escaping () -> Void) { self.onBack = onBack }

        @objc func handle(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard gesture.state == .ended,
                  let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            if translation.x > 60, abs(translation.y) < 130 {
                onBack()
            }
        }
    }
}
#endif

#if os(iOS)

/// Attaches the interactive back gesture to the window, so the message
/// ScrollView cannot win the gesture race. The view tracks the drag in real
/// time; the conversation shell follows the finger and decides on release
/// whether the swipe actually leaves the DM.
struct WindowEdgeBack: UIViewRepresentable {
    /// Called continuously with the horizontal drag distance from the edge.
    let onChanged: (CGFloat) -> Void
    /// Called once on release. Parameters: distance, horizontal velocity,
    /// cancelled.
    let onEnded: (CGFloat, CGFloat, Bool) -> Void

    final class EdgeView: UIView, UIGestureRecognizerDelegate {
        var onChanged: ((CGFloat) -> Void)?
        var onEnded: ((CGFloat, CGFloat, Bool) -> Void)?
        private var pan: UIPanGestureRecognizer?
        private var startX: CGFloat = 0
        private var tracking = false
        private var failed = false
        private let edgeZone: CGFloat = 40

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.pan == nil else { return }
                let gesture = UIPanGestureRecognizer(target: self, action: #selector(self.handle(_:)))
                gesture.maximumNumberOfTouches = 1
                // Window-level so the message ScrollView cannot win the touch
                // race. Simultaneous recognition keeps vertical scrolling and
                // row reply gestures working; this recognizer simply declines
                // to track anything that is not an edge-originated horizontal
                // drag.
                gesture.cancelsTouchesInView = false
                gesture.delegate = self
                window.addGestureRecognizer(gesture)
                self.pan = gesture
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc private func handle(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let point = gesture.location(in: view)
            let translation = gesture.translation(in: view)
            switch gesture.state {
            case .began:
                startX = point.x
                tracking = false
                failed = false
            case .changed:
                guard !failed else { return }
                if !tracking {
                    guard startX <= edgeZone else {
                        failed = true
                        return
                    }
                    let dx = translation.x
                    let dy = abs(translation.y)
                    // Lock to the dominant axis after a small slop. A vertical
                    // scroll or a leftward drag never becomes a back swipe.
                    if dx > 8, dx > dy * 1.15 {
                        tracking = true
                    } else if dy > 12 || dx < -8 {
                        failed = true
                        return
                    } else {
                        return
                    }
                }
                onChanged?(max(0, translation.x))
            case .ended, .cancelled, .failed:
                if tracking {
                    onEnded?(
                        max(0, translation.x),
                        gesture.velocity(in: view).x,
                        gesture.state != .ended
                    )
                }
                tracking = false
                failed = false
            default:
                break
            }
        }

        deinit {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
        }
    }

    func makeUIView(context: Context) -> EdgeView {
        let view = EdgeView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onChanged = onChanged
        view.onEnded = onEnded
        return view
    }

    func updateUIView(_ view: EdgeView, context: Context) {
        view.onChanged = onChanged
        view.onEnded = onEnded
    }
}

#endif

