import Foundation

/// The exact status strings of plan section 4.5.
public enum StatusLine {
    public static func incomplete(done: Int, total: Int) -> String {
        "[LocalDictate: \(done) of \(total) pieces transcribed. The audio is saved. Open LocalDictate to finish, then run Get Latest Transcript.]"
    }

    public static func failed(count: Int, folder: String) -> String {
        "[LocalDictate: \(count) pieces failed. The audio is saved in Files > LocalDictate > \(folder). Use Retry in the app.]"
    }

    public static func noSpeech(folder: String) -> String {
        "[LocalDictate: no speech found. The audio is saved in Files > LocalDictate > \(folder).]"
    }

    /// The line to append (after a blank line), or nil when the transcript is complete and has speech.
    public static func line(for pieces: [PieceRecord], folder: String) -> String? {
        let p = TranscriptAssembler.progress(for: pieces)
        if p.failed > 0 { return failed(count: p.failed, folder: folder) }
        if p.pending > 0 { return incomplete(done: p.done, total: p.total) }
        if TranscriptAssembler.text(for: pieces).isEmpty { return noSpeech(folder: folder) }
        return nil
    }

    /// Transcript text plus the status line, as the intents return it.
    public static func compose(text: String, pieces: [PieceRecord], folder: String) -> String {
        guard let line = line(for: pieces, folder: folder) else { return text }
        return text.isEmpty ? line : text + "\n\n" + line
    }
}
