import AriKit
import SwiftUI
import WebKit

/// The desktop or the dashboard, which the server draws. It uses the login from the chats screen.
/// Taking control of the desktop needs Face ID, so a waiting request shows up right here.
struct ServerPageView: View {
    let title: String
    let url: URL
    @ObservedObject var ari: Ari
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Close") { ari.page = nil }.buttonStyle(.ledger())
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            if let approval = ari.approvals.first {
                RequestView(ari: ari, approval: approval)
                    .id(approval.id)
                    .padding()
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.gold) }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
            if failed {
                VStack(spacing: 16) {
                    Text(CallProblem.unreachable.text)
                    Button("Try again") {
                        failed = false
                        attempt += 1
                    }
                    .buttonStyle(.ledger(.main))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ServerPage(url: url, failed: $failed).id(attempt).accessibilityLabel(title)
            }
        }
        .background(.black)
        .interactiveDismissDisabled()   // dragging moves the mouse on the desktop
        .task {
            while !Task.isCancelled {
                await ari.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct ServerPage: UIViewRepresentable {
    let url: URL
    @Binding var failed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.bounces = false
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_: WKWebView, context _: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator _: Coordinator) {
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)   // closes the screen's connection, which also ends control
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let page: ServerPage
        init(_ page: ServerPage) { self.page = page }

        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let to = action.request.url else { return .cancel }
            return to.host == page.url.host && to.port == page.url.port && to.path.hasPrefix(page.url.path) || to.absoluteString == "about:blank" ? .allow : .cancel
        }

        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
            if (error as? URLError)?.code != .cancelled, (error as NSError).domain == NSURLErrorDomain { page.failed = true }
        }

        func webViewWebContentProcessDidTerminate(_ web: WKWebView) { web.reload() }
    }
}
