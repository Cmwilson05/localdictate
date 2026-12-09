import Foundation

public enum DictationState: Equatable, Sendable {
    case idle, starting, recording
    case paused(reason: String)
    case stopping, finishing, done

    public var isRecordingOrPaused: Bool {
        switch self {
        case .recording, .paused: return true
        default: return false
        }
    }
}

public enum StopSource: Equatable, Sendable { case intent, liveActivity, app }

public enum DictationEvent: Equatable, Sendable {
    case start
    case started
    case startFailed(String)
    case interrupted(reason: String)
    case resumeRequested
    case resumed
    case resumeFailed
    case stop(source: StopSource)
    case flushed
    case pieceFinished
    case queueEmpty
    case deferred
    case terminatedRecovered
}

public enum DictationEffect: Equatable, Sendable {
    case createRecordingFolder
    case startLiveActivity
    case activateSession
    case openSegmentAndStartEngine
    case endLiveActivity
    case markIncompleteIfAnyFile
    case surfaceError(String)
    case closeSegment
    case updateLiveActivity
    case tryResume
    case stopEngineCloseSegmentFlush(setHandoffPending: Bool)
    case deactivateSession
    case finalizeTranscript
    case logResumeFailure
    case queueRecoveredPieces
}

/// The state machine of plan section 5, as a pure reducer.
public enum DictationMachine {
    public static func reduce(_ state: DictationState, _ event: DictationEvent) -> (DictationState, [DictationEffect]) {
        switch (state, event) {
        // start
        case (.idle, .start), (.finishing, .start), (.done, .start):
            return (.starting, [.createRecordingFolder, .startLiveActivity, .activateSession])
        case (.recording, .start), (.paused, .start), (.starting, .start), (.stopping, .start):
            return (state, [])

        // starting
        case (.starting, .started):
            return (.recording, [.openSegmentAndStartEngine])
        case (.starting, .startFailed(let err)):
            return (.idle, [.endLiveActivity, .markIncompleteIfAnyFile, .deactivateSession, .surfaceError(err)])
        case (.starting, .interrupted(let reason)):
            return (.paused(reason: reason), [.updateLiveActivity])
        case (.starting, .stop(let source)):
            // Not in the plan's table. Stopping a start that has not finished must not be lost.
            return (.stopping, [.stopEngineCloseSegmentFlush(setHandoffPending: source == .liveActivity)])

        // recording / paused
        case (.recording, .interrupted(let reason)):
            return (.paused(reason: reason), [.closeSegment, .updateLiveActivity])
        case (.paused, .interrupted(let reason)):
            return (.paused(reason: reason), [])
        case (.paused, .resumeRequested):
            return (state, [.tryResume])
        case (.paused, .resumed):
            return (.recording, [.updateLiveActivity])
        case (.paused, .resumeFailed):
            return (state, [.logResumeFailure])
        case (.recording, .stop(let source)), (.paused, .stop(let source)):
            return (.stopping, [.stopEngineCloseSegmentFlush(setHandoffPending: source == .liveActivity)])
        case (.recording, .pieceFinished), (.paused, .pieceFinished):
            return (state, [.updateLiveActivity])

        // stopping / finishing
        case (.stopping, .flushed):
            return (.finishing, [.deactivateSession])
        case (.finishing, .pieceFinished):
            return (.finishing, [.updateLiveActivity])
        case (.finishing, .queueEmpty):
            return (.done, [.finalizeTranscript, .endLiveActivity])
        case (.finishing, .deferred):
            return (.finishing, [.updateLiveActivity])

        // stop when nothing is live
        case (.idle, .stop), (.finishing, .stop), (.done, .stop), (.stopping, .stop):
            return (state, [])

        // launch recovery
        case (.idle, .terminatedRecovered):
            return (.finishing, [.queueRecoveredPieces])

        default:
            return (state, [])
        }
    }
}
