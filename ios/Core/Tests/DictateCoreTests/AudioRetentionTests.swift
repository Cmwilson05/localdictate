import XCTest
@testable import DictateCore

final class AudioRetentionTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func rec(_ status: RecordingStatus, text: String? = nil, finished: Date? = nil) -> Recording {
        var r = Recording(id: "r", createdAt: t0, status: status)
        if let text {
            r.pieces = [PieceRecord(index: 0, startSample: 0, endSample: 16_000, status: .done, text: text)]
        }
        r.finishedAt = finished
        return r
    }

    func testLiveStatesKeep() {
        for s in [RecordingStatus.recording, .paused, .finishing] {
            XCTAssertEqual(AudioRetention.decide(rec(s, text: "hi"), retrySucceeded: true, now: t0.addingTimeInterval(99_999)), .keep)
        }
    }

    func testDoneWithTextDeletesNow() {
        XCTAssertEqual(AudioRetention.decide(rec(.done, text: "hi", finished: t0), retrySucceeded: false, now: t0), .deleteNow)
    }

    func testIncompleteWithRetrySuccessDeletesNow() {
        XCTAssertEqual(AudioRetention.decide(rec(.incomplete, finished: t0), retrySucceeded: true, now: t0), .deleteNow)
    }

    func testFailedExpiresAfterOneHour() {
        let r = rec(.incomplete, finished: t0)
        XCTAssertEqual(AudioRetention.decide(r, retrySucceeded: false, now: t0.addingTimeInterval(3_599)),
                       .keepUntil(t0.addingTimeInterval(3_600)))
        XCTAssertEqual(AudioRetention.decide(r, retrySucceeded: false, now: t0.addingTimeInterval(3_600)), .deleteNow)
    }

    func testAllSilentDoneIsTreatedAsFailed() {
        var r = rec(.done, finished: t0)
        r.pieces = [PieceRecord(index: 0, startSample: 0, endSample: 16_000, status: .silent)]
        XCTAssertEqual(AudioRetention.decide(r, retrySucceeded: false, now: t0.addingTimeInterval(10)),
                       .keepUntil(t0.addingTimeInterval(3_600)))
    }

    func testMissingFinishedAtUsesCreatedAt() {
        let r = rec(.incomplete)
        XCTAssertEqual(AudioRetention.decide(r, retrySucceeded: false, now: t0.addingTimeInterval(1)),
                       .keepUntil(t0.addingTimeInterval(3_600)))
    }

    func testAlreadyDeletedKeeps() {
        var r = rec(.done, text: "hi", finished: t0)
        r.audioDeletedAt = t0
        XCTAssertEqual(AudioRetention.decide(r, retrySucceeded: true, now: t0), .keep)
    }
}
