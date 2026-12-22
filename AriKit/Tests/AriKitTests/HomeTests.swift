import Foundation
import Testing

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@testable import AriKit

private let key = String(repeating: "k", count: 43)

@Test func readsAPairingLink() throws {
    let home = try #require(Home(link: " ari://pair?host=192.168.2.9:8112&key=\(key)\n"))
    #expect(home.host == "192.168.2.9" && home.port == 8112 && home.key == key)
    #expect(try JSONDecoder().decode(Home.self, from: JSONEncoder().encode(home)) == home)
}

@Test(arguments: [
    "", "hello", "https://pair?host=192.168.2.9:8112&key=\(key)", "ari://other?host=192.168.2.9:8112&key=\(key)",
    "ari://pair?host=192.168.2.9&key=\(key)", "ari://pair?host=192.168.2.9:0&key=\(key)", "ari://pair?host=192.168.2.9:99999&key=\(key)",
    "ari://pair?host=8.8.8.8:8112&key=\(key)", "ari://pair?host=evil.example:8112&key=\(key)", "ari://pair?host=192.168.2:8112&key=\(key)",
    "ari://pair?host=192.168.2.9.evil.example:8112&key=\(key)", "ari://pair?host=10.0.0.1@evil.example:80&key=\(key)",
    "ari://pair?host=192.168.2.9:8112&key=short", "ari://pair?host=192.168.2.9:8112&key=\(key)%0D%0AX:1", "ari://pair?host=192.168.2.9:8112",
])
func refusesABadLink(link: String) { #expect(Home(link: link) == nil) }

@Test func knowsPrivateAddresses() {
    for a in ["10.1.2.3", "192.168.0.1", "172.16.0.1", "172.31.255.255"] { #expect(Home.isPrivate(a), "\(a)") }
    for a in ["172.15.0.1", "172.32.0.1", "127.0.0.1", "1.10.0.1", "10.0.0.256", "10.0.0", "10.0.0.0.1", "+10.0.0.1", "10..0.1"] { #expect(!Home.isPrivate(a), "\(a)") }
}

@Test func readsTheAnswer() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let good = Data(#"{"url":"ws://192.168.2.9:7880","token":"t"}"#.utf8)
    #expect(try home.ticket(status: 200, body: good) == Ticket(url: "ws://192.168.2.9:7880", token: "t"))
    #expect(throws: CallProblem.notPaired) { try home.ticket(status: 401, body: Data()) }
    #expect(throws: CallProblem.noChat) { try home.ticket(status: 404, body: Data()) }
    #expect(throws: CallProblem.starting) { try home.ticket(status: 503, body: Data()) }
    #expect(throws: CallProblem.oddAnswer) { try home.ticket(status: 500, body: good) }
    #expect(throws: CallProblem.oddAnswer) { try home.ticket(status: 200, body: Data("x".utf8)) }
    #expect(throws: CallProblem.oddAnswer, "sent somewhere else") { try home.ticket(status: 200, body: Data(#"{"url":"ws://8.8.8.8:7880","token":"t"}"#.utf8)) }
}

private let chat = "33b2d411-20eb-456a-b32d-16bf43a38633"

private func body(_ request: URLRequest) throws -> [String: String] { try JSONDecoder().decode([String: String].self, from: #require(request.httpBody)) }

@Test func asksTheServer() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let old = home.talk(in: chat)
    #expect(old.url?.absoluteString == "http://192.168.2.9:8112/call" && old.httpMethod == "POST")
    #expect(old.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
    #expect(try body(old) == ["chat": chat])
    #expect(try body(home.talk(in: nil)) == [:])
    #expect(home.openApprovals.httpMethod == "GET" && home.openApprovals.httpBody == nil)
    #expect(try body(home.register(pushToken: Data([0x0a, 0xff]))) == ["push": "0aff"])
}

@Test func findsTheOpenChat() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    #expect(home.chatID(in: home.chat(chat)) == chat)
    #expect(home.chatID(in: URL(string: "http://192.168.2.9:3000/c/\(chat)?models=x")) == chat)
    for other in ["http://192.168.2.9:3000/", "http://192.168.2.9:3000/c/new", "http://192.168.2.9:3000/s/\(chat)", "http://evil.example:3000/c/\(chat)", "http://192.168.2.9:80/c/\(chat)"] {
        #expect(home.chatID(in: URL(string: other)) == nil, "\(other)")
    }
    #expect(home.chatID(in: nil) == nil)
}

@Test func answersApprovals() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let list = try JSONDecoder().decode([Approval].self, from: Data(#"[{"id":"q1","title":"Merge é?","text":"Into\nmain","at":5}]"#.utf8))
    #expect(String(decoding: list[0].signedText, as: UTF8.self) == "ari-approve\nq1\nMerge é?\nInto\nmain")
    #expect(try body(home.answer(list[0], signature: nil)) == ["id": "q1", "answer": "no"])
    #expect(try body(home.answer(list[0], signature: Data([1, 2]))) == ["id": "q1", "answer": "yes", "signature": "AQI="])
}
