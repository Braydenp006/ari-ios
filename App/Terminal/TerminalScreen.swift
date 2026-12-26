import AriKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What slides up over the terminal.
enum TerminalSheet: Identifiable {
    case saved, history, key, files, machine(Machine, new: Bool), fill(SavedCommand)

    var id: String {
        switch self {
        case .saved: "saved"
        case .history: "history"
        case .key: "key"
        case .files: "files"
        case .machine(let machine, _): machine.id.uuidString
        case .fill(let command): command.id.uuidString
        }
    }
}

/// The terminal: tabs, the screen, and the keys the iPhone's keyboard doesn't have.
struct TerminalScreen: View {
    let attach: (Data, String) async -> Void   // a picture and words, into the message box of the chats
    @ObservedObject private var all = Terminals.shared
    @State private var sheet: TerminalSheet?
    @State private var list = false        // the machines, from the left
    @State private var asking = false      // the row where you ask Ari
    @State private var shown: String?      // what goes along with it
    @State private var marking: Marking?
    @State private var picking = false
    @State private var photos = false
    @State private var picked: [PhotosPickerItem] = []
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            SectionBar(title: "Terminal", solid: true) {
                HStack(spacing: 8) {
                    Button { withAnimation(slide) { list = true } } label: { Image(systemName: "server.rack") }.accessibilityLabel("Your machines")
                    PopMenu(items: adding, edge: .top) { Image(systemName: "plus") }.accessibilityLabel("Add a file")
                    Button { circle() } label: { Image(systemName: "pencil.tip.crop.circle") }.accessibilityLabel("Circle something for Ari")
                }
            }
            TabStrip(all: all) { withAnimation(slide) { list = true } }
            if let tab = all.current {
                TabBody(tab: tab, all: all, open: { sheet = $0 }, ask: { ask(about: $0) }).id(tab.id)
                    .overlay {
                        if let marking {
                            MarkView(marking: marking) { picture in
                                self.marking = nil
                                Task {
                                    Ari.shared.page = nil
                                    await attach(picture, marking.about)
                                }
                            } close: { self.marking = nil }.id(marking.id)
                        }
                    }
                if asking { askRow(tab) } else { KeyRow(tab: tab, all: all) { sheet = $0 } }
            }
        }
        .background(Color.ground)
        .overlay { drawer }
        .overlay { questions }
        .overlay(alignment: .top) {
            if let said = all.said { Text(said).font(.footnote).padding(10).card().frame(maxWidth: 360).padding(.top, 84).padding(.horizontal).transition(.opacity).accessibilityAddTraits(.updatesFrequently) }
        }
        .animation(.easeOut(duration: 0.2), value: all.said)
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .saved: SavedCommandsView(all: all) { command in choose(command) }
                case .history: if let tab = all.current { PastCommandsView(all: all, tab: tab) }
                case .key: PhoneKeyView()
                case .files: if let tab = all.current { RemoteFilesView(tab: tab) }
                case .machine(let machine, let new): MachineEditor(all: all, machine: machine, new: new)
                case .fill(let command): FillBlanks(command: command) { all.current?.put($0) }
                }
            }
            .presentationBackground(Color.ground)
            .presentationDragIndicator(.visible)
            .sizedText()
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { got in
            guard let tab = all.current, case .success(let files) = got else { return }
            Task { for file in files { await add(file, to: tab) } }
        }
        .photosPicker(isPresented: $photos, selection: $picked, maxSelectionCount: 20)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty, let tab = all.current else { return }
            picked = []
            Task {
                for item in items {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { all.say("A photo couldn't be read."); continue }
                    let type = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    await tab.add(data, name: "Photo \(Date().formatted(.iso8601.year().month().day())) \(UUID().uuidString.prefix(4)).\(type)")
                }
            }
        }
        .task { await all.refresh() }
        .onAppear {
            all.start()
            all.current?.wake()
            awake(true)
            Task {
                try? await Task.sleep(for: .milliseconds(400))   // the page slides in first
                if let tab = all.current, tab.state == .live, sheet == nil, !asking { tab.focus() }
            }
        }
        .onDisappear { awake(false) }
        .onChange(of: all.current?.id) { awake(true) }
    }

    private var slide: Animation { still ? .easeInOut(duration: 0.15) : .ari }

    /// The screen stays on while a machine is connected.
    private func awake(_ here: Bool) { UIApplication.shared.isIdleTimerDisabled = here && all.prefs.awake && all.current?.isRemote == true }

    private var adding: [PopItem] {
        var some = [PopItem(name: "Photos", image: "photo") { photos = true }, PopItem(name: "Files", image: "folder") { picking = true }]
        if all.current?.isRemote == true { some.append(PopItem(name: "Files on this machine", image: "externaldrive", enabled: all.current?.state == .live) { sheet = .files }) }
        return some
    }

    private func add(_ file: URL, to tab: TerminalTab) async {
        let open = file.startAccessingSecurityScopedResource()
        defer { if open { file.stopAccessingSecurityScopedResource() } }
        let data = await Task.detached { try? Data(contentsOf: file, options: .mappedIfSafe) }.value
        if let data { await tab.add(data, name: file.lastPathComponent) } else { all.say("\(file.lastPathComponent) couldn't be read. A folder has to be zipped first.") }
    }

    private func circle() {
        guard let console = all.current?.console, let box = console.superview else { return }
        _ = console.resignFirstResponder()
        let picture = UIGraphicsImageRenderer(bounds: box.bounds).image { _ in box.drawHierarchy(in: box.bounds, afterScreenUpdates: true) }
        marking = Marking(picture: picture, about: "The terminal, \(all.current?.machine.map { "on \($0.name)" } ?? "on my phone"): ")
    }

    private func choose(_ command: SavedCommand) {
        guard !command.blanks.isEmpty else { all.current?.put(command.command); return }
        Task { try? await Task.sleep(for: .milliseconds(400)); sheet = .fill(command) }   // the list goes first
    }

    // --- Asking Ari ---------------------------------------------------------------------------------------------------

    private func ask(about text: String?) {
        shown = text ?? all.current?.console.getSelection()
        withAnimation(slide) { asking = true }
    }

    private func askRow(_ tab: TerminalTab) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(shown.map { "Ari sees \($0.split(separator: "\n", omittingEmptySubsequences: false).count) lines you chose" } ?? (tab.shares || all.prefs.sees == "last" ? "Ari sees the last 100 lines" : "Ari sees only what you type here"))
                    .font(.footnote).foregroundStyle(Color.dim).frame(maxWidth: .infinity, alignment: .leading)
                Button { withAnimation(slide) { asking = false }; shown = nil } label: { Image(systemName: "xmark") }.buttonStyle(.ledger(slim: true)).accessibilityLabel("Close")
            }
            .padding(.horizontal).padding(.top, 10)
            TypeBar(prompt: shown == nil ? "What do you want to do?" : "What do you want to know?") { words in
                guard await all.ask(words, shown: shown, in: tab) else { return false }
                withAnimation(slide) { asking = false }
                shown = nil
                return true
            }
        }
        .background { Color.side.ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }

    // --- Over it ------------------------------------------------------------------------------------------------------

    @ViewBuilder private var drawer: some View {
        ZStack(alignment: .leading) {
            if list {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { withAnimation(slide) { list = false } }.transition(.opacity).accessibilityLabel("Close the list").accessibilityAddTraits(.isButton)
                MachineList(all: all, open: { sheet = $0 }) { withAnimation(slide) { list = false } }
                    .frame(width: 310)
                    .transition(still ? .opacity : .move(edge: .leading))
                    .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.width < -50 { withAnimation(slide) { list = false } } })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {   // pulling it out from the edge
            if !list { Color.clear.frame(width: 14).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 12).onEnded { if $0.translation.width > 40 { withAnimation(slide) { list = true } } }).accessibilityHidden(true) }
        }
    }

    @ViewBuilder private var questions: some View {
        if let paste = all.pasting {
            Asking(title: "Paste \(paste.lines.count) lines?", words: paste.lines.prefix(30).joined(separator: "\n") + (paste.lines.count > 30 ? "\n…" : "")) {
                Button("Cancel") { all.pasting = nil }.buttonStyle(.ledger(wide: true))
                Button("Paste") { all.pasting = nil; paste.tab.pasteNow(paste.text) }.buttonStyle(.ledger(.main, wide: true))
            }
        } else if let link = all.link {
            Asking(title: "Open this link?", words: link.absoluteString) {
                Button("Cancel") { all.link = nil }.buttonStyle(.ledger(wide: true))
                Button("Open") { all.link = nil; UIApplication.shared.open(link) }.buttonStyle(.ledger(.main, wide: true))
            }
        }
    }
}

