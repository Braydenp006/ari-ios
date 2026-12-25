/// Your days on GitHub, from voice/dashboard.py.
public struct Commits: Decodable, Equatable, Sendable {
    public struct Day: Decodable, Equatable, Sendable {
        public let date: String
        public let count: Int
        public init(date: String, count: Int) { (self.date, self.count) = (date, count) }
    }

    public let days: [Day]   // the last one is today
    public let today: Int
    public let week: Int
    public let streak: Int

    public init(days: [Day], today: Int, week: Int, streak: Int) { (self.days, self.today, self.week, self.streak) = (days, today, week, streak) }

    /// The last `count` columns of seven days, each from 0 (nothing) to 4 (the most in that time).
    public func weeks(_ count: Int) -> [[Int]] {
        let shown = days.suffix(count * 7).map(\.count), most = Double(max(1, shown.max() ?? 1))
        let levels = Array(repeating: 0, count: count * 7 - shown.count) + shown.map { $0 == 0 ? 0 : max(1, Int((4 * (Double($0) / most).squareRoot()).rounded(.up))) }
        return stride(from: 0, to: levels.count, by: 7).map { Array(levels[$0 ..< $0 + 7]) }
    }
}
