import Foundation

enum ServerState: String {
    case stopped, loading, ready
}

@MainActor
final class ServerManager {
    private(set) var state: ServerState = .stopped {
        didSet {
            if state != oldValue {
                Log.write("server \(state.rawValue)")
                onChange?()
            }
        }
    }
    var onChange: (() -> Void)?
    /// Set by the app: true while recording or transcribing.
    var isBusy: () -> Bool = { false }

    private let monitor = ActivityMonitor()
    private var lastActivity = Date()
    private var loop: Task<Void, Never>?
    private var stopping = false

    func noteActivity() { lastActivity = Date() }

    /// The hotkey path starts the server through ptt-dictate; show loading at once.
    func noteStarting() {
        if state == .stopped {
            state = .loading
            lastActivity = Date()
            monitor.resetOffset()
        }
        kick()
    }

    func launch() async {
        lastActivity = Date()
        monitor.resetOffset()
        let s = await queryStatus()
        state = s
        if s != .stopped {
            Log.write("adopted server (pid from ~/Library/Caches/cohere-transcribe/server.pid)")
        } else if Config.testStartServer {
            await start()
        }
        startLoop()
    }

    func start() async {
        Log.write("starting server")
        _ = await Shell.run(Config.uiPath, ["--start"])
        lastActivity = Date()
        monitor.resetOffset()
        state = .loading
        kick()
    }

    func stop(reason: String = "menu") async {
        guard !stopping else { return }
        stopping = true
        Log.write("stopping server (\(reason))")
        _ = await Shell.run(Config.uiPath, ["--stop"])
        state = .stopped
        stopping = false
    }

    func refreshNow() {
        Task { @MainActor in
            let s = await self.queryStatus()
            self.apply(s)
        }
    }

    /// Stop the server synchronously (shutdown path).
    func stopSync() {
        _ = Shell.runSync(Config.uiPath, ["--stop"])
        state = .stopped
    }

    // MARK: polling

    private func queryStatus() async -> ServerState {
        let r = await Shell.run(Config.uiPath, ["--status"])
        switch r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "ready": return .ready
        case "loading": return .loading
        default: return .stopped
        }
    }

    private func apply(_ s: ServerState) {
        if stopping { return }
        if state == .stopped && s != .stopped {
            // started by something else (for example ptt-dictate): count it as activity
            lastActivity = Date()
            monitor.resetOffset()
        }
        state = s
    }

    private func startLoop() {
        loop?.cancel()
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let interval = self.state == .loading ? Config.pollReady : Config.pollIdle
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                if Task.isCancelled { return }
                await self.tick()
            }
        }
    }

    /// Poll again soon (restarts the loop with a short first wait).
    private func kick() {
        loop?.cancel()
        loop = Task { @MainActor [weak self] in
            var first = true
            while !Task.isCancelled {
                guard let self else { return }
                let interval = first ? 0.2 : (self.state == .loading ? Config.pollReady : Config.pollIdle)
                first = false
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                if Task.isCancelled { return }
                await self.tick()
            }
        }
    }

    private func tick() async {
        if stopping { return }
        if state != .stopped {
            if isBusy() { lastActivity = Date() }
            let mon = monitor
            let open = await Task.detached { mon.hasOpenConnections() }.value
            if open { lastActivity = Date() }
            let seen = await Task.detached { mon.scanLog() }.value
            if seen { lastActivity = Date() }
        }
        let s = await queryStatus()
        apply(s)
        if state != .stopped, !isBusy() {
            let idle = Date().timeIntervalSince(lastActivity)
            if idle >= Config.idleSeconds {
                Log.write("idle stop after \(Int(idle))s")
                await stop(reason: "idle")
            }
        }
    }
}
