import AriKit
import Network
import SwiftUI
import WidgetKit

@main
struct AriApp: App {
    @UIApplicationDelegateAdaptor private var notifications: Notifications
    @StateObject private var ari = Ari.shared

    init() { Look.apply() }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if TryTerminal.wanted { TryTerminal() } else { first }
                #else
                first
                #endif
            }
            .sizedText()
            .tint(.gold)
            .preferredColorScheme(.dark)
            .onOpenURL { link in
                if let chat = Home.chat(inLink: link) { ari.open(chat) } else if link.host == "inbox" { ari.open("") } else if let tab = Home.dashboard(inLink: link) { ari.dashboard(tab) } else { ari.offered = Home(link: link.absoluteString) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in WidgetCenter.shared.reloadAllTimelines() }   // so they're right when you see them next
            .onChange(of: ari.problem == nil && ari.offered == nil, initial: true) { _, quiet in OnTop.show(!quiet) }
        }
    }

    @ViewBuilder private var first: some View {
        if let home = ari.home { MainView(home: home).id(home.host) } else { PairView() }
    }
}

/// Messages and questions lie over everything, also over a sheet, so they have a window of their own.
@MainActor
private enum OnTop {
    private static var window: UIWindow?

    static func show(_ on: Bool) {
        guard on else { window?.isHidden = true; window = nil; return }
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState != .background }) else { return }
        let new = UIWindow(windowScene: scene), page = UIHostingController(rootView: Message(ari: .shared))
        page.view.backgroundColor = .clear
        new.windowLevel = .alert
        new.rootViewController = page
        new.isHidden = false
        window = new
        UIAccessibility.post(notification: .screenChanged, argument: page.view)
    }

    private struct Message: View {
        @ObservedObject var ari: Ari

        var body: some View {
            Group {
                if let new = ari.offered {
                    Asking(title: "Pair with Ari?", words: "Ari will use the server at \(new.host). Only continue if you just asked for this on your own server.") {
                        Button("Cancel") { ari.offered = nil }.buttonStyle(.ledger(wide: true))
                        Button("Pair") { ari.offered = nil; Task { await ari.pair(new) } }.buttonStyle(.ledger(.main, wide: true))
                    }
                } else if let problem = ari.problem {
                    Asking(title: "Ari", words: problem) { Button("OK") { ari.problem = nil }.buttonStyle(.ledger(.main, wide: true)) }
                }
            }
            .sizedText()
            .preferredColorScheme(.dark)
        }
    }
}

/// Which server this phone belongs to, and what's waiting for a yes.
@MainActor
final class Ari: ObservableObject {
    enum Page: String { case inbox, desktop, dashboard, agents, arrange, translate, settings, studio, study, terminal

        /// This one comes up from below for a moment. The others slide in, and the bar stays.
        var isSheet: Bool { self == .arrange }
        /// For a quick look: it comes up over what you were on, and leaves you there.
        var isPeek: Bool { self == .inbox || self == .dashboard }
    }

    static let shared = Ari()

    @Published private(set) var home = HomeStore.load()
    @Published private(set) var approvals: [Approval] = []
    @Published private(set) var notices: [Notice] = []
    @Published var page: Page? {
        didSet { if page?.isPeek != true { under = nil } else if let old = oldValue, !old.isPeek, !old.isSheet { under = old } }
    }
    private(set) var under: Page?        // what the Inbox or Dashboard is over; nil: the chats
    func back() { page = page?.isPeek == true ? under : nil }
    @Published var full = false          // the desktop has the whole screen
    @Published var window: String?       // what Settings opens on the chat page: Open WebUI
    @Published var scanning = false
    @Published var preview: PreviewID?
    var grows: CGRect?                   // the agent's card that a chat opens out of, on the whole screen
    var tapped: Tapped?                  // the picture in a chat that a preview grows out of, if it started with one

    struct Tapped {
        let id: PreviewID
        let version: Int?
        let place: CGRect?   // on the whole screen
        var picture: UIImage?   // what you tapped, shown until the preview is here
    }
    @Published var draft: Draft?         // a text for you to send
    @Published var chatToOpen: String?   // from a notification
    @Published var talkIn: String?       // the same, with its Talk button
    @Published var offered: Home?
    @Published var problem: String?
    @Published private(set) var offline: String?   // why the server can't be reached; nil when it can
    private let network = NWPathMonitor()
    private var misses = 0

    private init() { network.start(queue: .main) }

    func pair(_ new: Home) async {
        do {
            guard try await send(new.register(faceKey: FaceKey.create())) == 200 else {
                problem = "The server didn't accept this phone. Run pair.py again and scan the new code within 10 minutes."
                return
            }
            HomeStore.save(new)
            home = new
            if let callToken { await register(callToken: callToken) }
            await Notifications.ask()
        } catch {
            problem = "Pairing didn't work. Check that WireGuard is on and Face ID is set up.\n\n\(error.localizedDescription)"
        }
    }

