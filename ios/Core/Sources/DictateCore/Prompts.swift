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

/// The Mac's prompts file: a line "# Name" starts a prompt, and the lines under it,
/// up to the next "# " line, are its text. Lines before the first heading are ignored,
/// and "## " lines belong to the text.
public enum PromptFile {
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

    public static func render(_ prompts: [Prompt]) -> String {
        prompts.map { "# \($0.name)\n\($0.text)\n" }.joined(separator: "\n")
    }
}
