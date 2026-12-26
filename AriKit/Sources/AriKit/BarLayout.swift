/// Every screen besides Chat that can have a button.
public enum BarItem: String, CaseIterable, Sendable { case studio, terminal, desktop, settings, translate, inbox, dashboard, study, scheduled, library, notes, archive }

/// Where each of them is: on the bar, under More, or in the list of chats. Never in two places. Kept as "studio desktop|translate|inbox study".
public struct BarLayout: RawRepresentable, Equatable, Sendable {
    public enum Place: CaseIterable, Sendable { case bar, more, list }

    /// With Chat and More that makes six. More of them would be too small to hit.
    public static let most = 4

    public private(set) var bar: [BarItem], more: [BarItem], list: [BarItem]

    public init() {
        bar = [.studio, .terminal, .desktop, .settings]
        more = [.translate]
        list = [.inbox, .dashboard, .study, .scheduled, .library, .notes, .archive]
    }

    /// Anything unknown or double is left out, and what's missing goes where it usually is.
    public init(rawValue: String) {
        var seen = Set<BarItem>()
        var parts = rawValue.split(separator: "|", omittingEmptySubsequences: false).map { part in
            part.split(separator: " ").compactMap { BarItem(rawValue: String($0)) }.filter { seen.insert($0).inserted }
        }
        if parts.count == 2 {   // from before the terminal, when Study was under More and in the list too
            parts[1].removeAll { $0 == .study }
            if !seen.contains(.terminal), parts[0].count < Self.most { parts[0].insert(.terminal, at: min(1, parts[0].count)) }
        }
        parts += Array(repeating: [], count: max(0, 3 - parts.count))
        bar = Array(parts[0].prefix(Self.most))
        more = parts[0].dropFirst(Self.most) + parts[1]
        list = parts[2]
        let usual = Self()
        for item in BarItem.allCases where !(bar + more + list).contains(item) {
            if usual.list.contains(item) { list.append(item) } else { more.append(item) }
        }
    }

    public var rawValue: String { [bar, more, list].map { $0.map(\.rawValue).joined(separator: " ") }.joined(separator: "|") }
    public var full: Bool { bar.count >= Self.most }

    public subscript(place: Place) -> [BarItem] { place == .bar ? bar : place == .more ? more : list }

    public mutating func move(_ item: BarItem, to place: Place) {
        guard !self[place].contains(item), place != .bar || !full else { return }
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
