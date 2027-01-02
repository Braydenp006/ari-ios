import AriKit
import LocalAuthentication
import SwiftUI
import VisionKit
import WebKit

/// Open WebUI. The page gets no access to the app itself, and the phone's key never goes near it. The app calls a few functions of the page, and the page tells it a few things: whether its list is open, the text size, and that you tapped Talk or a section.
@MainActor
final class Chats: NSObject, ObservableObject {
    let home: Home
    let web = {
        let setup = WKWebViewConfiguration()
        setup.applicationNameForUserAgent = "Mobile/15E148 AriSaves AriLocks"   // webui/loader.js shows download buttons and Unlock when it sees these
        setup.allowsInlineMediaPlayback = true
        setup.mediaTypesRequiringUserActionForPlayback = []   // Read aloud fetches the sound first, so iOS no longer sees the tap
        return PageView(frame: .zero, configuration: setup) as WKWebView
    }()
    @Published private(set) var open: String?   // the chat on screen
    @Published private(set) var failed = false
    @Published private(set) var ready = false     // its first page is on screen, with shapes of its own from there
    @Published private(set) var unlocked = false   // the Locked folder is open, until you leave the app
    @Published private(set) var covered = false    // it's being locked again: nothing of it may show meanwhile
    @Published private(set) var sidebar = false    // it has its own row at the bottom of the screen
    @Published private(set) var own = false        // Ari's own chat screen, which has a Talk button. Open WebUI doesn't
    @Published private(set) var at = "now"         // what Ari's own screen shows: "now", "chats" (the list) or "chat"
    @Published private(set) var fills = UserDefaults.standard.bool(forKey: "ownChats")        // it has the whole screen, under the clock too, and the app's bar floats in front
    @Published private(set) var inside = ""        // which of its own pages is open, such as "library"
    let list = ListEdge()
    private var listed: [String] = []
    private var foot = 0.0
    private var pages = 0   // how many it has loaded
    private var direct = UserDefaults.standard.bool(forKey: "ownChats")   // it was the last one here, so go there without loading Open WebUI first
    private var sizing: NSObjectProtocol?
    private var watching: NSKeyValueObservation?
    private var holding: NSKeyValueObservation?
    private let saver = Saver()

