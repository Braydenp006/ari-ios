import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where Ari lives, and this phone's own key. It comes from a pairing link: ari://pair?host=192.168.1.2:8112&key=...
public struct Home: Codable, Equatable, Sendable {
    public let host: String
    public let port: Int
    public let key: String

    /// Nil unless it's a complete link to a private address: calls must never go to a server on the internet.
    public init?(link: String) {
        guard let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "ari", parts.host == "pair",
              let place = parts.queryItems?.first(where: { $0.name == "host" })?.value,
              let key = parts.queryItems?.first(where: { $0.name == "key" })?.value,
              key.count >= 32, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        let split = place.split(separator: ":", omittingEmptySubsequences: false)
        guard split.count == 2, let port = Int(split[1]), (1...65535).contains(port), Self.isPrivate(String(split[0])) else { return nil }
        self.host = String(split[0])
        self.port = port
        self.key = key
    }

    static func isPrivate(_ address: String) -> Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy { $0.isASCII && $0.isNumber } ? UInt8(part) : nil }
        guard parts.count == 4, numbers.count == 4 else { return false }
        return numbers[0] == 10 || (numbers[0] == 192 && numbers[1] == 168) || (numbers[0] == 172 && (16...31).contains(numbers[1]))
    }

    /// Open WebUI, which the app shows as its chats.
    public var chats: URL { URL(string: "http://\(host):3000/")! }

    public func chat(_ id: String) -> URL { chats.appendingPathComponent("c").appendingPathComponent(id) }

    /// Ari's own chat screen (chat/web in the server's repo). Open WebUI's addresses lead there too, but only after loading Open WebUI first.
    public var ownChats: URL { URL(string: "http://\(host):3000/ari/")! }

    public func ownChat(_ id: String) -> URL { URL(string: "http://\(host):3000/ari/#\(UUID(uuidString: id) == nil ? "" : id)")! }

    /// The pages that share the chats' login. Only they may use the app's functions, and swiping there pulls out the list of chats instead of going back.
    public func isChats(_ url: URL?) -> Bool { url?.scheme == "http" && url?.host == host && url?.port == 3000 }

    /// The chat a page of Open WebUI is showing, if any: http://host:3000/c/<id>
    public func chatID(in url: URL?) -> String? {
        guard let url, url.host == host, url.port == 3000, url.pathComponents.count == 3, url.pathComponents[1] == "c" else { return nil }
        let id = url.pathComponents[2]
        return UUID(uuidString: id) == nil ? nil : id.lowercased()
    }

    /// Asks to talk, in an old chat or a new one. The answer is a `Ticket`. `rang`: Ari called, so it speaks first.
    public func talk(in chat: String?, rang: Bool = false) -> URLRequest {
        var body: [String: Any] = [:]
        body["chat"] = chat
        if rang { body["rang"] = true }
        return request("call", body)
    }

    /// ari://chat/<id>, from the Lock Screen.
    public static func chat(inLink link: URL) -> String? {
        guard link.scheme?.lowercased() == "ari", link.host == "chat", UUID(uuidString: link.lastPathComponent) != nil else { return nil }
        return link.lastPathComponent.lowercased()
    }

    /// Typed into a notification. The answer comes back as the next one.
    public func reply(in chat: String, _ text: String) -> URLRequest { request("reply", ["id": chat, "text": text]) }

    /// From Shortcuts: a new chat. The answer comes as a notification.
    public func send(_ text: String) -> URLRequest { request("send", ["text": text]) }

    /// Agents at work now, as a list of `Working`.
    public var agents: URLRequest { request("agents") }
    public func follow(_ agent: String, pushToken: Data) -> URLRequest { request("agents/follow", ["id": agent, "token": Self.hex(pushToken)]) }
    public func stop(_ agent: String) -> URLRequest { request("dashboard/stop", ["id": agent]) }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    public var openApprovals: URLRequest { request("approvals") }

    /// For the GitHub widget.
    public var commits: URLRequest { request("dashboard/github") }

    /// For the widgets. Fresh numbers: they only ask now and then, and the server's last ones would be that old.
    public var board: URLRequest { patient("dashboard/data?fresh") }
    public var news: URLRequest { patient("dashboard/now") }
    public var saved: URLRequest { patient("dashboard/handoff?fresh") }
    private func patient(_ path: String) -> URLRequest { var ask = request(path); ask.timeoutInterval = 20; return ask }

    /// ari://dashboard/usage, from a widget: the tab to show.
    public static func dashboard(inLink link: URL) -> String? {
        guard link.scheme?.lowercased() == "ari", link.host == "dashboard" else { return nil }
        return ["now", "history", "usage", "handoff"].contains(link.lastPathComponent) ? link.lastPathComponent : "now"
    }

    /// The signature comes from the Face ID key and covers `Approval.signedText`. Saying no needs none.
    public func answer(_ approval: Approval, signature: Data?) -> URLRequest {
        var body = ["id": approval.id, "answer": signature == nil ? "no" : "yes"]
        body["signature"] = signature?.base64EncodedString()
        return request("approvals", body)
    }

    public func register(faceKey: Data) -> URLRequest { request("device", ["face": faceKey.base64EncodedString()]) }

    /// Also says what this version of the app can do: show messages, add reminders and alarms, and hold a command in its terminal.
    public func register(pushToken: Data) -> URLRequest {
        request("device", ["push": Self.hex(pushToken), "notices": true, "reminders": true, "commands": true])
    }

    /// Apple's address for ringing this phone.
    public func register(callToken: Data) -> URLRequest { request("device", ["voip": Self.hex(callToken)]) }

    public var recentNotices: URLRequest { request("notices") }

    public func clear(_ notices: [Notice]) -> URLRequest { request("notices/clear", ["ids": notices.map(\.id)]) }
    public func clear(notice id: String) -> URLRequest { request("notices/clear", ["ids": [id]]) }

    /// Rings this phone, in a new conversation. The widget's button.
    public var ring: URLRequest { request("ring", [:]) }

    /// Signs the app in to the pages the server draws. They get a cookie, never the phone's key.
    public var session: URLRequest { request("session", [:]) }
    public func cookie(_ session: Session) -> HTTPCookie? {
        HTTPCookie(properties: [.domain: host, .path: "/", .name: "ari", .value: session.session])
    }

    /// Pages the server draws.
    public var desktop: URL { URL(string: "http://\(host):\(port)/desktop/")! }
    /// The chat under the desktop. The server remembers which one it is.
    public var desktopChat: URLRequest { request("desktop/chat") }
    public func attachToDesktop(_ chat: String?) -> URLRequest { request("desktop/chat", ["id": chat as Any? ?? NSNull()]) }
    public var dashboard: URL { URL(string: "http://\(host):\(port)/dashboard/")! }
    /// The projects (studio/ in the server's repo).
    public var studio: URL { URL(string: "http://\(host):\(port)/dashboard/studio/")! }
    /// Thinking levels, roles and the rest (settings/ in the server's repo).
    public var settings: URL { URL(string: "http://\(host):\(port)/dashboard/settings/?from=app")! }

    public func thumbnail(of preview: PreviewID) -> URLRequest { request("preview/\(preview.id)/thumb") }

    /// A typed change to one version. It becomes the next version.
    public func change(_ preview: PreviewID, version: Int, to text: String) -> URLRequest {
        request("preview/\(preview.id)/change", ["version": version, "text": text])
    }

    public func page(of preview: PreviewID, version: Int) -> URL { URL(string: "http://\(host):\(port)/preview/\(preview.id)?v=\(version)&in=app")! }   // the app draws the title, versions and buttons itself

    public func about(_ preview: PreviewID) -> URLRequest { request("preview/\(preview.id)/info") }

    public func file(_ version: Made.Version, of preview: PreviewID) -> URLRequest { request("preview/\(preview.id)/\(version.export)") }

    /// The fingerprint ties the answer to the exact file that was on screen.
    public func answer(_ preview: PreviewID, version: Int, sha256: String, approved: Bool) -> URLRequest {
        request("preview/\(preview.id)/answer", ["version": version, "sha256": sha256, "answer": approved ? "approved" : "discarded"])
    }

    /// What every agent is doing (agents/ in the server's repo).
    public var agentsPage: URL { URL(string: "http://\(host):\(port)/dashboard/agents/")! }
    /// The courses, with their due dates and flash cards (study/ in the server's repo).
    public var study: URL { URL(string: "http://\(host):\(port)/dashboard/study/")! }

    /// The Unlock button on a locked chat (webui/loader.js). There's no such page; it only tells the app to check your face.
    public func isUnlock(_ url: URL) -> Bool { url.scheme == "http" && url.host == host && url.port == 3000 && url.path == "/ari/unlock" }

    /// The preview and version a page shows, if it's one of Ari's.
    public func preview(in url: URL?) -> (id: PreviewID, version: Int?)? {
        guard let url, url.scheme == "http", url.host == host, url.port == port, url.pathComponents.count == 3, let id = PreviewID("preview/" + url.lastPathComponent),
              url.path == "/preview/" + id.id else { return nil }
        let version = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        return (id, version.flatMap { Int($0) })
    }

    /// Where the tapped picture is on the chats page, which webui/loader.js adds: #at=x,y,width,height
    public static func place(in url: URL) -> CGRect? {
        guard let text = url.fragment, text.hasPrefix("at=") else { return nil }
        let n = text.dropFirst(3).split(separator: ",").compactMap { Int($0) }
        guard n.count == 4, n.allSatisfy({ abs($0) < 10_000 }), n[2] > 0, n[3] > 0 else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }

    /// Something the chats page wants saved: only Ari's own files, or what's already in the page.
    public func mayDownload(_ url: URL) -> Bool {
        ["data", "blob"].contains(url.scheme) || url.scheme == "http" && url.host == host && [3000, port].contains(url.port)
    }

    /// Every chat's name, for picking one.
    public var everyChat: URLRequest { request("desktop/chats") }

    /// What's set under Settings > Terminal.
    public var terminalPrefs: URLRequest { request("terminal/settings") }

    /// Your words, and only what you chose to show. The answer has words, a command, or both.
    public func askTerminal(_ words: String, shown: String, on: String, system: String) -> URLRequest {
        var request = request("terminal/ask", ["words": words, "shown": shown, "on": on, "system": system])
        request.timeoutInterval = 60
        return request
    }

    /// Every folder, each with its whole path.
    public var everyFolder: URLRequest { request("desktop/folders") }

    /// The projects something circled can go on, the one changed last first.
    public var everyBoard: URLRequest { request("circled") }

    /// A screenshot with something circled, onto a project's board under "To fix". Nothing starts by itself.
    public func circled(_ picture: Data, on project: String, note: String) -> URLRequest {
        var request = request("circled", ["project": project, "note": note, "picture": picture.base64EncodedString()])
        request.timeoutInterval = 60
        return request
    }

    /// The courses in Study a file can go in.
    public var everyCourse: URLRequest { request("dashboard/study/names") }

    /// A file into a course. The server never replaces one that's there.
    public func courseFile(_ data: Data?, name: String, in course: String) -> URLRequest {
        var request = request("dashboard/studio/file")
        var parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "id", value: course), URLQueryItem(name: "name", value: name)]
        request.url = parts.url
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.httpBody = data
        return request
    }

    /// Something shared from another app: a link or text, or a file with its name. A video has no data here and is uploaded from its file. With a chat, it's added there as a reference; with a folder, its own chat goes in there.
    public func share(_ data: Data?, name: String? = nil, to chat: String? = nil, in folder: String? = nil) -> URLRequest {
        var request = request("share")
        let more = [("name", name), ("chat", chat), ("folder", folder)].compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }
        if !more.isEmpty {
            var parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            parts.queryItems = more
            request.url = parts.url
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.httpBody = data
        return request
    }

    private func request(_ path: String, _ body: [String: Any]? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: "http://\(host):\(port)/\(path)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    /// Turns the answer into a ticket, or an error worth showing.
    public func ticket(status: Int, body: Data) throws -> Ticket {
        switch status {
        case 200:
            guard let ticket = try? JSONDecoder().decode(Ticket.self, from: body),
                  let url = URL(string: ticket.url), url.scheme == "ws", url.host == host
            else { throw CallProblem.oddAnswer }
            return ticket
        case 401: throw CallProblem.notPaired
        case 404: throw CallProblem.noChat
        case 503: throw CallProblem.starting
        default: throw CallProblem.oddAnswer
        }
    }
}

