import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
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

private func json(_ request: URLRequest) throws -> [String: Any] {
    let sent = try #require(request.httpBody)
    return try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
}

@Test func asksTheServer() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let old = home.talk(in: chat)
    #expect(old.url?.absoluteString == "http://192.168.2.9:8112/call" && old.httpMethod == "POST")
    #expect(old.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
    #expect(try body(old) == ["chat": chat])
    #expect(try body(home.talk(in: nil)) == [:])
    #expect(home.openApprovals.httpMethod == "GET" && home.openApprovals.httpBody == nil)
    let push = try json(home.register(pushToken: Data([0x0a, 0xff])))
    #expect(push["push"] as? String == "0aff" && push["notices"] as? Bool == true)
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

@Test func sendsFromShortcuts() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)")), sent = home.send("I'm home")
    #expect(sent.url?.path == "/send" && sent.httpMethod == "POST" && sent.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
    #expect(try body(sent) == ["text": "I'm home"])
}

@Test func remindsAndWakes() throws {
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.dateFormat = "yyyy-MM-dd HH:mm"
    let six = try #require(clock.date(from: "2027-01-31 18:00"))
    #expect(Errand("remind/2027-01-31T18:00/Call%20Mom") == .remind("Call Mom", at: six))
    #expect(Errand("remind//Milk") == .remind("Milk", at: nil))
    #expect(Errand("alarm/2027-01-31T18:00/Up%2Fout") == .alarm("Up/out", at: six))
    for bad in ["alarm//Up", "remind/soon/x", "remind/2027-01-31T18:00/", "alarm/2027-13-31T07:00/x", "alarm/2027-01-31T07:00/a/b", "remind/2027-01-31T18:00/a b"] { #expect(Errand(bad) == nil, "\(bad)") }
}

@Test func opensPreviews() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let id = try #require(PreviewID("preview/21b783247316966e"))
    for bad in ["", "preview/", "preview/21B783247316966E", "preview/../../../../abc", "21b783247316966e", "preview/21b783247316966e/1"] { #expect(PreviewID(bad) == nil, "\(bad)") }
    let page = home.page(of: id, version: 2)
    #expect(page.absoluteString == "http://192.168.2.9:8112/preview/21b783247316966e?v=2&in=app")
    #expect(home.preview(in: page)?.id == id && home.preview(in: page)?.version == 2)
    #expect(home.preview(in: URL(string: "http://192.168.2.9:8112/preview/21b783247316966e"))?.version == nil)
    for bad in ["http://evil.example:8112/preview/21b783247316966e", "http://192.168.2.9:3000/preview/21b783247316966e", "http://192.168.2.9:8112/other/21b783247316966e"] {
        #expect(home.preview(in: URL(string: bad)) == nil, "\(bad)")
    }
    let tapped = try #require(URL(string: "http://192.168.2.9:8112/preview/21b783247316966e?v=2#at=10,-20,300,200"))
    #expect(home.preview(in: tapped)?.id == id && home.preview(in: tapped)?.version == 2 && Home.place(in: tapped) == CGRect(x: 10, y: -20, width: 300, height: 200))
    for bad in ["", "#at=", "#at=1,2,3", "#at=1,2,0,4", "#at=1,2,3,99999", "#at=a,b,c,d", "#x"] { #expect(Home.place(in: try #require(URL(string: "http://a/b" + bad))) == nil, "\(bad)") }
    for good in ["data:image/png;base64,AA", "blob:http://192.168.2.9:3000/x", "http://192.168.2.9:3000/api/v1/files/x", "http://192.168.2.9:8112/preview/x/download"] { #expect(home.mayDownload(try #require(URL(string: good))), "\(good)") }
    for bad in ["https://evil.example/x", "http://192.168.2.9:22/x", "http://192.168.2.10:3000/x", "file:///etc/x"] { #expect(!home.mayDownload(try #require(URL(string: bad))), "\(bad)") }
    let info = try JSONDecoder().decode(Made.self, from: Data(#"{"title":"Boat","versions":[{"file":"1.png","sha256":"ab","at":1,"answer":null}]}"#.utf8))
    #expect(info.versions[0].answer == nil)
    #expect(home.file(info.versions[0], of: id).url?.path == "/preview/21b783247316966e/1.png")
    let answer = try json(home.answer(id, version: 1, sha256: "ab", approved: false))
    #expect(answer["version"] as? Int == 1 && answer["sha256"] as? String == "ab" && answer["answer"] as? String == "discarded")
}

@Test func sharesThings() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let board = home.circled(Data([1, 2]), on: "p1", note: "too \"thin\"")
    #expect(board.httpMethod == "POST" && board.url?.path == "/circled" && board.timeoutInterval == 60 && home.everyBoard.httpMethod == "GET")
    #expect((try? JSONSerialization.jsonObject(with: board.httpBody!)) as? [String: String] == ["project": "p1", "note": "too \"thin\"", "picture": "AQI="])
    let file = home.courseFile(Data([1]), name: "week 1&2.pdf", in: "c1")
    #expect(file.httpMethod == "POST" && file.url?.absoluteString == "http://192.168.2.9:8112/dashboard/studio/file?id=c1&name=week%201%262.pdf" && file.httpBody == Data([1]) && file.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
    #expect(home.study.absoluteString == "http://192.168.2.9:8112/dashboard/study/" && home.everyCourse.url?.path == "/dashboard/study/names")
    let link = home.share(Data("https://example.com".utf8))
    #expect(link.url?.absoluteString == "http://192.168.2.9:8112/share" && link.httpMethod == "POST" && link.httpBody == Data("https://example.com".utf8))
    #expect(home.share(Data([1]), name: "a b&c.pdf").url?.absoluteString == "http://192.168.2.9:8112/share?name=a%20b%26c.pdf")
    #expect(home.share(Data([1]), name: "a.pdf", to: "c1").url?.query == "name=a.pdf&chat=c1" && home.share(Data([1]), to: "c1").url?.query == "chat=c1" && home.share(Data([1]), in: "f1").url?.query == "folder=f1")
    #expect(home.share(Data([1]), name: "a b&c.pdf").value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
}

@Test func typesAndClears() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let id = try #require(PreviewID("preview/21b783247316966e"))
    let change = home.change(id, version: 2, to: "make it red")
    #expect(change.url?.path == "/preview/21b783247316966e/change" && change.httpMethod == "POST")
    #expect(try json(change)["text"] as? String == "make it red" && json(change)["version"] as? Int == 2)
    #expect(home.thumbnail(of: id).url?.path == "/preview/21b783247316966e/thumb")
    let notices = try JSONDecoder().decode([Notice].self, from: Data(#"[{"id":"a","title":"t","message":"m","open":"","at":1}]"#.utf8))
    #expect(try json(home.clear(notices))["ids"] as? [String] == ["a"])
    let kinds = try JSONDecoder().decode([Notice].self, from: Data(#"[{"id":"a","title":"t","message":"m","open":"","at":1,"kind":"shared"},{"id":"b","title":"t","message":"m","open":"","at":1,"kind":"new one"},{"id":"c","title":"t","message":"m","open":"","at":1,"kind":"agents"}]"#.utf8))
    #expect((notices + kinds).map(\.about) == [.messages, .shared, .messages, .agents])
    #expect(home.desktop.absoluteString == "http://192.168.2.9:8112/desktop/" && home.dashboard.path.hasPrefix("/dashboard"))
    #expect(try json(home.attachToDesktop("c1"))["id"] as? String == "c1" && json(home.attachToDesktop(nil))["id"] is NSNull)
    #expect(try JSONDecoder().decode(DesktopChat.self, from: Data(#"{"id":null,"title":"New chat"}"#.utf8)).id == nil && home.desktopChat.httpMethod != "POST")
    let made = try JSONDecoder().decode(Made.self, from: Data(#"{"title":"Boat","versions":[],"making":"being made"}"#.utf8))
    #expect(made.isBeingMade)
    let part = try JSONDecoder().decode(Made.Version.self, from: Data(#"{"file":"2.glb","sha256":"x","answer":null,"size":[1,2,3]}"#.utf8))
    #expect(part.isPart && home.file(part, of: id).url?.lastPathComponent == "2.stl")
}

@Test func runsErrands() throws {
    let google = "https://www.google.com/maps/dir/?api=1&destination=CN%20Tower%20%26%20Co&travelmode="
    #expect(Errand("maps/google/driving/CN%20Tower%20%26%20Co") == .map(URL(string: google + "driving")!))
    #expect(Errand("maps/google/cycling/CN%20Tower%20%26%20Co") == .map(URL(string: google + "bicycling")!))
    #expect(Errand("maps/apple/walking/Union") == .map(URL(string: "https://maps.apple.com/directions?destination=Union&mode=walking")!))
    #expect(Errand("text/Mom/On%20my%20way%2C%20%C3%A9%2F") == .text(to: "Mom", message: "On my way, é/") && Errand("text//hi") == .text(to: "", message: "hi"))
    for bad in ["", "errand", "maps/google/driving/", "maps/evil/driving/x", "maps/google/flying/x", "maps/google/driving/a&b=c", "text/Mom/", "text/Mom/a b", "text/a/b/c", "text/a/%FF", "preview/21b783247316966e"] {
        #expect(Errand(bad) == nil, "\(bad)")
    }
}

@Test func signsInItsPages() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    let cookie = try #require(home.cookie(JSONDecoder().decode(Session.self, from: Data(#"{"session":"abc"}"#.utf8))))
    #expect(cookie.name == "ari" && cookie.value == "abc" && cookie.domain == "192.168.2.9" && cookie.path == "/")
    #expect(home.session.url?.path == "/session" && home.session.httpMethod == "POST" && home.ring.url?.path == "/ring" && home.ring.httpMethod == "POST")
    #expect(home.share(nil, name: "a.mov").httpBody == nil)
}

@Test func callsRepliesAndAgents() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.9:8112&key=\(key)"))
    #expect(try json(home.talk(in: chat, rang: true))["rang"] as? Bool == true && json(home.talk(in: chat))["rang"] == nil)
    #expect(try json(home.register(callToken: Data([0x0a, 0xff])))["voip"] as? String == "0aff")
    #expect(try json(home.clear(notice: "n1"))["ids"] as? [String] == ["n1"])
    let reply = home.reply(in: chat, "yes")
    #expect(try reply.url?.path == "/reply" && body(reply) == ["id": chat, "text": "yes"])
    #expect(try body(home.follow("a1", pushToken: Data([1]))) == ["id": "a1", "token": "01"] && home.stop("a1").url?.path == "/dashboard/stop")
    let agents = try JSONDecoder().decode([Working].self, from: Data(#"[{"id":"a","name":"Opus","what":"x","doing":"Reading","since":5,"chat":null}]"#.utf8))
    #expect(agents[0].chat == nil && agents[0].doing == "Reading")
    #expect(Home.chat(inLink: URL(string: "ari://chat/\(chat)")!) == chat)
    for bad in ["ari://pair?host=1", "ari://chat/x", "https://chat/\(chat)"] { #expect(Home.chat(inLink: URL(string: bad)!) == nil, "\(bad)") }
}

@Test func arrangesTheBar() {
    var bar = BarLayout()
    #expect(bar.bar == [.studio, .study] && !bar.full && BarLayout(rawValue: bar.rawValue) == bar)
    bar.move(.terminal, to: .bar)
    let three = bar
    bar.move(.library, to: .bar)   // full
    #expect(bar == three && bar.bar == [.studio, .study, .terminal] && bar.full && BarLayout(rawValue: bar.rawValue) == bar)
    bar.move(.studio, to: .more)
    bar.move(.library, to: .bar)
    #expect(bar.rawValue == "study terminal library|desktop agents translate settings studio|scheduled notes archive|7")
    let before = bar
    bar.order(.bar, [.studio, .study, .library])   // nothing gets lost or doubled
    #expect(bar == before)
    bar.order(.bar, [.library, .study, .terminal])
    #expect(bar.bar == [.library, .study, .terminal])
    for item in bar.more { bar.move(item, to: .list) }   // Tools can be empty: it goes from the bar then
    #expect(bar.more.isEmpty && BarLayout(rawValue: bar.rawValue) == bar)
    // what older builds kept: what they came with becomes what this one comes with
    for old in ["studio study terminal desktop|settings translate|inbox dashboard agents scheduled library notes archive|6", "studio terminal desktop settings translate||inbox dashboard study scheduled library notes archive|5", "studio terminal desktop settings|translate|inbox dashboard study scheduled library notes archive"] {
        #expect(BarLayout(rawValue: old) == BarLayout(), "\(old)")
    }
    let own = BarLayout(rawValue: "notes library studio study|scheduled settings|inbox translate archive dashboard agents terminal desktop|6")   // the rest stays where it was put
    #expect(own.bar == [.notes, .library, .studio] && own.more == [.study, .desktop, .terminal, .agents, .settings, .scheduled] && own.list == [.translate, .archive])
    for odd in ["", "|", "||", "mark translate translate inbox study desktop settings|translate|notes notes x", "a|b|c|d", "studio terminal desktop settings translate|study||5", "|||6", "|||7", "studio study|desktop terminal agents dashboard inbox translate settings|scheduled library notes archive|7", "studio||study|7", "studio study notes library archive|||7"] {
        let layout = BarLayout(rawValue: odd), all = BarLayout.Place.allCases.flatMap { layout[$0] }
        #expect(all.count == BarItem.allCases.count && Set(all).count == all.count && layout.bar.count <= BarLayout.most && BarLayout(rawValue: layout.rawValue) == layout, "\(odd)")
    }
}

@Test func ownChatScreen() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.243:8112&key=\(key)")), id = "0d5c1f4e-1111-4222-8333-444455556666"
    #expect(home.ownChat(id).absoluteString == "http://192.168.2.243:3000/ari/#\(id)" && home.ownChat("x/../y").absoluteString == "http://192.168.2.243:3000/ari/#")
    #expect(home.isChats(home.ownChats) && home.isChats(home.chat(id)))
    for other in ["http://192.168.2.243:8112/dashboard/studio/", "http://evil.example:3000/ari/", "https://192.168.2.243:3000/"] { #expect(!home.isChats(URL(string: other)!), "\(other)") }
    #expect(!home.isChats(nil))
}

@Test func onlyTheChatsPageUnlocks() throws {
    let home = try #require(Home(link: "ari://pair?host=192.168.2.243:8112&key=\(key)"))
    #expect(home.isUnlock(URL(string: "http://192.168.2.243:3000/ari/unlock")!))
    for bad in ["http://192.168.2.243:8112/ari/unlock", "https://evil.example/ari/unlock", "http://192.168.2.243:3000/c/ari/unlock"] { #expect(!home.isUnlock(URL(string: bad)!), "\(bad)") }
}

@Test func drawsCommits() throws {
    let got = try JSONDecoder().decode(Commits.self, from: Data(#"{"days": [{"date": "2026-12-24", "count": 1}, {"date": "2026-12-25", "count": 16}], "today": 16, "week": 17, "year": 753, "streak": 2}"#.utf8))
    #expect(got.weeks(2) == [[0, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 1, 4]] && got.today == 16)
    #expect(Commits(days: (0 ..< 30).map { Commits.Day(date: "", count: $0) }, today: 0, week: 0, streak: 0).weeks(2).flatMap { $0 }.count == 14)
}

@Test func aCommandFromAChat() {
    guard case .command(let command)? = Errand("command/NAS/sudo%20systemctl%20restart%20nginx/Restarts%20it.") else { Issue.record("not a command"); return }
    #expect(command.on == "NAS" && command.command == "sudo systemctl restart nginx" && command.about == "Restarts it.")
    #expect(Errand("command//ls%0Arm%20x/Lists") == nil && Errand("command/a/%E2%80%AEls/x") == nil)
    let answer = try? JSONDecoder().decode(TerminalAnswer.self, from: Data(#"{"say":"Look.","command":{"command":"ls\nrm x"}}"#.utf8))
    #expect(answer?.say == "Look." && answer?.command == nil)
}

@Test func widgetsReadTheDashboard() throws {
    let got = try JSONDecoder().decode(Board.self, from: Data(#"{"now": 1, "full": 80, "missing": [], "server": [], "agents": [{"name": "Neon", "what": "Fix it", "doing": "", "since": 5, "chat": "", "stop": "a", "asking": true}, {"name": "Claude Code", "what": "ari", "doing": "", "since": 5, "idle": true, "chat": ""}], "limits": [{"name": "Claude", "why": "", "windows": [{"label": "5h", "percent": 0, "resets": null, "unit": null}, {"label": "weekly", "percent": 34.8, "resets": 9.5}]}, {"name": "Vibe", "why": "", "windows": []}, {"name": "Google", "why": "", "windows": [{"label": "5h", "percent": 80}]}]}"#.utf8))
    #expect(got.busy.map(\.name) == ["Neon"] && got.busy[0].asking == true)
    #expect(got.plans(nil).map(\.name) == ["Google", "Claude"] && got.plans("Claude").map { $0.top?.label } == ["weekly"] && got.plans("Gone").count == 2)
    #expect(got.low(got.limits[2].windows[0]) && !got.low(got.limits[0].windows[1]))
    let saved = try JSONDecoder().decode(Saved.self, from: Data(#"{"repos": 6, "totals": {"runs": 28, "passed": 24, "pass_rate": 85}, "savings": {"tokens": {"delegated": 3521070}, "money": {"usd": null, "reason": "x"}}}"#.utf8))
    #expect(saved == Saved(tokens: 3_521_070, runs: 28, rate: 85) && Saved.short(saved.tokens) == "3.5M")
    #expect(try JSONDecoder().decode(Saved.self, from: Data(#"{"totals": null, "savings": null}"#.utf8)) == Saved(tokens: 0, runs: 0, rate: 0))
    #expect([0, 999, 1000, 999_499, 999_500, 2_000_000_000].map(Saved.short) == ["0", "999", "1K", "999K", "1.0M", "2.0B"])
}

@Test func widgetsSayWhatNeedsYou() throws {
    let id = "0d5c1f4e-1111-4222-8333-444455556666"
    let got = try JSONDecoder().decode(News.self, from: Data(#"{"needs": [{"title": "Push", "about": "Needs your OK", "where": "inbox"}, {"title": "Fix it", "about": "x", "chat": "\#(id)"}, {"title": "2 branches", "about": "x", "where": "handoff"}, {"title": "Brief", "about": "x", "chat": "", "where": "scheduled"}], "coming": [{"name": "Brief", "at": 5}], "missing": [], "parts": ["needs"], "plans": 3}"#.utf8))
    #expect(got.needs.map(\.link.absoluteString) == ["ari://inbox", "ari://chat/\(id)", "ari://dashboard/handoff", "ari://dashboard/now"] && got.coming == [.init(name: "Brief", at: 5)])
}

@Test func widgetsOpenATab() throws {
    let tab = { (link: String) in Home.dashboard(inLink: URL(string: link)!) }
    #expect(tab("ari://dashboard/usage") == "usage" && tab("ari://dashboard") == "now" && tab("ari://dashboard/x") == "now")
    #expect(tab("ari://inbox") == nil && tab("https://dashboard/usage") == nil)
    let home = try #require(Home(link: "ari://pair?host=192.168.2.243:8112&key=\(key)"))
    #expect(home.board.url?.absoluteString == "http://192.168.2.243:8112/dashboard/data?fresh" && home.saved.timeoutInterval == 20)
}