    init(home: Home) {
        self.home = home
        super.init()
        web.scrollView.contentInsetAdjustmentBehavior = .never   // the page keeps clear of the bar and the edges itself
        web.navigationDelegate = self
        web.configuration.userContentController.add(Ear { [weak self] in if let open = $0 as? Bool { self?.sidebar = open } }, name: "ariSidebar")   // webui/loader.js
        web.configuration.userContentController.add(Ear { [weak self] in self?.hear($0) }, name: "ariApp")   // chat/web/ui.js
        web.configuration.userContentController.addUserScript(WKUserScript(source: "window.ariBuild = 26", injectionTime: .atDocumentStart, forMainFrameOnly: true))   // what this app can do for it
        web.configuration.userContentController.addScriptMessageHandler(PhoneNotes { [weak self] in self?.own == true && self?.home.isChats(self?.web.url) == true }, contentWorld: .page, name: "ariNotes")   // chat/web/phone.js
        web.uiDelegate = self
        web.allowsLinkPreview = false   // holding a chat in the sidebar opens its menu (webui/loader.js)
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.ground)
        watching = web.observe(\.url, options: [.initial, .new]) { [weak self] web, _ in
            Task { @MainActor in self?.moved() }
        }
        holding = web.scrollView.observe(\.contentOffset, options: .new) { [weak self] scroll, _ in   // iOS slides the page up for the keyboard, but this one makes room by itself
            MainActor.assumeIsolated { if self?.own == true, scroll.contentOffset.y != 0 { scroll.contentOffset = .zero } }
        }
        sizing = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resize() }
        }
        Task {
            for _ in 0 ..< 50 where Talk.shared.state == .connecting { try? await Task.sleep(for: .milliseconds(100)) }   // Siri opened the app: talking comes first
            if web.url == nil { web.load(URLRequest(url: start)) }
        }
    }

    func show(_ chat: String) {
        web.load(URLRequest(url: direct ? home.ownChat(chat) : home.chat(chat), cachePolicy: .reloadRevalidatingCacheData))
    }

    /// Into the message box of the chat on screen, by webui/loader.js. You send it yourself.
    func attach(_ file: Data, _ words: String, name: String = "marked.jpg", type: String = "image/jpeg") async {
        let done = try? await web.callAsyncJavaScript("return await window.ariAttach(file, words, name, type)", arguments: ["file": file.base64EncodedString(), "words": words, "name": name, "type": type], contentWorld: .page)
        if done as? Bool != true { Ari.shared.problem = "It didn't get into the message box. Open a chat and try again." }
    }

    /// The page only hides locked chats; checking that it's you happens here.
    func unlock() async {
        guard (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Opens your locked chats")) == true else { return }
        unlocked = await tell("open")
    }

    func lock() {
        guard unlocked else { return }
        covered = true   // until the page has loaded again
        Task {
            if await tell("close") { unlocked = false } else { web.load(URLRequest(url: start)) }
        }
    }

    deinit { if let sizing { NotificationCenter.default.removeObserver(sizing) } }

    private var start: URL { direct ? home.ownChats : home.chats }

    /// Back to the chats from another page here, such as Studio or the study cards.
    func returnToChats() {
        if own { web.evaluateJavaScript("window.ariClose?.()") }   // Scheduled, Notes or the Library
        if !home.isChats(web.url) || web.url?.path.hasPrefix("/artifacts") == true { web.load(URLRequest(url: start)) }
    }

    private func moved() {
        open = home.chatID(in: web.url)
        web.allowsBackForwardNavigationGestures = !home.isChats(web.url)   // there, swiping pulls out the list
        resize()
    }

    /// What Ari's own chat screen says. Frames inside it can't.
    private func hear(_ said: Any) {
        guard home.isChats(web.url), let said = said as? [String: Any] else { return }
        if let main = said["main"] as? Bool {   // it's on screen, and whether it's your main one
            (own, direct, fills) = (true, main, true)
            list.move(to: 0, shade: 0, over: 0)
            bar(foot)
            UserDefaults.standard.set(main, forKey: "ownChats")
            (sized, paced, felt) = (0, 0, "")
            resize()
            talking(Talk.shared.isOn)
            waiting(Ari.shared.approvals.count)
            listing(listed)
            web.evaluateJavaScript("window.ariTabs?.()")   // the bar has Now and Chats: its list is a page then
        }
        if let at = said["at"] as? String, self.at != at { self.at = at }
        if let page = said["inside"] as? String, inside != page { inside = page }
        if let edge = (said["list"] as? NSNumber)?.doubleValue, let shade = (said["shade"] as? NSNumber)?.doubleValue, let ms = (said["ms"] as? NSNumber)?.doubleValue { list.move(to: edge, shade: shade, over: ms / 1000) }
        if let size = (said["size"] as? NSNumber)?.doubleValue, TextSize.range.contains(size) { UserDefaults.standard.set(size, forKey: TextSize.key) }
        Feel.hear(said)
        if let title = said["approve"] as? String { Task { await Ari.shared.approve(titled: title) } }
        switch said["open"] as? String {
        case "talk": Talk.shared.open(in: open)
        case let name? where Ari.Page(rawValue: name)?.isSheet == false: Ari.shared.page = Ari.Page(rawValue: name)
        case "scan": if VNDocumentCameraViewController.isSupported { Ari.shared.scanning = true } else { Ari.shared.problem = "This phone can't scan documents." }
        default: break
        }
    }

    private var sized = 0.0, paced = 0.0, felt = ""
    /// Ari's own screen does its own sizes.
    private func resize() {
        if own, paced != Pace.now {
            paced = Pace.now
            web.evaluateJavaScript("window.ariPace = \(paced)")
        }
        if own, felt != Feel.script {
            felt = Feel.script
            web.evaluateJavaScript(felt)
        }
        let now = TextSize.now
        guard own, sized != now else { return }
        sized = now
        web.evaluateJavaScript("window.ariSize?.(\(Int(now)))")
    }

    /// How much of the page the app's bar covers, above the safe area.
    func bar(_ height: Double) {
        foot = height
        edge()
    }

    /// One number, with the iPhone's own edge in it. The page can't always tell how big that is, and then its message box sat behind the bar or far above it.
    func edge() {
        guard own else { return }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        if let top = window?.safeAreaInsets.top, top > 0 { web.evaluateJavaScript("window.ariClock?.(\(Int(top.rounded())))") }   // none sideways, and the page knows that
        web.evaluateJavaScript("window.ariFoot?.(\(Int((foot + (window?.safeAreaInsets.bottom ?? 34)).rounded())))")
    }

    /// How many requests need a yes, for the Inbox icon in the list.
    func waiting(_ count: Int) { if own { web.evaluateJavaScript("window.ariWaiting?.(\(count))") } }

    /// Which buttons its list has. The others are on the bar or under More.
    func listing(_ items: [String]) {
        listed = items
        if own { web.evaluateJavaScript("window.ariList?.(\(items))") }   // only names from BarItem, so it's JavaScript too
    }

    /// "webui", which Settings has a button for, or one of its own pages.
    func window(_ name: String) {
        guard name.allSatisfy({ $0.isLetter || $0 == "-" }) else { return }
        if own { web.evaluateJavaScript("window.ariShow?.('\(name)')") } else { web.load(URLRequest(url: URL(string: home.ownChats.absoluteString + "#" + name)!)) }
    }

    func talking(_ on: Bool) { if own { web.evaluateJavaScript("window.ariTalking?.(\(on))") } }

    private func tell(_ what: String) async -> Bool {
        (try? await web.callAsyncJavaScript("return window.ariLock.\(what)()", contentWorld: .page)) as? Bool == true
    }


    func retry() {
        failed = false
        web.load(URLRequest(url: web.url ?? start))
    }
}