/// An agent that's busy.
public struct Working: Decodable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let what: String
    public let doing: String   // a general word, such as "Searching"
    public let since: Int
    public let chat: String?
}

public struct Ticket: Decodable, Equatable, Sendable {
    public let url: String
    public let token: String
}

/// Something Ari wants to do that needs a yes.
public struct Approval: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let text: String
    public let at: Int

    /// Must match signed_text in approve/phone.py on the server.
    public var signedText: Data { Data(["ari-approve", id, title, text].joined(separator: "\n").utf8) }
}

/// What a message is about. The server decides (KINDS in approve/phone.py); the inbox shows them in this order.
public enum NoticeKind: String, CaseIterable, Sendable {
    case urgent, agents, previews, security, shared, replies, tasks, updates, errands, messages

    public var name: String {
        switch self {
        case .urgent: "Urgent"
        case .agents: "Specialized agents"
        case .previews: "Previews"
        case .security: "Hidden instructions"
        case .shared: "Things you shared"
        case .replies: "Replies"
        case .tasks: "Scheduled tasks"
        case .updates: "Updates"
        case .errands: "Directions, texts and reminders"
        case .messages: "Other messages"
        }
    }
}

/// A message from Ari. `open` is a chat's ID, "preview/<id>", an `Errand`, or empty.
public struct Notice: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let message: String
    public let open: String
    public let at: Int
    let kind: String?

    /// One this version of the app doesn't know counts as another message.
    public var about: NoticeKind { kind.flatMap(NoticeKind.init) ?? .messages }
}

