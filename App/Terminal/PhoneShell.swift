import AriKit
import Foundation
import ios_system

/// The shell on the phone itself. The line you type on is AriKit's LineEditor, and the commands are ios_system's, which run inside the app: iOS doesn't let an app start other programs.
@MainActor
final class PhoneShell {
    /// What the tab does with it.
    struct Out {
        var write: (String) -> Void = { _ in }
        var bytes: ([UInt8]) -> Void = { _ in }
        var began: (String, Int) -> Void = { _, _ in }
        var ended: (Int32) -> Void = { _ in }
        var search: () -> Void = {}
        var clear: () -> Void = {}
        var leave: () -> Void = {}
        var ssh: (String) -> Bool = { _ in false }
        var share: (URL) -> Void = { _ in }
    }

    var out = Out()
    private(set) var busy = false
    private(set) var folder: String
    var size = (columns: 80, rows: 24)
    private var line = LineEditor()
    private var cooked = CookedInput()
    private var typing: Int32 = -1   // where a running command reads what you type
    private let session: UnsafeMutablePointer<CChar>   // ios_system tells sessions apart by this text
    private var stopped = false

    static let documents = URL.documentsDirectory.path

    /// Once for the app.
    private static let commands: Set<String> = {
        initializeEnvironment()
        joinMainThread = false
        numPythonInterpreters = 1   // more would each need a copy of Python
        let known: [String: @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32] = ["python3": ariPython, "python": ariPython, "pip": ariPython, "pip3": ariPython]   // used here, or the linker leaves it out
        for name in known.keys { replaceCommand(name, "ari_python", true) }
        if let certificates = Bundle.main.path(forResource: "cacert", ofType: "pem") { for name in ["SSL_CERT_FILE", "CURL_CA_BUNDLE"] { setenv(name, certificates, 1) } }
        setenv("TERM", "xterm-256color", 1)
        return Set((commandsAsArray() as? [String]) ?? []).union(own.keys)
    }()

    /// The ones the app does itself.
    private static let own = ["help": "this list", "clear": "clears the screen", "history": "what you ran before", "ssh": "ssh user@host opens a tab there", "share": "share FILE sends it somewhere else, such as Files", "exit": "closes the tab"]

    init(id: String, folder: String?, history: CommandHistory, suggests: Bool) {
        session = strdup("ari-" + id)
        self.folder = folder.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? Self.documents
        let commands = Self.commands
        line.history = history
        line.suggests = suggests
        line.knows = { word in commands.contains(word) || word.contains("/") || word.contains("=") }
        ios_switchSession(session)
        ios_setContext(session)
        ios_setDirectoryURL(URL(fileURLWithPath: self.folder))
    }

    deinit { free(session) }

    var history: CommandHistory { get { line.history } set { line.history = newValue } }
    var suggests: Bool { get { line.suggests } set { line.suggests = newValue; draw() } }

    private var place: String {
        let home = Self.documents
        let path = folder.hasPrefix("/private") && !home.hasPrefix("/private") ? String(folder.dropFirst(8)) : folder
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private var prompt: (text: String, width: Int) {
        let place = place.count > 24 ? "…" + place.suffix(23) : place
        return ("\u{1B}[36m\(place)\u{1B}[39m \u{1B}[33m❯\u{1B}[39m ", LineEditor.width(place) + 3)
    }

    func draw() {
        guard !busy else { return }
        out.write(line.draw(prompt: prompt.text, width: prompt.width, columns: size.columns))
    }

    /// After the screen changed in a way the line doesn't know about.
    func redraw() {
        line.fresh()
        draw()
    }

    func resize(columns: Int, rows: Int) {
        size = (columns, rows)
        ios_setWindowSize(Int32(columns), Int32(rows), session)
    }

    /// Everything typed or pasted.
    func input(_ bytes: [UInt8]) {
        guard busy else { return handle(line.feed(bytes)) }
        let taken = cooked.feed(bytes)
        if !taken.show.isEmpty { out.write(taken.show) }
        if !taken.send.isEmpty, typing >= 0 { send(taken.send) }
        if taken.interrupt { interrupt() }
        if taken.end { closeTyping() }
    }

    /// Puts it on the line without running it.
    func put(_ text: String) {
        guard !busy else { return }
        line.set(text)
        draw()
    }

    func run(_ command: String) {
        guard !busy else { return }
        line.set("")
        handle(line.feed(Array(command.utf8) + [13]))
    }

    private func handle(_ events: [LineEditor.Event]) {
        for event in events {
            switch event {
            case .run(let command): return start(command)
            case .interrupt:
                out.write("^C\r\n")
                line.fresh()
            case .end: return out.leave()
            case .clear:
                out.clear()
                line.fresh()
            case .complete: complete()
            case .search: out.search()
            }
        }
        draw()
    }

    private func complete() {
        let folder = folder
        guard let done = TerminalText.complete(line.beforeCursor, commands: Array(Self.commands), list: { part in
            let place = part.hasPrefix("~") ? Self.documents + part.dropFirst() : part.hasPrefix("/") ? part : folder + "/" + part
            let names = (try? FileManager.default.contentsOfDirectory(atPath: place)) ?? []
            return names.map { name in
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: place + "/" + name, isDirectory: &isFolder) && isFolder.boolValue ? name + "/" : name
            }
        }) else { return }
        line.replace(last: done.drop, with: done.put)
        if !done.choices.isEmpty { out.write(line.leave(line.line, prompt: prompt.text, width: prompt.width, columns: size.columns) + "\u{1B}[90m" + done.choices.prefix(60).joined(separator: "  ") + "\u{1B}[39m\r\n") }
    }

