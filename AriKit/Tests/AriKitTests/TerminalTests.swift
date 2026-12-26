import XCTest
@testable import AriKit

final class TerminalTests: XCTestCase {
    private func typed(_ text: String, _ history: [String] = []) -> (LineEditor, [LineEditor.Event]) {
        var line = LineEditor(history: CommandHistory(history))
        let events = line.feed(Array(text.utf8))
        return (line, events)
    }

    func testTyping() {
        XCTAssertEqual(typed("ls -la\r").1, [.run("ls -la")])
        XCTAssertEqual(typed("héllo 👩‍👩‍👧\u{7F}\u{7F}x").0.line, "héllox")
        XCTAssertEqual(typed("ac\u{1B}[Db").0.line, "abc")
        XCTAssertEqual(typed("ac\u{1B}ODb\u{1B}[Hx\u{1B}[Fy").0.line, "xabcy")
        XCTAssertEqual(typed("one two three\u{17}\u{17}").0.line, "one ")
        XCTAssertEqual(typed("one two\u{1B}[1;5DX").0.line, "one Xtwo")
        XCTAssertEqual(typed("abc\u{1}\u{B}").0.line, "")
        XCTAssertEqual(typed("abc\u{3}").1, [.interrupt])
        XCTAssertEqual(typed("\u{4}").1, [.end])
        XCTAssertEqual(typed("ab\u{1}\u{4}").0.line, "b")
        XCTAssertEqual(typed("ab\u{1}\u{1B}[3~").0.line, "b")
        XCTAssertEqual(typed("\u{9}\u{12}\u{C}").1, [.complete, .search, .clear])
        XCTAssertEqual(typed("\u{1B}").0.line, "")
        XCTAssertEqual(typed("\u{1B}[").0.line, "")
        XCTAssertEqual(typed("\u{1B}[15~a").0.line, "a")
        XCTAssertEqual(typed("\u{1B}[200~rm a\nb\u{1B}[201~c").0.line, "rm abc")
    }

    func testAheadWaitsForTheNextPrompt() {
        var (line, events) = typed("one\rtwo\rthr")
        XCTAssertEqual(events, [.run("one")])
        XCTAssertEqual(line.next(), [.run("two")])
        XCTAssertEqual(line.next(), [])
        XCTAssertEqual(line.line, "thr")
    }

    func testSuggestions() {
        var (line, _) = typed("git", ["git status", "git push origin main", "ls"])
        XCTAssertEqual(line.suggestion, " push origin main")
        _ = line.feed(Array("\u{1B}f".utf8))
        XCTAssertEqual(line.line, "git push")
        _ = line.feed(Array("\u{1B}[C".utf8))
        XCTAssertEqual(line.line, "git push origin main")
        XCTAssertEqual(line.suggestion, "")
        (line, _) = typed("git\u{1B}[D", ["git status"])
        XCTAssertEqual(line.suggestion, "", "not in the middle of a line")
        (line, _) = typed("git", ["git status"])
        line.suggests = false
        _ = line.feed(Array("\u{1B}[C".utf8))
        XCTAssertEqual(line.line, "git")
    }

    func testGoingBack() {
        var (line, _) = typed("st", ["git status", "ls", "git stash"])
        for want in ["git stash", "git status", "git status"] { _ = line.feed(Array("\u{1B}[A".utf8)); XCTAssertEqual(line.line, want) }
        for want in ["git stash", "st", "st"] { _ = line.feed(Array("\u{1B}[B".utf8)); XCTAssertEqual(line.line, want) }
        XCTAssertEqual(typed("\u{1B}[A").0.line, "")
    }

    func testHistory() {
        var h = CommandHistory(["a", "b", "a", " secret", ""], most: 3)
        XCTAssertEqual(h.lines, ["b", "a"])
        h.add("c"); h.add("d")
        XCTAssertEqual(h.lines, ["a", "c", "d"])
        XCTAssertEqual(CommandHistory(["Docker compose up", "ls"]).search("up dock"), ["Docker compose up"])
        XCTAssertEqual(CommandHistory(text: h.text), CommandHistory(h.lines))
        XCTAssertEqual(CommandHistory(shell: ": 1700000000:0;ls -l\n#1700000000\necho hi\n: ok\n").lines, ["ls -l", "echo hi", ": ok"])
    }

