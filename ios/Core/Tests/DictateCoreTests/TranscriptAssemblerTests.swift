import XCTest
@testable import DictateCore

final class TranscriptAssemblerTests: XCTestCase {
    func pieces() -> [PieceRecord] {
        [PieceRecord(index: 1, startSample: 10, endSample: 20, status: .done, text: " second "),
         PieceRecord(index: 0, startSample: 0, endSample: 10, status: .done, text: "first"),
         PieceRecord(index: 2, startSample: 20, endSample: 30, status: .silent),
         PieceRecord(index: 3, startSample: 30, endSample: 40, status: .done, text: "")]
    }

    func testOrderedJoinSkipsEmpty() {
        XCTAssertEqual(TranscriptAssembler.text(for: pieces()), "first second")
    }

    func testProgressCounts() {
        var p = pieces()
        p.append(PieceRecord(index: 4, startSample: 40, endSample: 50, status: .pending))
        p.append(PieceRecord(index: 5, startSample: 50, endSample: 60, status: .failed, error: "x"))
        let pr = TranscriptAssembler.progress(for: p)
        XCTAssertEqual(pr, TranscriptProgress(done: 4, total: 6, pending: 1, failed: 1))
        XCTAssertFalse(pr.isComplete)
        XCTAssertTrue(TranscriptAssembler.progress(for: pieces()).isComplete)
    }
}