public struct Session: Decodable, Sendable { let session: String }

/// Something Ari asks the phone to open: "maps/google/driving/<place>" or "text/<name or number>/<message>",
/// "remind/<time or empty>/<text>" or "alarm/<time>/<label>", from notify/notify.py. The time is on the phone's own clock.
public enum Errand: Equatable, Sendable {
    case map(URL)
    case text(to: String, message: String)
    case remind(String, at: Date?)
    case alarm(String, at: Date)
    case command(ProposedCommand)   // for the terminal, where you see it before it runs

    /// What Apple's push says instead of the real thing.
    public static let push = "errand"

    public init?(_ text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.last?.isEmpty == false, parts.allSatisfy({ $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_.~%:-".contains($0)) } }) else { return nil }
        if parts.count == 4, parts[0] == "maps", ["driving", "walking", "transit", "cycling"].contains(parts[2]) {
            let (how, place) = (parts[2] == "cycling" && parts[1] == "google" ? "bicycling" : parts[2], parts[3])
            let link = ["google": "https://www.google.com/maps/dir/?api=1&destination=\(place)&travelmode=\(how)", "apple": "https://maps.apple.com/directions?destination=\(place)&mode=\(how)"][parts[1]]
            guard let url = link.flatMap({ URL(string: $0) }) else { return nil }
            self = .map(url)
        } else if parts.count == 3, parts[0] == "text", let to = parts[1].removingPercentEncoding, let message = parts[2].removingPercentEncoding {
            self = .text(to: to, message: message)
        } else if parts.count == 3, let text = parts[2].removingPercentEncoding, parts[0] == "remind", parts[1].isEmpty || Self.time(parts[1]) != nil {
            self = .remind(text, at: Self.time(parts[1]))
        } else if parts.count == 3, let text = parts[2].removingPercentEncoding, parts[0] == "alarm", let time = Self.time(parts[1]) {
            self = .alarm(text, at: time)
        } else if parts.count == 4, parts[0] == "command", let on = parts[1].removingPercentEncoding, let line = parts[2].removingPercentEncoding, let about = parts[3].removingPercentEncoding, let command = ProposedCommand(command: line, about: about, on: on) {
            self = .command(command)
        } else {
            return nil
        }
    }

    private static func time(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return format.date(from: text)
    }
}

public struct TerminalAnswer: Decodable, Equatable, Sendable {
    public let say: String
    public let command: ProposedCommand?

    enum CodingKeys: CodingKey { case say, command }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        say = try c.decode(String.self, forKey: .say)
        command = try? c.decodeIfPresent(ProposedCommand.self, forKey: .command)   // one that hides something is left out
    }
}

public struct PreviewID: Hashable, Identifiable, Sendable {
    public let id: String