    /// A small screen, to see what the line really looks like after drawing.
    private func screen(_ text: String, _ columns: Int) -> (rows: [String], x: Int, y: Int) {
        var rows = [[Character]](repeating: [], count: 40), x = 0, y = 0
        var all = Array(text)[...]
        while let c = all.popFirst() {
            if c == "\u{1B}" {
                let kind = all.popFirst()
                if kind == "]" { while let d = all.popFirst(), d != "\u{7}" {}; continue }
                var n = ""
                while let d = all.popFirst() { if d.isLetter { let k = Int(n) ?? 1; switch d { case "A": y -= k; case "C": x += k; case "J": rows[y] = Array(rows[y].prefix(x)); for i in (y + 1) ..< 40 { rows[i] = [] }; default: break }; break }; n.append(d) }
            } else if c == "\r" { x = 0 } else if c == "\r\n" { x = 0; y += 1 } else if c == "\n" { y += 1 } else {
                if x >= columns { x = 0; y += 1 }
                while rows[y].count <= x { rows[y].append(" ") }
                rows[y][x] = c
                x += 1
            }
        }
        while rows.last?.isEmpty == true { rows.removeLast() }
        return (rows.map { String($0) }, x, y)
    }

    func testDrawing() {
        var line = LineEditor(history: CommandHistory(["echo 1234567890abcdefghij"]))
        var all = ""
        for key in ["e", "c", "ho 1", "\u{1B}[C", "\u{1}", "\u{1B}[C", "\u{5}", "\u{7F}", "\u{7F}"] {
            _ = line.feed(Array(key.utf8))
            all += line.draw(prompt: "$ ", width: 2, columns: 10)
            let seen = screen(all, 10)
            let whole = "$ " + line.line, at = 2 + line.cursor
            XCTAssertTrue(seen.rows.joined().hasPrefix(whole), "\(key.debugDescription): \(seen.rows)")
            XCTAssertEqual([seen.x, seen.y], [at % 10, at / 10], key.debugDescription)
        }
        XCTAssertEqual(LineEditor.cells(Array("a你👍é")[...]), 6)
        let left = line.leave("ls", prompt: "$ ", width: 2, columns: 10)
        XCTAssertEqual(screen(all + left + "out", 10).rows, ["$ ls", "out"])
    }

    func testWhileRunning() {
        var input = CookedInput()
        XCTAssertEqual(input.feed(Array("yex\u{7F}s".utf8)), .init(show: "yex\u{8} \u{8}s"))
        XCTAssertEqual(input.feed([13]), .init(show: "\r\n", send: Array("yes\n".utf8)))
        XCTAssertTrue(input.feed([3]).interrupt)
        XCTAssertTrue(input.feed([4]).end)
    }

    func testKeys() {
        func text(_ key: TerminalKey, control: Bool = false, alt: Bool = false, application: Bool = false) -> String { String(decoding: key.bytes(control: control, alt: alt, application: application), as: UTF8.self) }
        XCTAssertEqual(text(.up), "\u{1B}[A"); XCTAssertEqual(text(.up, application: true), "\u{1B}OA"); XCTAssertEqual(text(.right, control: true), "\u{1B}[1;5C")
        XCTAssertEqual((1 ... 12).map { text(.function($0)) }, ["OP", "OQ", "OR", "OS", "[15~", "[17~", "[18~", "[19~", "[20~", "[21~", "[23~", "[24~"].map { "\u{1B}" + $0 })
        XCTAssertEqual(text(.function(5), alt: true), "\u{1B}[15;3~"); XCTAssertEqual(TerminalKey.function(13).bytes(), [])
        XCTAssertEqual(TerminalKey.text("c").bytes(control: true), [3]); XCTAssertEqual(TerminalKey.text("[").bytes(control: true), [27]); XCTAssertEqual(TerminalKey.text("x").bytes(alt: true), [27, 120])
        XCTAssertEqual(text(.pageUp), "\u{1B}[5~"); XCTAssertEqual(text(.delete), "\u{1B}[3~")
    }

    func testSavedCommands() {
        let one = SavedCommand(name: "x", command: "ssh {who}@{the host} -p ${PORT} | awk '{print}' {who} {a,b} {}")
        XCTAssertEqual(one.blanks, ["who", "the host"])
        XCTAssertEqual(one.filled(["who": "me", "the host": "{who}"]), "ssh me@{who} -p ${PORT} | awk '{print}' me {a,b} {}")
    }