extension Chats: WKNavigationDelegate, WKUIDelegate {
    /// Pages from Ari's server stay here. Anything else you tap opens in Safari, and nothing else may take over the screen.
    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if let frame = action.targetFrame, !frame.isMainFrame { return .allow }
        if home.isUnlock(url) {
            Task { await unlock() }
            return .cancel
        }
        if action.shouldPerformDownload { return home.mayDownload(url) ? .download : .cancel }
        if let preview = home.preview(in: url) {
            let place = Home.place(in: url)
            let copy = WKSnapshotConfiguration()
            copy.rect = place ?? .null
            copy.afterScreenUpdates = false
            let picture = place == nil ? nil : try? await web.takeSnapshot(configuration: copy)
            Ari.shared.tapped = Ari.Tapped(id: preview.id, version: preview.version, place: place.map { web.convert($0, to: nil) }, picture: picture)
            Ari.shared.preview = preview.id
            return .cancel
        }
        if let page = Ari.Page.at(url, home) {   // it has its own place in the app
            KeptPage.of(page, home).go(to: url.fragment)
            Ari.shared.page = page
            return .cancel
        }
        if url.host == home.host, url.port == home.port, url.lastPathComponent == "download", home.mayDownload(url) { return .download }
        if url.host == home.host, url.scheme == "http", action.targetFrame != nil { return .allow }
        if action.navigationType == .linkActivated, ["http", "https", "mailto", "tel"].contains(url.scheme) {
            if url.host == home.host { web.load(URLRequest(url: url)) } else { await UIApplication.shared.open(url) }
        }
        return .cancel
    }

    func webView(_: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let asked = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        guard asked || !response.canShowMIMEType else { return .allow }
        return response.response.url.map(home.mayDownload) == true ? .download : .cancel
    }

    func webView(_: WKWebView, navigationAction _: WKNavigationAction, didBecome download: WKDownload) { download.delegate = saver }
    func webView(_: WKWebView, navigationResponse _: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = saver }

    func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation!) { failed = false }
    func webView(_: WKWebView, didCommit _: WKNavigation!) { (sidebar, own, pages, inside, ready) = (false, false, pages + 1, "", true) }   // not when it starts: a download starts too, and leaves the page where it is

    func webView(_ web: WKWebView, didFinish _: WKNavigation!) {
        covered = false
        KeptPage.warm(home)
        let page = pages
        Task {
            try? await Task.sleep(for: .seconds(2))   // Ari's own screen says so itself, sometimes only after this
            guard page == pages, !own else { return }
            fills = false
            try? await Task.sleep(for: .seconds(10))   // on a slow connection it may still come, and this is remembered
            guard page == pages, !own else { return }
            if home.isChats(web.url), ["", "/"].contains(web.url?.path ?? "") || open != nil {   // Open WebUI stayed: it's the main one here
                direct = false
                UserDefaults.standard.set(false, forKey: "ownChats")
            }
        }
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled, (error as NSError).domain == NSURLErrorDomain { failed = true }
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { ready = false; web.reload() }   // iOS drops the page when memory is short
}

