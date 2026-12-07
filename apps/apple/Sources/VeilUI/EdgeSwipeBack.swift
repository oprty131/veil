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

/// Attaches the edge gesture to the window, so the message ScrollView cannot
/// win the gesture race. Place this as a zero-size background while a DM is open.
struct WindowEdgeBack: UIViewRepresentable {
    let onBack: () -> Void

    final class EdgeView: UIView, UIGestureRecognizerDelegate {
        var onBack: (() -> Void)?
        private var pan: UIPanGestureRecognizer?
        private var startX: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.pan == nil else { return }
                let gesture = UIPanGestureRecognizer(target: self, action: #selector(self.handle(_:)))
                gesture.maximumNumberOfTouches = 1
                // Window-level so the message ScrollView cannot win the touch
                // race. A plain pan works for both physical edge swipes and the
                // simulator/UI-test drag that starts just inside the edge.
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
            if gesture.state == .began {
                startX = point.x
                return
            }
            guard gesture.state == .ended else { return }
            let translation = gesture.translation(in: view)
            // A shallow rightward swipe that began inside the left edge zone.
            if startX <= 64, translation.x > 42, abs(translation.y) < 180 {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onBack?()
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
        view.onBack = onBack
        return view
    }

    func updateUIView(_ view: EdgeView, context: Context) {
        view.onBack = onBack
    }
}

#endif
