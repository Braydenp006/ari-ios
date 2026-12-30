/// Every screen besides Now and Chats that can have a button. The Inbox and Dashboard are at the top right of every screen instead.
public enum BarItem: String, CaseIterable, Sendable { case studio, terminal, desktop, settings, translate, study, scheduled, library, notes, archive, agents }

/// Where each of them is: on the bar, under Tools, or at the top of Chats. Never in two places. Kept as "studio study|desktop settings|notes|7".
public struct BarLayout: RawRepresentable, Equatable, Sendable {
    public enum Place: CaseIterable, Sendable { case bar, more, list }

    /// With Now, Chats and Tools that makes six. More of them would be too small to hit.
    public static let most = 3

    public private(set) var bar: [BarItem], more: [BarItem], list: [BarItem]

    public init() {
        bar = [.studio, .study]
        more = [.desktop, .terminal, .agents, .translate, .settings]
        list = [.scheduled, .library, .notes, .archive]
    }

    /// Anything unknown or double is left out, and what's missing goes where it usually is.
    public init(rawValue: String) {
        var seen = Set<BarItem>()
        var parts = rawValue.split(separator: "|", omittingEmptySubsequences: false).map { part in
            part.split(separator: " ").compactMap { BarItem(rawValue: String($0)) }.filter { seen.insert($0).inserted }
        }
        parts += Array(repeating: [], count: max(0, 3 - parts.count))
        if !rawValue.hasSuffix("|7") {   // up to build 60 there was no Now and no Tools. What moved with them goes to its new place, and the rest stays where it was put
            let old = !rawValue.hasSuffix("|6")   // up to build 51 Study was in the list, and Settings and Translate on the bar
            let moved: [BarItem] = [.desktop, .terminal, .agents] + (old ? [.study, .translate, .settings] : [])
            for i in 0 ..< 3 { parts[i].removeAll { moved.contains($0) } }
            if old { parts[0].insert(.study, at: parts[0].firstIndex(of: .studio).map { $0 + 1 } ?? 0) }
            let usual = Self().more
            parts[1] = usual.filter { moved.contains($0) || parts[1].contains($0) } + parts[1].filter { !usual.contains($0) }
        }
        bar = Array(parts[0].prefix(Self.most))
        more = parts[0].dropFirst(Self.most) + parts[1]
        list = parts[2]
        let usual = Self()
        for item in BarItem.allCases where !(bar + more + list).contains(item) {
            if let at = usual.list.firstIndex(of: item) { list.insert(item, at: min(at, list.count)) } else if usual.bar.contains(item), !full { bar.append(item) } else { more.append(item) }
        }
    }

    public var rawValue: String { [bar, more, list].map { $0.map(\.rawValue).joined(separator: " ") }.joined(separator: "|") + "|7" }
    public var full: Bool { bar.count >= Self.most }

    public subscript(place: Place) -> [BarItem] { place == .bar ? bar : place == .more ? more : list }

    public func fits(_ item: BarItem, in place: Place) -> Bool { !self[place].contains(item) && (place != .bar || !full) }

    public mutating func move(_ item: BarItem, to place: Place) {
        guard fits(item, in: place) else { return }
        for part in [\Self.bar, \.more, \.list] { self[keyPath: part].removeAll { $0 == item } }
        switch place {
        case .bar: bar.append(item)
        case .more: more.append(item)
        case .list: list.append(item)
        }
    }

    /// The order within one place, after dragging.
    public mutating func order(_ place: Place, _ items: [BarItem]) {
        guard Set(items) == Set(self[place]), items.count == self[place].count else { return }
        switch place {
        case .bar: bar = items
        case .more: more = items
        case .list: list = items
        }
    }
}
