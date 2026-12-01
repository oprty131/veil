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
