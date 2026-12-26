import AriKit
import SwiftUI

/// The terminal's tabs, machines and saved commands. It stays when you leave the screen, so what runs goes on.
@MainActor
final class Terminals: ObservableObject {
    static let shared = Terminals()

    struct Paste { let tab: TerminalTab, text: String, lines: [String] }
    /// What Ari said, and maybe a command.
    struct Answer: Identifiable { let id = UUID(); var say: String, command: ProposedCommand? }

    @Published private(set) var tabs: [TerminalTab] = []
    @Published var now: UUID? { didSet { remember(); current?.wake() } }
    @Published private(set) var prefs = TerminalPrefs(UserDefaults.standard.data(forKey: "terminal.prefs") ?? Data())
    @Published var machines: [Machine] = Terminals.load("machines") ?? [] { didSet { Self.save(machines, "machines") } }
    @Published var saved: [SavedCommand] = Terminals.load("commands") ?? [] { didSet { Self.save(saved, "commands") } }
    var known: KnownMachines = Terminals.load("known") ?? KnownMachines() { didSet { Self.save(known, "known") } }
    @Published private(set) var history: CommandHistory
    @Published var answer: Answer?
    @Published var pasting: Paste?
    @Published var link: URL?
    @Published private(set) var said: String?
    private var talking: Task<Void, Never>?
    private var started = false

    private static let folder = URL.applicationSupportDirectory.appending(path: "terminal")
    private static let past = folder.appending(path: "history")
    private struct Kept: Codable { let id: UUID, name: String, machine: UUID?, folder: String? }

    private init() {
        history = CommandHistory(text: (try? String(contentsOf: Self.past, encoding: .utf8)) ?? "")
        history.most = prefs.history
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { PhoneKey.lock(); self?.remember() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tabs.forEach { $0.check() } }
        }
    }

    /// The tabs from last time. Not in init: making a screen can draw the page again, which asks for `shared` while it isn't there yet, and that ends the app.
    func start() {
        guard !started else { return }
        started = true
        var tabs: [TerminalTab] = []
        if prefs.reopen, let kept: [Kept] = Self.load("tabs") {
            for one in kept {
                let machine = machines.first { $0.id == one.machine }
                if one.machine != nil, machine == nil { continue }   // it's gone from the list
                tabs.append(TerminalTab(id: one.id, name: one.name, machine: machine, folder: one.folder, in: self))
            }
        }
        if tabs.isEmpty { tabs = [TerminalTab(name: "Phone", machine: nil, in: self)] }
        self.tabs = tabs
        now = UserDefaults.standard.string(forKey: "terminal.now").flatMap(UUID.init).flatMap { id in tabs.contains { $0.id == id } ? id : nil } ?? tabs[0].id   // this wakes it
    }

    var current: TerminalTab? { tabs.first { $0.id == now } }

    /// From Settings on the server. What was there last counts until it answers.
    func refresh() async {
        guard let home = Ari.shared.home, let (data, answer) = try? await URLSession.shared.data(for: home.terminalPrefs), (answer as? HTTPURLResponse)?.statusCode == 200 else { return }
        let new = TerminalPrefs(data)
        guard new != prefs else { return }
        prefs = new
        UserDefaults.standard.set(data, forKey: "terminal.prefs")
        history.most = new.history
        if new.face != "once" { PhoneKey.lock() }
        tabs.forEach { $0.dress() }
    }

    // --- Tabs ---------------------------------------------------------------------------------------------------------

    func open(_ machine: Machine?) {
        let same = tabs.filter { $0.machine?.id == machine?.id }.count, name = machine?.name ?? "Phone"
        let tab = TerminalTab(name: same == 0 ? name : "\(name) \(same + 1)", machine: machine, folder: machine == nil ? current?.folder : nil, in: self)
        tabs.append(tab)
        now = tab.id
    }

    /// The tab that's open there already, or a new one.
    func go(to machine: Machine) { if let tab = tabs.first(where: { $0.machine?.id == machine.id }) { now = tab.id } else { open(machine) } }

    /// From typing ssh. It isn't saved until you do that yourself.
    func open(address: String) -> Bool {
        guard let new = Machine(address: address) else { return false }
        open(machines.first { $0.address == new.address } ?? new)
        return true
    }

    func close(_ tab: TerminalTab) {
        tab.end()
        guard let at = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: at)
        if tabs.isEmpty { tabs = [TerminalTab(name: "Phone", machine: nil, in: self)] }
        if now == tab.id { now = tabs[min(at, tabs.count - 1)].id } else { remember() }
    }

    func rename(_ tab: TerminalTab, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        tab.name = String(name.prefix(40))
        remember()
        objectWillChange.send()
    }

    private func remember() {
        guard started else { return }   // or the tabs from last time would be forgotten
        // A machine that isn't in the list can't come back, so its tab isn't kept
        Self.save(tabs.filter { tab in tab.machine.map { m in machines.contains { $0.id == m.id } } ?? true }.map { Kept(id: $0.id, name: $0.name, machine: $0.machine?.id, folder: $0.folder) }, "tabs")
        UserDefaults.standard.set(now?.uuidString, forKey: "terminal.now")
    }

    func used(_ machine: Machine) { if let at = machines.firstIndex(where: { $0.id == machine.id }) { machines[at].used = Date() } }

    /// Something ran on the phone: every phone tab knows it from now on.
    func ran(_ tab: TerminalTab) {
        guard let new = tab.shell?.history else { return }
        history = new
        history.most = prefs.history
        tellHistory(except: tab)
    }

    func forget(_ line: String) {
        history.remove(line)
        tellHistory(except: nil)
    }

    private func tellHistory(except: TerminalTab?) {
        for tab in tabs where tab !== except { tab.shell?.history = history }
        let text = history.text
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: Self.past, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    // --- Ari ----------------------------------------------------------------------------------------------------------

    /// `shown` is what you chose: a block, what you selected, or the last lines when that's turned on for this tab. Nothing else goes along.
    func ask(_ words: String, shown: String?, in tab: TerminalTab) async -> Bool {
        guard let home = Ari.shared.home else { return false }
        let shown = shown ?? (tab.shares || prefs.sees == "last" ? tab.console.last(100) : "")
        let request = home.askTerminal(words, shown: TerminalText.tail(shown), on: tab.machine?.name ?? "phone", system: tab.isRemote ? "" : "The Ari app's own shell on an iPhone: ls, grep, sed, awk, tar, python3 and pip, no sudo and no packages")
        guard let got: TerminalAnswer = await Ari.shared.fetch(request) else {
            say(Ari.shared.offline ?? "Ari didn't answer. Try again.")
            return false
        }
        answer = Answer(say: got.say, command: got.command)
        return true
    }

    /// From a chat, or a notification. It gets a card, on the tab it's meant for.
    func propose(_ command: ProposedCommand) {
        start()
        let on = command.on.lowercased()
        if ["phone", "iphone", "this phone"].contains(on) {
            if let tab = tabs.first(where: { !$0.isRemote }) { now = tab.id } else { open(nil) }
        } else if let machine = machines.first(where: { $0.name.lowercased() == on || $0.host.lowercased() == on }) { go(to: machine) }
        answer = Answer(say: "", command: command)
    }

    func say(_ text: String) {
        said = text
        talking?.cancel()
        talking = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { said = nil }
        }
    }

    private static func load<T: Decodable>(_ name: String) -> T? { UserDefaults.standard.data(forKey: "terminal." + name).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private static func save<T: Encodable>(_ what: T, _ name: String) { if let data = try? JSONEncoder().encode(what) { UserDefaults.standard.set(data, forKey: "terminal." + name) } }
}
