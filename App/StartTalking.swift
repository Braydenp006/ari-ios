import AppIntents
import UIKit

/// "Ari, you there" to Siri. Also shows up in Shortcuts, and can go on the Action Button. It opens the app because iOS
/// doesn't reliably let one start the microphone from the background.
struct StartTalking: AppIntent {
    static let title: LocalizedStringResource = "Start talking"
    static let description = IntentDescription("Starts a new conversation with Ari.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        for _ in 0 ..< 50 where UIApplication.shared.applicationState != .active {
            try await Task.sleep(for: .milliseconds(100))
        }
        await Talk.shared.start(in: nil)
        return .result()
    }
}

struct AriShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartTalking(), phrases: [   // Apple wants the app's name in every one
            "\(.applicationName)",
            "\(.applicationName) you there", "\(.applicationName) are you there", "Are you there \(.applicationName)",
            "\(.applicationName) awake", "\(.applicationName) are you awake", "\(.applicationName) wake up",
            "\(.applicationName) what's up", "What's up \(.applicationName)",
            "Talk to \(.applicationName)", "Call \(.applicationName)",
        ], shortTitle: "Start talking", systemImageName: "waveform")
    }
}
