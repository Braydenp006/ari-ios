import AriKit
import SwiftUI
import VisionKit

/// Chats, with a thin bar on top for talking and approvals.
struct MainView: View {
    @StateObject private var chats: Chats
    @ObservedObject private var ari = Ari.shared
    @ObservedObject private var talk = Talk.shared
    @Environment(\.scenePhase) private var phase
    @State private var sheet: Sheet?
    @State private var marking: Marking?

    /// iOS shows one sheet at a time, so the most urgent one wins and the others wait their turn.
    private enum Sheet: Identifiable, Equatable {
        case talk
        case scan
        case draft(Draft)
        case page(Ari.Page)

        var id: String {
            switch self {
            case .talk: "talk"
            case .scan: "scan"
            case .draft(let draft): "draft \(draft.message)"
            case .page(let page): page.rawValue
            }
        }
    }

    /// A preview is drawn over the chats, not in a sheet, so the others make room for it and come back afterwards.
    private var wanted: Sheet? { ari.draft.map(Sheet.draft) ?? (ari.preview != nil ? nil : ari.page.map(Sheet.page) ?? (ari.scanning ? .scan : talk.showing ? .talk : nil)) }

    init(home: Home) { _chats = StateObject(wrappedValue: Chats(home: home)) }

    var body: some View {
        VStack(spacing: 0) {
            bar
            if let why = ari.offline, !chats.failed {
                Text(why).font(.footnote).foregroundStyle(Color.warning).frame(maxWidth: .infinity).padding(.horizontal).padding(.vertical, 6)
                    .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
            }
            ChatsView(chats: chats)
                .overlay {
                    if chats.failed {
                        VStack(spacing: 16) {
                            Text(ari.offline ?? CallProblem.unreachable.text).multilineTextAlignment(.center)
                            Button("Try again") { chats.retry() }.buttonStyle(.ledger(.main))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                    }
                }
        }
        .background(.black)
        .ignoresSafeArea(.keyboard)
        .accessibilityHidden(ari.preview != nil)
        .overlay { if let id = ari.preview { PreviewView(home: chats.home, id: id, chat: chats.open) { await chats.attach($0, $1) }.id(id) } }
        .fullScreenCover(item: $marking) { marking in MarkView(marking: marking) { picture in Task { await chats.attach(picture, marking.about) } } }
        .sheet(item: $sheet, onDismiss: closed) { which in
            switch which {
            case .talk: TalkView(talk: talk)
            case .scan: ScanView { pages in ari.scanning = false; Task { await send(pages) } }.ignoresSafeArea()
            case .draft(let draft): DraftView(draft: draft).ignoresSafeArea()
            case .page(.inbox): InboxView(ari: ari)
            case .page(.desktop): ServerPageView(title: "Desktop", url: chats.home.desktop, ari: ari, talks: true)
            case .page(.dashboard): ServerPageView(title: "Dashboard", url: chats.home.dashboard, ari: ari)
            }
        }
        .onChange(of: wanted, initial: true) { _, now in
            var how = Transaction()
            how.disablesAnimations = now == .talk && talk.big   // Siri opened the app: go straight there
            withTransaction(how) { sheet = now }
        }
        .onChange(of: talk.isOn) { _, on in
            if !on, let chat = talk.chat { chats.show(chat) }   // what was said is in the chat now
        }
        .onChange(of: ari.offline) { _, why in
            if why == nil, chats.failed { chats.retry() }   // it's back
        }
        .onChange(of: ari.chatToOpen, initial: true) { _, chat in
            guard let chat else { return }
            chats.show(chat)
            ari.chatToOpen = nil
        }
        .onChange(of: phase == .active && ari.talkIn != nil, initial: true) { _, ready in   // the microphone needs the app on screen
            guard ready, let chat = ari.talkIn else { return }
            ari.talkIn = nil
            Task {
                if talk.isOn, talk.chat != chat { await talk.end() }
                if talk.isOn { talk.showing = true } else { await talk.start(in: chat) }
            }
        }
        .onChange(of: phase) { _, now in
            if now == .inactive { Task { await Agents.shared.refresh(leaving: true) } }   // the last moment iOS allows it
        }
        .task(id: phase) {
            while phase == .active, !Task.isCancelled {
                await ari.refresh()
                await Agents.shared.refresh()
                try? await Task.sleep(for: .seconds(ari.offline == nil ? 10 : 3))
            }
        }
    }

    /// Swiped away: that's the one on top. When the app switched sheets itself, `sheet` is already the next one.
    private func closed() {
        guard sheet == nil else { return }
        if ari.draft != nil {
            ari.draft = nil
        } else if ari.preview == nil {   // with a preview, the app closed it to make room
            if ari.page != nil { ari.page = nil } else if ari.scanning { ari.scanning = false } else { talk.showing = false }
        }
        sheet = wanted
    }

    /// Into the chat on screen, or notes in a new one.
    private func send(_ pages: [UIImage]) async {
        guard !pages.isEmpty else { return }
        let chat = chats.open, name = "Scan \(Date().formatted(.iso8601.year().month().day())).pdf"
        let sent = (try? await ari.send(chats.home.share(Scan.pdf(pages), name: name, to: chat))) == 200
        ari.problem = !sent ? "The scan didn't reach Ari, so it wasn't saved. Scan it again once Ari can be reached." : chat == nil ? "Scan sent. Ari's notes come in a new chat." : "Scan sent. It's added to this chat in a moment."
    }

    private var bar: some View {
        HStack(spacing: 0) {
            icon(ari.approvals.isEmpty ? "tray" : "exclamationmark.shield.fill", ari.approvals.isEmpty ? "Inbox" : "Inbox, \(ari.approvals.count) to approve", .inbox)
            icon("display", "Desktop", .desktop)
            icon("gauge.with.dots.needle.33percent", "Dashboard", .dashboard)
            Button { ari.scanning = true } label: { barIcon("doc.viewfinder") }
                .accessibilityLabel("Scan a document")
                .disabled(!VNDocumentCameraViewController.isSupported)
            Button { marking = Marking.of(chats.web) } label: { barIcon("pencil.tip.crop.circle") }
                .accessibilityLabel("Circle something on screen")
                .disabled(chats.failed)
            Spacer(minLength: 8)
            Button {
                if talk.isOn { talk.showing = true } else { Task { await talk.start(in: chats.open) } }
            } label: {
                Label(talk.isOn ? "Talking" : chats.open == nil ? "Talk" : "Talk here", systemImage: "waveform")
            }
            .buttonStyle(.ledger(.main, slim: true))
            if talk.isOn {
                Button { Task { await talk.end() } } label: { Image(systemName: "xmark") }
                    .buttonStyle(.ledger(.danger, slim: true))
                    .accessibilityLabel("End")
                    .padding(.leading, 8)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 3)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
    }

    private func icon(_ image: String, _ name: String, _ page: Ari.Page) -> some View {
        Button { ari.page = page } label: { barIcon(image) }.accessibilityLabel(name)
    }

    private func barIcon(_ image: String) -> some View { Image(systemName: image).font(.body).frame(width: 44, height: 32).contentShape(Rectangle().inset(by: -6)) }
}

/// Shown until the phone is paired.
struct PairView: View {
    @State private var badLink = false

    var body: some View {
        VStack(spacing: 24) {
            Text("Ari").font(.system(size: 56, weight: .bold, design: .serif)).foregroundStyle(Color.gold)
            Text("Run pair.py on your server, then point the camera at the code. You can also paste the link.").multilineTextAlignment(.center)
            PasteButton(payloadType: String.self) { texts in
                let link = texts.first.flatMap(Home.init(link:))
                Task { @MainActor in
                    badLink = link == nil
                    Ari.shared.offered = link
                }
            }
            if badLink { Text("That isn't a pairing link.").foregroundStyle(Color.warning) }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
}