    /// From "preview/<id>", the way the server writes it.
    public init?(_ text: String) {
        let id = text.dropFirst("preview/".count)
        guard text.hasPrefix("preview/"), id.count == 16, id.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        self.id = String(id)
    }
}

/// Something Ari made. Every version stays.
public struct ChatName: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
}

public struct Made: Decodable, Equatable, Sendable {
    public struct Version: Decodable, Equatable, Sendable {
        public let file: String
        public let sha256: String
        public let answer: String?

        public var isPart: Bool { file.hasSuffix(".glb") }
        /// A video or a sound is changed in its chat, by the agent that made it.
        public var isRecording: Bool { file.hasSuffix(".mp4") || file.hasSuffix(".m4a") }
        /// What you save or share: a part as STL, which slicers read.
        public var export: String { isPart ? file.replacingOccurrences(of: ".glb", with: ".stl") : file }
    }

    public let title: String
    public let versions: [Version]
    public let making: String?   // "being made", why the last one failed, or empty

    public var isBeingMade: Bool { making == "being made" }
}

public enum CallProblem: Error, Equatable {
    case notPaired, noChat, starting, oddAnswer, unreachable, noMicrophone, dropped

    public var text: String {
        switch self {
        case .notPaired: "Ari doesn't know this phone. Pair it again."
        case .noChat: "Ari can't open that chat. Start a new one."
        case .starting: "Ari is still starting. Try again in a few seconds."
        case .oddAnswer: "Ari's server gave an answer I didn't expect."
        case .unreachable: "Can't reach Ari. Is WireGuard on?"
        case .noMicrophone: "Ari can't hear you. Allow the microphone in Settings."
        case .dropped: "The connection dropped."
        }
    }
}

/// What the server says about the chat under the desktop. No ID means the next message starts a new one.
public struct DesktopChat: Decodable, Sendable {
    public let id: String?
}
