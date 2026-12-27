import AriKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Ari" in the share sheet: sends a link, some text, a picture, a PDF or a video to the server, which answers with a notification.
/// It only shows a small banner at the top; the app you shared from stays visible behind it.
/// For a few seconds the banner offers a project's board (for a screenshot you circled something on), a course's files, a folder for its chat, or adding it to a chat as a reference. Without a tap it's sent as usual.
final class ShareController: UIViewController {
    private let message = UILabel()
    private let choose = UIButton(type: .system)
    private var sending: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        message.text = "Sending to Ari…"
        message.font = .preferredFont(forTextStyle: .subheadline)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = UIColor(red: 0.953, green: 0.937, blue: 0.902, alpha: 1)   // the look is in App/Look.swift
        message.textAlignment = .center
        message.numberOfLines = 0
        let banner = UIView()
        banner.backgroundColor = UIColor(Color(red: 0.051, green: 0.082, blue: 0.071))
        banner.layer.cornerRadius = 14
        banner.layer.borderWidth = 1
        banner.layer.borderColor = UIColor(red: 0.812, green: 0.722, blue: 0.486, alpha: 1).cgColor
        view.addSubview(banner)
        choose.setTitle("Choose where", for: .normal)
        choose.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        choose.titleLabel?.adjustsFontForContentSizeCategory = true
        choose.tintColor = UIColor(red: 0.812, green: 0.722, blue: 0.486, alpha: 1)
        choose.addAction(UIAction { [weak self] _ in self?.pick() }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [message, choose])
        row.spacing = 16
        row.alignment = .center
        banner.addSubview(row)
        for part in [banner, row] { part.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            banner.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32),
            row.topAnchor.constraint(equalTo: banner.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -4),
            row.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -16),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            choose.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        sending = Task {
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 10 : 3))
            if !Task.isCancelled { await send() }
        }
    }

    private func pick() {
        sending?.cancel()
        choose.isHidden = true
        message.text = "Getting your chats and folders…"
        Task {
            guard let home = HomeStore.load(), let (data, _) = try? await URLSession.shared.data(for: home.everyChat),
                  let chats = try? JSONDecoder().decode([ChatName].self, from: data) else {
                return await send(note: "Your chats didn't load, so it gets its own.")
            }
            let found = try? await URLSession.shared.data(for: home.everyFolder).0   // an older server has none: then it's just the chats
            let folders = found.flatMap { try? JSONDecoder().decode([ChatName].self, from: $0) } ?? []
            let listed = isPicture ? try? await URLSession.shared.data(for: home.everyBoard).0 : nil
            let boards = listed.flatMap { try? JSONDecoder().decode([ChatName].self, from: $0) } ?? []
            let taught = isFile ? try? await URLSession.shared.data(for: home.everyCourse).0 : nil
            let courses = taught.flatMap { try? JSONDecoder().decode([ChatName].self, from: $0) } ?? []
            let picker = UIHostingController(rootView: PlacePicker(boards: boards, courses: courses, folders: folders, chats: chats) { [weak self] place in
                self?.dismiss(animated: true)
                guard let place else {
                    self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
                    return
                }
                Task { await self?.send(to: place) }
            })
            picker.overrideUserInterfaceStyle = .dark
            picker.isModalInPresentation = true   // left with Cancel or a chat, so nothing is lost by a swipe
            present(picker, animated: true)
        }
    }

    private var items: [NSItemProvider] { (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] } }
    private var isPicture: Bool { items.contains { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) } }
    /// Not a link or a few words, which a course has no place for.
    private var isFile: Bool { items.contains { Self.fileType($0) != nil } }

    private static func fileType(_ item: NSItemProvider) -> UTType? {
        item.registeredTypeIdentifiers.compactMap { UTType($0) }.first { $0.conforms(to: .data) && !$0.conforms(to: .url) && $0 != .plainText && $0 != .utf8PlainText && $0.preferredFilenameExtension != nil }
    }

    /// Any kind of file, such as slides: a course only keeps it.
    private func anyFile() async throws -> (Data, String)? {
        for item in items {
            guard let kind = Self.fileType(item), let end = kind.preferredFilenameExtension else { continue }
            return (try await data(item, kind), ((item.suggestedName ?? "shared") as NSString).deletingPathExtension + "." + end)
        }
        return nil
    }

    private func send(to place: Place? = nil, note: String? = nil) async {
        choose.isHidden = true
        message.text = "Sending to Ari…"
        do {
            guard let home = HomeStore.load() else { throw Problem("Open Ari and pair this phone first.") }
            let answer: URLResponse
            if let video = try await self.video() {
                defer { try? FileManager.default.removeItem(at: video) }
                let size = try video.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 200_000_000 else { throw Problem("That video is over 200 MB, which is too big to send. Trim it first.") }
                let progress = Sent { [weak self] part in self?.message.text = "Sending to Ari… \(Int(part * 100))%" }
                guard let sent = try? await URLSession.shared.upload(for: place?.course.map { home.courseFile(nil, name: video.lastPathComponent, in: $0) } ?? home.share(nil, name: video.lastPathComponent, to: place?.chat, in: place?.folder), fromFile: video, delegate: progress) else { throw Problem(CallProblem.unreachable.text) }
                answer = sent.1
            } else if let course = place?.course {
                guard let (data, name) = try await anyFile() else { throw Problem("That can't go in a topic. Share a file.") }
                guard data.count <= 25_000_000 else { throw Problem("That's over 25 MB, which is too big to send from here. Add it in Study instead.") }
                guard let sent = try? await URLSession.shared.data(for: home.courseFile(data, name: name, in: course)) else { throw Problem(CallProblem.unreachable.text) }
                answer = sent.1
            } else {
                guard var (data, name) = try await shared() else { throw Problem("Ari can't take that kind of thing yet.") }
                if case .onBoard(let project, let note) = place {
                    if !data.starts(with: [0x89, 0x50]) && !data.starts(with: [0xFF, 0xD8]) || data.count > 10_000_000 {   // a browser can't show an iPhone photo
                        guard let picture = UIImage(data: data)?.jpegData(compressionQuality: 0.85) else { throw Problem("That picture couldn't be read.") }
                        data = picture
                    }
                    guard let sent = try? await URLSession.shared.data(for: home.circled(data, on: project.id, note: note)) else { throw Problem(CallProblem.unreachable.text) }
                    answer = sent.1
                } else {
                    guard data.count <= 25_000_000 else { throw Problem("That's over 25 MB, which is too big to send.") }
                    guard let sent = try? await URLSession.shared.data(for: home.share(data, name: name, to: place?.chat, in: place?.folder)) else { throw Problem(CallProblem.unreachable.text) }
                    answer = sent.1
                }
            }
            guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("Ari's server didn't take it.") }
            message.text = note ?? place.map { $0.isBoard ? "On \($0.title)'s board" : "Adding to \($0.title)" } ?? "Sent to Ari"
            UIAccessibility.post(notification: .announcement, argument: message.text)
            try? await Task.sleep(for: .milliseconds(note == nil ? 700 : 2500))
        } catch {
            message.text = (error as? Problem)?.text ?? "That didn't work.\n\n\(error.localizedDescription)"
            try? await Task.sleep(for: .seconds(4))
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// A copy of the video, on disk: an extension gets too little memory to hold one.
    private func video() async throws -> URL? {
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        guard let item = items.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) && !$0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) else { return nil }
        message.text = "Getting the video…"
        return try await withCheckedThrowingContinuation { done in
            _ = item.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { file, error in
                guard let file else { return done.resume(throwing: error ?? Problem("That video couldn't be read.")) }
                let mine = FileManager.default.temporaryDirectory.appendingPathComponent(file.lastPathComponent)
                do {   // iOS deletes its own copy as soon as this returns
                    try? FileManager.default.removeItem(at: mine)
                    try FileManager.default.copyItem(at: file, to: mine)
                    done.resume(returning: mine)
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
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

private final class Sent: NSObject, URLSessionTaskDelegate {
    let tell: @MainActor (Double) -> Void
    init(tell: @escaping @MainActor (Double) -> Void) { self.tell = tell }

    func urlSession(_: URLSession, task _: URLSessionTask, didSendBodyData _: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend all: Int64) {
        guard all > 0 else { return }
        Task { @MainActor in tell(Double(sent) / Double(all)) }
    }
}

private enum Place {
    case inFolder(ChatName), inChat(ChatName), inCourse(ChatName), onBoard(ChatName, note: String)
    var isBoard: Bool { if case .onBoard = self { true } else { false } }
    var folder: String? { if case .inFolder(let it) = self { it.id } else { nil } }
    var course: String? { if case .inCourse(let it) = self { it.id } else { nil } }
    var chat: String? { if case .inChat(let it) = self { it.id } else { nil } }
    var title: String { switch self { case .inFolder(let it), .inChat(let it), .inCourse(let it), .onBoard(let it, _): it.title } }
}

private struct PlacePicker: View {
    let boards: [ChatName]
    let courses: [ChatName]
    let folders: [ChatName]
    let chats: [ChatName]
    let pick: (Place?) -> Void
    @State private var words = ""
    @State private var board: ChatName?
    @State private var note = ""
    @FocusState private var writing: Bool
    private let line = Color(red: 0.141, green: 0.212, blue: 0.180)

    var body: some View {
        VStack(spacing: 12) {   // the look is in App/Look.swift; iOS's own bar would make the button Liquid Glass
            HStack {
                Text(board.map { "To fix on \($0.title)" } ?? "Where should it go?").font(.system(.headline, design: .serif)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(board == nil ? "Cancel" : "Back") { if board == nil { pick(nil) } else { board = nil } }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(line) }
            }
            if let board {
                TextField("What should change?", text: $note, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($writing)
                    .padding(12)
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(line) }
                    .onAppear { writing = true }
                Button { pick(.onBoard(board, note: String(note.prefix(4000)))) } label: {
                    Text("Put on the board").fontWeight(.semibold).foregroundStyle(Color(red: 0.09, green: 0.075, blue: 0.039)).frame(maxWidth: .infinity, minHeight: 48)
                        .background(.tint, in: RoundedRectangle(cornerRadius: 10, style: .circular))
                }
                .buttonStyle(.plain)
                Text("It waits under To fix. Nothing starts until you say so.").font(.footnote).foregroundStyle(.secondary)
                Spacer()
            } else {
                places
            }
        }
        .padding([.horizontal, .top])
        .background(Color(red: 0.051, green: 0.082, blue: 0.071))
        .tint(Color(red: 0.812, green: 0.722, blue: 0.486))
    }

    @ViewBuilder private var places: some View {
        TextField("Search", text: $words)
            .autocorrectionDisabled()
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .overlay { RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(line) }
        List {
            rows("Something to fix, on a project's board", boards) { board = $0 }
            rows("A study topic's files", courses) { pick(.inCourse($0)) }
            rows("New chat in a folder", folders) { pick(.inFolder($0)) }
            rows("Add to a chat", chats) { pick(.inChat($0)) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private func rows(_ title: String, _ all: [ChatName], _ tapped: @escaping (ChatName) -> Void) -> some View {
        let found = all.filter { words.isEmpty || $0.title.localizedCaseInsensitiveContains(words) }
        if !found.isEmpty {
            Section {
                ForEach(found) { one in
                    Button(one.title) { tapped(one) }.foregroundStyle(.primary).listRowBackground(Color(red: 0.051, green: 0.082, blue: 0.071)).listRowSeparatorTint(line)
                }
            } header: {
                Text(title).font(.system(.subheadline, design: .serif)).foregroundStyle(.tint)
            }
        }
    }
}
