/// What can be on the app's bar, besides Chat and More. Inbox and Dashboard are at the top of the chat list, and nothing is in both.
public enum BarItem: String, CaseIterable, Sendable { case studio, desktop, settings, mark, translate, study }

/// Which of them are on the bar, and which are under More. Kept as "studio desktop|mark".
public struct BarLayout: RawRepresentable, Equatable, Sendable {
    /// With Chat and More that makes five, like an iPhone's tab bar.
    public static let most = 3

    public var pinned: [BarItem]
    public var rest: [BarItem]

    public init() { self.init(rawValue: "studio desktop settings|mark translate study") }

    /// Anything unknown or double is left out, and what's missing, such as a button from a newer version, goes under More.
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