    private func start(_ command: String) {
        out.write(line.leave(command, prompt: prompt.text, width: prompt.width, columns: size.columns))
        let steps = TerminalText.steps(command)
        guard let first = steps.first else { return next() }
        out.began(command, (prompt.width + LineEditor.width(command)) / max(size.columns, 1) + 1)
        let words = first.split(separator: " ").map(String.init)
        if steps.count == 1, let name = words.first, Self.own[name] != nil {
            let status = itself(name, Array(words.dropFirst()), first)
            guard name != "exit" else { return }
            out.ended(status)
            return next()
        }
        execute(steps)
    }

    private func itself(_ name: String, _ words: [String], _ whole: String) -> Int32 {
        switch name {
        case "clear": out.clear()
        case "history": out.write(history.lines.suffix(200).joined(separator: "\r\n") + "\r\n")
        case "exit": out.leave()
        case "ssh":
            guard out.ssh(whole) else { out.write("Like this: ssh user@host, or ssh -p 2222 user@host\r\n"); return 1 }
        case "share":
            let name = words.joined(separator: " ").replacingOccurrences(of: "\\ ", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            let file = URL(fileURLWithPath: name.hasPrefix("~") ? Self.documents + name.dropFirst() : name, relativeTo: URL(fileURLWithPath: folder, isDirectory: true))
            guard !name.isEmpty, FileManager.default.fileExists(atPath: file.path) else { out.write("There's no such file here.\r\n"); return 1 }
            out.share(file.absoluteURL)
        default:
            for (name, does) in Self.own.sorted(by: { $0.key < $1.key }) { out.write("\u{1B}[33m\(name.padding(toLength: 9, withPad: " ", startingAt: 0))\u{1B}[39m\(does)\r\n") }
            out.write("\r\n" + Self.commands.subtracting(Self.own.keys).sorted().joined(separator: "  ") + "\r\n")
        }
        return 0
    }

    // --- Running ------------------------------------------------------------------------------------------------------

    private func execute(_ steps: [String]) {
        var into: [Int32] = [-1, -1], from: [Int32] = [-1, -1]
        guard pipe(&into) == 0, pipe(&from) == 0, let input = fdopen(into[0], "r"), let output = fdopen(from[1], "w") else {
            (into + from).filter { $0 >= 0 }.forEach { _ = Darwin.close($0) }
            out.write("The phone has no room for another command.\r\n")
            out.ended(1)
            return next()
        }
        (busy, stopped, typing, cooked) = (true, false, into[1], CookedInput())
        _ = fcntl(into[1], F_SETNOSIGPIPE, 1)   // a command that's gone mustn't take the app along
        setvbuf(output, nil, _IOLBF, 0)
        let (session, size, reading) = (UInt(bitPattern: session), size, from[0])
        let heard = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 16384)
            while case let n = Darwin.read(reading, &buffer, buffer.count), n > 0 {
                let part = Array(buffer[..<n])
                DispatchQueue.main.sync { MainActor.assumeIsolated { self?.out.bytes(part) } }   // sync: a command that writes a lot waits for the screen
            }
            _ = Darwin.close(reading)
            heard.signal()
        }
        let runner = Thread { [weak self] in
            let session = UnsafeMutablePointer<CChar>(bitPattern: session)
            var status: Int32 = 0
            for step in steps {
                ios_switchSession(session)
                ios_setContext(session)
                setenv("COLUMNS", "\(size.columns)", 1)
                setenv("LINES", "\(size.rows)", 1)
                ios_setWindowSize(Int32(size.columns), Int32(size.rows), session)
                ios_setStreams(input, output, output)
                let pid = ios_fork()
                status = ios_system(step.decomposedStringWithCanonicalMapping)   // file names are kept that way
                ios_waitpid(pid)
                ios_releaseThreadId(pid)
                if status == 0 { status = ios_getCommandStatus() }
                fflush(output)
                if DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { self?.stopped ?? true } }) { break }   // Ctrl-C stops the rest too
            }
            let folder = ios_getLogicalPWD(session) as String?
            fclose(output)   // the reader stops when it has everything
            heard.wait()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finished(status, folder) } }
            fclose(input)
        }
        runner.stackSize = 4 << 20
        runner.start()
    }

    private func finished(_ status: Int32, _ folder: String?) {
        closeTyping()
        busy = false
        if let folder { self.folder = folder }
        out.ended(stopped ? 130 : status)
        next()
    }

    /// A new line, with what you typed ahead.
    private func next() {
        line.fresh()
        handle(line.next())
    }

    func interrupt() {
        guard busy else { return }
        stopped = true
        if Snake.isRunning {   // ios_kill would end the thread with Python's lock in its hand
            Snake.stop()
            closeTyping()      // it may be waiting for you to type
        } else {
            ios_switchSession(session)
            ios_setContext(session)
            ios_kill()
        }
    }

    private let keys = DispatchQueue(label: "terminal typing")   // in order, and not on the main thread: it waits when the command isn't reading

    private func send(_ bytes: [UInt8]) {
        let to = typing
        keys.async { bytes.withUnsafeBytes { _ = Darwin.write(to, $0.baseAddress, $0.count) } }
    }

    private func closeTyping() {
        guard typing >= 0 else { return }
        let done = typing
        keys.async { _ = Darwin.close(done) }
        typing = -1
    }
}
