import SwiftUI
import WebKit

struct WebLoginView: View {
    let title: String
    let url: URL
    let onFinish: (String?) -> Void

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
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            Task {
                                let token = await coordinator.syncCookiesAndExtractToken()
                                onFinish(token)
                                dismiss()
                            }
                        }
                    }
                }
        }
    }
}

@MainActor
final class WebViewCoordinator: NSObject, ObservableObject, WKNavigationDelegate {
    weak var webView: WKWebView?

    func syncCookiesAndExtractToken() async -> String? {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies = await store.allCookies()
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
        }

        // Проверяем localStorage и cookie на наличие JWT-токена (eyJ...)
        let js = """
        (function() {
            var found = '';
            try {
                for (var i = 0; i < localStorage.length; i++) {
                    var k = localStorage.key(i);
                    var v = localStorage.getItem(k);
                    if (v && v.indexOf('eyJ') !== -1) {
                        if (v.startsWith('{')) {
                            try {
                                var obj = JSON.parse(v);
                                if (obj.accessToken) return obj.accessToken;
                                if (obj.token) return obj.token;
                            } catch(e) {}
                        }
                        if (v.startsWith('eyJ')) return v;
                    }
                }
            } catch(e) {}
            return found;
        })()
        """
        if let webView,
           let result = try? await webView.evaluateJavaScript(js) as? String,
           !result.isEmpty {
            return result
        }

        // Ищем JWT-токен в куках
        if let jwtCookie = cookies.first(where: { $0.value.hasPrefix("eyJ") }) {
            return jwtCookie.value
        }
        return nil
    }
}

private struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    let coordinator: WebViewCoordinator

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = coordinator
        coordinator.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
