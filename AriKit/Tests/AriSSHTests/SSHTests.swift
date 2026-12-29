@testable import AriKit
@testable import AriSSH
import Crypto
import XCTest

/// Against a real sshd that listens on this machine only, for as long as the test runs. Skipped where there's no sshd, such as on a Mac's CI.
final class SSHTests: XCTestCase {
    private var place: URL!, server: Process!, port = 0
    private let key = P256.Signing.PrivateKey()

    override func setUpWithError() throws {
        guard FileManager.default.fileExists(atPath: "/usr/sbin/sshd") else { throw XCTSkip("no sshd") }
        place = FileManager.default.temporaryDirectory.appendingPathComponent("ari ssh \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try run("/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", place.path + "/host")
        try SSHKey(key).line("test").write(to: place.appendingPathComponent("keys"), atomically: true, encoding: .utf8)
        port = Int.random(in: 20000 ... 40000)
        try """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey "\(place.path)/host"
        AuthorizedKeysFile "\(place.path)/keys"
        StrictModes no
        UsePAM no
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PidFile none
        """.write(to: place.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
        server.arguments = ["-D", "-e", "-f", place.path + "/config"]
        server.standardError = FileHandle.nullDevice
        try server.run()
        Thread.sleep(forTimeInterval: 0.5)
    }

    override func tearDown() { server?.terminate(); if let place { try? FileManager.default.removeItem(at: place) } }

    private func run(_ what: String, _ arguments: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: what); p.arguments = arguments
        try p.run(); p.waitUntilExit()
    }

    private func open(_ key: P256.Signing.PrivateKey? = nil, trust: @escaping SSHLink.Trust = { _, _ in true }) async throws -> SSHLink {
        try await SSHLink.open(host: "127.0.0.1", port: port, user: NSUserName(), key: SSHKey(key ?? self.key), password: { _, _ in nil }, trust: trust)
    }

    private final class Heard: @unchecked Sendable {
        private let lock = NSLock(); private var all = ""
        var text: String { lock.withLock { all } }
        func add(_ b: [UInt8]) { lock.withLock { all += String(decoding: b, as: UTF8.self) } }
        func wait(for part: String) async -> Bool { for _ in 0 ..< 100 { if text.contains(part) { return true }; try? await Task.sleep(for: .milliseconds(50)) }; return false }
    }

    func testRunning() async throws {
        let seen = Heard(), link = try await open(trust: { key, print in seen.add(Array("\(key) \(print)".utf8)); return true })
        XCTAssertTrue(seen.text.hasPrefix("ssh-ed25519 ") && seen.text.contains("SHA256:"), seen.text)
        let answers = await link.answers()
        XCTAssertTrue(answers)
        do { _ = try await link.run("echo no >&2; exit 3"); XCTFail() } catch { XCTAssertEqual(error as? SSHProblem, .failed(3, "no\n")) }

        // A big file, with a name that would be a command if it could, and not over one that's there
        let data = Data((0 ..< 3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }), name = "a b'; touch pwned $(id) \\ \".bin", folder = place.path
        for want in [name, "2-" + name] {
            let to = try await link.run(Remote.upload, input: Remote.input(folder, name, then: data)!)
            XCTAssertEqual(String(decoding: to, as: UTF8.self), folder + "/" + want)
            let back = try await link.run(Remote.download, input: Remote.input(folder + "/" + want)!)
            XCTAssertEqual(back, data)
        }
        let list = Remote.files(try await link.run(Remote.list, input: Remote.input(folder)!))
        XCTAssertEqual(list?.folder, folder)
        XCTAssertEqual(list?.files.first { $0.name == name }, Remote.File(name: name, folder: false, size: data.count))
        XCTAssertFalse(list!.files.contains { $0.name == "pwned" })
        do { _ = try await link.run(Remote.list, input: Remote.input("/nowhere at all")!); XCTFail() } catch {}
        link.close()
        let after = await link.answers()
        XCTAssertFalse(after)
    }

    func testRefusals() async throws {
        do { _ = try await open(P256.Signing.PrivateKey()); XCTFail() } catch { XCTAssertEqual(error as? SSHProblem, .noPassword) }
        do { _ = try await open(trust: { _, _ in false }); XCTFail() } catch { XCTAssertEqual(error as? SSHProblem, .notTrusted) }
        port = 1
        do { _ = try await open(); XCTFail() } catch { guard case .unreachable = error as? SSHProblem else { return XCTFail("\(error)") } }
    }

    /// The connection drops while something runs, and it's still there afterwards.
    func testASessionThatSurvives() async throws {
        guard FileManager.default.fileExists(atPath: "/usr/bin/tmux") else { throw XCTSkip("no tmux") }
        let name = "test-\(UUID().uuidString.prefix(8))"
        var link = try await open()
        let one = Heard()
        let first = try await link.terminal(Remote.session(name), columns: 80, rows: 24, heard: one.add, ended: { _ in })
        try await Task.sleep(for: .seconds(1))
        first.send(Array("cd '\(place.path)'; for i in $(seq 1 60); do echo row-$i-end; done; X=kept\r".utf8))
        let ran = await one.wait(for: "row-60-end")
        XCTAssertTrue(ran, one.text)
        XCTAssertFalse(one.text.contains("\u{1B}[?1049h"), "tmux went to its own screen, so nothing scrolls back")
        let at = try await link.run(Remote.folder(of: name))
        XCTAssertEqual(String(decoding: at, as: UTF8.self).trimmingCharacters(in: .newlines), place.path)
        let mouse = try await link.run("tmux -L ari show -gv mouse")
        XCTAssertEqual(String(decoding: mouse, as: UTF8.self).trimmingCharacters(in: .newlines), "off", "a swipe would swallow what you type")
        link.close()

        link = try await open()
        let two = Heard()
        let second = try await link.terminal(Remote.session(name), columns: 100, rows: 30, heard: two.add, ended: { _ in })
        try await Task.sleep(for: .seconds(1))
        second.resize(columns: 90, rows: 20)
        second.send(Array("echo is-$X-$COLUMNS\r".utf8))
        let kept = await two.wait(for: "is-kept-90")
        XCTAssertTrue(kept, two.text)
        XCTAssertTrue(two.text.contains("row-3-end"), "what scrolled away comes back too")
        _ = try await link.run(Remote.end(name))
        link.close()
    }

    func testAPlainShellEnds() async throws {
        let link = try await open(), over = expectation(description: "ended"), heard = Heard()
        let shell = try await link.terminal(nil, columns: 80, rows: 24, heard: heard.add) { status in XCTAssertEqual(status, 4); over.fulfill() }
        shell.send(Array("exit 4\r".utf8))
        await fulfillment(of: [over], timeout: 8)
        link.close()
    }

    /// The way FreeBSD asks for a password. Needs a server that only takes that, so it runs where ARI_TEST_ASKS is "user:password:port".
    func testAPasswordItAsksFor() async throws {
        let given = (ProcessInfo.processInfo.environment["ARI_TEST_ASKS"] ?? "").split(separator: ":").map(String.init)
        guard given.count == 3, let port = Int(given[2]) else { throw XCTSkip("no such server") }
        func enter(_ key: SSHKey?, _ words: [String?]) async throws -> (SSHLink, [String]) {
            let asked = Heard(), left = Left(words)
            do {
                let link = try await SSHLink.open(host: "127.0.0.1", port: port, user: given[0], key: key, password: { again, asks in asked.add(Array("\(again) \(asks ?? "-")\n".utf8)); return left.next() }, trust: { _, _ in true })
                return (link, asked.text.split(separator: "\n").map(String.init))
            } catch { XCTAssertEqual(asked.text.split(separator: "\n").count, words.count, "\(error)"); throw error }
        }
        for key in [SSHKey(key), nil] {   // a key it doesn't know, and none
            let (link, asked) = try await enter(key, ["wrong", given[1]])
            XCTAssertEqual(asked, ["false -", "true -"])
            let who = try await link.run("id -un")
            XCTAssertEqual(String(decoding: who, as: UTF8.self), given[0] + "\n")
            link.close()
        }
        do { _ = try await enter(nil, ["wrong", "wrong", "wrong"]); XCTFail() } catch { XCTAssertEqual(error as? SSHProblem, .refused) }
        do { _ = try await enter(nil, [nil]); XCTFail() } catch { XCTAssertEqual(error as? SSHProblem, .refused) }
    }

    private final class Left: @unchecked Sendable {
        private let lock = NSLock(); private var words: [String?]
        init(_ words: [String?]) { self.words = words }
        func next() -> String? { lock.withLock { words.isEmpty ? nil : words.removeFirst() } }
    }
}
