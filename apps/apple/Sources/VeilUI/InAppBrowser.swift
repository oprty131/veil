import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#endif

/// Veil's own in-app browser: a WKWebView with a compact title bar. No
/// SFSafariViewController and no hand-off to the system browser, so links in
/// messages always stay inside Veil.
@MainActor
final class BrowserModel: ObservableObject {
    weak var webView: WKWebView?
    @Published var title = ""
    @Published var progress: Double = 0.1
    @Published var canGoBack = false

    func back() {
        if webView?.canGoBack == true { webView?.goBack() }
    }
}

struct InAppBrowser: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = BrowserModel()

    private var host: String {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.host ?? url.absoluteString
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(VeilTheme.text)
                        .frame(width: 30, height: 30)
                        .background(VeilTheme.elevated, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("browser-close")
                .accessibilityLabel("Close browser")

                Button { model.back() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(model.canGoBack ? VeilTheme.text : VeilTheme.muted.opacity(0.4))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .disabled(!model.canGoBack)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.title.isEmpty ? host : model.title)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(VeilTheme.text)
                        .lineLimit(1)
                    Text(host)
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(VeilTheme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)

                Button {
                    PlatformLink.open(url)
                } label: {
                    Image(systemName: "safari")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(VeilTheme.text)
                        .frame(width: 30, height: 30)
                        .background(VeilTheme.elevated, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("browser-open-external")
                .accessibilityLabel("Open in browser")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(VeilTheme.panel)

            if model.progress < 1 {
                ProgressView(value: model.progress)
                    .tint(VeilTheme.violet)
            }

            BrowserWebView(url: url, model: model)
        }
        .background(VeilTheme.background)
        .accessibilityIdentifier("in-app-browser")
    }
}

#if os(iOS)
private struct BrowserWebView: UIViewRepresentable {
    let url: URL
    let model: BrowserModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.observe(webView)
        model.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: BrowserModel
        private var observation: NSKeyValueObservation?

        init(model: BrowserModel) { self.model = model }

        func observe(_ webView: WKWebView) {
            observation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in self?.model.progress = webView.estimatedProgress }
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in self.model.progress = 0.1 }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.model.progress = 1
                self.model.canGoBack = webView.canGoBack
                self.model.title = webView.title ?? ""
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            Task { @MainActor in self.model.canGoBack = webView.canGoBack }
        }
    }
}
#elseif os(macOS)
private struct BrowserWebView: NSViewRepresentable {
    let url: URL
    let model: BrowserModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.observe(webView)
        model.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: BrowserModel
        private var observation: NSKeyValueObservation?

        init(model: BrowserModel) { self.model = model }

        func observe(_ webView: WKWebView) {
            observation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in self?.model.progress = webView.estimatedProgress }
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in self.model.progress = 0.1 }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.model.progress = 1
                self.model.canGoBack = webView.canGoBack
                self.model.title = webView.title ?? ""
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            Task { @MainActor in self.model.canGoBack = webView.canGoBack }
        }
    }
}
#endif

/// Identifiable wrapper so `.sheet(item:)` can present a URL.
struct BrowserTarget: Identifiable {
    let url: URL
    /// Stable identity: a fresh UUID on every SwiftUI body pass made
    /// `fullScreenCover(item:)` think the item changed and refuse to present.
    var id: String { url.absoluteString }
}


#if os(iOS)
@MainActor
enum BrowserPresenter {
    static func present(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.keyWindow?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        let host = UIHostingController(rootView: InAppBrowser(url: url))
        host.modalPresentationStyle = .fullScreen
        top.present(host, animated: true)
    }
}
#endif

extension View {
    /// Full-screen on iPhone/iPad (like X/TikTok's in-app browser); a sheet on
    /// macOS where fullScreenCover is unavailable.
    @ViewBuilder
    func veilBrowserCover(item: Binding<BrowserTarget?>) -> some View {
        #if os(iOS)
        self.fullScreenCover(item: item) { target in
            InAppBrowser(url: target.url)
        }
        #else
        self.sheet(item: item) { target in
            InAppBrowser(url: target.url)
        }
        #endif
    }
}
