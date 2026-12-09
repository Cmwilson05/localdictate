import Foundation

public struct TranscriptProgress: Equatable, Sendable {
    public var done: Int      // pieces with a final result (done or silent)
    public var total: Int
    public var pending: Int   // queued or deferred to the foreground
    public var failed: Int
    public var isComplete: Bool { pending == 0 && failed == 0 }
}

public enum TranscriptAssembler {
    /// Ordered piece texts joined with a space. Empty and silent pieces add nothing.
    public static func text(for pieces: [PieceRecord]) -> String {
        pieces.sorted { $0.index < $1.index }
            .filter { $0.status == .done }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func progress(for pieces: [PieceRecord]) -> TranscriptProgress {
        var done = 0, pending = 0, failed = 0
        for p in pieces {
            switch p.status {
            case .done, .silent: done += 1
            case .queued, .pending: pending += 1
            case .failed: failed += 1
            }
        }
        return TranscriptProgress(done: done, total: pieces.count, pending: pending, failed: failed)
    }
}
