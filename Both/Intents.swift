import AppIntents

// Both the app and the widgets need these types, but they only ever do something in the app. That's how iOS runs them.

/// The Talk button for Control Center, the Lock Screen and the Action Button.
struct OpenToTalk: OpenIntent {
    enum Place: String, AppEnum {
        case talk

        static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
        static let caseDisplayRepresentations: [Place: DisplayRepresentation] = [.talk: "Talk"]
    }

    static let title: LocalizedStringResource = "Talk to Ari"
    static let isDiscoverable = false   // "Start talking" is the one for Siri and Shortcuts

    @Parameter(title: "Screen") var target: Place

    init() { target = .talk }

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET
        await Talk.shared.start(in: nil, big: true)
        #endif
        return .result()
    }
}

/// The Stop button on the Lock Screen. It works without opening the app.
struct StopAgent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop agent"
    static let isDiscoverable = false

    @Parameter(title: "Agent") var agent: String

    init() {}
    init(agent: String) { self.agent = agent }

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET
        await Agents.shared.stop(agent)
        #endif
        return .result()
    }
}
