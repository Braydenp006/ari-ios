import AriKit
import SwiftUI
import WebKit

/// The desktop, dashboard, settings, Studio or Study, which the server draws. It's signed in with the phone's key, apart from the chats.
/// Taking control of the desktop needs Face ID, so a waiting request shows up right here.
struct ServerPageView: View {
    let title: String
    @ObservedObject var kept: KeptPage
    @ObservedObject var ari: Ari
    var talks = false   // the desktop: talk to the chat under it without leaving the screen
    var attach: (Data, String) async -> Void = { _, _ in }   // a picture and words, into the message box of the chats
    @State private var marking: Marking?
    @ObservedObject private var talk = Talk.shared

    private var full: Bool { talks && ari.full }   // the desktop page asked for the whole screen (desktop/web/desktop.js)

    var body: some View {
        VStack(spacing: 0) {
            if let why = kept.failed {
                SectionBar(title: title) {}
                VStack(spacing: 16) {
                    Text(why).multilineTextAlignment(.center).padding(.horizontal)
                    Button("Try again") { kept.load() }.buttonStyle(.ledger(.main))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                KeptView(web: kept.web).accessibilityLabel(title)
                    .ignoresSafeArea(.all, edges: full ? .all : .top)   // also under the keyboard: the page keeps clear of it and the notch itself, and draws its own row at the top (desktop/web/bar.js)
                    .overlay { if !kept.ready { Skeleton(kind: .page).padding(.top, 54).background(Color.ground).transition(.opacity) } }
                    .animation(.easeOut(duration: 0.2), value: kept.ready)
                    .overlay {
                        if let marking {
                            MarkView(marking: marking) { picture in
                                self.marking = nil
                                Task { await attach(picture, marking.about) }
                            } close: { self.marking = nil }.id(marking.id)
                        }
                    }
                    .overlay(alignment: .top) {
                        VStack(spacing: 8) {
                            request
                            if talks, case .failed(let why) = talk.state { Text(why.text).font(.footnote).foregroundStyle(Color.warning).padding(10).card() }
                        }
                        .frame(maxWidth: 480).padding(.top, full ? 8 : 54)
                    }
            }
        }
        .background(Color.ground)
        .statusBarHidden(full)
        .persistentSystemOverlays(full ? .hidden : .automatic)
        .onChange(of: talk.isOn, initial: true) { kept.tell(talk) }
        .onChange(of: ari.approvals.count, initial: true) { _, count in kept.waiting(count) }
        .onChange(of: talk.state) { kept.tell(talk) }
        .onChange(of: talk.muted) { kept.tell(talk) }
        .onChange(of: kept.asked) { _, what in
            guard let what else { return }
            kept.asked = nil
            switch what {
            case "circle": marking = Marking.of(kept.web, about: "Ari's desktop: ")
            case "start": Task { await start() }
            case "mute": Task { await talk.toggleMute() }
            case "end": Task { await talk.end() }
            default: break
            }
        }
        .onChange(of: full) { _, full in marking = nil; Self.turn(sideways: full) }
        .onAppear { kept.appear() }
        .onDisappear {
            if full { Self.turn(sideways: false) }
            kept.leave()
        }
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

    @ViewBuilder private var request: some View {
        if let approval = ari.approvals.first {
            RequestView(ari: ari, approval: approval)
                .id(approval.id)
                .card()
                .overlay { RoundedRectangle.card.strokeBorder(Color.gold.opacity(0.6)) }
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
    }
}

private extension ServerPageView {
    /// The desktop is wide, so it's much bigger that way. Afterwards the phone turns as usual again.
    static func turn(sideways: Bool) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: sideways ? .landscape : .portrait))
    }

    /// In the chat that's attached now, or a new one.
    func start() async {
        guard let home = ari.home else { return }
        let now: DesktopChat? = await ari.fetch(home.desktopChat)
        await talk.start(in: now?.id)
        talk.showing = false   // stay on the desktop, also after closing it
    }
}

/// A web page without the strip iOS puts above the keyboard (arrows and a tick). Swiping down on the page closes the keyboard: chat.js and bar.js do that.
final class PageView: WKWebView {
    override var inputAccessoryView: UIView? { nil }
}

extension Ari {
    /// In memory only, and gone when the app closes. Shared, so the 3D viewer and pictures load once and not for every preview.
    private static let kept = WKWebsiteDataStore.nonPersistent()

