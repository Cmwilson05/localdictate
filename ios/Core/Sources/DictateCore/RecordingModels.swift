import Foundation

public enum RecordingStatus: String, Codable, Sendable {
    case recording, paused, finishing, done, incomplete
}

public enum PieceStatus: String, Codable, Sendable {
    case queued, pending, done, silent, failed
}

public enum EndedBy: String, Codable, Sendable {
    case stop, liveActivity, terminated
}

public struct Segment: Codable, Equatable, Sendable {
    public var file: String
    public var startSample: Int
    public var sampleCount: Int
    public var closed: Bool
    public init(file: String, startSample: Int, sampleCount: Int = 0, closed: Bool = false) {
        self.file = file
        self.startSample = startSample
        self.sampleCount = sampleCount
        self.closed = closed
    }
}

public struct PieceRecord: Codable, Equatable, Sendable {
    public var index: Int
    public var startSample: Int
    public var endSample: Int
    public var status: PieceStatus
    public var text: String
    public var error: String?
    public init(index: Int, startSample: Int, endSample: Int, status: PieceStatus = .queued,
                text: String = "", error: String? = nil) {
        self.index = index
        self.startSample = startSample
        self.endSample = endSample
        self.status = status
        self.text = text
        self.error = error
    }
}

/// One line of the input-route log: which input the recording used and when.
public struct InputChange: Codable, Equatable, Sendable {
    public var atSample: Int
    public var from: String?
    public var to: String
    public init(atSample: Int, from: String?, to: String) {
        self.atSample = atSample
        self.from = from
        self.to = to
    }
}

public struct Recording: Codable, Equatable, Sendable {
    public var id: String
    public var createdAt: Date
    public var status: RecordingStatus
    public var segments: [Segment]
    public var pieces: [PieceRecord]
    public var handoffPending: Bool
    public var endedBy: EndedBy?
    public var inputs: [InputChange]
    public var errors: [String]
    public var finishedAt: Date?
    public var audioDeletedAt: Date?

    public init(id: String, createdAt: Date, status: RecordingStatus = .recording,
                segments: [Segment] = [], pieces: [PieceRecord] = [], handoffPending: Bool = false,
                endedBy: EndedBy? = nil, inputs: [InputChange] = [], errors: [String] = [],
                finishedAt: Date? = nil, audioDeletedAt: Date? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.status = status
        self.segments = segments
        self.pieces = pieces
        self.handoffPending = handoffPending
        self.endedBy = endedBy
        self.inputs = inputs
        self.errors = errors
        self.finishedAt = finishedAt
        self.audioDeletedAt = audioDeletedAt
    }

    public var totalSamples: Int { segments.reduce(0) { $0 + $1.sampleCount } }
    public var durationSeconds: Double { Double(totalSamples) / 16_000 }
}