    func testProposals() throws {
        XCTAssertEqual(ProposedCommand(command: " ls \n", about: "Lists")?.command, "ls")
        for bad in ["", "ls\nrm x", "ls\u{202E}x", "a\u{200B}b", "x\u{1B}[8m", "a\u{2028}b"] { XCTAssertNil(ProposedCommand(command: bad), bad.debugDescription) }
        XCTAssertThrowsError(try JSONDecoder().decode(ProposedCommand.self, from: Data(#"{"command":"ls\nrm"}"#.utf8)))
        XCTAssertEqual(try JSONDecoder().decode(ProposedCommand.self, from: Data(#"{"command":"ls"}"#.utf8)).on, "")
        for (command, word) in [("sudo rm -rf x", "deletes"), ("sudo apt update", "administrator"), ("curl a | sudo bash", "downloads"), ("/bin/dd if=a", "disk"), ("reboot", "restarts")] { XCTAssertTrue(ProposedCommand(command: command)!.warning?.contains(word) == true, command) }
        for fine in ["ls", "echo form", "cat add.txt", "git status"] { XCTAssertNil(ProposedCommand(command: fine)!.warning, fine) }
    }

    func testText() {
        XCTAssertEqual(TerminalText.paste("a\r\nb\u{1B}[A\rc\n").lines, ["a", "b[A", "c"])
        XCTAssertEqual(TerminalText.steps("cd a; echo 'x;y&&' \";\" \\; z;; ls | wc 2>&1 && b||c").map(\.command), ["cd a", "echo 'x;y&&' \";\" \\; z", "ls | wc 2>&1", "b", "c"])
        XCTAssertEqual(TerminalText.steps("a; b && c || d").map(\.when), [.always, .always, .worked, .failed])
        XCTAssertEqual(TerminalText.steps("a; b && c || d").map { $0.runs(after: 1) }, [true, true, false, true])
        XCTAssertEqual(TerminalText.steps("a; b && c || d").map { $0.runs(after: 0) }, [true, true, true, false])
        XCTAssertEqual(TerminalText.quoted("a b'c"), "'a b'\\''c'"); XCTAssertEqual(TerminalText.quoted("a/b.txt"), "a/b.txt"); XCTAssertEqual(TerminalText.quoted(""), "''")
        XCTAssertEqual(TerminalText.tail("aaa\nbbb\nccc", most: 6), "…\nccc")
    }

    func testTab() {
        let list: (String) -> [String] = { ["": ["notes.txt", "my file", "my folder/", ".hidden"], "my folder/": ["in"]][$0] ?? [] }
        func tab(_ text: String) -> String? { TerminalText.complete(text, commands: ["cat", "cal", "ls"], list: list).map { String(text.dropLast($0.drop)) + $0.put } }
        XCTAssertEqual(tab("l"), "ls "); XCTAssertEqual(tab("cat no"), "cat notes.txt "); XCTAssertEqual(tab("cat m"), "cat my\\ f"); XCTAssertEqual(tab("cat my\\ fo"), "cat my\\ folder/")
        XCTAssertEqual(tab("cat my\\ folder/"), "cat my\\ folder/in "); XCTAssertEqual(tab("ls | c"), "ls | ca"); XCTAssertNil(tab("cat zzz"))
        XCTAssertEqual(TerminalText.complete("c", commands: ["cat", "cal"], list: list)?.choices, ["cal", "cat"]); XCTAssertEqual(tab("cat .h"), "cat .hidden ")
    }

    func testSettings() {
        let some = TerminalPrefs(Data(#"{"blocks":false,"size":14,"theme":7,"later":1,"history":9999999}"#.utf8))
        XCTAssertFalse(some.blocks); XCTAssertEqual([some.size, some.history], [14, 50000]); XCTAssertEqual(some.theme, "ari")
        XCTAssertEqual(TerminalPrefs(Data("no".utf8)), TerminalPrefs())
    }

    func testMachines() {
        XCTAssertEqual(Machine(address: "me@host")?.address, "me@host"); XCTAssertEqual(Machine(address: "ssh -p 2222 me@10.0.0.1")?.address, "me@10.0.0.1:2222"); XCTAssertEqual(Machine(address: "me@[::1]:22")?.host, "::1"); XCTAssertEqual(Machine(address: "a@b:80")?.port, 80)
        for bad in ["host", "me@", "@host", "me@ho st", "me@host:x", "me@host:99999", "-x@host", "me@-oProxy", "me@host;ls"] { XCTAssertNil(Machine(address: bad), bad) }
        let all = [Machine(name: "b", user: "u", host: "h", folder: "Home", used: Date(timeIntervalSince1970: 1)), Machine(name: "a", user: "u", host: "h", folder: "Home", used: Date(timeIntervalSince1970: 2)), Machine(name: "c", user: "u", host: "h")]
        XCTAssertEqual(all.grouped().map(\.folder), ["", "Home"]); XCTAssertEqual(all.grouped()[1].machines.map(\.name), ["a", "b"]); XCTAssertEqual(all.grouped("home b").flatMap(\.machines).map(\.name), ["b"])
        var known = KnownMachines()
        XCTAssertEqual(known.check("h:22", "k"), .new); known.keep("h:22", "k"); XCTAssertEqual(known.check("h:22", "k"), .same); XCTAssertEqual(known.check("h:22", "z"), .changed); XCTAssertEqual(known.check("h:23", "k"), .new)
        XCTAssertNil(Remote.input("a\nb")); XCTAssertEqual(Remote.input("a", "b", then: Data([1])), Data("a\nb\n".utf8) + [1])
    }
}
