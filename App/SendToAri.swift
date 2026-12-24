import AppIntents
import AriKit

/// For Shortcuts and its automations. It doesn't open the app, and also runs while the phone is locked: anything risky still waits for Face ID.
struct SendToAri: AppIntent {
    static let title: LocalizedStringResource = "Send to Ari"
    static let description = IntentDescription("Sends Ari a message in a new chat. The answer comes as a notification.")

    @Parameter(title: "Message", inputOptions: String.IntentInputOptions(multiline: true)) var message: String

    static var parameterSummary: some ParameterSummary { Summary("Send \(\.$message) to Ari") }

    struct NotSent: Error, CustomLocalizedStringResourceConvertible {
        let localizedStringResource: LocalizedStringResource
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let home = HomeStore.load() else { throw NotSent(localizedStringResource: "Open Ari and pair it first.") }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 8000 else { throw NotSent(localizedStringResource: "The message has to be 1 to 8000 characters.") }
        var request = home.send(text)
        request.timeoutInterval = 20
        guard let answer = try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse else { throw NotSent(localizedStringResource: "Can't reach Ari. Is WireGuard on?") }
        guard answer.statusCode == 200 else { throw NotSent(localizedStringResource: "Ari couldn't take the message.") }
        return .result(dialog: "Sent to Ari.")
    }
}