    /// For pages from the server. They keep nothing on the phone, and share no login with the chats.
    static func pageView(_ setup: WKWebViewConfiguration = WKWebViewConfiguration()) -> WKWebView {
        setup.websiteDataStore = kept
        setup.applicationNameForUserAgent = "Mobile/15E148 AriSection"   // the pages then leave out their own title
        return PageView(frame: .zero, configuration: setup)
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

/// Shows a page that's kept. It sits in a box of its own, so a view that's still sliding out can't take it along.
private struct KeptView: UIViewRepresentable {
    let web: WKWebView

    func makeUIView(context _: Context) -> UIView {
        let box = UIView()
        web.frame = box.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.addSubview(web)
        return box
    }

    func updateUIView(_: UIView, context _: Context) {}
}

extension Ari.Page {
    func url(_ home: Home) -> URL? {
        switch self {
        case .desktop: home.desktop
        case .dashboard: home.dashboard
        case .agents: home.agentsPage
        case .settings: home.settings
        case .studio: home.studio
        case .study: home.study
        case .inbox, .arrange, .translate, .terminal: nil
        }
    }

    /// The page that has this address, if any.
    static func at(_ url: URL, _ home: Home) -> Ari.Page? {
        guard url.scheme == "http" else { return nil }
        return [Ari.Page.desktop, .dashboard, .agents, .settings, .studio, .study].first { page in
            page.url(home).map { $0.host == url.host && $0.port == url.port && $0.path == url.path } == true
        }
    }
}

/// A page from the server that stays loaded when you leave it, so it's back at once. They're loaded ahead of time too, right after the chats.
@MainActor
final class KeptPage: NSObject, ObservableObject {
    private static var all: [Ari.Page: KeptPage] = [:]
    private static var warmed = false

    static func of(_ page: Ari.Page, _ home: Home) -> KeptPage {
        if let kept = all[page], kept.home.host == home.host, kept.home.port == home.port { return kept }
        let new = KeptPage(page, home)
        all[page] = new
        return new
    }

    /// Every page is a program of its own to iOS. A phone with 6 GB or less only gets the ones on the bar.
    static func warm(_ home: Home) {
        guard !warmed else { return }
        warmed = true
        let bar = (UserDefaults.standard.string(forKey: "bar2").map(BarLayout.init(rawValue:)) ?? BarLayout()).bar.map(\.rawValue), all = ProcessInfo.processInfo.physicalMemory > 7_000_000_000
        Task {
            for page in [Ari.Page.studio, .settings, .dashboard, .agents, .study, .desktop] where all || bar.contains(page.rawValue) {
                try? await Task.sleep(for: .milliseconds(500))   // the chats come first
                _ = of(page, home)
            }
        }
    }

    /// The phone is short of memory: only the one on screen stays, and the one you left last.
    static func trim() {
        let last = all.values.filter { !$0.shown && $0.left != nil }.max { $0.left! < $1.left! }
        all = all.filter { $0.value.shown || $0.value === last }
    }

    let web: WKWebView
    @Published private(set) var failed: String?   // why there's nothing to see
    @Published private(set) var ready = false   // what it's about is on screen, not only grey shapes (desktop/web/bar.js says so)
    @Published var asked: String?   // what the desktop's own buttons want: circle, start, mute or end
    private let page: Ari.Page
    private let home: Home
    private var place: String?   // the part of the page to go to, such as a project
    private var views = 0   // coming straight back, the new view is there before the old one has gone
    private var shown: Bool { views > 0 }
    private var left: Date?
    private var ends: [Date] = []   // when iOS ended it lately
    private var watching: NSKeyValueObservation?
    private var sizing: NSObjectProtocol?
    private var size = 0.0, pace = 0.0
    private var top: Double?   // what the page was told the clock's strip is
    private let saver = Saver()

    private init(_ page: Ari.Page, _ home: Home) {
        (self.page, self.home) = (page, home)
        web = Ari.pageView()
        super.init()
        web.frame = CGRect(x: 0, y: 0, width: 390, height: 700)   // until it's on screen, so it's laid out by then
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.ground)
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.configuration.userContentController.add(Ear { [weak self] in self?.hear($0) }, name: "ariApp")   // settings/web/settings.js
        watching = web.observe(\.url) { [weak self] web, _ in
            Task { @MainActor in self?.moved() }
        }
        sizing = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resize() }
        }
        resize()
        load()
    }

    deinit { if let sizing { NotificationCenter.default.removeObserver(sizing) } }

    func load() { load(ended: false) }

    private func load(ended: Bool) {
        failed = nil
        Task {
            var parts = URLComponents(url: page.url(home)!, resolvingAgainstBaseURL: false)!
            parts.fragment = place
            if ended { parts.query = "ended" }   // for the server's log (voice/desktop.py)
            if await Ari.shared.signInFast(web) { web.load(URLRequest(url: parts.url!)) } else { failed = CallProblem.unreachable.text }
        }
    }

    func go(to place: String?) {
        guard let place, !place.isEmpty else { return }
        self.place = place
        load()
    }

    func appear() {
        views += 1
        if failed != nil { return load() }
        Task { _ = await Ari.shared.signInFast(web) }   // the server may have forgotten it
        web.evaluateJavaScript("window.ariBack?.()")
    }

    /// The desktop stops watching and gives back control.
    func leave() {
        views -= 1
        guard !shown else { return }
        left = Date()
        if page == .desktop { Ari.shared.full = false }
        web.evaluateJavaScript("window.ariGone?.()")
    }

    /// For Talk in its row at the top, and Mute on the desktop.
    func tell(_ talk: Talk) {
        web.evaluateJavaScript("window.ariTalk?.({ on: \(talk.isOn), live: \(talk.state == .live), muted: \(talk.muted) })")
    }

    /// The dot on the Inbox in its row at the top.
    func waiting(_ count: Int) { web.evaluateJavaScript("window.ariWaiting?.(\(count))") }

    private func moved() {
        if page == .desktop { Ari.shared.full = shown && web.url?.fragment == "full" }
    }

    /// How tall the clock's strip is. The pages reach under it, and iOS told them 0 (`env(safe-area-inset-top)`). Sideways it's at the side, and in the column it's at the top of it.
    private static var clock: Double? {
        guard let edges = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets else { return nil }
        return edges.isColumn ? edges.top : max(edges.top, edges.left)
    }

    /// The pages make their own text bigger or smaller. The app's zoom would leave them narrower than the screen.
    private func resize() {
        let now = TextSize.now
        let clock = Self.clock
        guard size != now || pace != Pace.now || top != clock else { return }
        (size, pace, top) = (now, Pace.now, clock)
        let column = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.isColumn == true
        let at = clock.flatMap { $0 > 0 || column ? Int($0) : nil }.map { "\($0)" } ?? "undefined"   // in the column, 0 is the right one
        let script = "window.ariBuild = 25; window.ariTop = \(at); window.ariText = \(Int(now)); document.documentElement.style.setProperty('--zoom', \(now / 100)); \(Pace.script)"
        web.configuration.userContentController.removeAllUserScripts()
        web.configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web.evaluateJavaScript(script + "; dispatchEvent(new Event('resize'))")   // the page reads ariTop when it hears the size changed
    }

    /// Folded, or opened: the column moved to the other side, so every page has to hear where the clock is now.
    static func turned() { all.values.forEach { $0.resize() } }

    private func hear(_ said: Any) {
        guard let said = said as? [String: Any] else { return }
        if said["drawn"] as? Bool == true { ready = true; waiting(Ari.shared.approvals.count) }
        if let size = (said["size"] as? NSNumber)?.doubleValue, TextSize.range.contains(size) { UserDefaults.standard.set(size, forKey: TextSize.key) }
        if let pace = (said["pace"] as? NSNumber)?.doubleValue, Pace.range.contains(pace) { UserDefaults.standard.set(pace, forKey: Pace.key) }
        if let window = said["open"] as? String, window == "webui" { Ari.shared.window = window }
        if said["open"] as? String == "bar" { Ari.shared.page = .arrange }
        if said["open"] as? String == "talk" { Talk.shared.open() }
        if let name = said["open"] as? String, let peek = Ari.Page(rawValue: name), peek.isPeek { Ari.shared.page = peek }
        if page == .desktop, let what = said["talk"] as? String ?? (said["open"] as? String == "circle" ? "circle" : nil) { asked = what }
    }
}

