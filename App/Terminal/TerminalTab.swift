import AriKit
import AriSSH
import SwiftTerm
import SwiftUI

/// One tab: the phone's own shell, or a machine over SSH.
@MainActor
final class TerminalTab: NSObject, ObservableObject, Identifiable {
    enum State: Equatable { case idle, connecting, live, lost(String) }

    /// Something only you can answer, before it goes on.
    enum Question: Equatable { case password(again: Bool, asks: String?), trust(fingerprint: String, changed: Bool) }

    let id: UUID, machine: Machine?, console: Console
    @Published var name: String
    @Published private(set) var state = State.idle
    @Published private(set) var question: Question?
    @Published private(set) var busy = false          // a command runs on the phone
    @Published private(set) var sending: Double?      // an upload, 0 to 1
    @Published private(set) var control = false       // for the next key
    @Published private(set) var alt = false
    @Published private(set) var blocks: [Block] = []
    @Published var chosen: Block? { didSet { outline() } }
    @Published var shares = false                     // Ari may read this tab when you ask something
    @Published private(set) var asked = 0             // Ctrl-R, for the history

    private(set) var shell: PhoneShell?
    private var link: SSHLink?, remote: SSHTerminal?
    private var early: [UInt8] = []   // what the screen answered before `remote` was there: fish and tmux wait for that
    private var answered: ((String?) -> Void)?
    private var size = TerminalDimensions(cols: 80, rows: 24)
    private var attempt = 0
    private let startAt: String?
    private var resets: [NSObjectProtocol] = []
    private var lining = false
    private static var keyboard = false   // it's on screen
    private var onLink = false   // where your finger went down
    private unowned let all: Terminals

