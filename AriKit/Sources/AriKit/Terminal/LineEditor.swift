import Foundation

/// The line you type on in the phone's own terminal, with fish's habits: it shows the rest of a command you used before in grey, and colours the first word.
/// It takes what the keyboard sends, and says what to draw. Over SSH the other machine's shell does all this.
public struct LineEditor: Sendable {
    public enum Event: Equatable, Sendable { case run(String), interrupt, end, clear, complete, search }

    public private(set) var text: [Character] = []
    public private(set) var cursor = 0
    public var history: CommandHistory
    public var suggests = true
    public var knows: @Sendable (String) -> Bool = { _ in true }   // is this a command?
    private var looking: (typed: String, at: Int)?   // going through the history with the arrows
    private var row = 0                              // which row of the line the cursor was drawn on
    private var waiting: [UInt8] = []                // typed after Return: for the next line

    public init(history: CommandHistory = CommandHistory()) { self.history = history }

    public var line: String { String(text) }

    /// The grey part.
    public var suggestion: String {
        guard suggests, cursor == text.count, !text.isEmpty, let whole = history.suggestion(for: line) else { return "" }
        return String(whole.dropFirst(text.count))
    }

    public mutating func set(_ new: String) {
        text = Array(new.filter { !$0.isNewline })
        cursor = text.count
        looking = nil
    }

    public mutating func insert(_ new: String) {
        let new = Array(new)
        text.insert(contentsOf: new, at: cursor)
        cursor += new.count
        looking = nil
    }

    /// Puts something in place of what's before the cursor, for Tab.
    public mutating func replace(last count: Int, with new: String) {
        text.removeSubrange(max(0, cursor - count) ..< cursor)
        cursor = max(0, cursor - count)
        insert(new)
    }

    public var beforeCursor: String { String(text[..<cursor]) }

    /// What was typed ahead while a command ran.
    public mutating func next() -> [Event] {
        let now = waiting
        waiting = []
        return feed(now)
    }

    /// Stops at Return: what comes after it is for the next line (`next`).
    public mutating func feed(_ bytes: [UInt8]) -> [Event] {
        var events: [Event] = [], at = 0
        while at < bytes.count {
            let b = bytes[at]
            at += 1
            switch b {
            case 13, 10:
                if b == 13, at < bytes.count, bytes[at] == 10 { at += 1 }
                let done = line
                history.add(done)
                (text, cursor, looking, waiting) = ([], 0, nil, Array(bytes[at...]))
                return events + [.run(done)]
            case 0x7F, 8: if cursor > 0 { cursor -= 1; text.remove(at: cursor); looking = nil }
            case 1: cursor = 0
            case 2: cursor = max(0, cursor - 1)
            case 3:
                (text, cursor, looking) = ([], 0, nil)
                events.append(.interrupt)
            case 4: if text.isEmpty { events.append(.end) } else { deleteForward() }
            case 5: end()
            case 6: right()
            case 9: events.append(.complete)
            case 11: text.removeSubrange(cursor...)
            case 12: events.append(.clear)
            case 14: browse(-1)
            case 16: browse(1)
            case 18: events.append(.search)
            case 21: text.removeSubrange(..<cursor); cursor = 0
            case 23: deleteWord()
            case 27: at = escape(bytes, at)
            case 0 ..< 32: break
            default:
                var stop = at
                while stop < bytes.count, bytes[stop] >= 32, bytes[stop] != 0x7F { stop += 1 }
                insert(String(decoding: bytes[(at - 1) ..< stop], as: UTF8.self))
                at = stop
            }
        }
        return events
    }

    /// Arrows and the like. Returns where the sequence ends.
    private mutating func escape(_ bytes: [UInt8], _ from: Int) -> Int {
        guard from < bytes.count else { return from }
        switch bytes[from] {
        case UInt8(ascii: "b"): wordLeft(); return from + 1
        case UInt8(ascii: "f"): wordRight(); return from + 1
        case 0x7F: deleteWord(); return from + 1
        case UInt8(ascii: "["), UInt8(ascii: "O"):
            var at = from + 1, numbers = ""
            while at < bytes.count, !(0x40 ... 0x7E).contains(bytes[at]) { numbers.append(Character(UnicodeScalar(bytes[at]))); at += 1 }
            guard at < bytes.count else { return at }
            let byWord = numbers.hasSuffix(";5") || numbers.hasSuffix(";3")
            switch bytes[at] {
            case UInt8(ascii: "A"): browse(1)
            case UInt8(ascii: "B"): browse(-1)
            case UInt8(ascii: "C"): byWord ? wordRight() : right()
            case UInt8(ascii: "D"): byWord ? wordLeft() : (cursor = max(0, cursor - 1))
            case UInt8(ascii: "H"): cursor = 0
            case UInt8(ascii: "F"): end()
            case UInt8(ascii: "~"):
                switch numbers {
                case "1", "7": cursor = 0
                case "4", "8": end()
                case "3": deleteForward()
                case "200":   // a paste between marks: all of it is text
                    let stop = Self.find(Array("\u{1B}[201~".utf8), in: bytes, from: at + 1) ?? bytes.count
                    insert(String(decoding: bytes[(at + 1) ..< stop], as: UTF8.self).filter { !$0.isNewline && !$0.isControl })
                    return min(bytes.count, stop + 6)
                default: break
                }
            default: break
            }
            return at + 1
        default: return from
        }
    }

    private static func find(_ part: [UInt8], in all: [UInt8], from: Int) -> Int? {
        guard all.count >= part.count, from <= all.count - part.count else { return nil }
        return (from ... all.count - part.count).first { Array(all[$0 ..< $0 + part.count]) == part }
    }

