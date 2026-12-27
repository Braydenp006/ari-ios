import Foundation

/// What runs and what's used of each plan, from voice/dashboard.py.
public struct Board: Decodable, Equatable, Sendable {
    public struct Agent: Decodable, Equatable, Sendable {
        public let name: String
        public let what: String
        public let since: Int
        public let chat: String   // empty when there's none to open
        public let idle: Bool?
        public let asking: Bool?

        public init(name: String, what: String, since: Int, chat: String = "", idle: Bool? = nil, asking: Bool? = nil) {
            (self.name, self.what, self.since, self.chat, self.idle, self.asking) = (name, what, since, chat, idle, asking)
        }
    }

    public struct Plan: Decodable, Equatable, Sendable {
        public struct Window: Decodable, Equatable, Sendable {
            public let label: String
            public let percent: Double?
            public let resets: Double?   // seconds from now

            public init(label: String, percent: Double?, resets: Double?) { (self.label, self.percent, self.resets) = (label, percent, resets) }
        }

        public let name: String
        public let windows: [Window]
        public init(name: String, windows: [Window]) { (self.name, self.windows) = (name, windows) }

        /// The one that runs out first. Nil when the plan has no numbers.
        public var top: Window? { windows.filter { $0.percent != nil }.max { $0.percent! < $1.percent! } }
    }

    public let agents: [Agent]
    public let limits: [Plan]
    public let full: Int?      // from this percentage on a plan counts as nearly used up
    public let missing: [String]

    public init(agents: [Agent], limits: [Plan], full: Int? = 85, missing: [String] = []) { (self.agents, self.limits, self.full, self.missing) = (agents, limits, full, missing) }

    public var busy: [Agent] { agents.filter { $0.idle != true } }

    /// The fullest first, or only the one you chose. A choice that's gone shows them all again.
    public func plans(_ chosen: String?) -> [Plan] {
        let all = limits.filter { $0.top != nil }.sorted { $0.top!.percent! > $1.top!.percent! }, one = all.filter { $0.name == chosen }
        return one.isEmpty ? all : one
    }

    public func low(_ window: Plan.Window) -> Bool { (window.percent ?? 0) >= Double(full ?? 85) }
}

/// What needs you and what's next, from the same place.
public struct News: Decodable, Equatable, Sendable {
    public struct Need: Decodable, Equatable, Sendable {
        public let title: String
        public let about: String
        public let chat: String?
        public let where_: String?   // "inbox", or a place the dashboard knows

        private enum CodingKeys: String, CodingKey { case title, about, chat, where_ = "where" }
        public init(title: String, about: String, chat: String? = nil, where_: String? = nil) { (self.title, self.about, self.chat, self.where_) = (title, about, chat, where_) }

        /// What a tap in a widget opens.
        public var link: URL {
            if let chat, let link = URL(string: "ari://chat/\(chat)"), Home.chat(inLink: link) != nil { return link }
            return URL(string: where_ == "inbox" ? "ari://inbox" : where_ == "handoff" ? "ari://dashboard/handoff" : "ari://dashboard/now")!
        }
    }

    public struct Next: Decodable, Equatable, Sendable {
        public let name: String
        public let at: Int
        public init(name: String, at: Int) { (self.name, self.at) = (name, at) }
    }

    public let needs: [Need]
    public let coming: [Next]
    public init(needs: [Need], coming: [Next]) { (self.needs, self.coming) = (needs, coming) }
}

/// What handoff kept off Claude's plan, from voice/handoff_page.py.
public struct Saved: Decodable, Equatable, Sendable {
    public let tokens: Int
    public let runs: Int
    public let rate: Int       // how many of 100 runs passed
    public let dollars: Double?

    public init(tokens: Int, runs: Int, rate: Int, dollars: Double? = nil) { (self.tokens, self.runs, self.rate, self.dollars) = (tokens, runs, rate, dollars) }

    private struct Sent: Decodable {
        struct Savings: Decodable {
            struct Tokens: Decodable { let delegated: Int? }
            struct Money: Decodable { let usd: Double? }
            let tokens: Tokens?
            let money: Money?
        }
        struct Totals: Decodable { let runs: Int?; let pass_rate: Int? }
        let savings: Savings?
        let totals: Totals?
    }

    public init(from decoder: Decoder) throws {
        let sent = try Sent(from: decoder)
        self.init(tokens: sent.savings?.tokens?.delegated ?? 0, runs: sent.totals?.runs ?? 0, rate: sent.totals?.pass_rate ?? 0, dollars: sent.savings?.money?.usd)
    }

    /// 3521070 is 3.5M.
    public static func short(_ n: Int) -> String {
        switch n {
        case 1_000_000_000...: String(format: "%.1fB", Double(n) / 1e9)
        case 999_500...: String(format: "%.1fM", Double(n) / 1e6)
        case 1000...: "\(Int((Double(n) / 1000).rounded()))K"
        default: "\(n)"
        }
    }
}