    init(id: UUID = UUID(), name: String, machine: Machine?, folder: String? = nil, in all: Terminals) {
        (self.id, self.name, self.machine, startAt, self.all) = (id, name, machine, folder, all)
        console = Console(frame: CGRect(x: 0, y: 0, width: 370, height: 500), options: TerminalOptions(convertEol: machine == nil, termName: "xterm-256color", scrollback: all.prefs.scrollback))
        super.init()
        console.inputAccessoryView = nil   // the app's own row of keys is there
        console.terminalDelegate = self
        console.addSubview(console.outlines)
        console.pasting = { [weak self] in self?.paste($0) }
        console.grew = { [weak self] in self?.outlineSoon() }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        console.addGestureRecognizer(tap)
        resets = [
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Self.keyboard = true } },
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Self.keyboard = false } },
            NotificationCenter.default.addObserver(forName: .terminalViewControlModifierReset, object: console, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.control = false } },
            NotificationCenter.default.addObserver(forName: .terminalViewMetaModifierReset, object: console, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.alt = false } },
        ]
        dress()
    }

    deinit { resets.forEach(NotificationCenter.default.removeObserver) }

    func dress() {
        console.dress(all.prefs)
        shell?.suggests = all.prefs.suggest
        outline()
    }

    /// Where it is now, for reopening it later.
    var folder: String? { shell?.folder ?? (machine == nil ? startAt : nil) }
    var isRemote: Bool { machine != nil }
    private var session: String { "ari-" + id.uuidString.prefix(8).lowercased() }

    // --- Starting -----------------------------------------------------------------------------------------------------

    /// When it comes on screen. An SSH tab connects then, not before, because of Face ID.
    func wake() {
        guard state == .idle else { return }
        if let machine { connect(machine) } else { startPhone() }
    }

    private func startPhone() {
        let shell = PhoneShell(id: id.uuidString, folder: startAt, history: all.history, suggests: all.prefs.suggest)
        shell.out = PhoneShell.Out(
            write: { [weak self] in self?.console.feed(text: $0) },
            bytes: { [weak self] in self?.console.feed(byteArray: $0[...]) },
            began: { [weak self] in self?.began($0, $1) },
            ended: { [weak self] in self?.ended($0) },
            search: { [weak self] in self?.asked += 1 },
            clear: { [weak self] in self?.clear() },
            leave: { [weak self] in if let self { all.close(self) } },
            ssh: { [weak self] in self?.all.open(address: $0) ?? false },
            share: { Saver.offer($0) }
        )
        self.shell = shell
        state = .live
        shell.resize(columns: size.cols, rows: size.rows)
        console.feed(text: "\u{1B}[90mThis phone. Type help for what it can do.\u{1B}[39m\r\n\r\n")
        shell.draw()
    }

    func connect(_ machine: Machine) {
        attempt += 1
        let mine = attempt
        (state, early) = (.connecting, [])
        Task {
            let key = await PhoneKey.unlock("Opens \(machine.name) over SSH", keep: all.prefs.face == "once")
            do {
                let link = try await SSHLink.open(host: machine.host, port: machine.port, user: machine.user, key: key, password: { [weak self] again, asks in await self?.ask(.password(again: again, asks: asks)) }, trust: { [weak self] key, print in await self?.trusts(key, print, machine) ?? false })
                guard mine == attempt else { return link.close() }
                self.link = link
                link.whenClosed { [weak self] in Task { @MainActor in self?.dropped(mine, nil) } }
                // Feeding goes through one queue, so what arrives stays in order
                let remote = try await link.terminal(all.prefs.survive ? Remote.session(session, scrollback: min(all.prefs.scrollback, 5000)) : nil, columns: size.cols, rows: size.rows, heard: { [weak self] bytes in
                    DispatchQueue.main.async { MainActor.assumeIsolated { if self?.attempt == mine { self?.console.feed(byteArray: bytes[...]) } } }
                }, ended: { [weak self] status in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.dropped(mine, status) } }
                })
                guard mine == attempt else { return link.close() }
                self.remote = remote
                if !early.isEmpty { remote.send(early); early = [] }
                remote.resize(columns: size.cols, rows: size.rows)
                state = .live
                all.used(machine)
            } catch {
                guard mine == attempt else { return }
                state = .lost(Self.why(error, machine))
            }
            question = nil
        }
    }

    /// With a status, its shell ended by itself, so you left it. Without one the connection broke.
    private func dropped(_ which: Int, _ status: Int?) {
        guard which == attempt, state == .live || state == .connecting && remote != nil else { return }
        attempt += 1
        link?.close()
        (link, remote) = (nil, nil)
        if status != nil { return all.close(self) }
        state = .lost(all.prefs.survive ? "The connection broke. If tmux is on \(machine?.name ?? "it"), everything still runs there." : "The connection broke.")
    }

    /// The app is back. iOS stops connections of an app that isn't on screen.
    func check() {
        guard let machine, state == .live, let link else { return }
        let mine = attempt
        Task {
            guard await !link.answers(), mine == attempt else { return }
            link.close()
            (self.link, remote) = (nil, nil)
            again(machine)
        }
    }

    func again(_ machine: Machine) {
        console.feed(text: "\u{1B}c")   // what was there comes back from tmux
        connect(machine)
    }

    static func why(_ error: Error, _ machine: Machine) -> String {
        switch error as? SSHProblem {
        case .refused: "\(machine.name) didn't let you in. Check the user name and the password."
        case .noPassword: "\(machine.name) doesn't know this phone's key, and doesn't take a password. Add the key there first."
        case .broke(let what): "\(machine.name) answered, but signing in broke off: \(what.prefix(200))"
        case .notTrusted: "You didn't trust its key, so nothing was sent."
        case .closed: "\(machine.name) closed the connection."
        case .failed(_, let why): why.isEmpty ? "\(machine.name) couldn't do that." : why
        case .unreachable(let what): "Can't reach \(machine.host). If it's at home and you're not, turn WireGuard on.\n\n\(what.prefix(200))"
        default: "Can't connect to \(machine.host)."
        }
    }

    // --- Questions ----------------------------------------------------------------------------------------------------

    private func ask(_ question: Question) async -> String? {
        await withCheckedContinuation { go in
            answered?(nil)
            answered = { go.resume(returning: $0) }
            self.question = question
        }
    }

    func answer(_ text: String?) {
        let act = answered
        (answered, question) = (nil, nil)
        act?(text)
    }

    private func trusts(_ key: String, _ print: String, _ machine: Machine) async -> Bool {
        let now = all.known.check(machine.place, key)
        if now == .same { return true }
        guard await ask(.trust(fingerprint: print, changed: now == .changed)) != nil else { return false }
        all.known.keep(machine.place, key)
        return true
    }

    // --- Typing -------------------------------------------------------------------------------------------------------

    func send(_ bytes: [UInt8]) { if let shell { shell.input(bytes) } else if let remote { remote.send(bytes) } else if state == .connecting { early += bytes } }

    func press(_ key: TerminalKey) {
        send(key.bytes(control: control, alt: alt, application: console.terminalInputStateSnapshot()?.applicationCursor == true))
        hold(control: false, alt: false)
    }

    func hold(control: Bool? = nil, alt: Bool? = nil) {
        if let control { console.controlModifier = control; self.control = control }
        if let alt { console.metaModifier = alt; self.alt = alt }
    }

    /// Several lines run one after the other, so they're shown first.
    func paste(_ text: String) {
        let clean = TerminalText.paste(text)
        guard !clean.text.isEmpty else { return }
        if clean.lines.count > 1, all.prefs.paste { all.pasting = Terminals.Paste(tab: self, text: clean.text, lines: clean.lines) } else { pasteNow(clean.text) }
    }

    func pasteNow(_ text: String) {
        if shell != nil { send(Array(text.replacingOccurrences(of: "\n", with: "\r").utf8)) } else { console.pasteText(text) }
    }

    /// Can a command go in here now?
    var ready: Bool { state == .live && !busy }

    func run(_ command: String) {
        guard ready else { return }
        console.selectNone()
        if let shell { shell.run(command) } else { send(Array(command.utf8) + [13]) }
    }

    /// Without running it, to change it first.
    func put(_ command: String) {
        guard ready else { return }
        if let shell { shell.put(command) } else { send(Array(command.utf8)) }
        focus()
    }

    /// Shows the keyboard. iOS can put it away and still say it's typing here, and asking again then does nothing, so it lets go first.
    func focus() {
        guard console.isFirstResponder else { _ = console.becomeFirstResponder(); return }
        guard !Self.keyboard else { return }
        _ = console.resignFirstResponder()
        DispatchQueue.main.async { [console] in _ = console.becomeFirstResponder() }
    }
    func rest() { if console.isFirstResponder { _ = console.resignFirstResponder() } }
    func interrupt() { send([3]) }

    // --- Blocks -------------------------------------------------------------------------------------------------------

    /// `rows`: how many the line with the command took.
    private func began(_ command: String, _ rows: Int) {
        busy = true
        let row = console.cursorRow
        blocks.append(Block(command: command, start: max(0, row - rows), output: row))
        if blocks.count > 500 { blocks.removeFirst(100) }
        all.ran(self)
        outline()
    }

    private func ended(_ status: Int32) {
        busy = false
        guard let last = blocks.indices.last, blocks[last].end == nil else { return }
        if console.terminalStateSnapshot().cursor.col != 0 { console.feed(text: "\r\n") }   // it didn't end its last line
        blocks[last].end = console.cursorRow
        blocks[last].status = status
        console.feed(text: "\r\n")   // room between two outlines
        outline()
    }

    private func clear() {
        console.feed(text: "\u{1B}[2J\u{1B}[3J\u{1B}[H")
        (blocks, chosen) = ([], nil)
    }

    func outline() {
        console.outlines.isHidden = !all.prefs.blocks || isRemote
        guard !console.outlines.isHidden else { return }
        console.bringSubviewToFront(console.outlines)
        console.outlines.draw(blocks, chosen: chosen?.id, in: console)
    }

    /// While a lot is written, ten times a second is enough.
    private func outlineSoon() {
        guard !lining else { return }
        lining = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.lining = false
            self?.outline()
        }
    }

    func output(_ block: Block) -> String { console.text(block.output ..< (block.end ?? console.cursorRow + 1)) }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        if state == .live, !onLink { focus() }
        guard all.prefs.blocks, !isRemote else { return }
        let row = console.top + Int(tap.location(in: console).y / console.rowHeight)
        let hit = blocks.last { $0.end != nil && ($0.start ..< $0.end!).contains(row) }
        chosen = chosen == hit ? nil : hit
    }

    // --- Files --------------------------------------------------------------------------------------------------------

    /// Into the folder you're in. A file that's there already stays: the new one gets a number.
    func add(_ data: Data, name: String) async {
        let name = name.replacingOccurrences(of: "/", with: "-")
        do {
            let place: String
            if let shell {
                var to = URL(fileURLWithPath: shell.folder).appendingPathComponent(name), n = 2
                while FileManager.default.fileExists(atPath: to.path) { to = URL(fileURLWithPath: shell.folder).appendingPathComponent("\(n)-\(name)"); n += 1 }
                try data.write(to: to, options: .withoutOverwriting)
                place = to.lastPathComponent
            } else {
                guard let link else { throw SSHProblem.closed }
                place = try await upload(data, name: name, to: await remoteFolder(), over: link)
            }
            all.say("Added \((place as NSString).lastPathComponent).")
        } catch { all.say("\(name) wasn't added. \(machine.map { Self.why(error, $0) } ?? error.localizedDescription)") }
    }

    func upload(_ data: Data, name: String, to folder: String, over link: SSHLink) async throws -> String {
        guard let input = Remote.input(folder, name, then: data) else { throw SSHProblem.failed(1, "Its name can't be used there.") }
        sending = 0
        defer { sending = nil }
        let place = try await link.run(Remote.upload, input: input, progress: { [weak self] now in Task { @MainActor in if self?.sending != nil { self?.sending = now } } })
        return String(decoding: place, as: UTF8.self)
    }

    /// Where the shell there is. tmux knows; without it, it's your home folder.
    func remoteFolder() async -> String {
        guard let link, all.prefs.survive, let data = try? await link.run(Remote.folder(of: session)) else { return "" }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    func files(in folder: String) async throws -> (folder: String, files: [Remote.File]) {
        guard let link, let input = Remote.input(folder) else { throw SSHProblem.closed }
        guard let found = Remote.files(try await link.run(Remote.list, input: input)) else { throw SSHProblem.failed(1, "That folder can't be read.") }
        return found
    }

    func fetch(_ path: String) async throws -> Data {
        guard let link, let input = Remote.input(path) else { throw SSHProblem.closed }
        return try await link.run(Remote.download, input: input)
    }

    func upload(_ data: Data, name: String, to folder: String) async throws {
        guard let link else { throw SSHProblem.closed }
        _ = try await upload(data, name: name, to: folder, over: link)
    }

    /// What was run there before, by its own shell.
    func remoteHistory() async -> [String] {
        guard let link, let data = try? await link.run(Remote.history) else { return [] }
        return CommandHistory(shell: String(decoding: data, as: UTF8.self)).lines.reversed()
    }

    /// Closed by you: what runs there stops too, or it would stay in tmux for ever.
    func end() {
        attempt += 1
        answer(nil)
        shell?.interrupt()
        guard let link else { return }
        let (survives, session) = (all.prefs.survive, session)
        (self.link, remote) = (nil, nil)
        Task {
            if survives { _ = try? await link.run(Remote.end(session)) }
            link.close()
        }
    }
}

