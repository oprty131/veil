import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Reliable share button. `ShareLink` silently did nothing in some
/// fullScreenCover presentations, so iOS uses UIActivityViewController
/// directly and macOS keeps the native ShareLink picker.
struct ShareSheetButton<Label: View>: View {
    let items: [Any]
    @ViewBuilder var label: () -> Label

    #if os(iOS)
    @State private var presented = false
    #endif

    var body: some View {
        #if os(iOS)
        Button { presented = true } label: { label() }
            .buttonStyle(.plain)
            .sheet(isPresented: $presented) {
                ActivityView(items: items)
                    .presentationDetents([.medium, .large])
            }
        #else
        ShareLink(items: items.compactMap { $0 as? URL }) { label() }
            .buttonStyle(.plain)
        #endif
    }
}

#if os(iOS)
private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = UIView()
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
