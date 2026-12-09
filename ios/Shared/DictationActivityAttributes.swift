import ActivityKit
import Foundation

public struct DictationActivityAttributes: ActivityAttributes {
    public typealias ContentState = State

    public struct State: Codable, Hashable {
        public enum Phase: String, Codable, Hashable { case recording, paused, finishing, done }
        public var phase: Phase
        /// Set while recording: now minus the seconds already recorded, so a timer counts up.
        public var runningSince: Date?
        public var accumulatedSeconds: Double
        public var piecesDone: Int
        public var piecesTotal: Int
        public var pausedReason: String?

        public init(phase: Phase, runningSince: Date? = nil, accumulatedSeconds: Double = 0,
                    piecesDone: Int = 0, piecesTotal: Int = 0, pausedReason: String? = nil) {
            self.phase = phase
            self.runningSince = runningSince
            self.accumulatedSeconds = accumulatedSeconds
            self.piecesDone = piecesDone
            self.piecesTotal = piecesTotal
            self.pausedReason = pausedReason
        }
    }

    public var recordingID: String
    public init(recordingID: String) { self.recordingID = recordingID }
}
