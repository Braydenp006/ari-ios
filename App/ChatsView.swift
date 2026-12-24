import AriKit
import LocalAuthentication
import SwiftUI
import WebKit

/// Open WebUI. The page gets no access to the app itself, and the phone's key never goes near it. The app calls a few functions of the page, and the page tells it one thing: whether its sidebar is open.
@MainActor
final class Chats: NSObject, ObservableObject {
    let home: Home
    let web = {
        let setup = WKWebViewConfiguration()
        setup.applicationNameForUserAgent = "Mobile/15E148 AriSaves AriLocks"   // webui/loader.js shows download buttons and Unlock when it sees these
        setup.allowsInlineMediaPlayback = true
        setup.mediaTypesRequiringUserActionForPlayback = []   // Read aloud fetches the sound first, so iOS no longer sees the tap
        return WKWebView(frame: .zero, configuration: setup)
    }()
    @Published private(set) var open: String?   // the chat on screen
    @Published private(set) var failed = false
    @Published private(set) var unlocked = false   // the Locked folder is open, until you leave the app
    @Published private(set) var covered = false    // it's being locked again: nothing of it may show meanwhile
    @Published private(set) var sidebar = false    // it has its own row at the bottom of the screen
    private var watching: NSKeyValueObservation?
    private let saver = Saver()

    init(home: Home) {
        self.home = home
        super.init()
        web.navigationDelegate = self
        web.configuration.userContentController.add(Ear { [weak self] in self?.sidebar = $0 }, name: "ariSidebar")   // webui/loader.js
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = false   // holding a chat in the sidebar opens its menu (webui/loader.js)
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

    /// Into the message box of the chat on screen, by webui/loader.js. You send it yourself.
    func attach(_ picture: Data, _ words: String) async {
        let done = try? await web.callAsyncJavaScript("return await window.ariAttach(picture, words)", arguments: ["picture": picture.base64EncodedString(), "words": words], contentWorld: .page)
        if done as? Bool != true { Ari.shared.problem = "The picture didn't get into the message box. Open a chat and try again." }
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
            if await tell("close") { unlocked = false } else { web.load(URLRequest(url: home.chats)) }
        }
    }

    private func tell(_ what: String) async -> Bool {
        (try? await web.callAsyncJavaScript("return window.ariLock.\(what)()", contentWorld: .page)) as? Bool == true
    }

    func study() { web.load(URLRequest(url: home.study)) }

    func retry() {
        failed = false
        web.load(URLRequest(url: web.url ?? home.chats))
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

    func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation!) { (failed, sidebar) = (false, false) }

    func webView(_: WKWebView, didFinish _: WKNavigation!) { covered = false }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled, (error as NSError).domain == NSURLErrorDomain { failed = true }
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { web.reload() }   // iOS drops the page when memory is short
}

/// Only the page itself counts, not something shown inside it, such as an artifact.
private final class Ear: NSObject, WKScriptMessageHandler {
    private let hear: @MainActor (Bool) -> Void
    init(_ hear: @escaping @MainActor (Bool) -> Void) { self.hear = hear }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.frameInfo.isMainFrame, let open = message.body as? Bool { hear(open) }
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
