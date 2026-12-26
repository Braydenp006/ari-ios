#if DEBUG
import SwiftUI

/// The check build opens this in a simulator (.github/workflows/app.yml): it types like the keyboard does and keeps what the screen says. It isn't in the real app.
struct TryTerminal: View {
    static var wanted: Bool { ProcessInfo.processInfo.environment["ARI_TRY"] == "terminal" }

    var body: some View {
        TerminalScreen { _, _ in }.task {
            try? await Task.sleep(for: .seconds(3))
            guard let tab = Terminals.shared.current else { return }
            let console = tab.console
            var said = "focus \(console.isFirstResponder)\nframe \(console.convert(console.bounds, to: nil))\n"
            for line in ["echo one two | tr a-z A-Z", "mkdir -p box && cd box && touch a.txt && ls", "cd ..", "python3 -c 'print(6*7)'", "python3 -c 'import ssl, json, sqlite3; print(ssl.OPENSSL_VERSION)'", "nosuchthing", "pip install humanize", "python3 -c 'import humanize; print(humanize.intcomma(1234567))'"] {
                for letter in line { console.insertText(String(letter)) }
                console.insertText("\n")
                for _ in 0 ..< 240 {
                    try? await Task.sleep(for: .milliseconds(250))
                    if !tab.busy { break }
                }
                said += tab.busy ? "STUCK \(line)\n" : ""
            }
            said += "----\n" + console.last(200) + "\n---- done\n"
            try? said.write(to: .documentsDirectory.appending(path: "try.txt"), atomically: true, encoding: .utf8)
        }
    }
}
#endif
