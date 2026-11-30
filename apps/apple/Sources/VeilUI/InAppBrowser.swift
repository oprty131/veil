import SwiftUI

#if os(iOS)
import SafariServices

/// In-app browser, the same pattern X and TikTok use: the page opens inside
/// Veil with Safari's controls instead of switching apps.
struct InAppBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        let controller = SFSafariViewController(url: url, configuration: configuration)
        controller.preferredControlTintColor = UIColor(VeilTheme.violet)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#elseif os(macOS)
import WebKit

struct InAppBrowser: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}
}
#endif

/// Identifiable wrapper so `.sheet(item:)` can present a URL.
struct BrowserTarget: Identifiable {
    let id = UUID()
    let url: URL
}
