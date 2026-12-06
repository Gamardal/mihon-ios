import SwiftUI
import WebKit

struct WebLoginView: View {
    let title: String
    let url: URL
    let onFinish: (String?, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var coordinator = WebViewCoordinator()

    var body: some View {
        NavigationStack {
            WebViewRepresentable(url: url, coordinator: coordinator)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { dismiss() }
                    }
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            coordinator.webView?.reload()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            Task {
                                let (token, cookieHeader) = await coordinator.syncCookiesAndExtractAuth()
                                onFinish(token, cookieHeader)
                                dismiss()
                            }
                        }
                    }
                }
        }
    }
}

@MainActor
final class WebViewCoordinator: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    weak var webView: WKWebView?

    // Открываем popup / target="_blank" окна (OAuth, кнопки входа) в том же WebView
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func syncCookiesAndExtractAuth() async -> (token: String?, cookieHeader: String?) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
        }

        let cookieHeader = cookies
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")

        let js = """
        (function() {
            try {
                for (var i = 0; i < localStorage.length; i++) {
                    var k = localStorage.key(i);
                    var v = localStorage.getItem(k);
                    if (!v) continue;
                    if (v.startsWith('eyJ')) return v;
                    if (v.startsWith('{')) {
                        try {
                            var obj = JSON.parse(v);
                            if (obj.accessToken) return obj.accessToken;
                            if (obj.access_token) return obj.access_token;
                            if (obj.token) return obj.token;
                        } catch(e) {}
                    }
                }
                for (var j = 0; j < sessionStorage.length; j++) {
                    var sk = sessionStorage.key(j);
                    var sv = sessionStorage.getItem(sk);
                    if (sv && sv.startsWith('eyJ')) return sv;
                }
            } catch(e) {}
            return '';
        })()
        """
        var token: String?
        if let webView,
           let result = try? await webView.evaluateJavaScript(js) as? String,
           !result.isEmpty {
            token = result
        } else if let jwtCookie = cookies.first(where: { $0.value.hasPrefix("eyJ") }) {
            token = jwtCookie.value
        }

        return (token, cookieHeader.isEmpty ? nil : cookieHeader)
    }
}

private struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    let coordinator: WebViewCoordinator

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinator.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
