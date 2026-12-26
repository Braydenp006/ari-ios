import AriKit
import AriSSH
import SwiftUI
import UniformTypeIdentifiers

/// Your machines, from the left like the chats.
struct MachineList: View {
    @ObservedObject var all: Terminals
    let open: (TerminalSheet) -> Void
    let close: () -> Void
    @State private var words = ""
    @State private var held: UUID?
    @State private var leaving: Machine?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Machines").font(.system(.title2, design: .serif).weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                Button { open(.key) } label: { Image(systemName: "key") }.accessibilityLabel("This phone's key")
                Button { open(.machine(Machine(), new: true)) } label: { Image(systemName: "plus") }.accessibilityLabel("Add a machine")
            }
            .buttonStyle(.ledger(slim: true))
            .padding(14)
            if all.machines.count > 5 { SearchLine(prompt: "Search", text: $words).padding(.horizontal, 14).padding(.bottom, 8) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    row("This phone", "Its own shell", live: true, image: "iphone") { if let tab = all.tabs.first(where: { !$0.isRemote }) { all.now = tab.id } else { all.open(nil) }; close() }
                    ForEach(all.machines.grouped(words), id: \.folder) { folder, machines in
                        if !folder.isEmpty { Text(folder).font(.footnote.weight(.semibold)).foregroundStyle(Color.dim).padding(.horizontal, 14).padding(.top, 14) }
                        ForEach(machines) { machine in
                            row(machine.name, machine.address, live: all.tabs.contains { $0.machine?.id == machine.id && $0.state == .live }, image: "server.rack") { all.go(to: machine); close() }
                                .simultaneousGesture(LongPressGesture().onEnded { _ in held = machine.id })
                                .accessibilityAction(named: "More") { held = machine.id }
                                .popover(isPresented: Binding(get: { held == machine.id }, set: { if !$0 { held = nil } }), arrowEdge: .top) { PopList(items: options(machine)) { held = nil } }
                        }
                    }
                    if all.machines.isEmpty { Text("Add a machine to open it over SSH. This phone's key is under the key button.").font(.callout).foregroundStyle(Color.dim).padding(14) }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background { Color.side.ignoresSafeArea() }
        .overlay {
            if let machine = leaving {
                Asking(title: "Remove \(machine.name)?", words: "Only from this list. Nothing changes on the machine.") {
                    Button("Cancel") { leaving = nil }.buttonStyle(.ledger(wide: true))
                    Button("Remove") { all.machines.removeAll { $0.id == machine.id }; leaving = nil }.buttonStyle(.ledger(.danger, wide: true))
                }
            }
        }
    }

    private func options(_ machine: Machine) -> [PopItem] {
        [
            PopItem(name: "New tab", image: "plus") { all.open(machine); close() },
            PopItem(name: "Edit", image: "pencil") { open(.machine(machine, new: false)) },
            PopItem(name: "Copy the address", image: "doc.on.doc") { UIPasteboard.general.string = machine.address },
            PopItem(name: "Remove", image: "trash", danger: true) { leaving = machine },
        ]
    }

    private func row(_ name: String, _ under: String, live: Bool, image: String, _ act: @escaping () -> Void) -> some View {
        Button { if held == nil { act() } } label: {   // after holding it, lifting the finger isn't a tap
            HStack(spacing: 12) {
                Image(systemName: image).foregroundStyle(Color.dim).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).lineLimit(1)
                    Text(verbatim: under).font(.footnote).foregroundStyle(Color.dim).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if live { Circle().fill(Color.gold).frame(width: 7, height: 7).accessibilityLabel("Connected") }
            }
            .padding(.horizontal, 14).padding(.vertical, 9).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SearchLine: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(prompt, text: $text)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .padding(.horizontal, 12).frame(height: 40)
            .background(Color.well, in: RoundedRectangle.control)
            .overlay { RoundedRectangle.control.strokeBorder(Color.line) }
    }
}

