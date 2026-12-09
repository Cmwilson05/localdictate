import Foundation

enum DictationState {
    case idle, starting, held, latched, stopping
}

@MainActor
final class DictationController {
    private(set) var state: DictationState = .idle { didSet { onChange?() } }
    private(set) var inflight = 0 { didSet { onChange?() } }
    private(set) var lastError: String?
    private(set) var lastErrorAt: Date?
    private(set) var hotkeyOK = true
    var onChange: (() -> Void)?
    var shuttingDown = false

    private let hotkey: Hotkey
    private let server: ServerManager
    private var t0: TimeInterval = 0
    private var keyDown = false
    private var upTime: TimeInterval?
    private var ignoreNextUp = false
    private var escRegistered = false

    var isBusy: Bool { state != .idle || inflight > 0 }
    var isRecording: Bool { state == .held || state == .latched }

    init(hotkey: Hotkey, server: ServerManager) {
        self.hotkey = hotkey
        self.server = server
        hotkey.handler = { [weak self] id, pressed, when in
            self?.handle(id: id, pressed: pressed, time: when)
        }
    }

    func registerHotkey() {
        hotkeyOK = hotkey.register(id: Config.hotkeyID, keyCode: Config.hotkeyCode, mods: Config.hotkeyMods)
        Log.write(hotkeyOK ? "hotkey Control-Space registered" : "hotkey Control-Space unavailable")
        onChange?()
    }

    private func env(_ extra: [String: String] = [:]) -> [String: String] {
        var e = ["PTT_NONOTIFY": "1", "PTT_MODE": Config.mode]
        for (k, v) in extra { e[k] = v }
        return e
    }

    private func setError(_ message: String) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastError = text
        lastErrorAt = Date()
        Log.write("error: \(text)")
        onChange?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { [weak self] in self?.onChange?() }
    }

    // MARK: events

    private func handle(id: UInt32, pressed: Bool, time: TimeInterval) {
        if shuttingDown { return }
        if id == Config.escID {
            if pressed && isRecording { cancel() }
            return
        }
        guard id == Config.hotkeyID else { return }
        if pressed { keyDownEvent(time) } else { keyUpEvent(time) }
    }

    private func keyDownEvent(_ time: TimeInterval) {
        switch state {
        case .idle:
            keyDown = true
            upTime = nil
            t0 = time
            state = .starting
            server.noteActivity()
            server.noteStarting()
            Task { @MainActor in
                let r = await Shell.run(Config.pttPath, ["start"], env: self.env())
                self.startFinished(r)
            }
        case .latched:
            ignoreNextUp = true
            doStop()
        case .held, .starting, .stopping:
            break
        }
    }

    private func keyUpEvent(_ time: TimeInterval) {
        if ignoreNextUp { ignoreNextUp = false; return }
        switch state {
        case .starting:
            keyDown = false
            upTime = time
        case .held:
            keyDown = false
            if time - t0 < Config.tapThreshold {
                latch()
            } else {
                doStop()
            }
        default:
            break
        }
    }

    private func latch() {
        if hotkey.register(id: Config.escID, keyCode: Config.escCode, mods: 0) { escRegistered = true }
        Log.write("latched")
        state = .latched
    }

    private func startFinished(_ r: ShellResult) {
        guard state == .starting else { return }
        if r.status != 0 {
            keyDown = false
            setError(r.stderr.isEmpty ? "Recording didn't start" : r.stderr)
            state = .idle
            return
        }
        if keyDown {
            state = .held
        } else if let up = upTime {
            if up - t0 < Config.tapThreshold { latch() } else { doStop() }
        } else {
            state = .held
        }
    }

    private func doStop() {
        inflight += 1
        state = .stopping
        Task { @MainActor in
            let r = await Shell.run(Config.pttPath, ["stop"], env: self.env(["PTT_NOPASTE": "1"]))
            self.stopFinished(r)
        }
        Task { @MainActor in
            for _ in 0..<80 {
                if !FileManager.default.fileExists(atPath: Config.ffmpegPidFile) { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            if self.state == .stopping {
                self.unregisterEsc()
                self.state = .idle
            }
        }
    }

    private func stopFinished(_ r: ShellResult) {
        inflight -= 1
        server.noteActivity()
        switch r.status {
        case 0:
            var text = r.stdout
            if text.hasSuffix("\n") { text.removeLast() }
            if !text.isEmpty, let msg = Paster.paste() { setError(msg) }
        case 1:
            setError(r.stderr.isEmpty ? "Transcription failed; recording kept" : r.stderr)
        default:
            Log.write("stop: not recording (exit \(r.status))")
        }
    }

    private func unregisterEsc() {
        if escRegistered {
            hotkey.unregister(id: Config.escID)
            escRegistered = false
        }
    }

    func cancel() {
        guard isRecording else { return }
        unregisterEsc()
        Log.write("cancel recording")
        state = .stopping
        Task { @MainActor in
            _ = await Shell.run(Config.pttPath, ["cancel"], env: self.env())
            self.state = .idle
        }
    }
}
