/// What can be on the app's top bar, besides Talk.
public enum BarItem: String, CaseIterable, Sendable { case inbox, desktop, dashboard, scan, mark, translate, study }

/// Which of them are on the bar, and which are in its … menu. Kept as "inbox desktop|scan".
public struct BarLayout: RawRepresentable, Equatable, Sendable {
    /// More don't fit beside Talk on a small phone.
    public static let most = 4

    public var pinned: [BarItem]
    public var rest: [BarItem]

    public init() { self.init(rawValue: "inbox desktop dashboard|scan mark translate study") }

    /// Anything unknown or double is left out, and what's missing, such as a button from a newer version, goes in the menu.
    public init(rawValue: String) {
        var seen = Set<BarItem>()
        let sides = rawValue.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map { side in
            side.split(separator: " ").compactMap { BarItem(rawValue: String($0)) }.filter { seen.insert($0).inserted }
        }
        let named = sides.first ?? []
        pinned = Array(named.prefix(Self.most))
        rest = named.dropFirst(Self.most) + (sides.count > 1 ? sides[1] : []) + BarItem.allCases.filter { !seen.contains($0) }
    }

    public var rawValue: String { [pinned, rest].map { $0.map(\.rawValue).joined(separator: " ") }.joined(separator: "|") }

    public mutating func pin(_ item: BarItem) {
        guard pinned.count < Self.most, let at = rest.firstIndex(of: item) else { return }
        pinned.append(rest.remove(at: at))
    }

    public mutating func unpin(_ item: BarItem) {
        guard let at = pinned.firstIndex(of: item) else { return }
        rest.insert(pinned.remove(at: at), at: 0)
    }
}
