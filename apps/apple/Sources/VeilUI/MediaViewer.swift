import SwiftUI
import VeilCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Full-screen, Discord-style image viewer. The native scroll view gives us
/// smooth pinch zoom and double-tap zoom without pulling in another package.
extension View {
    /// fullScreenCover is unavailable on macOS, so macOS gets a large sheet.
    @ViewBuilder
    func veilImageCover<Content: View>(isPresented: Binding<Bool>,
                                       @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented) { content().frame(minWidth: 560, minHeight: 480) }
        #endif
    }

    @ViewBuilder
    func veilPlayerCover<Content: View>(isPresented: Binding<Bool>,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented) { content().frame(minWidth: 560, minHeight: 420) }
        #endif
    }
}

struct ImageLightbox: View {
    let filename: String
    /// Local file (or final URL) used by the share sheet.
    let imageURL: URL
    /// Signed remote URL used by "Open in browser"; nil for a local-only send.
    let openURL: URL?
    #if os(iOS)
    let image: UIImage
    #else
    let image: NSImage
    #endif

    @Environment(\.dismiss) private var dismiss
    @State private var saved = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear.ignoresSafeArea()
            #if os(iOS)
            ZoomableImage(image: image).ignoresSafeArea()
            #else
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
            HStack(spacing: 10) {
                if let openURL {
                    Button {
                        PlatformLink.open(openURL)
                    } label: {
                        Image(systemName: "safari")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(.black.opacity(0.48), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open image in browser")
                }
                Button {
                    saveImage()
                } label: {
                    Image(systemName: saved ? "checkmark" : "arrow.down.to.line")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.48), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save image")
                ShareSheetButton(items: [imageURL]) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.48), in: Circle())
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.48), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 18)
            .padding(.trailing, 18)
        }
        .preferredColorScheme(.dark)
    }

    private func saveImage() {
        #if os(iOS)
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        saved = true
        #else
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename.isEmpty ? "veil-image.png" : filename
        guard panel.runModal() == .OK, let destination = panel.url,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: destination)
        saved = true
        #endif
    }
}

#if os(iOS)
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ZoomScrollView {
        let scroll = ZoomScrollView()
        scroll.backgroundColor = .clear
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.bouncesZoom = true
        scroll.maximumZoomScale = 5
        scroll.minimumZoomScale = 1
        scroll.delegate = context.coordinator
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.imageView.image = image
        scroll.imageView.contentMode = .scaleAspectFit
        scroll.imageView.clipsToBounds = true
        scroll.imageView.isUserInteractionEnabled = true
        scroll.addSubview(scroll.imageView)
        context.coordinator.imageView = scroll.imageView
        context.coordinator.scrollView = scroll

        let doubleTap = UITapGestureRecognizer(target: context.coordinator,
                                                action: #selector(Coordinator.doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.imageView.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ scroll: ZoomScrollView, context: Context) {
        if scroll.imageView.image !== image {
            scroll.imageView.image = image
            scroll.setNeedsLayout()
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func doubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scroll = scrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 3, height: scroll.bounds.height / 3)
                let rect = CGRect(origin: CGPoint(x: point.x - size.width / 2,
                                                  y: point.y - size.height / 2), size: size)
                scroll.zoom(to: rect, animated: true)
            }
        }
    }
}

private final class ZoomScrollView: UIScrollView {
    let imageView = UIImageView()

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if zoomScale <= 1.001 {
            imageView.frame = aspectFit(imageView.image?.size ?? .zero, in: bounds.size)
            contentSize = imageView.frame.size
            contentInset = UIEdgeInsets(top: max(0, (bounds.height - imageView.frame.height) / 2),
                                        left: max(0, (bounds.width - imageView.frame.width) / 2),
                                        bottom: 0, right: 0)
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
    }

    private func aspectFit(_ imageSize: CGSize, in bounds: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(origin: .zero, size: bounds) }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(origin: .zero, size: size)
    }
}
#endif
