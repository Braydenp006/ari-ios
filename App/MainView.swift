import AriKit
import SwiftUI
import VisionKit

/// Chats, with Ari's own bar under them for talking, approvals and the rest.
struct MainView: View {
    @StateObject private var chats: Chats
    @ObservedObject private var ari = Ari.shared
    @ObservedObject private var talk = Talk.shared
    @Environment(\.scenePhase) private var phase
    @State private var sheet: Sheet?
    @State private var marking: Marking?
    @AppStorage("bar") private var layout = BarLayout()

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
    private var wanted: Sheet? { ari.draft.map(Sheet.draft) ?? (ari.preview != nil ? nil : ari.page.flatMap { $0.isSheet ? Sheet.page($0) : nil } ?? (ari.scanning ? .scan : talk.showing && ari.page != .desktop ? .talk : nil)) }

    /// What's in front of the chats now. It follows `ari.page` a moment later, once it's known which side to slide from.
    @State private var section: Ari.Page?
    @State private var forward = true
    @State private var typing = false   // the keyboard is up
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var still

    init(home: Home) { _chats = StateObject(wrappedValue: Chats(home: home)) }

    var body: some View {
        VStack(spacing: 0) {
            if let why = ari.offline, !chats.failed, !ari.full {
                Text(why).font(.footnote).foregroundStyle(Color.warning).frame(maxWidth: .infinity).padding(.horizontal).padding(.vertical, 6)
            }
            front
            if talk.isOn, section != .desktop { call }   // the desktop has its own Mute and End
            if section == nil ? chats.failed || !chats.sidebar : !ari.full && !typing { bar }
        }
        .background(Color.ground)
        .ignoresSafeArea(.keyboard, edges: section == nil ? .bottom : [])   // the chat page makes room by itself
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onChange(of: ari.page, initial: true) { _, now in
            guard now?.isSheet != true else { return }
            forward = place(now) >= place(section)
            Task {
                try? await Task.sleep(for: .milliseconds(16))   // the one that leaves has to know the direction too, so the view is drawn with it first
                guard ari.page == now else { return }
                withAnimation(still ? Animation.easeInOut(duration: 0.15) : Animation.ari) { section = now }
            }
        }
        .sensoryFeedback(.selection, trigger: section)
        .accessibilityHidden(ari.preview != nil)
        .overlay { if let id = ari.preview { PreviewView(home: chats.home, id: id, chat: chats.open) { await chats.attach($0, $1) }.id(id) } }
        .fullScreenCover(item: $marking) { marking in MarkView(marking: marking) { picture in Task { await chats.attach(picture, marking.about) } } }
        .sheet(item: $sheet, onDismiss: closed) { which in
            switch which {
            case .talk: TalkView(talk: talk)
            case .scan: ScanView { pages in ari.scanning = false; Task { await send(pages) } }.ignoresSafeArea()
            case .draft(let draft): DraftView(draft: draft).ignoresSafeArea()
            case .page(.size): TextSizeView { ari.page = section }
            case .page: ArrangeBar { ari.page = section }
            }
        }
        .onChange(of: wanted, initial: true) { _, now in
            var how = Transaction()
            how.disablesAnimations = now == .talk && talk.big   // Siri opened the app: go straight there
            withTransaction(how) { sheet = now }
        }
        .onChange(of: talk.isOn) { _, on in
            chats.talking(on)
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
            if now == .background { chats.lock() }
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
            if ari.page?.isSheet == true { ari.page = section } else if ari.scanning { ari.scanning = false } else { talk.showing = false }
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

    /// The chats, and the section that slid in front of them.
    private var front: some View {
        ZStack {
            chat.accessibilityHidden(section != nil)
            if let section {
                screen(section)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.ground)
                    .id(section)
                    .transition(slide)
                    .zIndex(1)
            }
        }
    }

    private var slide: AnyTransition {
        still ? AnyTransition.opacity : AnyTransition.asymmetric(insertion: .move(edge: forward ? .trailing : .leading), removal: .move(edge: forward ? .leading : .trailing))
    }

    private var chat: some View {
        ChatsView(chats: chats)
            .overlay { if chats.covered || chats.unlocked && phase != .active { Color.ground } }   // also the picture iOS keeps for switching apps
            .overlay {
                if chats.failed {
                    VStack(spacing: 16) {
                        Text(ari.offline ?? CallProblem.unreachable.text).multilineTextAlignment(.center)
                        Button("Try again") { chats.retry() }.buttonStyle(.ledger(.main))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.ground)
                }
            }
    }

    @ViewBuilder private func screen(_ page: Ari.Page) -> some View {
        switch page {
        case .inbox: InboxView(ari: ari)
        case .translate: if #available(iOS 18.0, *) { TranslateView() }
        case .desktop: ServerPageView(title: "Desktop", url: chats.home.desktop, ari: ari, talks: true, full: $ari.full)
        case .settings: ServerPageView(title: "Settings", url: chats.home.settings, ari: ari, full: .constant(false))
        case .dashboard: ServerPageView(title: "Dashboard", url: chats.home.dashboard, ari: ari, full: .constant(false))
        case .arrange, .size: EmptyView()
        }
    }

    private var half: Int { (layout.pinned.count + 1) / 2 }

    /// Where it is on the bar, so each screen comes from the side of its button. Chat is in the middle, and what's under More is on the far right.
    private func place(_ page: Ari.Page?) -> Int {
        guard let page, let item = BarItem(rawValue: page.rawValue) else { return 0 }
        guard let at = layout.pinned.firstIndex(of: item) else { return 100 + (layout.rest.firstIndex(of: item) ?? 0) }
        return at < half ? at - half : at - half + 1
    }

    /// Like an iPhone's tab bar, with Chat in the middle. It stays when a section slides in. The keyboard covers it, and it makes room for the page's own row when its list is open.
    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(layout.pinned.prefix(half), id: \.self, content: button)
            Button { if ari.page == nil { chats.returnToChats() } else { ari.page = nil } } label: {
                tab("Chat", on: section == nil) { Image(systemName: section == nil ? "bubble.left.fill" : "bubble.left") }
            }
            .accessibilityAddTraits(section == nil ? .isSelected : [])
            ForEach(layout.pinned.dropFirst(half), id: \.self, content: button)
            if !chats.own, section == nil {   // Open WebUI has no Talk button
                Button { talk.open(in: chats.open) } label: { tab("Talk", on: false) { Image(systemName: "waveform") }.foregroundStyle(Color.gold) }
            }
            Menu {
                ForEach(layout.rest, id: \.self) { item in
                    Button { open(item) } label: { Label(name(item), systemImage: image(item)) }.disabled(!works(item))
                }
                Divider()
                Button { ari.page = .arrange } label: { Label("Arrange the bar", systemImage: "slider.horizontal.3") }
            } label: {
                tab("More", on: section.map { place($0) >= 100 } ?? false) { Image(systemName: hidesApproval ? "exclamationmark.shield.fill" : "ellipsis") }
            }
            .accessibilityLabel(hidesApproval ? "More, \(ari.approvals.count) to approve" : "More")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.dim)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .background { Color.side.ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }

