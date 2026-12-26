import Foundation

/// Commands you ran, newest last, each one once. Like in fish, a command that starts with a space isn't kept.
public struct CommandHistory: Equatable, Sendable {
    public private(set) var lines: [String] = []
    public var most: Int { didSet { trim() } }

    public init(_ lines: [String] = [], most: Int = 5000) {
        self.most = most
        for line in lines { add(line) }
    }

    public mutating func add(_ line: String) {
        guard let first = line.first, first != " ", !line.contains(where: \.isNewline), line.count <= 4000 else { return }
        lines.removeAll { $0 == line }
        lines.append(line)
        trim()
    }

    public mutating func remove(_ line: String) { lines.removeAll { $0 == line } }
    private mutating func trim() { if lines.count > most { lines.removeFirst(lines.count - most) } }

    /// The newest that starts with it and goes on.
    public func suggestion(for typed: String) -> String? { lines.last { $0.count > typed.count && $0.hasPrefix(typed) } }
    /// Newest first.
    public func having(_ typed: String) -> [String] { lines.reversed().filter { typed.isEmpty || $0 != typed && $0.contains(typed) } }
    /// Newest first, with all of the words in it, in any order.
    public func search(_ words: String) -> [String] {
        let words = words.lowercased().split(separator: " ")
        return lines.reversed().filter { line in let line = line.lowercased(); return words.allSatisfy { line.contains($0) } }
    }

    public var text: String { lines.joined(separator: "\n") }
    public init(text: String, most: Int = 5000) { self.init(text.split(whereSeparator: \.isNewline).map(String.init), most: most) }

    /// What another machine's shell remembers. zsh can put a time before each one, and bash a line with only a time.
    public init(shell text: String, most: Int = 5000) {
        self.init(text.split(whereSeparator: \.isNewline).compactMap { line in
            if line.hasPrefix("#"), line.dropFirst().allSatisfy(\.isNumber) { return nil }
            guard line.hasPrefix(": "), let semicolon = line.firstIndex(of: ";"), line[..<semicolon].dropFirst(2).allSatisfy({ $0.isNumber || $0 == ":" }) else { return String(line) }
            return String(line[line.index(after: semicolon)...])
        }, most: most)
    }
}
