import Foundation

public struct Piece: Equatable, Sendable {
    public let index: Int
    public let startSample: Int
    public let endSample: Int
    public let samples: [Float]
    public var count: Int { endSample - startSample }
}

/// Cuts a continuous sample stream into non-overlapping pieces of at most 30 s (rule D7).
/// Each full piece is cut at the quietest 100 ms of the last 10 s of its 30 s span.
public struct PieceCutter {
    public static let sampleRate = 16_000
    public static let maxPieceSamples = 30 * sampleRate
    public static let searchSamples = 10 * sampleRate

    private var buffer: [Float] = []
    private var base: Int
    private var nextIndex: Int

    public init(startSample: Int = 0, startIndex: Int = 0) {
        base = startSample
        nextIndex = startIndex
    }

    /// Samples held back, waiting for a cut.
    public var pendingSampleCount: Int { buffer.count }
    public var nextSample: Int { base + buffer.count }

    public mutating func append(_ samples: [Float]) -> [Piece] {
        buffer.append(contentsOf: samples)
        var out: [Piece] = []
        while buffer.count >= Self.maxPieceSamples {
            let range = (Self.maxPieceSamples - Self.searchSamples)..<Self.maxPieceSamples
            let cut = Silence.quietestCutPoint(in: buffer, range: range) ?? Self.maxPieceSamples
            out.append(emit(count: min(max(cut, 1), Self.maxPieceSamples)))
        }
        return out
    }

    /// Emits whatever remains as a final piece. Nothing for an empty remainder.
    public mutating func flush() -> [Piece] {
        guard !buffer.isEmpty else { return [] }
        return [emit(count: buffer.count)]
    }

    private mutating func emit(count: Int) -> Piece {
        let samples = Array(buffer[0..<count])
        buffer.removeFirst(count)
        let p = Piece(index: nextIndex, startSample: base, endSample: base + count, samples: samples)
        nextIndex += 1
        base += count
        return p
    }
}
