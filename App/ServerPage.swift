import AriKit
import SwiftUI
import WebKit

/// The desktop or the dashboard, which the server draws. It's signed in with the phone's key, apart from the chats.
/// Taking control of the desktop needs Face ID, so a waiting request shows up right here.
struct ServerPageView: View {
    let title: String
    let url: URL
    @ObservedObject var ari: Ari
    var talks = false   // the desktop: talk to the chat under it without leaving the screen
    @ObservedObject private var talk = Talk.shared
    @AppStorage(TextSize.key) private var percent = 100.0
    @State private var failed = false
    @State private var attempt = 0
    @Binding var full: Bool   // the desktop page asked for the whole screen (desktop/web/desktop.js)

    var body: some View {
        VStack(spacing: 0) {
            if !full {
                SectionBar(title: title, talks: !talks) { if talks { talking } }
            }
            if talks, case .failed(let why) = talk.state {
                Text(why.text).font(.footnote).foregroundStyle(Color.warning).padding(.horizontal).padding(.bottom, 8)
            }
            if let approval = ari.approvals.first {
                RequestView(ari: ari, approval: approval)
                    .id(approval.id)
                    .card()
                    .overlay { RoundedRectangle.card.strokeBorder(Color.gold.opacity(0.6)) }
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
                ServerPage(url: url, percent: talks ? 100 : percent, failed: $failed, full: $full).id(attempt).accessibilityLabel(title)
                    .ignoresSafeArea(.container, edges: full ? .all : [])   // the page keeps clear of the notch itself
            }
        }
        .background(Color.ground)
        .statusBarHidden(full)
        .persistentSystemOverlays(full ? .hidden : .automatic)
        .onChange(of: full) { _, full in Self.turn(sideways: full) }
        .onChange(of: failed) { _, failed in if failed { full = false } }   // the way out was on the page
        .onDisappear { if full { Self.turn(sideways: false); full = false } }
        .onChange(of: talk.chat) { _, chat in   // a new conversation got its chat: show that one under the desktop
            guard talks, talk.isOn, let chat, let home = ari.home else { return }
            Task { _ = try? await ari.send(home.attachToDesktop(chat)) }
        }
        .task {
            while !Task.isCancelled {
                await ari.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private extension ServerPageView {
    /// The desktop is wide, so it's much bigger that way. Afterwards the phone turns as usual again.
    static func turn(sideways: Bool) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: sideways ? .landscape : .portrait))
    }

    @ViewBuilder var talking: some View {
        if talk.isOn {
            Button(talk.state == .connecting ? "Connecting…" : talk.muted ? "Unmute" : "Mute") { Task { await talk.toggleMute() } }
                .buttonStyle(.ledger(slim: true))
                .disabled(talk.state != .live)
            Button("End") { Task { await talk.end() } }.buttonStyle(.ledger(.danger, slim: true)).accessibilityLabel("End talking")
        } else {
            Button { Task { await start() } } label: { Image(systemName: "waveform") }.buttonStyle(.ledger(.main, slim: true)).accessibilityLabel("Talk")
        }
    }

    /// In the chat that's attached now, or a new one.
    func start() async {
        guard let home = ari.home else { return }
        let now: DesktopChat? = await ari.fetch(home.desktopChat)
        await talk.start(in: now?.id)
        talk.showing = false   // stay on the desktop, also after closing it
    }
}

extension Ari {
    /// In memory only, and gone when the app closes. Shared, so the 3D viewer and pictures load once and not for every preview.
    private static let kept = WKWebsiteDataStore.nonPersistent()

    /// For pages from the server. They keep nothing on the phone, and share no login with the chats.
    static func pageView(_ setup: WKWebViewConfiguration = WKWebViewConfiguration()) -> WKWebView {
        setup.websiteDataStore = kept
        setup.applicationNameForUserAgent = "Mobile/15E148 AriSection"   // the pages then leave out their own title
        return WKWebView(frame: .zero, configuration: setup)
    }

    private static var signedIn = Date.distantPast   // the server forgets a sign-in after 12 hours, or when it restarts

    /// Right away when it's already signed in. Asking the server first can take a second on a slow connection.
    /// It still asks, afterwards: if the server had forgotten, the page tries itself again until the new sign-in is there.
    func signInFast(_ web: WKWebView) async -> Bool {
        guard Date().timeIntervalSince(Self.signedIn) < 11 * 3600 else { return await signIn(web) }
        Task { _ = await signIn(web) }
        return true
    }

    func signIn(_ web: WKWebView) async -> Bool {
        guard let home, let session: Session = await fetch(home.session), let cookie = home.cookie(session) else { return false }
        await web.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        Self.signedIn = Date()
        return true
    }
}

private struct ServerPage: UIViewRepresentable {
    let url: URL
    let percent: Double
    @Binding var failed: Bool
    @Binding var full: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let web = Ari.pageView()
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.ground)
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.watching = web.observe(\.url) { [weak coordinator = context.coordinator] web, _ in
            Task { @MainActor in coordinator?.page.full = web.url?.fragment == "full" }
        }
        Task {
            if await Ari.shared.signIn(web) { web.load(URLRequest(url: url)) } else { failed = true }
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context _: Context) { web.pageZoom = percent / 100 }

    static func dismantleUIView(_ web: WKWebView, coordinator _: Coordinator) {
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)   // closes the screen's connection, which also ends control
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let page: ServerPage
        var watching: NSKeyValueObservation?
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
