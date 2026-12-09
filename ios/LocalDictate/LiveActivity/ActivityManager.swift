import ActivityKit
import Foundation

/// Starts, updates and ends the one Live Activity (plan 4.7). AudioRecordingIntent needs it
/// for the whole recording, so it is started before the engine.
@MainActor
final class ActivityManager {
    private var activity: Activity<DictationActivityAttributes>?

    var isRunning: Bool { activity != nil }

    func start(recordingID: String, state: DictationActivityAttributes.State) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        endAll()
        do {
            activity = try Activity.request(
                attributes: DictationActivityAttributes(recordingID: recordingID),
                content: .init(state: state, staleDate: nil),
                pushType: nil)
        } catch {
            activity = nil
        }
    }

    func update(_ state: DictationActivityAttributes.State) {
        guard let a = activity else { return }
        Task { await a.update(.init(state: state, staleDate: nil)) }
    }

    func end(finalState: DictationActivityAttributes.State) {
        guard let a = activity else { return }
        activity = nil
        // .default would leave the ended activity on the Lock Screen for up to four hours.
        Task { await a.end(.init(state: finalState, staleDate: nil), dismissalPolicy: .immediate) }
    }

    /// Ends any activity left over from a process that was killed.
    func endAll() {
        for a in Activity<DictationActivityAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        activity = nil
    }
}
