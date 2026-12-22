import AppIntents
import UIKit

/// "Hey Siri, call Ari". Also shows up in Shortcuts, and can go on the Action Button. It opens the app because iOS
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
        AppShortcut(intent: StartTalking(), phrases: ["Call \(.applicationName)", "Talk to \(.applicationName)"], shortTitle: "Start talking", systemImageName: "waveform")
    }
}
