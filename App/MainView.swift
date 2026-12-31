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
    @State private var edges = EdgeInsets()   // what iOS keeps free around the screen, which says where the clock's column is
    @AppStorage("bar2") private var layout = BarLayout()   // the same name as before: BarLayout reads what older builds kept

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
    @State private var below: Ari.Page?   // what the Inbox or Dashboard lies over, so it's still there when you put it away
    @State private var forward = true
    @State private var sunk: CGFloat = 0   // how far your finger has pulled it down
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
        }
        .overlay(alignment: .bottom) {
            if hasFoot {
                UnderList(list: chats.list, on: section == nil && chats.fills && !chats.failed) {
                    VStack(spacing: 0) {
                        if calls { call }
                        if low { bar }
                    }
                }
            }
        }
        .background { GeometryReader { space in Color.clear.onChange(of: space.safeAreaInsets, initial: true) { _, now in edges = now } } }
        .overlay { if let side, hasBar { rail(side) } }
        .onChange(of: foot, initial: true) { _, now in chats.bar(now) }
        .onChange(of: edges) { Task { try? await Task.sleep(for: .milliseconds(400)); chats.edge(); KeptPage.turned() } }   // folded, or opened: the column moved, and the pages have to hear about it
        .onChange(of: phase) { _, now in
            if now == .background { typing = false }   // iOS takes the keyboard away then, without always saying so
            chats.edge()
        }
        .onAppear { UIDevice.current.beginGeneratingDeviceOrientationNotifications() }   // or it never says that you turned the phone
        .onChange(of: section) { Task { try? await Task.sleep(for: .milliseconds(500)); chats.edge() } }   // not while it slides: the page would lay itself out meanwhile
        .onChange(of: layout.list, initial: true) { _, now in chats.listing(now.map(\.rawValue)) }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in Task { try? await Task.sleep(for: .milliseconds(400)); chats.edge() } }
        .background(Color.ground)
        .ignoresSafeArea(.keyboard, edges: section == nil ? .bottom : [])   // the chat page makes room by itself
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onChange(of: ari.page, initial: true) { _, now in
            guard now?.isSheet != true else { return }
            forward = place(now) >= place(tabbed)
            Task {
                try? await Task.sleep(for: .milliseconds(16))   // the one that leaves has to know the direction too, so the view is drawn with it first
                guard ari.page == now else { return }
                if now != nil, now != below { sunk = 0 }
                withAnimation(still ? Animation.easeInOut(duration: 0.15) : Animation.ari) {
                    if now != nil { sunk = 0 }   // the one that leaves goes on from where your finger let go
                    (section, below) = (now, now?.isPeek == true ? ari.under : nil)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: section)
        .accessibilityHidden(ari.preview != nil)
        .overlay { if let id = ari.preview { PreviewView(home: chats.home, id: id, chat: chats.open) { await chats.attach($0, $1) }.id(id) } }
        .sheet(item: $sheet, onDismiss: closed) { which in
            switch which {
            case .talk: TalkView(talk: talk)
            case .scan: ScanView { pages in ari.scanning = false; Task { await send(pages) } }.ignoresSafeArea()
            case .draft(let draft): DraftView(draft: draft).ignoresSafeArea()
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
            if !on, let chat = talk.chat, chats.open == nil || chats.open == chat { chats.show(chat) }   // what was said is in the chat now. Another one you opened meanwhile stays
        }
        .onChange(of: ari.offline) { _, why in
            if why == nil, chats.failed { chats.retry() }   // it's back
        }
        .onChange(of: ari.approvals.count) { _, count in chats.waiting(count) }
        .onChange(of: ari.window) { _, name in
            guard let name else { return }
            ari.window = nil
            ari.page = nil
            chats.window(name)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in KeptPage.trim() }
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

    /// Into the message box. Open WebUI has no place for it, so there it goes into the chat on screen, or notes in a new one.
    private func send(_ pages: [UIImage]) async {
        guard !pages.isEmpty else { return }
        let name = "Scan \(Date().formatted(.iso8601.year().month().day())).pdf"
        if chats.own { return await chats.attach(Scan.pdf(pages), "", name: name, type: "application/pdf") }   // you say what it's for, and send it
        let chat = chats.open
        let sent = (try? await ari.send(chats.home.share(Scan.pdf(pages), name: name, to: chat))) == 200
        ari.problem = !sent ? "The scan didn't reach Ari, so it wasn't saved. Scan it again once Ari can be reached." : chat == nil ? "Scan sent. Ari's notes come in a new chat." : "Scan sent. It's added to this chat in a moment."
    }

    private var calls: Bool { talk.isOn && section != .desktop }   // the desktop has its own Mute and End
    /// An iPhone Duo, folded and open sideways, or in Split View: the clock and the icons have a column on one side and the other side is free.
    private var side: HorizontalEdge? {
        if edges.trailing > 20, edges.leading < 4 { return .trailing }
        if edges.leading > 20, edges.trailing < 4 { return .leading }
        return nil
    }
    /// Ari's own screen slides its list over the bar. Open WebUI has a row of its own there, so the bar goes. In the column it stays, under the clock, and the keyboard is in the way of nothing.
    private var hasBar: Bool { side != nil ? !ari.full : section == nil ? chats.failed || chats.fills || !chats.sidebar : !ari.full && !typing }
    private var hasFoot: Bool { calls || low }
    /// The bar at the bottom of the screen. In the column it stands there instead.
    private var low: Bool { hasBar && side == nil }
    private static let barHeight = 54.0, callHeight = 45.0
    /// Into the space the iPhone keeps free around its home line. There's none on one with a Home button.
    private static var lower: Double {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return (scene?.keyWindow?.safeAreaInsets.bottom ?? 34) > 20 ? 18 : 0
    }
    private var foot: Double { (low ? Self.barHeight - Self.lower : 0) + (calls ? Self.callHeight : 0) }

    /// The chats and the sections: what's on the bar slides in from the side of its button, and what's in the list of chats comes up over the chats, like the inbox and dashboard always do. Each is one piece (`geometryGroup`), or SwiftUI moves parts of it on their own.
    private var front: some View {
        ZStack {
            chat.padding(.bottom, chats.fills ? 0 : foot).ignoresSafeArea(.container, edges: chats.fills ? .vertical : [])
                .geometryGroup()
                .visualEffect { [aside] page, space in page.offset(x: aside * space.size.width) }
                .accessibilityHidden(section != nil)
            ForEach([below, section].compactMap { $0 }, id: \.self) { section in
                screen(section)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, foot)
                    .background(Color.ground)
                    .background { if rises(section) { pullDown } }
                    .geometryGroup()
                    .offset(y: section == self.section && rises(section) ? sunk : 0)
                    .accessibilityHidden(section != self.section)
                    .transition(rises(section) ? (still ? .opacity : .move(edge: .bottom)) : slide)
                    .zIndex(section.isPeek ? 3 : rises(section) ? 2 : 1)
                    .accessibilityAction(.escape) { ari.back() }
            }
        }
    }

    /// The tab you're in.
    private var tabbed: Ari.Page? { section?.isPeek == true ? below : section }

    /// The inbox and dashboard are for a quick look, so they come up over the screen you're on.
    private func rises(_ page: Ari.Page) -> Bool { page.isPeek || BarItem(rawValue: page.rawValue).map(layout.list.contains) ?? false }

    /// Back down with your finger, from its top row: further down the page scrolls.
    private var pullDown: some View {
        DownPull(enabled: { ari.preview == nil && !typing }) { sunk = $0 } done: { gone in
            if gone { ari.back() } else { withAnimation(still ? .easeInOut(duration: 0.15) : .ari) { sunk = 0 } }
        }
    }

    /// Where the chats are while a section from the bar is in front: a little away from its button, under it. All the way out, iOS throws away what's drawn of them, and they'd come back in pieces.
    private var aside: CGFloat { still ? 0 : tabbed.map { rises($0) ? 0 : place($0) > 0 ? -0.3 : 0.3 } ?? 0 }

    private var slide: AnyTransition {
        still ? AnyTransition.opacity : AnyTransition.asymmetric(insertion: .move(edge: forward ? .trailing : .leading), removal: .move(edge: forward ? .leading : .trailing))
    }

    private var chat: some View {
        ChatsView(chats: chats)
            .overlay { if !chats.ready { Skeleton(kind: .page).padding(.top, 54).background(Color.ground).transition(.opacity) } }
            .animation(.easeOut(duration: 0.2), value: chats.ready)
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
        case .desktop: ServerPageView(title: "Desktop", kept: .of(page, chats.home), ari: ari, talks: true) { picture, about in
            ari.page = nil
            await chats.attach(picture, about)
        }
        case .settings: ServerPageView(title: "Settings", kept: .of(page, chats.home), ari: ari)
        case .dashboard: ServerPageView(title: "Dashboard", kept: .of(page, chats.home), ari: ari)
        case .agents: ServerPageView(title: "Agents", kept: .of(page, chats.home), ari: ari)
        case .studio: ServerPageView(title: "Studio", kept: .of(page, chats.home), ari: ari)
        case .study: ServerPageView(title: "Study", kept: .of(page, chats.home), ari: ari)
        case .terminal: TerminalScreen()
        case .arrange: EmptyView()
        }
    }

    /// Where it is on the bar, so each screen comes from the side of its button. Now and Chats are on the left, and what's under Tools is on the far right. What's in Chats comes up from below.
    private func place(_ page: Ari.Page?) -> Int {
        guard let page else { return 0 }
        guard let item = BarItem(rawValue: page.rawValue), !layout.list.contains(item) else { return -100 }
        return layout.bar.firstIndex(of: item).map { $0 + 1 } ?? 100 + (layout.more.firstIndex(of: item) ?? 0)
    }

    private static let statusHeight = 196.0   // shortcut: iOS doesn't say how tall the clock and icons are, measure again if Apple changes them

    /// Like an iPhone's tab bar. It stays when a section slides in. Only the keyboard covers it.
    private var bar: some View {
        HStack(spacing: 0) { tabs }
        .buttonStyle(.plain)
        .foregroundStyle(Color.dim)
        .padding(.horizontal, 8)
        .frame(height: Self.barHeight)
        .padding(.bottom, -Self.lower)
        .background { Color.side.ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }

    /// The bar's buttons, for the bottom of the screen and for the column.
    @ViewBuilder private var tabs: some View {
        Button { ari.page = nil; if chats.own { chats.window("now") } else { chats.returnToChats() } } label: {
            tab("Now", on: inNow, dot: !ari.approvals.isEmpty) { Image(systemName: inNow ? "house.fill" : "house") }
        }
        .accessibilityLabel(ari.approvals.isEmpty ? "Now" : "Now, \(ari.approvals.count) to approve")
        .accessibilityAddTraits(inNow ? .isSelected : [])
        Button(action: toChats) { tab("Chats", on: inChats) { Image(systemName: inChats ? "bubble.left.fill" : "bubble.left") } }
            .accessibilityAddTraits(inChats ? .isSelected : [])
        ForEach(layout.bar, id: \.self, content: button)
        if !chats.own, section == nil {   // Open WebUI has no Talk button
            Button { talk.open(in: chats.open) } label: { tab("Talk", on: false) { Image(systemName: "waveform") } }
        }
        if !others.isEmpty {
            PopMenu(items: others, edge: side == .trailing ? .trailing : side == .leading ? .leading : .bottom) {
                tab("Tools", on: current.map { layout.more.contains($0) } ?? false) { Image(systemName: "square.grid.2x2") }
            }
            .accessibilityLabel("Tools")
        }
    }

    /// The bar in the column of the clock, at the bottom of it. The rest of the width has nothing in it, so touches go through to the screen.
    private func rail(_ side: HorizontalEdge) -> some View {
        VStack(spacing: 0) { tabs }
            .buttonStyle(.plain)
            .foregroundStyle(Color.dim)
            .frame(width: side == .trailing ? edges.trailing : edges.leading)
            .padding(.top, Self.statusHeight)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .background { Color.side.ignoresSafeArea(edges: .vertical) }
            .overlay(alignment: side == .trailing ? .leading : .trailing) { Rectangle().fill(Color.line).frame(width: 1).ignoresSafeArea(edges: .vertical) }
            .frame(maxWidth: .infinity, alignment: side == .trailing ? .trailing : .leading)
            .ignoresSafeArea(.container, edges: .horizontal)
            .ignoresSafeArea(.keyboard)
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
        .frame(height: Self.callHeight)
        .background(Color.side)
    }

    /// Which of the buttons what's in front belongs to. The Library and such are pages of the chat screen.
    private var current: BarItem? { BarItem(rawValue: tabbed?.rawValue ?? chats.inside) }
    private var inPage: Bool { tabbed == nil && !(current.map { !layout.list.contains($0) } ?? false) }
    private var inNow: Bool { inPage && chats.own && chats.at == "now" && current == nil }
    private var inChats: Bool { inPage && !inNow }

    /// From another screen, back to the chat you had open. From there, or from Now, to the list.
    private func toChats() {
        let back = ari.page != nil && chats.at != "now"
        ari.page = nil
        if !chats.own { return chats.returnToChats() }
        if !back { chats.window("chats") }
    }

    private var others: [PopItem] {
        var items = layout.more
        if !chats.fills { items += layout.list.filter { !$0.isInChats } }   // Open WebUI's list doesn't have our screens
        return items.map(entry)
    }

    private func entry(_ item: BarItem) -> PopItem {
        PopItem(name: item.name, image: item.image, on: current == item, enabled: works(item)) { open(item) }
    }

    private func button(_ item: BarItem) -> some View {
        let on = current == item
        return Button { open(item) } label: { tab(item.short, on: on) { Image(systemName: item.image) } }
            .accessibilityLabel(item.name).accessibilityAddTraits(on ? .isSelected : []).disabled(!works(item))
    }

    private func tab(_ name: String, on: Bool, dot: Bool = false, @ViewBuilder _ icon: () -> some View) -> some View {
        icon().font(.system(size: 18)).frame(width: 50, height: 28)
            .background { if on { RoundedRectangle.control.fill(Color.gold.opacity(0.16)).matchedGeometryEffect(id: "pill", in: pill) } }
            .overlay(alignment: .topTrailing) { if dot { Circle().fill(Color.warning).frame(width: 9, height: 9).padding(3) } }   // a request always shows on the bar
            .padding(.bottom, 14)
            .overlay(alignment: .bottom) { Text(name).font(.system(size: 10.5, weight: .medium)).lineLimit(1).fixedSize() }
            .foregroundStyle(on ? Color.gold : Color.dim)
            .frame(maxWidth: .infinity, maxHeight: side == nil ? .infinity : 58)
            .contentShape(Rectangle())
    }

    private func works(_ item: BarItem) -> Bool {
        switch item {
        case .translate: !talk.isOn && Self.translates   // a call has the microphone
        case .scheduled, .library, .notes, .archive: chats.own
        default: true
        }
    }

    private static var translates: Bool { if #available(iOS 18.0, *) { return true } else { return false } }

    private func open(_ item: BarItem) {
        switch item {
        case .desktop: ari.page = .desktop
        case .studio: ari.page = .studio
        case .translate: ari.page = .translate
        case .study: ari.page = .study
        case .settings: ari.page = .settings
        case .terminal: ari.page = .terminal
        case .agents: ari.page = .agents
        case .scheduled, .library, .notes, .archive:
            ari.page = nil
            if chats.inside != item.rawValue { chats.window(item.rawValue) }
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