private struct Line: View {
    let name: String
    @Binding var text: String
    var hint = ""
    var kind = UIKeyboardType.asciiCapable

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.footnote).foregroundStyle(Color.dim)
            TextField(hint, text: $text)
                .keyboardType(kind).autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(.horizontal, 12).frame(height: 44)
                .background(Color.well, in: RoundedRectangle.control)
                .overlay { RoundedRectangle.control.strokeBorder(Color.line) }
                .accessibilityLabel(name)
        }
    }
}

struct MachineEditor: View {
    @ObservedObject var all: Terminals
    @State var machine: Machine
    let new: Bool
    @State private var port = ""
    @Environment(\.dismiss) private var dismiss

    private var ready: Machine {
        var it = machine
        for part in [\Machine.name, \.user, \.host, \.folder] { it[keyPath: part] = it[keyPath: part].trimmingCharacters(in: .whitespaces) }
        if let whole = Machine(address: it.host) { (it.user, it.host, it.port) = (whole.user, whole.host, whole.port) } else { it.port = port.isEmpty ? 22 : Int(port) ?? 0 }   // a whole address in one line is fine too
        if it.name.isEmpty { it.name = it.host }
        return it
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: new ? "New machine" : machine.name) { Button("Cancel") { dismiss() } } right: {
                Button("Save") {
                    let it = ready
                    if let at = all.machines.firstIndex(where: { $0.id == it.id }) { all.machines[at] = it } else { all.machines.append(it) }
                    dismiss()
                }
                .disabled(!ready.works)
            }
            ScrollView {
                VStack(spacing: 14) {
                    Line(name: "Address", text: $machine.host, hint: "192.168.2.10, or user@host")
                    Line(name: "User", text: $machine.user)
                    Line(name: "Port", text: $port, hint: "22", kind: .numberPad)
                    Line(name: "Name", text: $machine.name, hint: "What you call it", kind: .default)
                    Line(name: "Folder", text: $machine.folder, hint: "Such as Home (optional)", kind: .default)
                    Text("The phone signs in with its own key. Without that key on the machine it asks for the password, and doesn't keep it.").font(.footnote).foregroundStyle(Color.dim).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
        }
        .onAppear { if machine.port != 22 { port = String(machine.port) } }
    }
}

/// The line to put on a machine, so it knows this phone.
struct PhoneKeyView: View {
    @State private var line = PhoneKey.line
    @State private var problem = ""
    @State private var again = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "This phone's key") { EmptyView() } right: { Button("Done") { dismiss() } }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let line {
                        Text("Add this line to ~/.ssh/authorized_keys on each machine. It isn't secret. The secret half is in the iPhone's security chip, can't be copied out, and only signs after Face ID.").foregroundStyle(Color.dim)
                        Text(verbatim: line).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.well, in: RoundedRectangle.control)
                        Button("Copy the line") { UIPasteboard.general.string = line }.buttonStyle(.ledger(.main, wide: true))
                        Button("Copy as a command") { UIPasteboard.general.string = "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo '\(line)' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys" }.buttonStyle(.ledger(wide: true))
                        Text("The command does it all: paste it in a tab where you signed in with the password.").font(.footnote).foregroundStyle(Color.dim)
                        Button(again ? "Yes, make a new one" : "Make a new key") { if again { make() } else { again = true } }.buttonStyle(.ledger(.danger, wide: true)).padding(.top, 20)
                        Text("Only needed after you add a new face to this phone: that ends the old key. Every machine needs the new line then.").font(.footnote).foregroundStyle(Color.dim)
                    } else {
                        Text("With a key you sign in to your machines with Face ID, without passwords. It's made in the iPhone's security chip and never leaves it.").foregroundStyle(Color.dim)
                        Button("Make a key") { make() }.buttonStyle(.ledger(.main, wide: true))
                    }
                    if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(Color.warning) }
                }
                .padding()
            }
        }
    }

    private func make() {
        do { try PhoneKey.make(); (line, again, problem) = (PhoneKey.line, false, "") } catch { problem = "The phone didn't make a key. Is Face ID set up?" }
    }
}

