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

    /// Asks for one call. The answer is a `Ticket`.
    public var callRequest: URLRequest {
        var request = URLRequest(url: URL(string: "http://\(host):\(port)/call")!, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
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
        case 503: throw CallProblem.starting
        default: throw CallProblem.oddAnswer
        }
    }
}

public struct Ticket: Decodable, Equatable, Sendable {
    public let url: String
    public let token: String
}

public enum CallProblem: Error, Equatable {
    case notPaired, starting, oddAnswer, unreachable, noMicrophone, dropped

    public var text: String {
        switch self {
        case .notPaired: "Ari doesn't know this phone. Pair it again."
        case .starting: "Ari is still starting. Try again in a few seconds."
        case .oddAnswer: "Ari's server gave an answer I didn't expect."
        case .unreachable: "Can't reach Ari. Is WireGuard on?"
        case .noMicrophone: "Ari can't hear you. Allow the microphone in Settings."
        case .dropped: "The call dropped."
        }
    }
}
