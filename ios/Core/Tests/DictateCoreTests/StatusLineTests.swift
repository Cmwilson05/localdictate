import XCTest
@testable import DictateCore

final class StatusLineTests: XCTestCase {
    let folder = "2026-12-09 101500"

    func testExactStrings() {
        XCTAssertEqual(StatusLine.incomplete(done: 2, total: 5),
            "[LocalDictate: 2 of 5 pieces transcribed. The audio is saved. Open LocalDictate to finish, then run Get Latest Transcript.]")
        XCTAssertEqual(StatusLine.failed(count: 1, folder: folder),
            "[LocalDictate: 1 pieces failed. The audio is saved in Files > LocalDictate > 2026-12-09 101500. Use Retry in the app.]")
        XCTAssertEqual(StatusLine.noSpeech(folder: folder),
            "[LocalDictate: no speech found. The audio is saved in Files > LocalDictate > 2026-12-09 101500.]")
    }

    func testNoLineWhenCompleteWithSpeech() {
        let p = [PieceRecord(index: 0, startSample: 0, endSample: 1, status: .done, text: "hi")]
        XCTAssertNil(StatusLine.line(for: p, folder: folder))
        XCTAssertEqual(StatusLine.compose(text: "hi", pieces: p, folder: folder), "hi")
    }

    func testNoSpeechWhenAllSilentOrEmpty() {
        let p = [PieceRecord(index: 0, startSample: 0, endSample: 1, status: .silent),
                 PieceRecord(index: 1, startSample: 1, endSample: 2, status: .done, text: "")]
        XCTAssertEqual(StatusLine.line(for: p, folder: folder), StatusLine.noSpeech(folder: folder))
    }

    func testIncompleteAppendedAfterBlankLine() {
        let p = [PieceRecord(index: 0, startSample: 0, endSample: 1, status: .done, text: "hi"),
                 PieceRecord(index: 1, startSample: 1, endSample: 2, status: .pending)]
        XCTAssertEqual(StatusLine.compose(text: "hi", pieces: p, folder: folder),
                       "hi\n\n" + StatusLine.incomplete(done: 1, total: 2))
    }

    func testFailedBeatsPending() {
        let p = [PieceRecord(index: 0, startSample: 0, endSample: 1, status: .failed),
                 PieceRecord(index: 1, startSample: 1, endSample: 2, status: .pending)]
        XCTAssertEqual(StatusLine.line(for: p, folder: folder), StatusLine.failed(count: 1, folder: folder))
    }

    func testAudioDeletedStrings() {
        XCTAssertEqual(StatusLine.failed(count: 2, folder: folder, audioDeleted: true),
            "[LocalDictate: 2 pieces failed. The audio was deleted after 1 hour.]")
        XCTAssertEqual(StatusLine.noSpeech(folder: folder, audioDeleted: true),
            "[LocalDictate: no speech found. The audio was deleted after 1 hour.]")
    }
}
