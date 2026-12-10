import Carbon
import AppKit
import AVFoundation
import DictateCore
import DictateEngine
import Foundation

enum DictationState {
    case idle, held, latched
}

/// The hotkey rule and the recording itself (PORT-PLAN 4.4). The start is synchronous, so there is
/// no "starting" state: Carbon events that arrive during it are handled afterwards, in order.
@MainActor
final class DictationController {
    private(set) var state: DictationState = .idle { didSet { onChange?() } }
    private(set) var lastError: String?
    private(set) var lastErrorAt: Date?
    private(set) var hotkeyOK = true
    /// The shortcut that starts and stops dictation.
    private(set) var shortcut = Shortcut.load()
    /// False until the app first registers the shortcut, and for good under DICTATE_NO_HOTKEY.
    private var hotkeyWanted = false
    var onChange: (() -> Void)?
    var shuttingDown = false

    private let hotkey: Hotkey
    private let library: RecordingLibrary
    private let models: ModelManager
    private let paste: PasteQueue
    private let engine: TranscriptionEngine
    private let recorder = Recorder()
    private var t0: TimeInterval = 0
    private var ignoreNextUp = false
    private var escRegistered = false
    private var captureID: String?         // the recording the recorder callbacks belong to
    private var awaitingPaste = Set<String>()

    var isRecording: Bool { state == .held || state == .latched }
    /// When the current recording started, for the menu's running timer.
    private(set) var recordingStartedAt: Date?
    var isTranscribing: Bool { library.pendingCount > 0 || library.retryingID != nil }
    var isBusy: Bool { isRecording || isTranscribing || paste.isBusy }

    init(hotkey: Hotkey, library: RecordingLibrary, models: ModelManager, paste: PasteQueue,
         engine: TranscriptionEngine = MacEngine.shared) {
        self.hotkey = hotkey
        self.library = library
        self.models = models
        self.paste = paste
        self.engine = engine
        hotkey.handler = { [weak self] id, pressed, when in
            self?.handle(id: id, pressed: pressed, time: when)
        }
        library.onFinished = { [weak self] id, outcome in self?.finished(id, outcome) }
        paste.onMessage = { [weak self] msg in self?.setError(msg) }
        wireRecorder()
    }

    func registerHotkey() {
        hotkeyWanted = true
        hotkeyOK = hotkey.register(id: Config.hotkeyID, keyCode: shortcut.keyCode, mods: shortcut.mods)
        Log.write(hotkeyOK ? "hotkey \(shortcut.spoken) registered" : "hotkey \(shortcut.spoken) unavailable")
        onChange?()
    }

    /// Lets go of the shortcut while the Change Shortcut window is open, so pressing it there
    /// shows it in the window and doesn't start a recording.
    func suspendHotkey() {
        hotkey.unregister(id: Config.hotkeyID)
    }

    /// Whether macOS will hand this combination over. It is registered for an instant under a
    /// spare id and let go again, so nothing can fire.
    func canRegister(_ s: Shortcut) -> Bool {
        let ok = hotkey.register(id: Config.probeID, keyCode: s.keyCode, mods: s.mods)
        hotkey.unregister(id: Config.probeID)
        return ok
    }

    /// Takes the shortcut back up after the Change Shortcut window closes: the new one, saved,
    /// or the one it had with nil. False when macOS refused the new one and the old one was kept.
    @discardableResult
    func resumeHotkey(with new: Shortcut?) -> Bool {
        guard let new, new != shortcut else {
            if hotkeyWanted { registerHotkey() }
            return true
        }
        let old = shortcut
        shortcut = new
        if hotkeyWanted {
            registerHotkey()
            if !hotkeyOK {
                Log.write("shortcut \(new.spoken) refused, keeping \(old.spoken)")
                shortcut = old
                registerHotkey()
                return false
            }
        }
        new.save()
        Log.write("shortcut changed to \(new.spoken)")
        onChange?()
        return true
    }