/// Names with a thin gold line under the one you're in.
private struct TabStrip: View {
    @ObservedObject var all: Terminals
    let machines: () -> Void
    @State private var held: UUID?
    @State private var naming: TerminalTab?
    @State private var name = ""

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) { ForEach(all.tabs) { tab in one(tab).id(tab.id) } }.padding(.horizontal, 14)
                }
                .onChange(of: all.now) { _, now in withAnimation(.ari) { scroll.scrollTo(now) } }
            }
            PopMenu(items: places, edge: .top) {
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(width: 44, height: 26).contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain).foregroundStyle(Color.dim).accessibilityLabel("New tab")
        }
        .frame(height: 26)
        .background(Color.ground)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
        .popover(item: $naming, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { tab in
            HStack(spacing: 8) {
                TextField("Name", text: $name).padding(.horizontal, 10).frame(width: 170, height: 40).background(Color.well, in: RoundedRectangle.control).submitLabel(.done).onSubmit { all.rename(tab, name); naming = nil }
                Button("Save") { all.rename(tab, name); naming = nil }.buttonStyle(.ledger(.main, slim: true))
            }
            .padding(12).presentationCompactAdaptation(.popover).presentationBackground(Color.side).preferredColorScheme(.dark)
        }
    }

    /// Where a new tab can be: here, or on one of the machines you used last.
    private var places: [PopItem] {
        var some = [PopItem(name: "This phone", image: "iphone") { all.open(nil) }]
        let last = all.machines.sorted { a, b in (a.used ?? .distantPast) > (b.used ?? .distantPast) }
        for machine in last.prefix(5) { some.append(PopItem(name: machine.name, image: "server.rack") { all.open(machine) }) }
        some.append(PopItem(name: "All your machines", image: "list.bullet", act: machines))
        return some
    }

    private func one(_ tab: TerminalTab) -> some View {
        let on = tab.id == all.now
        return Text(tab.name)
            .font(.system(size: 13, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Color.ink : .dim)
            .lineLimit(1)
            .frame(height: 26)
            .overlay(alignment: .bottom) { if on { Capsule().fill(Color.gold).frame(width: 18, height: 2) } }
            .contentShape(Rectangle().inset(by: -8))
            .onTapGesture { all.now = tab.id }
            .onLongPressGesture { held = tab.id }
            .popover(isPresented: Binding(get: { held == tab.id }, set: { if !$0 { held = nil } }), arrowEdge: .top) {
                PopList(items: [
                    PopItem(name: "Rename", image: "pencil") { name = tab.name; naming = tab },
                    PopItem(name: "Ari may read this tab", image: "eye", on: tab.shares) { tab.shares.toggle() },
                    PopItem(name: "Close", image: "xmark", danger: true) { all.close(tab) },
                ]) { held = nil }
            }
            .accessibilityElement()
            .accessibilityLabel(tab.name)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: "Close") { all.close(tab) }
            .accessibilityAction(named: "More") { held = tab.id }
    }
}

