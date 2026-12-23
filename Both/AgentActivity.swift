import ActivityKit
import Foundation

/// An agent on the Lock Screen. What was asked never leaves the phone; updates through Apple only change `doing`.
struct AgentAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var doing: String   // a general word from voice/activity.py on the server
    }

    let id: String
    let name: String
    let what: String
    let since: Int
    let chat: String?
}
