import AriKit
import UIKit
import UniformTypeIdentifiers

/// "Ari" in the share sheet: sends a link, some text, a picture or a PDF to the server, which answers with a notification.
final class ShareController: UIViewController {
    private let message = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        message.text = "Sending to Ari…"
        message.font = .preferredFont(forTextStyle: .headline)
        message.textAlignment = .center
        message.numberOfLines = 0
        message.frame = view.bounds.insetBy(dx: 24, dy: 24)
        message.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(message)
        Task { await send() }
    }

    private func send() async {
        do {
            guard let home = HomeStore.load() else { throw Problem("Open Ari and pair this phone first.") }
            guard let (data, name) = try await shared() else { throw Problem("Ari can't take that kind of thing yet.") }
            guard data.count <= 25_000_000 else { throw Problem("That's over 25 MB, which is too big to send.") }
            let request = home.share(data, name: name)
            guard let (_, answer) = try? await URLSession.shared.data(for: request) else { throw Problem(CallProblem.unreachable.text) }
            guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("Ari's server didn't take it.") }
            message.text = "Sent. Ari will let you know."
            try? await Task.sleep(for: .seconds(1))
        } catch {
            message.text = (error as? Problem)?.text ?? "That didn't work.\n\n\(error.localizedDescription)"
            try? await Task.sleep(for: .seconds(4))
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// Files first, because apps often add a link to the file's page as well.
    private func shared() async throws -> (Data, String?)? {
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        for item in items {
            for kind in [UTType.pdf, .png, .jpeg, .heic, .webP] where item.hasItemConformingToTypeIdentifier(kind.identifier) {
                let name = (item.suggestedName ?? "shared") as NSString
                return (try await data(item, kind), name.deletingPathExtension + "." + (kind.preferredFilenameExtension ?? "file"))
            }
        }
        for item in items where item.hasItemConformingToTypeIdentifier(UTType.image.identifier) {   // a screenshot can come as a bare image
            if let image = try await item.loadItem(forTypeIdentifier: UTType.image.identifier) as? UIImage, let data = image.jpegData(compressionQuality: 0.9) { return (data, "shared.jpg") }
        }
        var parts: [String] = []   // maps apps send the place's name and its link separately
        for item in items {
            if item.hasItemConformingToTypeIdentifier(UTType.url.identifier), let url = try await item.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                parts.append(url.absoluteString)
            } else if item.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), let text = try await item.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                parts.append(text)
            }
        }
        return parts.isEmpty ? nil : (Data(parts.joined(separator: "\n").utf8), nil)
    }

    private func data(_ item: NSItemProvider, _ kind: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            _ = item.loadDataRepresentation(forTypeIdentifier: kind.identifier) { data, error in
                if let data { done.resume(returning: data) } else { done.resume(throwing: error ?? Problem("That file couldn't be read.")) }
            }
        }
    }

    private struct Problem: Error {
        let text: String
        init(_ text: String) { self.text = text }
    }
}
