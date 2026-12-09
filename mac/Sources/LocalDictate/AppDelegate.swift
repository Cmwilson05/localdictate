import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let server = ServerManager()
    private var hotkey: Hotkey!
    private var controller: DictationController!
    private var menu: StatusMenu!
    private var shuttingDown = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("launch (idle \(Int(Config.idleSeconds))s)")
        hotkey = Hotkey()
        controller = DictationController(hotkey: hotkey, server: server)
        server.isBusy = { [weak self] in self?.controller.isBusy ?? false }
        menu = StatusMenu(server: server, controller: controller) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.shutdown()
                exit(0)
            }
        }
        let refresh: () -> Void = { [weak self] in self?.menu.refreshIcon() }
        server.onChange = refresh
        controller.onChange = refresh
        controller.registerHotkey()
        Task { @MainActor in await self.server.launch() }
    }

    /// Quit menu, SIGTERM and SIGINT all end here.
    func shutdown() async {
        if shuttingDown {
            // a second request waits for the first to finish
            while true { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        shuttingDown = true
        Log.write("quit requested")
        controller.shuttingDown = true
        hotkey.unregisterAll()

        if let pid = ffmpegPid() {
            kill(pid, SIGINT)
            for _ in 0..<60 {
                if kill(pid, 0) != 0 { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            Log.write("quit: recording finalized and kept")
        }
        for _ in 0..<150 {
            if controller.inflight == 0 { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        server.stopSync()
        Log.write("quit: server stopped")
    }

    private func ffmpegPid() -> pid_t? {
        guard let raw = try? String(contentsOfFile: Config.ffmpegPidFile, encoding: .utf8) else { return nil }
        guard let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)), kill(pid, 0) == 0 else { return nil }
        let r = Shell.runSync("/bin/ps", ["-p", String(pid), "-o", "command="])
        return r.stdout.contains("ffmpeg") ? pid : nil
    }
}
