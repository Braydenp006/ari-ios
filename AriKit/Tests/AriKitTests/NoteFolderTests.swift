import Foundation
import Testing

@testable import AriKit

private func folder() throws -> (NoteFolder, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ari-notes-\(UUID().uuidString)")
    for sub in ["Vault/Maths/Sketch.ink", "Vault/.ids", "Vault/Plain.ink"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(sub), withIntermediateDirectories: true) }
    for (at, text) in ["Vault/Maths/Limits.md": "one", "Vault/Shopping.md": "milk", "Vault/.ids/x.md": "hidden", "Vault/photo.jpg": "x", "Vault/Maths/Sketch.ink/Sketch.md": "read from ink", "Vault/Maths/Sketch.ink/page.log": "x", "secret.md": "outside"] {
        try Data(text.utf8).write(to: root.appendingPathComponent(at))
    }
    return (NoteFolder(root.appendingPathComponent("Vault")), root)
}

@Test func listsNotesOnly() throws {
    let (notes, root) = try folder()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(Set(notes.list().map(\.path)) == ["Maths/Limits.md", "Shopping.md", "Maths/Sketch.ink", "Plain.ink"])
    #expect(notes.list().filter(\.ink).count == 2 && notes.list().first { $0.path == "Maths/Limits.md" }?.name == "Limits")
}

@Test func readsAndWrites() throws {
    let (notes, root) = try folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let was = try notes.read("Maths/Limits.md")
    #expect(was.text == "one")
    let now = try notes.write("two", to: "Maths/Limits.md", mark: was.mark)
    #expect(try notes.read("Maths/Limits.md") == ("two", now))
    #expect(throws: NoteFolder.Problem.changed) { try notes.write("three", to: "Maths/Limits.md", mark: was.mark) }
    #expect(try notes.read("Maths/Limits.md").text == "two")
    _ = try notes.write("mine", to: "Maths/Limits.md", mark: nil)
    #expect(try notes.read("Maths/Limits.md").text == "mine")
    #expect(throws: NoteFolder.Problem.gone) { try notes.write("x", to: "Nowhere.md", mark: nil) }
}

@Test func handwritingIsOnlyRead() throws {
    let (notes, root) = try folder()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(try notes.read("Maths/Sketch.ink").text == "read from ink")
    #expect(try notes.read("Plain.ink").text == "")
    #expect(throws: NoteFolder.Problem.notAllowed) { try notes.write("x", to: "Maths/Sketch.ink", mark: nil) }
}

@Test func staysInTheFolder() throws {
    let (notes, root) = try folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let vault = root.appendingPathComponent("Vault")
    try FileManager.default.createSymbolicLink(at: vault.appendingPathComponent("Out.md"), withDestinationURL: root.appendingPathComponent("secret.md"))
    try FileManager.default.createSymbolicLink(at: vault.appendingPathComponent("Up"), withDestinationURL: root)
    for path in ["../secret.md", "Maths/../../secret.md", "/etc/x.md", "Out.md", "Up/secret.md", ".ids/x.md", "photo.jpg", "", "Maths//Limits.md", "a\0.md"] {
        #expect(throws: NoteFolder.Problem.notAllowed, "\(path)") { try notes.read(path) }
        #expect(throws: NoteFolder.Problem.notAllowed, "\(path)") { try notes.write("x", to: path, mark: nil) }
    }
    #expect(!notes.list().contains { $0.name == "Out" || $0.name == "secret" })
}

@Test func makesNew() throws {
    let (notes, root) = try folder()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(try notes.new(" Trip: a/b ").path == "Trip  a b.md")
    #expect(throws: NoteFolder.Problem.taken) { try notes.new("shopping") }
    #expect(throws: NoteFolder.Problem.notAllowed) { try notes.new("...") }
    #expect(try notes.new("Series", in: "Maths").path == "Maths/Series.md")
    #expect(throws: NoteFolder.Problem.taken) { try notes.new("series", in: "Maths") }
    #expect(throws: (any Error).self) { try notes.new("x", in: "Nowhere") }
    #expect(throws: NoteFolder.Problem.notAllowed) { try notes.new("x", in: "..") }
    #expect(throws: NoteFolder.Problem.notAllowed) { try notes.new("x", in: "/etc") }
    try FileManager.default.createDirectory(at: notes.root.appendingPathComponent("Later"), withIntermediateDirectories: true)
    #expect(notes.folders().contains("Later") && notes.folders().contains("Maths") && !notes.folders().contains { $0.hasSuffix(".ink") })
    _ = try notes.new("../../up")
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("up.md").path))
}
