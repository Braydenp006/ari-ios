import Foundation

/// A machine in the saved SSH list.
public struct Machine: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: UUID, name: String, user: String, host: String, port: Int, folder: String, used: Date?

    public init(id: UUID = UUID(), name: String = "", user: String = "", host: String = "", port: Int = 22, folder: String = "", used: Date? = nil) {
        (self.id, self.name, self.user, self.host, self.port, self.folder, self.used) = (id, name, user, host, port, folder, used)
    }

    /// "user@host", "user@host:2222", or what you'd type after ssh: "-p 2222 user@host".
    public init?(address: String) {
        var words = address.split(separator: " ").map(String.init), port = 22
        if words.first == "ssh" { words.removeFirst() }
        if let at = words.firstIndex(of: "-p") {
            guard at + 1 < words.count, let n = Int(words[at + 1]) else { return nil }
            port = n
            words.removeSubrange(at ... at + 1)
        }
        guard words.count == 1, let at = words[0].lastIndex(of: "@") else { return nil }
        let user = String(words[0][..<at])
        var host = String(words[0][words[0].index(after: at)...])
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {   // an IPv6 address
            let rest = host[host.index(after: close)...]
            if rest.hasPrefix(":") { guard let n = Int(rest.dropFirst()) else { return nil }; port = n } else if !rest.isEmpty { return nil }
            host = String(host[host.index(after: host.startIndex) ..< close])
        } else if host.filter({ $0 == ":" }).count == 1, let colon = host.firstIndex(of: ":") {
            guard let n = Int(host[host.index(after: colon)...]) else { return nil }
            port = n
            host = String(host[..<colon])
        }
        self.init(name: host, user: user, host: host, port: port)
        guard works else { return nil }
    }

    public var works: Bool {
        func fine(_ text: String, _ also: String) -> Bool { !text.isEmpty && text.count <= 250 && !text.hasPrefix("-") && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || also.contains($0)) } }
        return fine(user, "._-$") && fine(host, ".-:%_") && (1 ... 65535).contains(port)
    }

    public var address: String { "\(user)@\(host)" + (port == 22 ? "" : ":\(port)") }
    public var place: String { "\(host):\(port)" }   // what a host key belongs to
}

public extension [Machine] {
    /// By folder, those without one first. In a folder the last used comes first.
    func grouped(_ words: String = "") -> [(folder: String, machines: [Machine])] {
        let words = words.lowercased().split(separator: " ")
        let found = filter { m in let all = "\(m.name) \(m.address) \(m.folder)".lowercased(); return words.allSatisfy { all.contains($0) } }
        return Dictionary(grouping: found, by: \.folder).sorted { $0.key.lowercased() < $1.key.lowercased() }.map { folder, all in
            (folder, all.sorted { ($0.used ?? .distantPast, $1.name) > ($1.used ?? .distantPast, $0.name) })
        }
    }
}

/// The key each machine showed the first time. Another one later can mean someone is in between.
public struct KnownMachines: Codable, Equatable, Sendable {
    public enum Answer: Equatable, Sendable { case same, new, changed }
    private var keys: [String: String] = [:]

    public init() {}
    public func check(_ place: String, _ key: String) -> Answer { keys[place].map { $0 == key ? .same : .changed } ?? .new }
    public mutating func keep(_ place: String, _ key: String) { keys[place] = key }
    public mutating func forget(_ place: String) { keys[place] = nil }
}

/// What the app runs on the other machine by itself. The commands never change; anything of yours goes in as input, one line each, so nothing in a name can become a command.
public enum Remote {
    static func sh(_ script: String) -> String { "exec sh -c '\(script)'" }

    /// Goes on in tmux when it's there, so what runs survives a lost connection. It's a tmux of its own ("-L ari"), so your own sessions and settings of others stay as they are.
    /// Without tmux's second screen, what scrolls away is kept by the phone, and what scrolled away before comes first.
    /// The mouse is off even when your own tmux.conf has it on: a swipe would start tmux's scroll mode, which ignores every letter until you're back at the bottom.
    public static func session(_ name: String, scrollback: Int = 2000) -> String {
        let name = name.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        return sh("""
        if command -v tmux >/dev/null 2>&1; then \
        tmux -L ari capture-pane -p -e -S -\(scrollback) -E -1 -t "=\(name):" 2>/dev/null; \
        tmux -L ari start-server \\; set -g exit-empty off \\; set -g status off \\; set -g history-limit 20000 \\; set -g focus-events on \\; set -g mouse off \\; set -s escape-time 10 \\; set -g default-terminal tmux-256color \\; set -as terminal-overrides ",*:smcup@:rmcup@" 2>/dev/null; \
        exec tmux -L ari new-session -A -s "\(name)" \\; set -g exit-empty on; \
        fi; exec "${SHELL:-sh}" -l
        """)
    }

    public static func end(_ name: String) -> String { sh("tmux -L ari kill-session -t \"=\(name.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })\" 2>/dev/null; true") }
    public static func folder(of name: String) -> String { sh("tmux -L ari display -p -t \"=\(name.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }):\" \"#{pane_current_path}\" 2>/dev/null || pwd") }

    /// Input: the folder, the name, then the file. Never over another file: it gets a number. Says where it went.
    public static let upload = sh(#"IFS= read -r d; IFS= read -r n; cd -- "${d:-$HOME}" || exit 1; p=$n; i=2; while [ -e "$p" ]; do p="$i-$n"; i=$((i+1)); done; cat > "$p" && printf "%s/%s" "$(pwd)" "$p""#)
    /// Input: the file.
    public static let download = sh(#"IFS= read -r p; [ -f "$p" ] || exit 1; exec cat -- "$p""#)
    /// Input: the folder. Its full name first, then a type, size and name for each.
    public static let list = sh(#"IFS= read -r d; cd -- "${d:-$HOME}" || exit 1; printf "%s\0" "$(pwd)"; exec find -L . -maxdepth 1 -mindepth 1 -printf "%y %s %f\0" 2>/dev/null"#)
    public static let history = sh(#"case "$SHELL" in *fish) exec fish -c "history --max 5000 --reverse";; *zsh) exec tail -n 5000 "$HOME/.zsh_history";; *) exec tail -n 5000 "$HOME/.bash_history";; esac"#)

    /// nil when it can't go on one line.
    public static func input(_ lines: String..., then data: Data = Data()) -> Data? {
        lines.contains { $0.contains(where: \.isNewline) || $0.contains("\0") } ? nil : Data((lines.joined(separator: "\n") + "\n").utf8) + data
    }

    public struct File: Equatable, Identifiable, Sendable { public let name: String, folder: Bool, size: Int; public var id: String { name } }

    public static func files(_ data: Data) -> (folder: String, files: [File])? {
        let parts = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        guard let folder = parts.first, folder.hasPrefix("/") else { return nil }
        let files = parts.dropFirst().compactMap { part -> File? in
            let bits = part.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            return bits.count == 3 && !bits[2].isEmpty ? File(name: String(bits[2]), folder: bits[0] == "d", size: Int(bits[1]) ?? 0) : nil
        }
        return (folder, files.sorted { ($0.folder ? 0 : 1, $0.name.lowercased()) < ($1.folder ? 0 : 1, $1.name.lowercased()) })
    }
}