/// Where the page's chat list is while it slides over the app's bar. Apart from the rest, because it changes with every movement of your finger.
@MainActor
final class ListEdge: ObservableObject {
    @Published private(set) var edge = 0.0
    @Published private(set) var shade = 0.0

    func move(to edge: Double, shade: Double, over seconds: Double) {
        withAnimation(seconds > 0 ? .timingCurve(0.22, 1, 0.36, 1, duration: min(seconds, 1.2)) : nil) { (self.edge, self.shade) = (max(0, edge), min(max(0, shade), 1)) }   // the curve in chat/web/chat.css
    }
}

/// The app's bar, cut off where the list is, so it looks like the list lies on top of it.
struct UnderList<Bar: View>: View {
    @ObservedObject var list: ListEdge
    let on: Bool
    @ViewBuilder let bar: Bar

    var body: some View {
        bar
            .overlay { Color.black.opacity(on ? list.shade : 0).ignoresSafeArea(edges: .bottom).allowsHitTesting(false) }
            .mask { Rectangle().padding(.leading, on ? list.edge : 0).ignoresSafeArea(edges: .bottom) }
            .allowsHitTesting(!on || list.edge == 0)
            .accessibilityHidden(on && list.edge > 0)
    }
}

/// Only the page itself counts, not something shown inside it, such as an artifact.
final class Ear: NSObject, WKScriptMessageHandler {
    private let hear: @MainActor (Any) -> Void
    init(_ hear: @escaping @MainActor (Any) -> Void) { self.hear = hear }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.frameInfo.isMainFrame { hear(message.body) }
    }
}

/// A download from the chats. When it's here, iOS asks where it should go: Files, Photos or another app.
@MainActor
final class Saver: NSObject, WKDownloadDelegate {
    private var files: [ObjectIdentifier: URL] = [:]

    func download(_ download: WKDownload, decideDestinationUsing _: URLResponse, suggestedFilename name: String) async -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let file = folder.appendingPathComponent((name as NSString).lastPathComponent)
        files[ObjectIdentifier(download)] = file
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = files.removeValue(forKey: ObjectIdentifier(download)) else { return }
        Self.offer(file)
    }

    /// The share sheet, which can also save it.
    static func offer(_ file: URL) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        top.present(sheet, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError _: Error, resumeData _: Data?) {
        files[ObjectIdentifier(download)] = nil
        Ari.shared.problem = "That download didn't work. Try again."
    }
}

struct ChatsView: UIViewRepresentable {
    let chats: Chats

    func makeUIView(context _: Context) -> WKWebView { chats.web }
    func updateUIView(_: WKWebView, context _: Context) {}
}
