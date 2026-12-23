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

    private var shown: Made.Version? { about.flatMap { version >= 1 && version <= $0.versions.count ? $0.versions[version - 1] : nil } }

    var body: some View {
        NavigationStack {
            Group {
                if version > 0 {
                    PreviewPage(home: home, id: id, version: $version).id("\(id.id) \(about?.versions.count ?? 0)")
                } else if let problem {
                    ContentUnavailableView(problem, systemImage: "photo")
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(about?.title ?? "Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if let saved { ShareLink(item: saved) } }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { ari.preview = nil } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Discard", role: .destructive) { answer(false) }.tint(.red)
                    Spacer()
                    Button("Change") {
                        ari.preview = nil
                        Task { if Talk.shared.isOn { Talk.shared.showing = true } else { await Talk.shared.start(in: nil) } }
                    }
                    Spacer()
                    Button(shown?.answer == "approved" ? "Approved" : "Approve") { answer(true) }.bold().disabled(shown?.answer == "approved")
                }
            }
        }
        .task(id: id) { await load() }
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
        await fetchFile()
    }

    /// For the share button, which can also save it to Photos.
    private func fetchFile() async {
        saved = nil
        let asked = version
        await Talk.shared.look(at: id, version: asked)
        guard let shown, let (data, answer) = try? await URLSession.shared.data(for: home.file(shown, of: id)), (answer as? HTTPURLResponse)?.statusCode == 200 else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(id.id)-\(shown.file)")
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

/// Uses the Open WebUI login from the chats screen. Its version links are the only thing you can follow.
private struct PreviewPage: UIViewRepresentable {
    let home: Home
    let id: PreviewID
    @Binding var version: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .black
        web.load(URLRequest(url: home.page(of: id, version: version)))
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
