import SwiftUI
import WebKit

/// Embedded Douyu login page. The phone never loads a live room here;
/// this WebView is only used for passport.douyu.com authentication.
struct DouyuLoginWebView: UIViewRepresentable {
    let clearSessionTrigger: UUID
    var onStatusChange: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onStatusChange: onStatusChange, lastClearTrigger: clearSessionTrigger)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = DYCConstants.mobileUserAgent
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        Task { @MainActor in
            await DouyuAuth.shared.restoreCookies(to: webView)
            webView.load(URLRequest(url: DYCConstants.loginURL))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onStatusChange = onStatusChange
        if context.coordinator.lastClearTrigger != clearSessionTrigger {
            context.coordinator.lastClearTrigger = clearSessionTrigger
            Task { @MainActor in
                await DouyuAuth.shared.clearSession(webView: uiView)
                uiView.load(URLRequest(url: DYCConstants.loginURL))
                onStatusChange()
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var webView: WKWebView?
        var onStatusChange: () -> Void
        var lastClearTrigger: UUID

        init(onStatusChange: @escaping () -> Void, lastClearTrigger: UUID) {
            self.onStatusChange = onStatusChange
            self.lastClearTrigger = lastClearTrigger
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                await DouyuAuth.shared.captureCookies(from: webView)
                onStatusChange()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onStatusChange()
        }
    }
}
