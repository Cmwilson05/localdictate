import AppKit
import DictateCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let library = RecordingLibrary()
    private let models = ModelManager()
    private let paste = PasteQueue()
    private var hotkey: Hotkey!
    private var controller: DictationController!
    private var menu: StatusMenu!
    private var shuttingDown = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("launch 0.2")
        UserDefaults.standard.removeObject(forKey: "mode")
        Log.write("transcripts: \(TranscriptStyle.load().rawValue)")
        let excluded = RecordingStore(root: Config.recordingsRoot).excludeFromBackup()
        Log.write("recordings kept out of Time Machine: \(excluded)")
        try? FileManager.default.createDirectory(at: Config.modelBase, withIntermediateDirectories: true)

        hotkey = Hotkey()
        controller = DictationController(hotkey: hotkey, library: library, models: models, paste: paste)
        models.dictationActive = { [weak self] in
            guard let self else { return false }
            return self.controller.isRecording || self.library.pendingCount > 0 || self.library.retryingID != nil
        }
        models.onReady = { [weak self] in
            guard let self else { return }
            Task { await self.library.drainPending() }
        }
        menu = StatusMenu(controller: controller, models: models, library: library, paste: paste) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.shutdown()
                exit(0)
            }
        }
        let refresh: () -> Void = { [weak self] in self?.menu.refreshIcon() }
        models.onChange = refresh
        controller.onChange = refresh
        library.onChange = refresh

        library.bootstrap()
        models.launch()
        if Config.noHotkey {
            Log.write("hotkey skipped (DICTATE_NO_HOTKEY)")
        } else {
            controller.registerHotkey()
        }
    }

    /// Quit menu, SIGTERM and SIGINT all end here.
    func shutdown() async {
        if shuttingDown {
            // a second request waits for the first to finish
            while true { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        shuttingDown = true
        let started = Date()
        Log.write("quit requested")
        controller.shuttingDown = true
        hotkey.unregisterAll()
        if controller.isRecording { controller.stopForQuit() }
        while library.pendingCount > 0 && Date().timeIntervalSince(started) < Config.shutdownWait {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // A paste finishing in this window still goes through PasteQueue.
        while paste.isBusy && Date().timeIntervalSince(started) < Config.shutdownWait {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let left = library.pendingCount
        Log.write(String(format: "quit: done in %.1fs, %d left for next launch", Date().timeIntervalSince(started), left))
    }
}
