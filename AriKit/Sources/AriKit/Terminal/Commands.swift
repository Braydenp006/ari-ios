import Foundation

/// A command kept as a button. `{name}` is a blank you fill in, but not inside single quotes or after a `$`, where shells and awk use the same signs.
public struct SavedCommand: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID, name: String, command: String

    public init(id: UUID = UUID(), name: String = "", command: String = "") { (self.id, self.name, self.command) = (id, name, command) }

    private var places: [(Range<String.Index>, String)] {
        var found: [(Range<String.Index>, String)] = [], quoted = false, at = command.startIndex, last: Character = " "
        while at < command.endIndex {
            let c = command[at]
            if c == "'", last != "\\" { quoted.toggle() }
            if c == "{", !quoted, last != "$", last != "\\", let close = command[at...].firstIndex(of: "}") {
                let name = command[command.index(after: at) ..< close]
                if let first = name.first, first.isLetter, name.count <= 30, name.allSatisfy({ $0.isLetter || $0.isNumber || " _-".contains($0) }) {
                    found.append((at ..< command.index(after: close), String(name)))
                    at = close
                }
            }
            last = c
            at = command.index(after: at)
        }
        return found
    }

    public var blanks: [String] { places.reduce(into: []) { if !$0.contains($1.1) { $0.append($1.1) } } }

    public func filled(_ with: [String: String]) -> String {
        var out = "", at = command.startIndex
        for (place, name) in places {
            out += command[at ..< place.lowerBound] + (with[name] ?? "")
            at = place.upperBound
        }
        return out + command[at...]
    }
}

/// A command Ari would like to run. You see all of it, and nothing runs before you tap Run.
public struct ProposedCommand: Codable, Equatable, Sendable {
    public let command: String, about: String, on: String   // on: a saved machine's name, "phone", or empty for the tab that's open

    /// One line, with nothing in it that can't be seen: what's on the card has to be what runs.
    public init?(command: String, about: String = "", on: String = "") {
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, command.count <= 2000, !TerminalText.hides(command) else { return nil }
        (self.command, self.about, self.on) = (command, String(TerminalText.plain(about).prefix(600)), String(TerminalText.plain(on).prefix(60)))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let new = Self(command: try c.decode(String.self, forKey: .command), about: try c.decodeIfPresent(String.self, forKey: .about) ?? "", on: try c.decodeIfPresent(String.self, forKey: .on) ?? "") else {
            throw DecodingError.dataCorruptedError(forKey: .command, in: c, debugDescription: "It hides something")
        }
        self = new
    }

    /// Why to look twice.
    public var warning: String? {
        let words = command.split(whereSeparator: { " ;|&(){}".contains($0) }).map { $0.split(separator: "/").last.map(String.init) ?? String($0) }
        if words.contains(where: { ["mkfs", "dd", "shred", "fdisk", "wipefs", "parted"].contains($0) || $0.hasPrefix("mkfs.") }) { return "This can wipe a disk." }
        if words.contains("rm") || words.contains("rmdir") || command.contains("-delete") { return "This deletes files, and they can't be brought back." }
        if command.range(of: #"(curl|wget)[^|]*\|\s*(sudo\s+)?(ba|z|fi)?sh\b"#, options: .regularExpression) != nil { return "This downloads something and runs it right away." }
        if words.contains(where: { ["reboot", "shutdown", "poweroff", "halt"].contains($0) }) { return "This turns the machine off or restarts it." }
        if words.contains("sudo") || words.contains("doas") || words.contains("su") { return "This runs as administrator. Type the password yourself; Ari never sees it." }
        return nil
    }
}

public enum TerminalText {
    /// Line breaks, control signs, and signs that hide or turn round what's next to them.
    public static func hides(_ text: String) -> Bool {
        text.unicodeScalars.contains { [.control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned, .surrogate].contains($0.properties.generalCategory) }
    }

    public static func plain(_ text: String) -> String { String(String.UnicodeScalarView(text.unicodeScalars.filter { !hides(String($0)) || $0 == "\n" })) }

    /// What a paste would do: the lines it has, and the text without anything that moves the cursor or presses keys.
    public static func paste(_ text: String) -> (text: String, lines: [String]) {
        let even = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let clean = String(String.UnicodeScalarView(even.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control }))
        return (clean, clean.split(separator: "\n", omittingEmptySubsequences: true).map(String.init))
    }

    /// The end of the output, for Ari.
    public static func tail(_ text: String, most: Int = 12000) -> String {
        guard text.count > most else { return text }
        let end = text.suffix(most)
        return "…" + (end.firstIndex(of: "\n").map { String(end[$0...]) } ?? String(end))
    }

    public struct Step: Equatable, Sendable {
        public enum When: Sendable { case always, worked, failed }
        public var command: String, when = When.always

        /// Whether it runs, after what ran before it ended with `status`.
        public func runs(after status: Int32) -> Bool { when == .always || (when == .worked) == (status == 0) }
    }

    /// Splits at `;`, `&&` and `||` outside quotes. ios_system runs one command, or some with `|` between them.
    public static func steps(_ line: String) -> [Step] {
        var out = [Step(command: "")], quote: Character?, skip = false
        let all = Array(line)
        var at = 0
        while at < all.count {
            let c = all[at], twice = at + 1 < all.count && all[at + 1] == c
            at += 1
            if skip { skip = false } else if c == "\\", quote != "'" { skip = true } else if let now = quote { if c == now { quote = nil } } else if c == "'" || c == "\"" { quote = c } else if c == ";" { out.append(Step(command: "")); continue } else if twice, c == "&" || c == "|" {
                at += 1
                out.append(Step(command: "", when: c == "&" ? .worked : .failed))
                continue
            }
            out[out.count - 1].command.append(c)
        }
        return out.map { Step(command: $0.command.trimmingCharacters(in: .whitespaces), when: $0.when) }.filter { !$0.command.isEmpty }
    }

    /// Safe as one word in any shell.
    public static func quoted(_ text: String) -> String {
        !text.isEmpty && text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_./-+,:@%".contains($0)) }) ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// For Tab: what stands before the cursor, how to finish it, and the choices when there are more. `list` gives a folder's files, with "/" after a folder.
    public static func complete(_ before: String, commands: [String], list: (String) -> [String]) -> (drop: Int, put: String, choices: [String])? {
        var word = "", escaped = false, raw = 0
        for c in before {   // a word ends at a space, unless there's a \ before it
            if escaped { word.append(c); raw += 1; escaped = false } else if c == "\\" { escaped = true; raw += 1 } else if " |;&><".contains(c) { word = ""; raw = 0 } else { word.append(c); raw += 1 }
        }
        let start = before.dropLast(raw).trimmingCharacters(in: .whitespaces), first = start.isEmpty || "|;&".contains(start.last!)
        let folder = word.lastIndex(of: "/").map { String(word[...$0]) } ?? "", part = String(word.dropFirst(folder.count))
        let names = first && folder.isEmpty ? commands : list(folder).filter { part.hasPrefix(".") || !$0.hasPrefix(".") }
        let found = Array(Set(names.filter { $0.hasPrefix(part) })).sorted()
        guard var same = found.first else { return nil }
        for name in found.dropFirst() { same = String(zip(same, name).prefix { $0 == $1 }.map(\.0)) }
        let safe = (folder + same).reduce(into: "") { if " '\"\\$&|;<>()*?[]{}!#`".contains($1) { $0 += "\\" }; $0.append($1) }
        return (raw, safe + (found.count == 1 && !same.hasSuffix("/") ? " " : ""), found.count > 1 ? found : [])
    }
}
