import AriKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Notes in a folder on this phone, for the Notes page (chat/web/phone.js). The page names a note, never a place: `NoteFolder` keeps it inside the folder you picked.
/// Nothing goes to the server from here. That happens when you ask Ari about a note.
@MainActor
final class PhoneNotes: NSObject, WKScriptMessageHandlerWithReply, UIDocumentPickerDelegate {
    private static let key = "notesFolder"
    private let chats: @MainActor () -> Bool   // the page on screen is Ari's own
    private var picked: CheckedContinuation<URL?, Never>?
    private var root: URL?   // open for as long as the app runs

    init(chats: @escaping @MainActor () -> Bool) { self.chats = chats }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, chats(), let said = message.body as? [String: Any], let what = said["do"] as? String else { return (nil, "Not from here.") }
        do { return (try await answer(what, said), nil) } catch let problem as NoteFolder.Problem {
            return (["why": problem.text, "changed": problem == .changed] as [String: Any], nil)
        } catch { return (["why": "The phone couldn't do that with this folder."], nil) }
    }

    private struct Shown: Encodable, Sendable { let notes: [NoteFolder.Note], folders: [String] }

    private func answer(_ what: String, _ said: [String: Any]) async throws -> [String: Any] {
        switch what {
        case "folder": return ["folder": try open()?.lastPathComponent ?? ""]
        case "choose":
            guard let url = await choose() else { return ["folder": try open()?.lastPathComponent ?? ""] }
            guard url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
            do { UserDefaults.standard.set(try url.bookmarkData(), forKey: Self.key) } catch { url.stopAccessingSecurityScopedResource(); throw error }
            root?.stopAccessingSecurityScopedResource()
            root = url
            return ["folder": url.lastPathComponent]
        case "leave":
            root?.stopAccessingSecurityScopedResource()
            root = nil
            UserDefaults.standard.removeObject(forKey: Self.key)
            return [:]
        default: break
        }
        guard let root = try open() else { throw NoteFolder.Problem.gone }
        let path = said["path"] as? String ?? "", text = said["text"] as? String, mark = said["mark"] as? String, name = said["name"] as? String ?? "", folder = said["folder"] as? String ?? ""
        // Styli may be saving at the same moment, so iOS takes turns.
        let data = try await Task.detached(priority: .userInitiated) { () -> Data in
            let notes = NoteFolder(root)
            switch what {
            case "list": return try JSONEncoder().encode(Self.taking(root, writing: false) { Shown(notes: notes.list(), folders: notes.folders()) })
            case "read":
                let (text, mark) = try Self.taking(root.appendingPathComponent(path), writing: false) { try notes.read(path) }
                return try JSONEncoder().encode(["text": text, "mark": mark])
            case "write":
                guard let text else { throw NoteFolder.Problem.notAllowed }
                return try JSONEncoder().encode(["mark": Self.taking(root.appendingPathComponent(path), writing: true) { try notes.write(text, to: path, mark: mark) }])
            case "new": return try JSONEncoder().encode(Self.taking(root, writing: true) { try notes.new(name, in: folder) })
            default: throw NoteFolder.Problem.notAllowed
            }
        }.value
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    private nonisolated static func taking<T>(_ url: URL, writing: Bool, _ act: () throws -> T) throws -> T {
        var problem: NSError?, done: Result<T, Error>?
        let turn = NSFileCoordinator()
        if writing {
            turn.coordinate(writingItemAt: url, options: .forMerging, error: &problem) { _ in done = Result { try act() } }
        } else {
            turn.coordinate(readingItemAt: url, options: .withoutChanges, error: &problem) { _ in done = Result { try act() } }
        }
        if let done { return try done.get() }
        throw problem ?? CocoaError(.fileReadUnknown)
    }

    private struct Lost: Error {}

    private func open() throws -> URL? {
        if let root { return root }
        guard let kept = UserDefaults.standard.data(forKey: Self.key) else { return nil }
        var old = false
        let url = try URL(resolvingBookmarkData: kept, bookmarkDataIsStale: &old)
        guard url.startAccessingSecurityScopedResource() else { throw Lost() }
        if old, let new = try? url.bookmarkData() { UserDefaults.standard.set(new, forKey: Self.key) }
        root = url
        return url
    }

    private func choose() async -> URL? {
        guard picked == nil, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, var top = window.rootViewController else { return nil }
        while let more = top.presentedViewController { top = more }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        return await withCheckedContinuation { picked = $0; top.present(picker, animated: true) }
    }

    func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { picked?.resume(returning: urls.first); picked = nil }
    func documentPickerWasCancelled(_: UIDocumentPickerViewController) { picked?.resume(returning: nil); picked = nil }
}
