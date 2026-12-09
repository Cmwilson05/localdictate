import XCTest
@testable import DictateCore

final class RecordingModelsTests: XCTestCase {
    func testCodableRoundTrip() throws {
        var r = Recording(id: "x", createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        r.segments = [Segment(file: "segment-001.wav", startSample: 0, sampleCount: 16_000, closed: true)]
        r.pieces = [PieceRecord(index: 0, startSample: 0, endSample: 16_000, status: .done, text: "hi")]
        r.inputs = [InputChange(atSample: 0, from: nil, to: "iPhone Microphone")]
        r.endedBy = .liveActivity
        r.handoffPending = true
        let data = try JSONEncoder().encode(r)
        XCTAssertEqual(try JSONDecoder().decode(Recording.self, from: data), r)
        XCTAssertEqual(r.durationSeconds, 1.0)
    }

    func testRoundTripWithRetentionDates() throws {
        var r = Recording(id: "x", createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        r.finishedAt = Date(timeIntervalSince1970: 1_800_000_100)
        r.audioDeletedAt = Date(timeIntervalSince1970: 1_800_000_200)
        let data = try JSONEncoder().encode(r)
        let back = try JSONDecoder().decode(Recording.self, from: data)
        XCTAssertEqual(back, r)
        XCTAssertEqual(back.audioDeletedAt, r.audioDeletedAt)
    }
}
