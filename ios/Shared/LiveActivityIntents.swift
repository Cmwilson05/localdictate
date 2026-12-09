import AppIntents
import Foundation

/// The Live Activity Stop button. Runs in the app process (LiveActivityIntent) and stops the recording;
/// the transcript finishes in the background and waits in the app.
struct StopFromLiveActivity: LiveActivityIntent, AudioRecordingIntent {
    static let title: LocalizedStringResource = "Stop Dictation"
    static var supportedModes: IntentModes { .background }

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await DictationController.shared.stopFromLiveActivity()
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