/// What you ran before. On a machine it's what its own shell remembers.
struct PastCommandsView: View {
    @ObservedObject var all: Terminals
    let tab: TerminalTab
    @State private var words = ""
    @State private var there: [String]?
    @Environment(\.dismiss) private var dismiss

    private var found: [String] { tab.isRemote ? CommandHistory((there ?? []).reversed(), most: 50000).search(words) : all.history.search(words) }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "History") { EmptyView() } right: { Button("Done") { dismiss() } }
            SearchLine(prompt: "Search", text: $words).padding(.horizontal).padding(.bottom, 8)
            List(found.prefix(500), id: \.self) { line in
                Button { tab.put(line); dismiss() } label: { Text(verbatim: line).font(.system(.callout, design: .monospaced)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if !tab.isRemote { Button("Forget", role: .destructive) { all.forget(line) } }
                        Button("Save") { all.saved.append(SavedCommand(name: "", command: line)); all.say("It's under Saved commands.") }.tint(.goldEdge)
                    }
                    .listRowBackground(Color.ground).listRowSeparatorTint(.line)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .overlay { if found.isEmpty { Text(tab.isRemote && there == nil ? "Asking \(tab.name)" : "Nothing here").foregroundStyle(Color.dim) } }
        }
        .task { if tab.isRemote { there = await tab.remoteHistory() } }
    }
}

struct SavedCommandsView: View {
    @ObservedObject var all: Terminals
    let choose: (SavedCommand) -> Void
    @State private var words = ""
    @State private var editing: SavedCommand?
    @Environment(\.dismiss) private var dismiss

