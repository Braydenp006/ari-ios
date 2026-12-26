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
            func keep(_ end: String = "") { try? (said + "----\n" + console.last(200) + "\n" + end).write(to: .documentsDirectory.appending(path: "try.txt"), atomically: true, encoding: .utf8) }
            keep()
            for line in ["echo one two | tr a-z A-Z", "mkdir -p box && cd box && echo hi > a.txt && ls | tr a-z A-Z", "cd ..", "python3 -c 'print(6*7)'", "python3 -c 'import ssl, json, sqlite3; print(ssl.OPENSSL_VERSION)'", "nosuchthing || echo saved | tr a-z A-Z", "pip install humanize", "python3 -c 'import humanize; print(humanize.intcomma(1234567))'"] {
                for letter in line { console.insertText(String(letter)) }
                console.insertText("\n")
                for _ in 0 ..< 100 {
                    try? await Task.sleep(for: .milliseconds(250))
                    if !tab.busy { break }
                }
                if tab.busy { said += "STUCK \(line)\n"; keep(); break }
                keep()
            }
            keep("---- done\n")
        }
    }
}
#endif