    private mutating func right() { if cursor < text.count { cursor += 1 } else { take(all: true) } }
    private mutating func end() { if cursor < text.count { cursor = text.count } else { take(all: true) } }
    private mutating func deleteForward() { if cursor < text.count { text.remove(at: cursor); looking = nil } }

    /// Accepts the grey part, or its first word.
    private mutating func take(all: Bool) {
        let grey = Array(suggestion)
        guard !grey.isEmpty else { return }
        let word = grey.prefix { $0 == " " }.count
        insert(String(all ? grey[...] : grey.prefix(word + grey.dropFirst(word).prefix { $0 != " " }.count)))
    }

    private mutating func wordLeft() {
        while cursor > 0, text[cursor - 1] == " " { cursor -= 1 }
        while cursor > 0, text[cursor - 1] != " " { cursor -= 1 }
    }

    private mutating func wordRight() {
        guard cursor < text.count else { return take(all: false) }
        while cursor < text.count, text[cursor] == " " { cursor += 1 }
        while cursor < text.count, text[cursor] != " " { cursor += 1 }
    }

    private mutating func deleteWord() {
        let end = cursor
        wordLeft()
        text.removeSubrange(cursor ..< end)
        looking = nil
    }

    /// Up looks for older commands that have in them what you typed.
    private mutating func browse(_ way: Int) {
        let now = looking ?? (line, -1)
        let found = history.having(now.typed)
        let at = min(now.at + way, found.count - 1)
        guard at >= -1, at != now.at else { return }
        text = Array(at == -1 ? now.typed : found[at])
        cursor = text.count
        looking = (now.typed, at)
    }

    // --- Drawing ----------------------------------------------------------------------------------------------------

    /// Draws the line again over the last one. `prompt` is what stands before it, in its own colours, and `width` how many columns that takes.
    public mutating func draw(prompt: String, width: Int, columns: Int) -> String {
        let columns = max(2, columns), before = width + Self.cells(text[..<cursor]), all = width + Self.cells(text[...])
        var out = (row > 0 ? "\u{1B}[\(row)A" : "") + "\r\u{1B}[J\u{1B}]133;A\u{7}" + prompt + "\u{1B}]133;B\u{7}"
        let word = text.prefix { $0 != " " }
        out += text.isEmpty ? "" : "\u{1B}[\(knows(String(word)) ? 33 : 31)m" + String(word) + "\u{1B}[39m" + String(text[word.count...])
        var last = all
        if all % columns == 0, all > 0 { out += "\r\n" }   // the terminal waits at the edge; this makes the next row real
        let room = columns - all % columns - 1, grey = Self.cut(suggestion, to: room)
        if !grey.isEmpty { out += "\u{1B}[90m\(grey)\u{1B}[39m"; last += Self.cells(Array(grey)[...]) }
        let down = last / columns - before / columns
        out += (down > 0 ? "\u{1B}[\(down)A" : "") + "\r" + (before % columns > 0 ? "\u{1B}[\(before % columns)C" : "")
        row = before / columns
        return out
    }

    /// After Return, or before something else is written: goes under the line, without the grey part.
    public mutating func leave(_ line: String, prompt: String, width: Int, columns: Int) -> String {
        let kept = (text, cursor, suggests)
        (text, cursor, suggests) = (Array(line), line.count, false)
        let out = draw(prompt: prompt, width: width, columns: columns)
        (text, cursor, suggests) = kept
        row = 0
        return out + "\r\n"
    }

    public mutating func fresh() { row = 0 }
    public static func width(_ text: String) -> Int { cells(Array(text)[...]) }

    static func cut(_ text: String, to room: Int) -> String {
        var left = room
        return String(text.prefix { left -= cells([$0][...]); return left >= 0 })
    }

    /// How many columns it takes. Emoji and Chinese, Japanese and Korean signs take two.
    static func cells(_ text: ArraySlice<Character>) -> Int {
        text.reduce(0) { all, c in
            guard let first = c.unicodeScalars.first else { return all }
            let wide = first.properties.isEmojiPresentation || c.unicodeScalars.contains { $0.value == 0xFE0F } || [0x1100 ... 0x115F, 0x2E80 ... 0xA4CF, 0xAC00 ... 0xD7A3, 0xF900 ... 0xFAFF, 0xFE30 ... 0xFE6F, 0xFF00 ... 0xFF60, 0xFFE0 ... 0xFFE6, 0x20000 ... 0x3FFFD].contains { $0.contains(Int(first.value)) }
            return all + (wide ? 2 : 1)
        }
    }
}

extension Character {
    var isControl: Bool { unicodeScalars.contains { $0.properties.generalCategory == .control } }
}

/// While a command runs: what you type is shown and sent a line at a time, so you can still correct it. A pager gets each key at once.
public struct CookedInput: Sendable {
    public struct Taken: Equatable, Sendable { public var show = "", send: [UInt8] = [], interrupt = false, end = false }

    private var line: [Character] = []
    public init() {}

    public mutating func feed(_ bytes: [UInt8]) -> Taken {
        var out = Taken()
        for c in String(decoding: bytes, as: UTF8.self) {
            switch c {
            case "\u{3}": line = []; out.show += "^C"; out.interrupt = true
            case "\u{4}": if line.isEmpty { out.end = true } else { out.send += Array(String(line).utf8); line = [] }
            case "\r", "\n", "\r\n": out.send += Array((String(line) + "\n").utf8); out.show += "\r\n"; line = []
            case "\u{7F}", "\u{8}": if let last = line.popLast() { out.show += String(repeating: "\u{8} \u{8}", count: LineEditor.cells([last][...])) }
            default: if !c.isControl || c == "\t" { line.append(c); out.show.append(c) }
            }
        }
        return out
    }
}