extension TerminalTab: TerminalViewDelegate, UIGestureRecognizerDelegate {
    func send(source _: TerminalView, data: ArraySlice<UInt8>) { send(Array(data)) }

    func sizeChanged(source _: TerminalView, newCols: Int, newRows: Int) {
        guard newCols > 0, newRows > 0 else { return }
        // shortcut: the rows of older blocks move when lines wrap differently, so their outlines go. Upgrade if turning the phone gets common.
        if newCols != size.cols, !blocks.isEmpty { (blocks, chosen) = ([], nil) }
        size = TerminalDimensions(cols: newCols, rows: newRows)
        shell?.resize(columns: newCols, rows: newRows)
        remote?.resize(columns: newCols, rows: newRows)
        DispatchQueue.main.async { [weak self] in   // SwiftTerm is still busy with it now
            self?.shell?.redraw()
            self?.outline()
        }
    }

    func setTerminalTitle(source _: TerminalView, title _: String) {}   // the name you gave it stays
    func hostCurrentDirectoryUpdate(source _: TerminalView, directory _: String?) {}
    func scrolled(source _: TerminalView, position _: Double) {}
    func rangeChanged(source _: TerminalView, startY _: Int, endY _: Int) {}
    func clipboardCopy(source _: TerminalView, content: Data) { if let text = String(data: content, encoding: .utf8) { UIPasteboard.general.string = text } }
    func clipboardRead(source _: TerminalView) -> Data? { nil }   // a machine doesn't get to see what you copied
    func bell(source _: TerminalView) { if all.prefs.bell == "buzz" { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }

    func requestOpenLink(source _: TerminalView, request: TerminalLinkRequest) {
        guard let url = URL(string: request.link), ["http", "https", "mailto"].contains(url.scheme) else { return }
        all.link = url   // asks first: what it says and where it goes can differ
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        onLink = console.linkRequest(at: touch.location(in: console)) != nil
        return true
    }

    /// The tap that shows the keyboard does only that. SwiftTerm's own comes a moment later and would open its Paste menu at the cursor. A program that wants the mouse still gets it.
    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let other = other as? UITapGestureRecognizer, other.view === console, other.numberOfTapsRequired == 1 else { return false }
        return !Self.keyboard && !onLink && console.terminalInputStateSnapshot()?.mouseMode.sendButtonPress() != true
    }
}
