import AriKit
import SwiftUI
import WebKit

/// What Ari made, over the chat it's in: it grows out of the picture you tapped. The page comes from the server and only holds the
/// picture or part itself; the buttons are the app's own, so a page can't press them. Only Done closes it, because swiping turns a part.
struct PreviewView: View {
    let home: Home
    let id: PreviewID
    let chat: String?   // the one behind it
    let attach: (Data, String) async -> Void   // a picture and words, into that chat's message box
    @State private var page = PageHolder()
    @State private var marking: Marking?
    @State private var about: Made?
    @State private var version = 0   // the one on screen, from 1
    @State private var ready = false        // the page is on screen
    @State private var fetching = false     // the file to share
    @State private var problem: String?
    @State private var changing = false      // a new version is on its way
    @State private var open = false
    @ObservedObject private var ari = Ari.shared
    @ObservedObject private var talk = Talk.shared
    @Environment(\.accessibilityReduceMotion) private var still

    private var tapped: Ari.Tapped? { ari.tapped.flatMap { $0.id == id ? $0 : nil } }
    private var shown: Made.Version? { about.flatMap { version >= 1 && version <= $0.versions.count ? $0.versions[version - 1] : nil } }

    var body: some View {
        GeometryReader { screen in
            let all = screen.frame(in: .global)
            let size = CGSize(width: min(640, all.width - 16), height: min(680, all.height - 16))
            let from = still ? nil : tapped?.place   // the picture's place, or a little smaller in the middle
            ZStack {
                Color.black.opacity(open ? 0.75 : 0).ignoresSafeArea()
                card
                    .frame(width: max(0, size.width), height: max(0, size.height))
                    .background(Color.ground)
                    .clipShape(RoundedRectangle.card)
                    .overlay { RoundedRectangle.card.strokeBorder(Color.line) }
                    .scaleEffect(open || still ? 1 : from.map { max(0.05, $0.width / max(1, size.width)) } ?? 0.9)
                    .offset(open ? .zero : from.map { CGSize(width: $0.midX - all.midX, height: $0.midY - all.midY) } ?? .zero)
                    .opacity(open ? 1 : 0)
            }
            .frame(width: all.width, height: all.height)
        }
        .accessibilityAddTraits(.isModal)
        .onAppear { withAnimation(.spring(duration: 0.35).speed(Pace.now)) { open = true } }
        .onDisappear { if tapped != nil { ari.tapped = nil } }
        .task(id: id) {
            version = tapped?.version ?? 0   // the page needn't wait for the title and the other versions
            await load(tapped?.version)
        }
        .task(id: changing) { await wait() }
        .onReceive(NotificationCenter.default.publisher(for: .previewChanged)) { _ in Task { await load() } }
        .onChange(of: version) { (ready, marking) = (false, nil); Task { await Talk.shared.look(at: id, version: version) } }
    }

