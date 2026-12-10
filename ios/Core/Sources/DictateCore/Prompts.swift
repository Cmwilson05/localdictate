import Foundation

/// A saved instruction put in front of a transcript by "Copy with" and "Share with",
/// so the text can go straight to Claude or another app without typing anything.
public struct Prompt: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// What the menus show.
    public var name: String
    /// What goes in front of the transcript.
    public var text: String

    public init(id: UUID = UUID(), name: String, text: String) {
        self.id = id
        self.name = name
        self.text = text
    }

    /// The prompt, a blank line, then the transcript. Save to Note never uses this.
    public func applied(to transcript: String) -> String {
        let p = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? transcript : p + "\n\n" + transcript
    }

    /// A prompt shows in the menus only with both a name and some text.
    public var isUsable: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The list both apps start with.
    public static let defaults: [Prompt] = [
        Prompt(name: "Meeting summary",
               text: "This is a raw meeting transcript. I would like a summary with action items here in chat."),
    ]
}

/// The prompts file, the Mac's own or one both apps share: a line "# Name" starts a prompt, and the
/// lines under it, up to the next "# " line, are its text. Lines before the first heading are
/// ignored, and "## " lines belong to the text.
public enum PromptFile {
    public static let fileName = "Prompts.txt"

    /// What a new file starts with. It sits above the first prompt, so reading skips it.
    public static let header = """
        Prompts for Copy with and Share with. Each prompt starts with a line that begins "# " followed by its name.
        The lines under it, up to the next such line, are the text put before the transcript,
        with a blank line between. These lines, above the first prompt, are ignored.
        Changes show the next time you open the Mac's menu or the iPhone app.


        """

    public static func parse(_ s: String) -> [Prompt] {
        var out: [Prompt] = []
        var name: String?
        var lines: [String] = []
        func flush() {
            guard let n = name else { return }
            let p = Prompt(name: n, text: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
            if p.isUsable { out.append(p) }
        }
        for raw in s.components(separatedBy: .newlines) {
            if raw.hasPrefix("# ") {
                flush()
                name = String(raw.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                lines = []
            } else if name != nil {
                lines.append(raw)
            }
        }
        flush()
        return out
    }

    /// A text line that starts with "# " would read back as a new prompt, so it gets a space in
    /// front. A name keeps to one line.
    public static func render(_ prompts: [Prompt]) -> String {
        prompts.map { p in
            let name = p.name.components(separatedBy: .newlines).joined(separator: " ")
            let text = p.text.components(separatedBy: .newlines)
                .map { $0.hasPrefix("# ") ? " " + $0 : $0 }
                .joined(separator: "\n")
            return "# \(name)\n\(text)\n"
        }.joined(separator: "\n")
    }

    /// The lines above the first prompt in a file, or nil if it has none.
    public static func preamble(of file: String) -> String? {
        var pre = ""
        for raw in file.components(separatedBy: "\n") {
            if raw.hasPrefix("# ") { break }
            pre += raw + "\n"
        }
        return pre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : pre
    }

    /// A whole file: what the old file had above its first prompt, or the header, then the usable prompts.
    public static func document(_ prompts: [Prompt], replacing old: String? = nil) -> String {
        let top = old.flatMap(preamble(of:)) ?? header
        return top + render(prompts.filter(\.isUsable))
    }

    /// The names and texts a file would hold, in order. Two lists with the same key are the same
    /// to a reader of the file, whatever their ids and whatever unfinished prompts they carry.
    static func key(_ prompts: [Prompt]) -> [[String]] {
        parse(render(prompts.filter(\.isUsable))).map { [$0.name, $0.text] }
    }

    public static func sameContent(_ a: [Prompt], _ b: [Prompt]) -> Bool { key(a) == key(b) }

    /// The list for a device that joins a shared file: the file's prompts in their order, then any
    /// of the device's own that the file lacks. A device still on the built-in list adds nothing.
    public static func merged(shared: [Prompt], local: [Prompt]) -> [Prompt] {
        if sameContent(local, Prompt.defaults) { return shared }
        let have = Set(key(shared))
        return shared + local.filter { $0.isUsable && !have.contains(key([$0])[0]) }
    }
}

/// A prompts file in a folder both apps can reach, such as one in iCloud Drive. The folder's own
/// service does the syncing. The apps only read and write the file, through NSFileCoordinator, so
/// a file still in the cloud is fetched first and the other device's copy is told about a change.
public enum SharedPrompts {
    public static func fileURL(in folder: URL) -> URL {
        folder.appendingPathComponent(PromptFile.fileName)
    }

    /// The prompts in the folder's file, or nil when it has no file yet.
    public static func read(folder: URL) throws -> [Prompt]? {
        try readText(folder: folder).map(PromptFile.parse)
    }

    /// Writes the usable prompts, keeping whatever the file had above its first prompt.
    public static func write(_ prompts: [Prompt], folder: URL) throws {
        let url = fileURL(in: folder)
        let old = try? readText(folder: folder)
        let text = PromptFile.document(prompts, replacing: old ?? nil)
        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { u in
            // In place, not through a temporary file, so the synced file stays the same item.
            do { try text.write(to: u, atomically: false, encoding: .utf8) } catch { failure = error }
        }
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }
    }

    /// Joins a device to the folder and returns the list it should now show. With a file already
    /// there, the device takes it and adds its own extras; with none, its list becomes the file.
    public static func link(local: [Prompt], folder: URL) throws -> [Prompt] {
        if let shared = try read(folder: folder) {
            let merged = PromptFile.merged(shared: shared, local: local)
            if !PromptFile.sameContent(merged, shared) { try write(merged, folder: folder) }
            return merged
        }
        try write(local, folder: folder)
        return local.filter(\.isUsable)
    }

    private static func readText(folder: URL) throws -> String? {
        let url = fileURL(in: folder)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            // An iCloud file not yet on this device can show as a hidden stand-in.
            let standIn = folder.appendingPathComponent("." + PromptFile.fileName + ".icloud")
            guard fm.fileExists(atPath: standIn.path) else { return nil }
            try? fm.startDownloadingUbiquitousItem(at: url)
        }
        var coordinationError: NSError?
        var result: Result<String, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { u in
            result = Result { try String(contentsOf: u, encoding: .utf8) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
