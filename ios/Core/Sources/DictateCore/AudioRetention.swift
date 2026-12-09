import Foundation

/// When a recording's audio is deleted (PORT-PLAN D10). Shared by the iPhone and Mac apps.
public enum AudioRetention {
    public static let failedAudioLifetime: TimeInterval = 3600

    public enum Decision: Equatable, Sendable { case keep, deleteNow, keepUntil(Date) }

    public static func decide(_ r: Recording, retrySucceeded: Bool, now: Date) -> Decision {
        if r.audioDeletedAt != nil { return .keep }
        switch r.status {
        case .recording, .paused, .finishing: return .keep
        case .done, .incomplete: break
        }
        if retrySucceeded { return .deleteNow }
        if r.status == .done && !TranscriptAssembler.text(for: r.pieces).isEmpty { return .deleteNow }
        let d = (r.finishedAt ?? r.createdAt).addingTimeInterval(failedAudioLifetime)
        return now >= d ? .deleteNow : .keepUntil(d)
    }
}
