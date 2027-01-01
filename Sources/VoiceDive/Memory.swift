import AppKit
import DiveCore

/// Keeps the memory document on disk and notices when the user edits it by hand.
@MainActor final class Memory {
    private(set) var book = Notebook()
    private(set) var file: URL
    private var stamp: Date?
    private(set) var edits = 0   // successful changes, so a reply can be checked against what really happened
    var changed: (() -> Void)?

    init(file: URL? = nil) { self.file = file ?? Self.document; reload() }
    /// One document whatever the language; a new one is named in the language of the day.
    static var document: URL {
        #if DEBUG || FILM
        if let f = Film.folder { return f.appending(path: "Memory.md") }
        #endif
        let d = URL.applicationSupportDirectory.appending(path: "VoiceDive Plus"), names = ["记忆.md", "Memory.md"]
        return d.appending(path: names.first { FileManager.default.fileExists(atPath: d.appending(path: $0).path) } ?? L(names[0], names[1]))
    }
    /// Uses a made-up document in memory only, for rehearsals.
    func pretend(_ text: String) { file = URL(fileURLWithPath: "/dev/null"); stamp = nil; book = Notebook(text) }

    /// Picks up edits made in another app; cheap enough to call for every sentence.
    func reload() {
        guard file.path != "/dev/null", let d = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date, d != stamp,
              let t = try? String(contentsOf: file, encoding: .utf8) else { return }
        stamp = d; book = Notebook(t); Log.note("memory: \(book.words.count) words, \(book.facts.count) facts"); changed?()
    }
    /// Applies a change to the latest version of the file and writes it back.
    func edit(_ change: (inout Notebook) -> Bool) -> Bool {
        reload()
        var b = book
        guard change(&b) else { return false }
        if file.path != "/dev/null" {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try b.text.write(to: file, atomically: true, encoding: .utf8)
            } catch { Log.note("memory not saved: \(error.localizedDescription)"); return false }
            stamp = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        }
        book = b; edits += 1; changed?(); return true
    }
    func open() {
        if !FileManager.default.fileExists(atPath: file.path) { _ = edit { _ in true } }
        NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }
}