    func setError(_ message: String) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastError = text
        lastErrorAt = Date()
        Log.write("error: \(text)")
        onChange?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { [weak self] in self?.onChange?() }
    }

    private func play(_ name: String) { NSSound(named: name)?.play() }

    // MARK: recorder callbacks

    private func wireRecorder() {
        recorder.onPiece = { [weak self] piece in
            MainActor.assumeIsolated {
                guard let self, let id = self.captureID else { return }
                self.library.register([piece], for: id)
            }
        }
        recorder.onSegmentOpened = { [weak self] seg in
            MainActor.assumeIsolated {
                guard let self, let id = self.captureID else { return }
                self.library.segmentOpened(seg, for: id)
            }
        }
        recorder.onSegmentProgress = { [weak self] file, count in
            MainActor.assumeIsolated {
                guard let self, let id = self.captureID else { return }
                self.library.segmentProgress(file, count, for: id)
            }
        }
        recorder.onSegmentClosed = { [weak self] file, count in
            MainActor.assumeIsolated {
                guard let self, let id = self.captureID else { return }
                self.library.segmentClosed(file, count, for: id)
            }
        }
        recorder.onCaptureLost = { [weak self] msg in
            MainActor.assumeIsolated {
                guard let self, self.isRecording else { return }
                if let id = self.captureID { self.library.note(msg, for: id) }
                self.stop()
                self.setError(msg)
            }
        }
        recorder.onError = { [weak self] msg in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let id = self.captureID { self.library.note(msg, for: id) }
                self.setError(msg)
            }
        }
    }

    // MARK: hotkey events

    private func handle(id: UInt32, pressed: Bool, time: TimeInterval) {
        if shuttingDown { return }
        if id == Config.escID {
            if pressed && state == .latched { stop() }
            return
        }
        if id == Config.shiftEscID {
            if pressed && isRecording { cancel() }
            return
        }
        guard id == Config.hotkeyID else { return }
        // Diagnostics: the event's age when handled shows whether the main thread was blocked.
        let age = ProcessInfo.processInfo.systemUptime - time
        Log.write(String(format: "key %@ (state %@, held %.2fs, handled %.2fs late)", pressed ? "down" : "up",
                         "\(state)", pressed ? 0 : time - t0, age))
        if pressed { keyDown(time) } else { keyUp(time) }
    }

    private func keyDown(_ time: TimeInterval) {
        switch state {
        case .idle:
            guard models.canRecord else {
                play("Basso")
                setError("The speech model is not ready. See the LocalDictate menu.")
                return
            }
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined:
                ignoreNextUp = true
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
                setError("Allow the microphone, then press \(shortcut.spoken) again")
            case .denied, .restricted:
                play("Basso")
                setError("Microphone access is off. Use the Microphone row in the LocalDictate menu.")
            default:
                t0 = time
                beginRecording()
                // The first mic start after a launch blocks for about 0.3 s, and a release that comes
                // in meanwhile is stamped when it's handled, so a quick tap read as a 0.31-0.41 s hold
                // and was stopped instead of latched (12-09). Time the press from when the mic is ready.
                t0 = max(time, ProcessInfo.processInfo.systemUptime)
            }
        case .latched:
            ignoreNextUp = true
            stop()
        case .held:
            break
        }
    }

    private func keyUp(_ time: TimeInterval) {
        if ignoreNextUp { ignoreNextUp = false; return }
        guard state == .held else { return }
        if time - t0 < Config.tapThreshold { latch() } else { stop() }
    }

    private func latch() {
        if hotkey.register(id: Config.escID, keyCode: Config.escCode, mods: 0) { escRegistered = true }
        _ = hotkey.register(id: Config.shiftEscID, keyCode: Config.escCode, mods: UInt32(shiftKey))
        Log.write("latched")
        state = .latched
    }

    private func unregisterEsc() {
        if escRegistered {
            hotkey.unregister(id: Config.escID)
            escRegistered = false
        }
        hotkey.unregister(id: Config.shiftEscID)
    }

    // MARK: recording

    private func beginRecording() {
        let id: String
        let folder: URL
        do {
            (folder, id) = try library.create()
        } catch {
            play("Basso")
            setError("Could not start a recording: \(error.localizedDescription)")
            return
        }
        recorder.begin(folder: folder)
        captureID = id
        let startBegan = Date()
        do {
            try recorder.startCapture()
            Log.write(String(format: "mic started in %.2fs", Date().timeIntervalSince(startBegan)))
        } catch {
            captureID = nil
            library.remove(id)
            play("Basso")
            setError("Recording didn't start: \(error.localizedDescription)")
            return
        }
        library.liveID = id
        recordingStartedAt = Date()
        play("Tink")
        Log.write("recording \(id)")
        let eng = engine
        Task {
            await eng.setActive(true)
            models.reloadIfNeeded()
        }
        state = .held
    }

    /// Ends the capture and hands the pieces to the library. `paste` says whether the text goes to the cursor.
    private func finishCapture(paste wantsPaste: Bool) {
        guard let id = captureID else { return }
        unregisterEsc()
        let firstAudio = recorder.firstAudioAfter()
        let pieces = recorder.finish()
        Log.write(firstAudio.map { String(format: "first audio %.2fs after start", $0) } ?? "no audio arrived before stop")
        play("Pop")
        if wantsPaste { awaitingPaste.insert(id) }
        library.liveID = nil
        recordingStartedAt = nil
        state = .idle
        Task { @MainActor in
            await drainMainQueue()
            library.register(pieces, for: id)
            library.markFinishing(id)
            if captureID == id { captureID = nil }
        }
    }

    func stop() { finishCapture(paste: !shuttingDown) }

    /// Quit while recording: the audio is transcribed on this or the next launch, never pasted.
    func stopForQuit() { finishCapture(paste: false) }

    func cancel() {
        guard isRecording, let id = captureID else { return }
        unregisterEsc()
        Log.write("cancel recording")
        _ = recorder.finish()
        play("Funk")
        library.liveID = nil
        recordingStartedAt = nil
        state = .idle
        Task { @MainActor in
            await drainMainQueue()
            await library.cancel(id)
            if captureID == id { captureID = nil }
        }
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { c.resume() }
        }
    }

    // MARK: results

    private func finished(_ id: String, _ outcome: RecordingLibrary.Outcome) {
        guard awaitingPaste.remove(id) != nil else { return }
        switch outcome {
        case .text(let text):
            paste.enqueue(text)
        case .noSpeech:
            setError("No speech found. Audio kept 1 hour: Recent > Retry.")
        case .failed(let e):
            play("Basso")
            setError("Transcription failed (\(e)). Retry from Recent within 1 hour.")
        }
    }
}
