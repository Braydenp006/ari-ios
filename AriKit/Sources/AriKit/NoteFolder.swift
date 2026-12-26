import Foundation

/// The notes in a folder you picked on the phone, such as Styli's: Markdown files in folders. Nothing outside that folder can be named, and nothing is ever deleted.
public struct NoteFolder: Sendable {
    public struct Note: Encodable, Equatable, Sendable {
        public let path: String   // from the folder itself, "Maths/Limits.md"
        public let name: String
        public let at: Int
        public var ink = false    // handwritten in Styli: a folder of pages, which only Styli can change
    }

    public enum Problem: Error, Equatable {
        case gone, changed, notAllowed, tooBig, taken

        public var text: String {
            switch self {
            case .gone: "That note isn't there anymore."
            case .changed: "The note was changed somewhere else."
            case .notAllowed: "That note can't be opened here."
            case .tooBig: "That note is too big to open here."
            case .taken: "There's already a note with that name."
            }
        }
    }

    static let biggest = 2_000_000, most = 3000
    public let root: URL

    public init(_ root: URL) { self.root = root.resolvingSymlinksInPath() }

    /// The newest first. Hidden files are the other app's own business.
    public func list() -> [Note] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let start = root.pathComponents.count
        var notes: [Note] = []
        for case let file as URL in all where notes.count < Self.most {
            guard let about = try? file.resourceValues(forKeys: Set(keys)), about.isSymbolicLink != true else { continue }
            let kind = file.pathExtension.lowercased(), folder = about.isDirectory == true
            if folder, kind == "ink" { all.skipDescendants() }
            guard folder ? kind == "ink" : kind == "md" else { continue }
            notes.append(Note(path: file.resolvingSymlinksInPath().pathComponents.dropFirst(start).joined(separator: "/"), name: file.deletingPathExtension().lastPathComponent,
                              at: Int(about.contentModificationDate?.timeIntervalSince1970 ?? 0), ink: folder))
        }
        return notes.sorted { $0.at > $1.at }
    }

    /// Every folder in it, also the empty ones, "Maths/Year 1". A handwritten note is a folder too, but not one of these.
    public func folders() -> [String] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let start = root.pathComponents.count
        var found: [String] = []
        for case let file as URL in all where found.count < Self.most {
            guard let about = try? file.resourceValues(forKeys: Set(keys)), about.isSymbolicLink != true, about.isDirectory == true else { continue }
            if file.pathExtension.lowercased() == "ink" { all.skipDescendants(); continue }
            found.append(file.resolvingSymlinksInPath().pathComponents.dropFirst(start).joined(separator: "/"))
        }
        return found.sorted()
    }

    /// Its text, and a mark that says which text that was. A handwritten note has the text Styli read from it, if any.
    public func read(_ path: String) throws -> (text: String, mark: String) {
        var file = try place(path)
        if Self.isInk(path) {
            file.appendPathComponent(file.deletingPathExtension().lastPathComponent + ".md")
            guard FileManager.default.fileExists(atPath: file.path) else { return ("", "") }
        }
        let data = try contents(file)
        guard let text = String(data: data, encoding: .utf8) else { throw Problem.notAllowed }
        return (text, Self.mark(data))
    }

    /// `mark` is what `read` gave. Without one, it's written over whatever is there now.
    public func write(_ text: String, to path: String, mark: String?) throws -> String {
        guard !Self.isInk(path) else { throw Problem.notAllowed }
        let file = try place(path)
        guard FileManager.default.fileExists(atPath: file.path) else { throw Problem.gone }
        if let mark, try Self.mark(contents(file)) != mark { throw Problem.changed }
        let data = Data(text.utf8)
        guard data.count <= Self.biggest else { throw Problem.tooBig }
        try data.write(to: file, options: .atomic)
        return Self.mark(data)
    }

    public func new(_ name: String, in folder: String = "") throws -> Note {
        let clean = name.map { $0.isNewline || "/\\:*?\"<>|".contains($0) ? " " : String($0) }.joined().trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.controlCharacters))
        guard !clean.isEmpty else { throw Problem.notAllowed }
        let called = String(clean.prefix(80)), path = (folder.isEmpty ? "" : folder + "/") + called + ".md", file = try place(path)
        guard let there = try? FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) else { throw Problem.gone }
        guard !there.contains(where: { $0.lowercased() == called.lowercased() + ".md" }) else { throw Problem.taken }   // Styli keeps no two names that differ only in case
        try Data().write(to: file, options: .withoutOverwriting)
        return Note(path: path, name: called, at: Int(Date().timeIntervalSince1970))
    }

    private static func isInk(_ path: String) -> Bool { path.lowercased().hasSuffix(".ink") }

    /// Only a note, inside the folder, and not through a link that leads out of it.
    private func place(_ path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let last = parts.last?.lowercased(), last.hasSuffix(".md") || last.hasSuffix(".ink"), !path.contains("\0"), parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { throw Problem.notAllowed }
        let file = root.appendingPathComponent(path)
        let above = file.deletingLastPathComponent().resolvingSymlinksInPath()   // iOS answers differently for a file that isn't there yet, so ask about its folder
        guard above.pathComponents == root.pathComponents + parts.dropLast().map(String.init),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == nil else { throw Problem.notAllowed }
        return file
    }

    private func contents(_ file: URL) throws -> Data {
        guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int else { throw Problem.gone }
        guard size <= Self.biggest else { throw Problem.tooBig }
        return try Data(contentsOf: file)
    }

    /// FNV-1a: enough to notice another text, without a library.
    static func mark(_ data: Data) -> String { String(data.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }, radix: 16) + "-\(data.count)" }
}
