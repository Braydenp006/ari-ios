import ActivityKit
import AppIntents

/// The conversation on the Lock Screen. It never shows what's being said.
struct TalkAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var doing: String
        var muted: Bool
    }
}

/// These two work without opening the app or unlocking.
struct MuteTalk: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mute Ari's microphone"
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET
        await Talk.shared.toggleMute()
        #endif
        return .result()
    }
}

struct EndTalk: LiveActivityIntent {
    static let title: LocalizedStringResource = "End the conversation"
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET
        await Talk.shared.end()
        #endif
        return .result()
    }
}