    /// Only during a call, above the bar.
    private var call: some View {
        HStack {
            Button { talk.showing = true } label: {
                Label("Talking with Ari", systemImage: "waveform").foregroundStyle(Color.gold).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button("End") { Task { await talk.end() } }.buttonStyle(.ledger(.danger, slim: true))
        }
        .font(.callout)
        .padding(.horizontal)
        .background(Color.side)
    }

    private func button(_ item: BarItem) -> some View {
        let on = section?.rawValue == item.rawValue
        return Button { open(item) } label: { tab(item.short, on: on) { Image(systemName: image(item)) } }
            .accessibilityLabel(name(item)).accessibilityAddTraits(on ? .isSelected : []).disabled(!works(item))
    }

    private func tab(_ name: String, on: Bool, @ViewBuilder _ icon: () -> some View) -> some View {
        VStack(spacing: 2) {
            icon().font(.system(size: 18)).frame(width: 54, height: 28)
                .background { if on { RoundedRectangle.control.fill(Color.gold.opacity(0.16)).matchedGeometryEffect(id: "pill", in: pill) } }
            Text(name).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(on ? Color.gold : hidesApproval && name == "More" ? Color.warning : Color.dim)
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }

    private var hidesApproval: Bool { !ari.approvals.isEmpty && !layout.pinned.contains(.inbox) }   // a request always shows on the bar

    private func image(_ item: BarItem) -> String { item == .inbox && !ari.approvals.isEmpty ? "exclamationmark.shield.fill" : item.image }
    private func name(_ item: BarItem) -> String { item == .inbox && !ari.approvals.isEmpty ? "Inbox, \(ari.approvals.count) to approve" : item.name }

    private func works(_ item: BarItem) -> Bool {
        switch item {
        case .scan: VNDocumentCameraViewController.isSupported
        case .mark, .study: !chats.failed
        case .translate: !talk.isOn && Self.translates   // a call has the microphone
        default: true
        }
    }

    private static var translates: Bool { if #available(iOS 18.0, *) { return true } else { return false } }

    private func open(_ item: BarItem) {
        switch item {
        case .inbox: ari.page = .inbox
        case .desktop: ari.page = .desktop
        case .dashboard: ari.page = .dashboard
        case .scan: ari.scanning = true
        case .mark:
            ari.page = nil   // what it copies is the chat page
            marking = Marking.of(chats.web)
        case .translate: ari.page = .translate
        case .study:
            ari.page = nil
            chats.study()
        case .settings: ari.page = .settings
        case .size: ari.page = .size
        }
    }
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
        .background(Color.ground)
    }
}