    private var card: some View {
        VStack(spacing: 0) {
            TopBar(title: about?.title ?? "Preview") {
                Button { Task { await share() } } label: {
                    if fetching { ProgressView() } else { Label("Share", systemImage: "square.and.arrow.up").labelStyle(.iconOnly) }
                }
                .disabled(shown == nil || fetching)
            } right: {
                HStack(spacing: 8) {
                    Button { marking = marking != nil ? nil : Marking.of(page.web, about: "Preview \(id.id), version \(version): ") } label: { Label("Circle something", systemImage: "pencil.tip.crop.circle").labelStyle(.iconOnly) }
                        .disabled(shown == nil || shown?.isRecording == true)
                    Button("Done") { close() }
                }
            }
            HStack(spacing: 8) {
                versions
                Button("Discard") { answer(false) }.buttonStyle(.ledger(.danger, slim: true))
                Button(shown?.answer == "approved" ? "Approved" : "Approve") { answer(true) }
                    .buttonStyle(.ledger(.main, slim: true))
                    .disabled(shown?.answer == "approved")
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .disabled(shown == nil)
            if version > 0 {
                PreviewPage(home: home, id: id, version: version, holder: page, ready: $ready).id(version)
                    .overlay { if !ready { waiting.background(Color.ground) } }
                    .overlay {
                        if let marking {
                            MarkView(marking: marking) { picture in
                                close()
                                Task { await attach(picture, marking.about) }
                            } close: { self.marking = nil }.id(marking.id)
                        }
                    }
            } else if let problem {
                ContentUnavailableView(problem, systemImage: "photo")
            } else {
                waiting
            }
            if changing { Label("Making the next version, about a minute…", systemImage: "hourglass").font(.footnote).foregroundStyle(Color.dim).padding(.vertical, 6) }
            if case .failed(let why) = talk.state { Text(why.text).font(.footnote).foregroundStyle(Color.warning).padding(.horizontal).padding(.vertical, 6) }
            if shown?.isRecording == true {
                talking.padding(10)
            } else {
                TypeBar(prompt: "Make changes", enabled: shown != nil && !changing, beside: AnyView(talking)) { await change($0) }
            }
        }
    }

    /// The picture you tapped, until the page is here.
    @ViewBuilder private var waiting: some View {
        if let picture = tapped?.picture, version == 0 || version == tapped?.version {
            Image(uiImage: picture).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel("Loading")
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var versions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array((about?.versions ?? []).indices), id: \.self) { i in
                    Button("\(i + 1)") { version = i + 1 }
                        .buttonStyle(.ledger(version == i + 1 ? .main : .plain, slim: true))
                        .accessibilityLabel("Version \(i + 1)")
                        .accessibilityAddTraits(version == i + 1 ? .isSelected : [])
                }
            }
        }
    }

    /// Talk about what's on screen without leaving it. Ari knows which version that is.
    @ViewBuilder private var talking: some View {
        if talk.isOn {
            Button { Task { await talk.end() } } label: { Image(systemName: "xmark") }.buttonStyle(.ledger(.danger)).accessibilityLabel("End talking")
        } else {
            Button { Task { await talk.start(in: tapped == nil ? nil : chat) } } label: { Image(systemName: "waveform") }.buttonStyle(.ledger()).accessibilityLabel("Talk")
        }
    }

    /// Back into the picture it came from.
    private func close() {
        withAnimation(.spring(duration: 0.3).speed(Pace.now)) { open = false } completion: { if ari.preview == id { ari.preview = nil } }
    }

    private func load(_ wanted: Int? = nil) async {
        guard let new: Made = await ari.fetch(home.about(id)), !new.versions.isEmpty else {
            problem = CallProblem.unreachable.text
            return
        }
        about = new
        version = wanted.flatMap { (1 ... new.versions.count).contains($0) ? $0 : nil } ?? new.versions.count   // or else the newest
        changing = new.isBeingMade
        await Talk.shared.look(at: id, version: version)
    }

    /// Straight to the image model, based on the version on screen.
    private func change(_ text: String) async -> Bool {
        guard (try? await ari.send(home.change(id, version: version, to: text))) == 200 else {
            ari.problem = "That didn't work. If a version is still being made, wait for it and try again."
            return false
        }
        changing = true
        return true
    }

    /// Until the new version is there, or it failed.
    private func wait() async {
        while changing, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let new: Made = await ari.fetch(home.about(id)), !new.isBeingMade else { continue }
            if new.versions.count == about?.versions.count { ari.problem = "That change didn't work. Try saying it differently." }
            Task { await load() }   // on its own: this task is cancelled as soon as `changing` turns false
            return
        }
    }

    /// The share sheet can also save it to Photos. Fetched only now: a 3D part's STL is big, and would slow down showing the part.
    private func share() async {
        guard let shown else { return }
        let asked = version
        fetching = true
        defer { fetching = false }
        guard let (data, answer) = try? await URLSession.shared.data(for: home.file(shown, of: id)), (answer as? HTTPURLResponse)?.statusCode == 200 else {
            ari.problem = "That file didn't load. Try again."
            return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(id.id)-\(shown.export)")
        guard (try? data.write(to: file)) != nil, asked == version else { return }
        Saver.offer(file)
    }

    private func answer(_ approved: Bool) {
        guard let shown else { return }
        let asked = version
        Task {
            if (try? await ari.send(home.answer(id, version: asked, sha256: shown.sha256, approved: approved))) == 200 {
                if approved { about = await ari.fetch(home.about(id)) ?? about } else { close() }
            } else {
                ari.problem = "That didn't reach Ari, so nothing changed."
            }
        }
    }
}

/// The page on screen, to copy what it shows.
@MainActor
private final class PageHolder { weak var web: WKWebView? }

/// One version and nothing else: there's no link to follow, and the server's own rules let only a 3D part's page run scripts, and only its own.
private struct PreviewPage: UIViewRepresentable {
    let home: Home
    let id: PreviewID
    let version: Int
    let holder: PageHolder
    @Binding var ready: Bool

    func makeCoordinator() -> Coordinator { Coordinator(home.page(of: id, version: version), $ready) }

    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.allowsInlineMediaPlayback = true
        let web = Ari.pageView(setup)
        holder.web = web
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.ground)
        let page = context.coordinator.page
        Task {
            if await Ari.shared.signInFast(web) { web.load(URLRequest(url: page)) } else { Ari.shared.problem = CallProblem.unreachable.text }
        }
        return web
    }

    func updateUIView(_: WKWebView, context _: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let page: URL
        private let ready: Binding<Bool>
        init(_ page: URL, _ ready: Binding<Bool>) {
            self.page = page
            self.ready = ready
        }

        func webView(_: WKWebView, didCommit _: WKNavigation!) { ready.wrappedValue = true }

        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { action.request.url == page ? .allow : .cancel }
    }
}
