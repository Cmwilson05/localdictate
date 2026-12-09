import AppIntents
import Foundation

/// The Live Activity Stop button. Runs in the app process (LiveActivityIntent), stops the recording,
/// marks the note handoff pending, then asks the system to bring the app forward when it can.
struct StopFromLiveActivity: LiveActivityIntent, AudioRecordingIntent {
    static let title: LocalizedStringResource = "Stop Dictation"
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await DictationController.shared.stopFromLiveActivity()
        if systemContext.currentMode.canContinueInForeground {
            do {
                try await continueInForeground("Open LocalDictate to make the note", alwaysConfirm: false)
            } catch {
                // notAllowed and the like: carry on in the background. The handoff runs when the app next opens.
            }
        }
        #endif
        return .result()
    }
}

/// The Live Activity Resume button, shown while a recording is paused.
struct ResumeDictation: LiveActivityIntent, AudioRecordingIntent {
    static let title: LocalizedStringResource = "Resume Dictation"
    static var supportedModes: IntentModes { .background }

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await DictationController.shared.resumeFromLiveActivity()
        #endif
        return .result()
    }
}
