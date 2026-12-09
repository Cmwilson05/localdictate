import XCTest
@testable import DictateCore

final class PieceCutterTests: XCTestCase {
    /// A 31 s stream with a quiet gap at 24.0 to 24.5 s: the first piece is cut inside the gap.
    func test31sPieceCutAtQuietestPoint() {
        var s = tone(seconds: 31)
        for i in 384_000..<392_000 { s[i] = 0 }
        var c = PieceCutter()
        let pieces = c.append(s)
        XCTAssertEqual(pieces.count, 1)
        XCTAssertGreaterThanOrEqual(pieces[0].endSample, 384_000)
        XCTAssertLessThanOrEqual(pieces[0].endSample, 392_000)
        XCTAssertEqual(pieces[0].startSample, 0)
        XCTAssertEqual(pieces[0].samples.count, pieces[0].endSample)
        XCTAssertLessThanOrEqual(pieces[0].count, PieceCutter.maxPieceSamples)
        let rest = c.flush()
        XCTAssertEqual(rest.count, 1)
        XCTAssertEqual(rest[0].startSample, pieces[0].endSample)
        XCTAssertEqual(rest[0].endSample, s.count)
        XCTAssertEqual(rest[0].index, 1)
    }

    func testZeroSampleFlushEmitsNothing() {
        var c = PieceCutter()
        XCTAssertTrue(c.flush().isEmpty)
        XCTAssertTrue(c.append([]).isEmpty)
        XCTAssertTrue(c.flush().isEmpty)
    }

    func testPiecesAreContiguousAndCoverEverything() {
        let s = tone(seconds: 100)
        var c = PieceCutter()
        var all: [Piece] = []
        var i = 0
        while i < s.count {  // feed in 4096-sample buffers like the tap does
            all += c.append(Array(s[i..<min(i + 4096, s.count)]))
            i += 4096
        }
        all += c.flush()
        XCTAssertEqual(all.first?.startSample, 0)
        for (a, b) in zip(all, all.dropFirst()) { XCTAssertEqual(a.endSample, b.startSample) }
        XCTAssertEqual(all.last?.endSample, s.count)
        XCTAssertTrue(all.allSatisfy { $0.count <= PieceCutter.maxPieceSamples })
        XCTAssertEqual(all.map(\.index), Array(0..<all.count))
    }

    func testAllSilencePieceIsDetectedAsSilent() {
        var c = PieceCutter()
        let p = c.append([Float](repeating: 0, count: 31 * 16_000))
        XCTAssertEqual(p.count, 1)
        XCTAssertTrue(Silence.isEffectivelySilent(p[0].samples[...]))
    }

    func testStartOffsetsAreHonoured() {
        var c = PieceCutter(startSample: 1000, startIndex: 4)
        let p = c.append(tone(seconds: 31))
        XCTAssertEqual(p[0].startSample, 1000)
        XCTAssertEqual(p[0].index, 4)
    }
}
