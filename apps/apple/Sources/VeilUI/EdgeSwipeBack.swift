#if os(iOS)
import SwiftUI
import UIKit

/// Interactive left-edge back gesture.
///
/// This is a narrow strip pinned to the left edge of the conversation shell,
/// not a window-global recognizer: sheets, the call surface, the gallery and
/// the browser therefore cover it and cannot accidentally leave the DM. The
/// strip itself is the edge zone, so scroll views and reply gestures larger
/// than 20 pt from the edge are never captured.
struct EdgeBackPan: UIViewRepresentable {
    /// Horizontal drag distance from the edge, in screen points.
    let onChanged: (CGFloat) -> Void
    /// Final distance, horizontal velocity, cancelled.
    let onEnded: (CGFloat, CGFloat, Bool) -> Void

    final class EdgeView: UIView {
        var onChanged: ((CGFloat) -> Void)?
        var onEnded: ((CGFloat, CGFloat, Bool) -> Void)?
        private var pan: UIPanGestureRecognizer?
        private var tracking = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard pan == nil else { return }
            // A plain pan inside a 20 pt strip is deliberately used instead of
            // UIScreenEdgePanGestureRecognizer: the latter is strict about the
            // system edge region and was unreliable in the simulator. The strip
            // itself is the edge zone, so a touch that reaches this view is
            // already an edge-originated touch.
            let gesture = UIPanGestureRecognizer(
                target: self,
                action: #selector(handle(_:))
            )
            gesture.maximumNumberOfTouches = 1
            gesture.cancelsTouchesInView = false
            addGestureRecognizer(gesture)
            pan = gesture
        }

        @objc private func handle(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            switch gesture.state {
            case .began:
                tracking = true
            case .changed:
                guard tracking else { return }
                let dx = translation.x
                let dy = translation.y
                // Once the finger clearly turns vertical, this is a scroll,
                // not a back swipe. Cancel the pull instead of drifting the
                // whole DM sideways under the thumb.
                if abs(dy) > max(10, abs(dx) * 1.25) {
                    tracking = false
                    onEnded?(0, 0, true)
                    return
                }
                if dx > 0 { onChanged?(dx) }
            case .ended:
                guard tracking else { return }
                tracking = false
                let dy = abs(translation.y)
                let horizontal = translation.x > 0 && abs(translation.x) > dy * 1.15
                onEnded?(max(0, translation.x),
                         gesture.velocity(in: view).x,
                         !horizontal)
            case .cancelled, .failed:
                guard tracking else { return }
                tracking = false
                onEnded?(0, 0, true)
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
        view.isOpaque = false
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
