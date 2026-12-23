import AriKit
import SwiftUI
import WebKit

/// Open WebUI. The page gets no access to the app itself: no scripts are added, and the phone's key never goes near it.
@MainActor
final class Chats: NSObject, ObservableObject {
    let home: Home
    let web = WKWebView()
    @Published private(set) var open: String?   // the chat on screen
    @Published private(set) var failed = false
    private var watching: NSKeyValueObservation?

    init(home: Home) {
        self.home = home
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .black
        watching = web.observe(\.url, options: [.initial, .new]) { [weak self] web, _ in
            Task { @MainActor in self?.open = home.chatID(in: web.url) }
        }
        Task {
            for _ in 0 ..< 50 where Talk.shared.state == .connecting { try? await Task.sleep(for: .milliseconds(100)) }   // Siri opened the app: talking comes first
            if web.url == nil { web.load(URLRequest(url: home.chats)) }
        }
    }

    func show(_ chat: String) {
        web.load(URLRequest(url: home.chat(chat), cachePolicy: .reloadRevalidatingCacheData))
    }

    func retry() {
        failed = false
        web.load(URLRequest(url: web.url ?? home.chats))
    }
}

extension Chats: WKNavigationDelegate, WKUIDelegate {
    /// Pages from Ari's server stay here. Anything else you tap opens in Safari, and nothing else may take over the screen.
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if let frame = action.targetFrame, !frame.isMainFrame { return .allow }
        if let preview = home.preview(in: url) {
            Ari.shared.preview = preview.id
            return .cancel
        }
        if url.host == home.host, url.scheme == "http", action.targetFrame != nil { return .allow }
        if action.navigationType == .linkActivated, ["http", "https", "mailto", "tel"].contains(url.scheme) {
            if url.host == home.host { web.load(URLRequest(url: url)) } else { await UIApplication.shared.open(url) }
        }
        return .cancel
    }

    func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation!) { failed = false }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled, (error as NSError).domain == NSURLErrorDomain { failed = true }
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { web.reload() }   // iOS drops the page when memory is short
}

struct ChatsView: UIViewRepresentable {
    let chats: Chats

    func makeUIView(context _: Context) -> WKWebView { chats.web }
    func updateUIView(_: WKWebView, context _: Context) {}
}
