import Foundation

/// Settings > Terminal, as the server keeps them (settings/prefs.py in its repo). What it doesn't send, or what this app doesn't know, stays as usual.
public struct TerminalPrefs: Codable, Equatable, Sendable {
    public var blocks = true, keys = "one", arrows = "swipe", haptics = true
    public var size = 12, font = "sf", theme = "ari", cursor = "bar", blink = true
    public var suggest = true, history = 5000, paste = true
    public var reopen = true, survive = true, face = "once", awake = true, scrollback = 5000, bell = "buzz"
    public var sees = "shared"

    public init() {}

    public init(_ data: Data) {
        self.init()
        guard let sent = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        for (name, value) in sent {   // one at a time, so a strange one doesn't take the others with it
            guard var now = (try? JSONEncoder().encode(self)).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any], now[name] != nil else { continue }
            now[name] = value
            if let new = (try? JSONSerialization.data(withJSONObject: now)).flatMap({ try? JSONDecoder().decode(Self.self, from: $0) }) { self = new }
        }
        (size, history, scrollback) = (min(max(size, 6), 30), min(max(history, 100), 50000), min(max(scrollback, 200), 50000))
    }
}