    func refresh() async {
        guard let home else { return }
        let before = (approvals, notices)
        let list: [Approval]? = await fetch(home.openApprovals)
        guard !Task.isCancelled else { return }
        misses = list == nil ? misses + 1 : 0
        let why = misses < 2 ? nil : unreachable
        if offline != why { offline = why }
        guard let list else { return }
        if approvals != list { approvals = list }
        if let list: [Notice] = await fetch(home.recentNotices), notices != list { notices = list }
        if before != (approvals, notices) { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// iOS doesn't say which VPN is on, only that there is one.
    private var unreachable: String {
        let path = network.currentPath
        if path.status != .satisfied { return "This phone has no internet connection." }
        if path.availableInterfaces.contains(where: { $0.type == .other }) { return "WireGuard is on, but Ari's server isn't answering." }
        return "Can't reach Ari. If you're not at home, turn WireGuard on."
    }

    func open(_ notice: Notice) async {
        guard let errand = Errand(notice.open) else { return open(notice.open) }
        switch errand {
        case .map(let url):
            guard await UIApplication.shared.open(url) else { return problem = "The maps app didn't open." }
        case .text(let to, let message):
            guard Draft.possible else { return problem = "This phone can't send texts.\n\n\(message)" }
            draft = await Draft(to: Draft.number(for: to), message: message)
        case .remind(let text, let time):
            guard await add({ try await Later.remind(text, at: time) }) else { return }
        case .alarm(let label, let time):
            guard await add({ try await Later.alarm(label, at: time) }) else { return }
        case .command(let command):
            (preview, page) = (nil, .terminal)
            Talk.shared.showing = false
            Terminals.shared.propose(command)
        }
        await clear([notice])
    }

    /// When it doesn't work, the message stays in the inbox to try again.
    private func add(_ what: () async throws -> String) async -> Bool {
        do {
            let done = try await what()
            if !Talk.shared.isOn { problem = done }   // while talking, Ari says it
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    /// Apple's push doesn't say what an errand is, so it's looked up.
    func runErrand(_ id: String?) async {
        await refresh()
        if let notice = notices.first(where: { $0.id == id }) { await open(notice) } else { page = .inbox }
    }

    /// `place` is what a notification or message points at.
    func open(_ place: String) {
        if let id = PreviewID(place) {
            page = nil
            preview = id
        } else if UUID(uuidString: place) != nil {
            page = nil
            preview = nil   // these would cover the chat
            Talk.shared.showing = false
            chatToOpen = place
        } else {
            preview = nil
            page = .inbox
        }
    }

    /// From a widget.
    func dashboard(_ tab: String) {
        guard let home else { return }
        preview = nil   // these would cover it
        Talk.shared.showing = false
        KeptPage.of(.dashboard, home).go(to: tab)
        page = .dashboard
    }

    func clear(_ old: [Notice]) async {
        guard let home else { return }
        notices.removeAll { old.contains($0) }   // at once; it comes back if the server didn't get it
        if (try? await send(home.clear(old))) != 200 { problem = "That didn't reach Ari, so nothing was cleared." }
        await refresh()
    }

    func fetch<T: Decodable>(_ request: URLRequest) async -> T? {
        guard let (data, answer) = try? await URLSession.shared.data(for: request), (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// You tapped Merge or Discard in the chat's Changes window (chat/web/changes.js), which showed what it does. So Face ID comes right away, and says what for.
    func approve(titled title: String) async {
        await refresh()
        guard let approval = approvals.last(where: { $0.title == title }) else { return }   // it's in the inbox too
        await answer(approval, yes: true)
    }

    func answer(_ approval: Approval, yes: Bool) async {
        guard let home else { return }
        do {
            let signature = yes ? try await FaceKey.sign(approval.signedText, reason: approval.title) : nil
            switch try await send(home.answer(approval, signature: signature)) {
            case 200: break
            case 410: problem = "Too late, that request has expired."
            default: problem = "The server refused that approval. Pair this phone again with pair.py."
            }
        } catch let error as URLError {
            problem = "That didn't reach Ari, so nothing was approved. Is WireGuard on?\n\n\(error.localizedDescription)"
        } catch {
            problem = "Face ID didn't go through, so nothing was approved."
        }
        await refresh()
    }

    func register(pushToken: Data) async {
        guard let home else { return }
        _ = try? await send(home.register(pushToken: pushToken))
    }

    private var callToken: Data?   // it can come before the phone is paired

    func register(callToken: Data) async {
        self.callToken = callToken
        guard let home else { return }
        _ = try? await send(home.register(callToken: callToken))
    }

    func send(_ request: URLRequest) async throws -> Int {
        (try await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode ?? 0
    }
}
