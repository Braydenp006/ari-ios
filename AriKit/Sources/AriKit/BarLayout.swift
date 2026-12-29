/// Every screen besides Chat that can have a button.
public enum BarItem: String, CaseIterable, Sendable { case studio, terminal, desktop, settings, translate, inbox, dashboard, study, scheduled, library, notes, archive, agents }

/// Where each of them is: on the bar, under More, or in the list of chats. Never in two places. Kept as "studio study|settings|inbox|6".
public struct BarLayout: RawRepresentable, Equatable, Sendable {
    public enum Place: CaseIterable, Sendable { case bar, more, list }

    /// With Chat that makes six. More of them would be too small to hit, so with something under More there's room for one less.
    public static let most = 5
    public var room: Int { more.isEmpty ? Self.most : Self.most - 1 }

    public private(set) var bar: [BarItem], more: [BarItem], list: [BarItem]

    public init() {
        bar = [.studio, .study, .terminal, .desktop]
        more = [.settings, .translate]
        list = [.inbox, .dashboard, .agents, .scheduled, .library, .notes, .archive]
    }

    /// Anything unknown or double is left out, and what's missing goes where it usually is.
    public init(rawValue: String) {
        var seen = Set<BarItem>()
        var parts = rawValue.split(separator: "|", omittingEmptySubsequences: false).map { part in
            part.split(separator: " ").compactMap { BarItem(rawValue: String($0)) }.filter { seen.insert($0).inserted }
        }
        parts += Array(repeating: [], count: max(0, 3 - parts.count))
        if !rawValue.hasSuffix("|6") {   // up to build 51 Study was in the list, and Settings and Translate on the bar. The rest stays where it was put
            for i in 0 ..< 3 { parts[i].removeAll { [.study, .settings, .translate].contains($0) } }
            parts[0].insert(.study, at: parts[0].firstIndex(of: .studio).map { $0 + 1 } ?? 0)
            parts[1] = [.settings, .translate] + parts[1]
        }
        let fits = parts[1].isEmpty && parts[0].count <= Self.most ? Self.most : Self.most - 1
        bar = Array(parts[0].prefix(fits))
        more = parts[0].dropFirst(fits) + parts[1]
        list = parts[2]
        let usual = Self()
        for item in BarItem.allCases where !(bar + more + list).contains(item) {
            if let at = usual.list.firstIndex(of: item) { list.insert(item, at: min(at, list.count)) } else if usual.more.contains(item) { more.append(item) } else if bar.count < room { bar.append(item) } else { more.append(item) }
        }
        if bar.count > room { more.insert(bar.removeLast(), at: 0) }
    }

    public var rawValue: String { [bar, more, list].map { $0.map(\.rawValue).joined(separator: " ") }.joined(separator: "|") + "|6" }
    public var full: Bool { bar.count >= room }

    public subscript(place: Place) -> [BarItem] { place == .bar ? bar : place == .more ? more : list }

    /// Is there room for it? Under More the bar loses a place, so the bar has to have one free, or be where it comes from.
    public func fits(_ item: BarItem, in place: Place) -> Bool {
        if self[place].contains(item) { return false }
        switch place {
        case .bar: return !full || more == [item] && bar.count < Self.most   // More goes when its last one leaves
        case .more: return !more.isEmpty || bar.count < Self.most || bar.contains(item)
        case .list: return true
        }
    }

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
