import AriKit
import SwiftUI
import WebKit

/// What Ari made. The page comes from the server and runs no scripts; the buttons are the app's own, so a page can't press them.
struct PreviewView: View {
    let home: Home
    let id: PreviewID
    @State private var about: Made?
    @State private var version = 0   // the one on screen, from 1
    @State private var saved: URL?
    @State private var problem: String?
    @ObservedObject private var ari = Ari.shared

    @State private var changing = false      // a new version is on its way

    private var shown: Made.Version? { about.flatMap { version >= 1 && version <= $0.versions.count ? $0.versions[version - 1] : nil } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if version > 0 {
                    PreviewPage(home: home, id: id, spins: shown?.isPart == true, version: $version).id("\(id.id) \(about?.versions.count ?? 0)")
                } else if let problem {
                    ContentUnavailableView(problem, systemImage: "photo")
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
                if changing { Label("Making the next version, about a minute…", systemImage: "hourglass").font(.footnote).foregroundStyle(Color.dim).padding(.top, 8) }
                HStack(spacing: 8) {
                    Button("Discard") { answer(false) }.buttonStyle(.ledger(.danger, wide: true))
                    Button("Talk") {
                        ari.preview = nil
                        Task { if Talk.shared.isOn { Talk.shared.showing = true } else { await Talk.shared.start(in: nil) } }
                    }
                    .buttonStyle(.ledger(wide: true))
                    Button(shown?.answer == "approved" ? "Approved" : "Approve") { answer(true) }
                        .buttonStyle(.ledger(.main, wide: true))
                        .disabled(shown?.answer == "approved")
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .disabled(shown == nil)
                if shown?.isVideo != true {   // a video is changed in its chat, by the agent that made it
                    TypeBar(prompt: "Type a change", enabled: shown != nil && !changing) { await change($0) }
                }
            }
            .background(.black)
            .navigationTitle(about?.title ?? "Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { ari.preview = nil } label: { Label("Back", systemImage: "chevron.left").labelStyle(.titleAndIcon) } }
                ToolbarItem(placement: .topBarTrailing) { if let saved { ShareLink(item: saved) } }
            }
        }
        .interactiveDismissDisabled()   // swiping down turns the part
        .task(id: id) { await load() }
        .task(id: changing) { await wait() }
        .onReceive(NotificationCenter.default.publisher(for: .previewChanged)) { _ in Task { await load() } }
        .onChange(of: version) { Task { await fetchFile() } }
    }

    private func load() async {
        guard let new: Made = await ari.fetch(home.about(id)), !new.versions.isEmpty else {
            problem = CallProblem.unreachable.text
            return
        }
        about = new
        version = new.versions.count   // the newest
        changing = new.isBeingMade
        await fetchFile()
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

    /// For the share button, which can also save it to Photos.
    private func fetchFile() async {
        saved = nil
        let asked = version
        await Talk.shared.look(at: id, version: asked)
        guard let shown, let (data, answer) = try? await URLSession.shared.data(for: home.file(shown, of: id)), (answer as? HTTPURLResponse)?.statusCode == 200 else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(id.id)-\(shown.export)")
        guard (try? data.write(to: file)) != nil, asked == version else { return }
        saved = file
    }

    private func answer(_ approved: Bool) {
        guard let shown else { return }
        let asked = version
        Task {
            if (try? await ari.send(home.answer(id, version: asked, sha256: shown.sha256, approved: approved))) == 200 {
                if approved { about = await ari.fetch(home.about(id)) ?? about } else { ari.preview = nil }
            } else {
                ari.problem = "That didn't reach Ari, so nothing changed."
            }
        }
    }
}

/// Its version links are the only thing you can follow.
private struct PreviewPage: UIViewRepresentable {
    let home: Home
    let id: PreviewID
    let spins: Bool   // a 3D part needs the server's viewer script; the page can't run any other
    @Binding var version: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.defaultWebpagePreferences.allowsContentJavaScript = spins
        setup.allowsInlineMediaPlayback = true
        let web = Ari.pageView(setup)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .black
        let first = home.page(of: id, version: version)
        Task {
            if await Ari.shared.signIn(web) { web.load(URLRequest(url: first)) } else { Ari.shared.problem = CallProblem.unreachable.text }
        }
        return web
    }

    func updateUIView(_: WKWebView, context: Context) { context.coordinator.page = self }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var page: PreviewPage
        init(_ page: PreviewPage) { self.page = page }

        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let place = page.home.preview(in: action.request.url), place.id == page.id, let version = place.version else { return .cancel }
            if version != page.version { page.version = version }
            return .allow
        }
    }
}