    private var found: [SavedCommand] {
        let words = words.lowercased().split(separator: " ")
        return all.saved.filter { one in let text = (one.name + " " + one.command).lowercased(); return words.allSatisfy { text.contains($0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let one = editing { editor(one) } else {
                TopBar(title: "Saved commands") { Button { editing = SavedCommand() } label: { Image(systemName: "plus") }.accessibilityLabel("New") } right: { Button("Done") { dismiss() } }
                if all.saved.count > 5 { SearchLine(prompt: "Search", text: $words).padding(.horizontal).padding(.bottom, 8) }
                List {
                    ForEach(found) { one in
                        Button { dismiss(); choose(one) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                if !one.name.isEmpty { Text(one.name) }
                                Text(verbatim: one.command).font(.system(.footnote, design: .monospaced)).foregroundStyle(one.name.isEmpty ? Color.ink : .dim).lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("Delete", role: .destructive) { all.saved.removeAll { $0.id == one.id } }
                            Button("Edit") { editing = one }.tint(.goldEdge)
                        }
                        .listRowBackground(Color.ground).listRowSeparatorTint(.line)
                    }
                    .onMove { if words.isEmpty { all.saved.move(fromOffsets: $0, toOffset: $1) } }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .overlay { if all.saved.isEmpty { Text("Keep commands you use often. A word like {name} is a blank you fill in each time.").multilineTextAlignment(.center).foregroundStyle(Color.dim).padding(30) } }
            }
        }
    }

    private func editor(_ one: SavedCommand) -> some View {
        let now = Binding(get: { editing ?? one }, set: { editing = $0 })
        return VStack(spacing: 0) {
            TopBar(title: "Saved command") { Button("Cancel") { editing = nil } } right: {
                Button("Save") {
                    if let at = all.saved.firstIndex(where: { $0.id == one.id }) { all.saved[at] = now.wrappedValue } else { all.saved.insert(now.wrappedValue, at: 0) }
                    editing = nil
                }
                .disabled(now.wrappedValue.command.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            VStack(alignment: .leading, spacing: 14) {
                Line(name: "Command", text: now.command, hint: "ssh {who}@{where}")
                Line(name: "Name (optional)", text: now.name, kind: .default)
                if !now.wrappedValue.blanks.isEmpty { Text("Asks for: \(now.wrappedValue.blanks.joined(separator: ", "))").font(.footnote).foregroundStyle(Color.dim) }
            }
            .padding()
            Spacer()
        }
    }
}

struct FillBlanks: View {
    let command: SavedCommand
    let put: (String) -> Void
    @State private var words: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: command.name.isEmpty ? "Fill in" : command.name) { Button("Cancel") { dismiss() } } right: { Button("Use") { dismiss(); put(command.filled(words)) } }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(command.blanks, id: \.self) { name in Line(name: name, text: Binding(get: { words[name] ?? "" }, set: { words[name] = $0 })) }
                    Text(verbatim: command.filled(words)).font(.system(.callout, design: .monospaced)).foregroundStyle(Color.dim)
                    Text("It goes on the line. You press Return yourself.").font(.footnote).foregroundStyle(Color.dim)
                }
                .padding()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A machine's files. Tap one to keep it or send it on.
struct RemoteFilesView: View {
    let tab: TerminalTab
    @State private var folder = ""
    @State private var files: [Remote.File]?
    @State private var problem = ""
    @State private var fetching: String?
    @State private var picking = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: (folder as NSString).lastPathComponent) {
                Button { go((folder as NSString).deletingLastPathComponent) } label: { Image(systemName: "arrow.up") }.disabled(folder.isEmpty || folder == "/").accessibilityLabel("Up")
            } right: {
                HStack(spacing: 8) {
                    Button { picking = true } label: { Image(systemName: "square.and.arrow.up") }.disabled(files == nil).accessibilityLabel("Upload here")
                    Button("Done") { dismiss() }
                }
            }
            Text(verbatim: folder).font(.system(.footnote, design: .monospaced)).foregroundStyle(Color.dim).lineLimit(1).truncationMode(.head).padding(.bottom, 6)
            if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(Color.warning).padding(.horizontal) }
            List(files ?? []) { file in
                Button { file.folder ? go(path(file)) : fetch(file) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: file.folder ? "folder.fill" : "doc").foregroundStyle(file.folder ? Color.gold : .dim).frame(width: 24)
                        Text(verbatim: file.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        if fetching == file.name { ProgressView().tint(.gold) } else if !file.folder { Text(Int64(file.size), format: .byteCount(style: .file)).font(.footnote).foregroundStyle(Color.dim) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(fetching != nil)
                .swipeActions { Button("Path") { tab.put(TerminalText.quoted(path(file))); dismiss() }.tint(.goldEdge) }
                .listRowBackground(Color.ground).listRowSeparatorTint(.line)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .overlay { if files == nil, problem.isEmpty { ProgressView().tint(.gold) } else if files?.isEmpty == true { Text("Empty").foregroundStyle(Color.dim) } }
        }
        .task { go(await tab.remoteFolder()) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { got in
            guard case .success(let file) = got else { return }
            Task {
                let open = file.startAccessingSecurityScopedResource()
                defer { if open { file.stopAccessingSecurityScopedResource() } }
                do { try await tab.upload(try Data(contentsOf: file), name: file.lastPathComponent, to: folder); go(folder) } catch { problem = why(error) }
            }
        }
    }

    private func path(_ file: Remote.File) -> String { folder == "/" ? "/" + file.name : folder + "/" + file.name }
    private func why(_ error: Error) -> String { tab.machine.map { TerminalTab.why(error, $0) } ?? error.localizedDescription }

    private func go(_ place: String) {
        problem = ""
        Task { do { let found = try await tab.files(in: place); (folder, files) = (found.folder, found.files) } catch { problem = why(error); if files == nil { files = [] } } }
    }

    private func fetch(_ file: Remote.File) {
        (fetching, problem) = (file.name, "")
        Task {
            defer { fetching = nil }
            do {
                let data = try await tab.fetch(path(file)), place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                let to = place.appendingPathComponent((file.name as NSString).lastPathComponent)
                try data.write(to: to)
                Saver.offer(to)
            } catch { problem = why(error) }
        }
    }
}
