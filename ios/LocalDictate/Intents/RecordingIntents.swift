import AppIntents
import Foundation
import UniformTypeIdentifiers

struct StartDictation: AppIntent, AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Dictation"
    static let description = IntentDescription("Starts recording and transcribing on this iPhone.")
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult {
        try await DictationController.shared.startFromIntent()
        return .result()
    }
}

struct StopDictation: AppIntent, AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Dictation"
    static let description = IntentDescription("Stops recording and returns the transcript, with a status line if it is not complete.")
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let text = await DictationController.shared.stopFromIntent()
        return .result(value: text)
    }
}

struct IsDictating: AppIntent {
    static let title: LocalizedStringResource = "Is Dictating"
    static let description = IntentDescription("True while a recording is running or paused.")
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let value = await DictationController.shared.isDictatingForIntent()
        return .result(value: value)
    }
}

struct GetLatestTranscript: AppIntent {
    static let title: LocalizedStringResource = "Get Latest Transcript"
    static let description = IntentDescription("Returns the newest recording's transcript, with a status line if it is not complete.")
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let text = await DictationController.shared.latestTranscriptForIntent()
        return .result(value: text)
    }
}

struct TranscribeAudioFile: AppIntent {
    static let title: LocalizedStringResource = "Transcribe Audio File"
    static let description = IntentDescription("Transcribes an audio file on this iPhone and returns the text. Nothing is saved.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Audio File", supportedContentTypes: [.audio])
    var file: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let text = try await DictationController.shared.transcribeFileForIntent(file)
        return .result(value: text)
    }
}
