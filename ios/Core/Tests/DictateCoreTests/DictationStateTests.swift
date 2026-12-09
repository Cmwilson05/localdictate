import XCTest
@testable import DictateCore

final class DictationStateTests: XCTestCase {
    func step(_ s: DictationState, _ e: DictationEvent) -> (DictationState, [DictationEffect]) {
        DictationMachine.reduce(s, e)
    }

    func testHappyPath() {
        var (s, fx) = step(.idle, .start)
        XCTAssertEqual(s, .starting)
        XCTAssertEqual(fx, [.createRecordingFolder, .startLiveActivity, .activateSession])
        (s, fx) = step(s, .started); XCTAssertEqual(s, .recording); XCTAssertEqual(fx, [.openSegmentAndStartEngine])
        (s, fx) = step(s, .stop(source: .intent)); XCTAssertEqual(s, .stopping)
        XCTAssertEqual(fx, [.stopEngineCloseSegmentFlush(setHandoffPending: false)])
        (s, fx) = step(s, .flushed); XCTAssertEqual(s, .finishing); XCTAssertEqual(fx, [.deactivateSession])
        (s, fx) = step(s, .queueEmpty); XCTAssertEqual(s, .done); XCTAssertEqual(fx, [.finalizeTranscript, .endLiveActivity])
    }

    func testStartTwiceIsANoOp() {
        for s: DictationState in [.starting, .recording, .paused(reason: "x"), .stopping] {
            let (n, fx) = step(s, .start)
            XCTAssertEqual(n, s); XCTAssertTrue(fx.isEmpty)
        }
        let (s2, fx) = step(.recording, .start)
        XCTAssertEqual(s2, .recording); XCTAssertTrue(fx.isEmpty)
    }

    func testStopWhileIdleFinishingOrDoneIsANoOp() {
        for s: DictationState in [.idle, .finishing, .done] {
            let (n, fx) = step(s, .stop(source: .app))
            XCTAssertEqual(n, s); XCTAssertTrue(fx.isEmpty)
        }
    }

    func testInterruptionDuringStartingGoesToPaused() {
        let (s, _) = step(.starting, .interrupted(reason: "call"))
        XCTAssertEqual(s, .paused(reason: "call"))
        let (s2, fx) = step(s, .resumeRequested)
        XCTAssertEqual(s2, s); XCTAssertEqual(fx, [.tryResume])
        XCTAssertEqual(step(s2, .resumed).0, .recording)
    }

    func testInterruptionWhileRecordingClosesSegmentAndPauses() {
        let (s, fx) = step(.recording, .interrupted(reason: "Siri"))
        XCTAssertEqual(s, .paused(reason: "Siri"))
        XCTAssertEqual(fx, [.closeSegment, .updateLiveActivity])
    }

    func testResumeFailedStaysPaused() {
        let p = DictationState.paused(reason: "call")
        let (s, fx) = step(p, .resumeFailed)
        XCTAssertEqual(s, p); XCTAssertEqual(fx, [.logResumeFailure])
    }

    func testStopWhilePausedAndLiveActivityHandoff() {
        let (s, fx) = step(.paused(reason: "call"), .stop(source: .liveActivity))
        XCTAssertEqual(s, .stopping)
        XCTAssertEqual(fx, [.stopEngineCloseSegmentFlush(setHandoffPending: true)])
    }

    func testNewStartWhilePreviousRecordingFinishing() {
        let (s, fx) = step(.finishing, .start)
        XCTAssertEqual(s, .starting)
        XCTAssertTrue(fx.contains(.createRecordingFolder))
        XCTAssertEqual(step(.done, .start).0, .starting)
    }

    func testStartFailedReturnsToIdle() {
        let (s, fx) = step(.starting, .startFailed("no mic"))
        XCTAssertEqual(s, .idle)
        XCTAssertEqual(fx, [.endLiveActivity, .markIncompleteIfAnyFile, .deactivateSession, .surfaceError("no mic")])
    }

    func testDeferredKeepsFinishingAndTerminationRecovery() {
        XCTAssertEqual(step(.finishing, .deferred).0, .finishing)
        let (s, fx) = step(.idle, .terminatedRecovered)
        XCTAssertEqual(s, .finishing); XCTAssertEqual(fx, [.queueRecoveredPieces])
    }

    func testQueueEmptyWhileRecordingDoesNothing() {
        let (s, fx) = step(.recording, .queueEmpty)
        XCTAssertEqual(s, .recording); XCTAssertTrue(fx.isEmpty)
    }
}