/// An iPhone Duo, folded and open sideways, or in Split View: the clock and the icons have a column of their own on one side, and the other side is free.
extension UIEdgeInsets {
    var isColumn: Bool { left > 20 && right < 4 || right > 20 && left < 4 }
}

extension KeptPage: WKNavigationDelegate {
    /// It stays on its own page. Links to a chat, a preview or another page open where those belong, and the rest in Safari.
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let to = action.request.url else { return .cancel }
        if to.absoluteString == "about:blank" { return .allow }
        if action.shouldPerformDownload { return home.mayDownload(to) ? .download : .cancel }
        if let preview = home.preview(in: to) {
            Ari.shared.tapped = Ari.Tapped(id: preview.id, version: preview.version, place: nil)
            Ari.shared.preview = preview.id
            return .cancel
        }
        if home.isChats(to) {
            if let chat = home.chatID(in: to) { Ari.shared.open(chat) } else { Ari.shared.back() }
            return .cancel
        }
        if let other = Ari.Page.at(to, home) {
            if other == page { return .allow }
            KeptPage.of(other, home).go(to: to.fragment)
            Ari.shared.page = other
            return .cancel
        }
        if to.host != home.host, action.navigationType == .linkActivated, ["http", "https"].contains(to.scheme) { await UIApplication.shared.open(to) }
        return .cancel
    }

    func webView(_: WKWebView, navigationAction _: WKNavigationAction, didBecome download: WKDownload) { download.delegate = saver }

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        place = nil
        tell(Talk.shared)
        waiting(Ari.shared.approvals.count)
        Task { try? await Task.sleep(for: .seconds(1.5)); ready = true }   // if it never says so, its own shapes or message are better than ours
        if !shown { web.evaluateJavaScript("window.ariGone?.()") }
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled, (error as NSError).domain == NSURLErrorDomain { failed = CallProblem.unreachable.text }
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        guard shown else { return Self.all[page] = nil }
        // iOS needed the memory. The others go first, or it ends this one again as soon as it's back.
        Self.all = Self.all.filter { $0.value === self }
        ends = ends.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
        ready = false
        guard ends.count < 4 else { ends = []; return failed = "iOS keeps closing this page because the phone is short of memory. Closing other apps helps." }
        Task { try? await Task.sleep(for: .milliseconds(400 * (ends.count - 1))); load(ended: true) }
    }
}