/// The screen of one tab, and what's asked about it.
private struct TabBody: View {
    @ObservedObject var tab: TerminalTab
    @ObservedObject var all: Terminals
    let open: (TerminalSheet) -> Void
    let ask: (String?) -> Void
    @State private var password = ""
    @FocusState private var typing: Bool

    var body: some View {
        ConsoleView(console: tab.console)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                Button { ask(nil) } label: { Label("Ask", systemImage: "sparkle") }.buttonStyle(.ledger(slim: true)).padding(8).opacity(0.92).accessibilityLabel("Ask Ari")
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if let part = tab.sending { ProgressView(value: part) { Text("Uploading").font(.footnote) }.tint(.gold).card() }
                    if tab.busy { Button("Stop") { tab.interrupt() }.buttonStyle(.ledger(.danger, slim: true)).frame(maxWidth: .infinity, alignment: .trailing) }
                    if let block = tab.chosen { actions(block) }
                    if let answer = all.answer { card(answer) }
                }
                .padding(8)
            }
            .overlay { if tab.state != .live { middle } }
            .animation(.easeOut(duration: 0.18), value: tab.chosen)
            .animation(.easeOut(duration: 0.18), value: all.answer?.id)
            .onChange(of: tab.asked) { open(.history) }
    }

    private func actions(_ block: Block) -> some View {
        HStack(spacing: 6) {
            Button("Copy") { UIPasteboard.general.string = tab.output(block); all.say("Copied."); tab.chosen = nil }.buttonStyle(.ledger(wide: true, slim: true))
            Button("Run again") { tab.chosen = nil; tab.run(block.command) }.buttonStyle(.ledger(wide: true, slim: true)).disabled(!tab.ready)
            Button("Ask Ari") { let text = "$ \(block.command)\n\(tab.output(block))"; tab.chosen = nil; ask(text) }.buttonStyle(.ledger(.main, wide: true, slim: true))
        }
        .card()
    }

    /// Nothing runs before you tap Run, and it shows exactly what that does.
    private func card(_ answer: Terminals.Answer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(answer.command == nil ? "Ari" : "Ari would run this \(tab.machine.map { "on \($0.name)" } ?? "on this phone")").font(.heading).frame(maxWidth: .infinity, alignment: .leading)
                Button { all.answer = nil } label: { Image(systemName: "xmark") }.buttonStyle(.ledger(slim: true)).accessibilityLabel("Close")
            }
            if !answer.say.isEmpty { ScrollView { Text(answer.say).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 200).fixedSize(horizontal: false, vertical: true) }
            if let command = answer.command {
                ScrollView {
                    Text(verbatim: command.command).font(.system(.callout, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 160).fixedSize(horizontal: false, vertical: true)
                .background(Color.well, in: RoundedRectangle.control)
                if !command.about.isEmpty { Text(command.about).font(.callout).foregroundStyle(Color.dim) }
                if let warning = command.warning { Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.warning) }
                if !fits(command) { Text("It's meant for \(command.on). Open that machine first.").font(.footnote).foregroundStyle(Color.warning) }
                HStack(spacing: 8) {
                    Button("Run") { all.answer = nil; tab.run(command.command); tab.focus() }.buttonStyle(.ledger(.main, wide: true)).disabled(!tab.ready || !fits(command))
                    Button("Edit") { all.answer = nil; tab.put(command.command) }.buttonStyle(.ledger(wide: true)).disabled(!tab.ready)
                    Button("No") { all.answer = nil }.buttonStyle(.ledger(wide: true))
                }
            }
        }
        .card()
    }

    /// It names another place than this tab.
    private func fits(_ command: ProposedCommand) -> Bool {
        let on = command.on.lowercased()
        if on.isEmpty { return true }
        guard let machine = tab.machine else { return ["phone", "iphone", "this phone"].contains(on) }
        return [machine.name, machine.host].contains { $0.lowercased() == on }
    }

    private var middle: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch tab.question {
            case .password(let again):
                Text(again ? "That wasn't it" : "Password for \(tab.machine?.user ?? "")").font(.heading)
                Text(again ? "Type the password again." : "\(tab.machine?.name ?? "It") doesn't know this phone's key yet. The password is only used now, and never kept or shown to Ari.").font(.callout).foregroundStyle(Color.dim)
                SecureField("Password", text: $password).focused($typing).submitLabel(.go).onSubmit(enter)
                    .padding(.horizontal, 12).frame(height: 44).background(Color.well, in: RoundedRectangle.control)
                HStack(spacing: 8) {
                    Button("Cancel") { password = ""; tab.answer(nil) }.buttonStyle(.ledger(wide: true))
                    Button("Connect", action: enter).buttonStyle(.ledger(.main, wide: true)).disabled(password.isEmpty)
                }
                .onAppear { typing = true }
            case .trust(let print, let changed):
                Text(changed ? "This isn't the machine it was" : "First time here").font(.heading).foregroundStyle(changed ? Color.warning : .ink)
                Text(changed ? "\(tab.machine?.name ?? "It") shows another key than before. That happens after it's installed again, but also when someone sits in between. Only go on if you know why." : "This is the key of \(tab.machine?.name ?? "this machine"). If you can, check that it's the same on the machine itself.").font(.callout).foregroundStyle(Color.dim)
                Text(verbatim: print).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Stop") { tab.answer(nil) }.buttonStyle(.ledger(changed ? .main : .plain, wide: true))
                    Button(changed ? "Trust it anyway" : "Trust it") { tab.answer("yes") }.buttonStyle(.ledger(changed ? .danger : .main, wide: true))
                }
            case nil:
                if case .lost(let why) = tab.state {
                    Text(tab.name).font(.heading)
                    Text(why).font(.callout).foregroundStyle(Color.dim)
                    HStack(spacing: 8) {
                        Button("This phone's key") { open(.key) }.buttonStyle(.ledger(wide: true))
                        Button("Connect") { if let machine = tab.machine { tab.again(machine) } }.buttonStyle(.ledger(.main, wide: true))
                    }
                } else {
                    HStack(spacing: 12) { ProgressView().tint(.gold); Text("Connecting to \(tab.name)").font(.callout) }
                }
            }
        }
        .card()
        .frame(maxWidth: 380)
        .padding(16)
    }

    private func enter() {
        guard !password.isEmpty else { return }
        tab.answer(password)
        password = ""
    }
}
