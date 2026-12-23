import Foundation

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

    /// The chat a page of Open WebUI is showing, if any: http://host:3000/c/<id>
    public func chatID(in url: URL?) -> String? {
        guard let url, url.host == host, url.port == 3000, url.pathComponents.count == 3, url.pathComponents[1] == "c" else { return nil }
        let id = url.pathComponents[2]
        return UUID(uuidString: id) == nil ? nil : id.lowercased()
    }

    /// Asks to talk, in an old chat or a new one. The answer is a `Ticket`.
    public func talk(in chat: String?) -> URLRequest { request("call", chat.map { ["chat": $0] } ?? [:]) }

    public var openApprovals: URLRequest { request("approvals") }

    /// The signature comes from the Face ID key and covers `Approval.signedText`. Saying no needs none.
    public func answer(_ approval: Approval, signature: Data?) -> URLRequest {
        var body = ["id": approval.id, "answer": signature == nil ? "no" : "yes"]
        body["signature"] = signature?.base64EncodedString()
        return request("approvals", body)
    }

    public func register(faceKey: Data) -> URLRequest { request("device", ["face": faceKey.base64EncodedString()]) }

    /// Also says that this version of the app can show messages, so they stop going through ntfy.
    public func register(pushToken: Data) -> URLRequest {
        request("device", ["push": pushToken.map { String(format: "%02x", $0) }.joined(), "notices": true])
    }

    public var recentNotices: URLRequest { request("notices") }

    public func clear(_ notices: [Notice]) -> URLRequest { request("notices/clear", ["ids": notices.map(\.id)]) }

    /// Pages the server draws. They take the Open WebUI login.
    public var desktop: URL { URL(string: "http://\(host):\(port)/desktop/")! }
    public var dashboard: URL { URL(string: "http://\(host):\(port)/dashboard/")! }

    public func thumbnail(of preview: PreviewID) -> URLRequest { request("preview/\(preview.id)/thumb") }

    /// A typed change to one version. It becomes the next version.
    public func change(_ preview: PreviewID, version: Int, to text: String) -> URLRequest {
        request("preview/\(preview.id)/change", ["version": version, "text": text])
    }

    public func page(of preview: PreviewID, version: Int) -> URL { URL(string: "http://\(host):\(port)/preview/\(preview.id)?v=\(version)")! }

    public func about(_ preview: PreviewID) -> URLRequest { request("preview/\(preview.id)/info") }

    public func file(_ version: Made.Version, of preview: PreviewID) -> URLRequest { request("preview/\(preview.id)/\(version.file)") }

    /// The fingerprint ties the answer to the exact file that was on screen.
    public func answer(_ preview: PreviewID, version: Int, sha256: String, approved: Bool) -> URLRequest {
        request("preview/\(preview.id)/answer", ["version": version, "sha256": sha256, "answer": approved ? "approved" : "discarded"])
    }

    /// The preview and version a page shows, if it's one of Ari's.
    public func preview(in url: URL?) -> (id: PreviewID, version: Int?)? {
        guard let url, url.scheme == "http", url.host == host, url.port == port, url.pathComponents.count == 3, let id = PreviewID("preview/" + url.lastPathComponent),
              url.path == "/preview/" + id.id else { return nil }
        let version = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        return (id, version.flatMap { Int($0) })
    }

    /// Something shared from another app: a link or text, or a file with its name.
    public func share(_ data: Data, name: String? = nil) -> URLRequest {
        var request = request("share")
        if let name {
            var parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            parts.queryItems = [URLQueryItem(name: "name", value: name)]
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

/// A message from Ari. `open` is a chat's ID, "preview/<id>", or empty.
public struct Notice: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let message: String
    public let open: String
    public let at: Int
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
public struct Made: Decodable, Equatable, Sendable {
    public struct Version: Decodable, Equatable, Sendable {
        public let file: String
        public let sha256: String
        public let answer: String?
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
