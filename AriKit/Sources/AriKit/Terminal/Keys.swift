import Foundation

/// The keys an iPhone's keyboard doesn't have, and what a terminal sends for them.
public enum TerminalKey: Hashable, Sendable {
    case escape, tab, up, down, left, right, home, end, pageUp, pageDown, insert, delete
    case function(Int)
    case text(String)

    /// `application`: the program asked for the other kind of arrows, as vim and less do.
    public func bytes(control: Bool = false, alt: Bool = false, application: Bool = false) -> [UInt8] {
        let held = 1 + (alt ? 2 : 0) + (control ? 4 : 0)
        func letter(_ c: String) -> [UInt8] { Array((held > 1 ? "\u{1B}[1;\(held)\(c)" : (application ? "\u{1B}O" : "\u{1B}[") + c).utf8) }
        func number(_ n: Int) -> [UInt8] { Array("\u{1B}[\(n)\(held > 1 ? ";\(held)" : "")~".utf8) }
        switch self {
        case .escape: return [27]
        case .tab: return alt ? [27, 9] : [9]
        case .up: return letter("A")
        case .down: return letter("B")
        case .right: return letter("C")
        case .left: return letter("D")
        case .home: return letter("H")
        case .end: return letter("F")
        case .insert: return number(2)
        case .delete: return number(3)
        case .pageUp: return number(5)
        case .pageDown: return number(6)
        case .function(let n):
            guard (1 ... 12).contains(n) else { return [] }
            if n <= 4 { return Array((held > 1 ? "\u{1B}[1;\(held)" : "\u{1B}O").utf8) + [UInt8(ascii: "P") + UInt8(n - 1)] }
            return number([15, 17, 18, 19, 20, 21, 23, 24][n - 5])
        case .text(let text):
            var bytes = Array(text.utf8)
            if control, bytes.count == 1, let one = Self.control(bytes[0]) { bytes = [one] }
            return (alt ? [27] : []) + bytes
        }
    }

    static func control(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x61 ... 0x7A: b - 0x60
        case 0x40 ... 0x5F: b - 0x40
        case 0x20, UInt8(ascii: "2"): 0
        case UInt8(ascii: "?"): 0x7F
        case UInt8(ascii: "/"), UInt8(ascii: "-"): 0x1F
        default: nil
        }
    }
}
