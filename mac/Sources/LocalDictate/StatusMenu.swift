import AppKit
import AVFoundation
import ServiceManagement

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let controller: DictationController
    private let models: ModelManager
    private let library: RecordingLibrary
    private let paste: PasteQueue
    private let quit: () -> Void
    private var statusItem: NSMenuItem?
    private var menuTimer: Timer?

    init(controller: DictationController, models: ModelManager, library: RecordingLibrary, paste: PasteQueue,
         quit: @escaping () -> Void) {
        self.controller = controller
        self.models = models
        self.library = library
        self.paste = paste
        self.quit = quit
        super.init()
        menu.delegate = self
        item.menu = menu
        refreshIcon()
    }

    private var symbol: String {
        if controller.isRecording { return "mic.fill" }
        if controller.isTranscribing { return "waveform" }
        switch models.state {
        case .downloading, .verifying: return "arrow.down.circle"
        case .loading: return "hourglass"
        default: break
        }
        if let at = controller.lastErrorAt, Date().timeIntervalSince(at) < 5 { return "exclamationmark.triangle" }
        switch models.state {
        case .notDownloaded, .failed: return "mic.slash"
        default: return "mic"
        }
    }

    func refreshIcon() {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LocalDictate")
        image?.isTemplate = true
        item.button?.image = image
        statusItem?.title = statusText
    }

    private var statusText: String {
        if controller.isRecording {
            guard let start = controller.recordingStartedAt else { return "Recording" }
            return "Recording " + Self.duration(Int(Date().timeIntervalSince(start)))
        }
        if controller.isTranscribing { return "Transcribing (\(max(1, library.pendingCount + (library.retryingID != nil ? 1 : 0))))" }
        switch models.state {
        case .ready: return "Ready"
        case .downloading(let f): return "Model: downloading \(Int(f * 100))%"
        case .verifying: return "Model: verifying"
        case .loading: return "Model: loading (first time can take a minute)"
        case .notDownloaded: return "Model: not downloaded"
        case .failed(let m): return m
        }
    }

    // MARK: menu

    /// While the menu is open, the Recording line counts up once a second.
    func menuWillOpen(_ menu: NSMenu) {
        menuTimer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.statusItem?.title = self.statusText
            }
        }
        RunLoop.main.add(t, forMode: .common)
        menuTimer = t
    }

    func menuDidClose(_ menu: NSMenu) {
        menuTimer?.invalidate()
        menuTimer = nil
    }

    /// 0:42, 12:05, 1:02:03.
    static func duration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        statusItem = add(statusText)
        add(controller.hotkeyOK ? "Hold Ctrl-Space to dictate, tap to latch" : "Hotkey unavailable (in use)")
        if let err = controller.lastError, !err.isEmpty {
            let oneLine = err.replacingOccurrences(of: "\n", with: " ")
            add(oneLine.count > 80 ? String(oneLine.prefix(80)) + "..." : oneLine)
        }
        menu.addItem(.separator())

        let last = action("Copy Last Transcript", #selector(copyLast))
        last.isEnabled = library.latestText() != nil

        switch models.state {
        case .notDownloaded: action("Download Model (about 530 MB)", #selector(downloadModel))
        case .failed: action("Retry Model Download", #selector(downloadModel))
        default: break
        }
        let cancel = action("Cancel Recording", #selector(cancelRecording))
        cancel.isEnabled = controller.isRecording

        let recentItem = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
        recentItem.submenu = recentMenu()
        menu.addItem(recentItem)
        let clear = action("Clear All Recordings...", #selector(clearAll))
        clear.isEnabled = library.deletableCount > 0
        action("Open Recordings Folder", #selector(openRecordings))
        menu.addItem(.separator())

        let login = action("Start at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: add("Microphone: Allowed")
        case .denied, .restricted: action("Microphone: Not allowed - open settings", #selector(openMicrophone))
        default: add("Microphone: Not asked yet")
        }
        if PasteQueue.accessibilityAllowed {
            add("Accessibility: Allowed")
        } else {
            action("Accessibility: Not allowed - open settings", #selector(openAccessibility))
        }
        menu.addItem(.separator())
        action("Quit LocalDictate", #selector(quitApp))
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    private func recentMenu() -> NSMenu {
        let sub = NSMenu()
        let items = library.recent(limit: 10)
        if items.isEmpty {
            let i = NSMenuItem(title: "No recordings yet", action: nil, keyEquivalent: "")
            i.isEnabled = false
            sub.addItem(i)
            return sub
        }
        for r in items {
            var title = "\(Self.timeFormatter.string(from: r.createdAt))  \(Self.duration(r.seconds))  "
            var actions: [(String, Selector)] = []
            switch r.kind {
            case .text(let t):
                title += String(t.replacingOccurrences(of: "\n", with: " ").prefix(50))
                actions = [("Copy", #selector(copyRecent(_:))), ("Save to Note", #selector(saveRecentToNote(_:)))]
            case .transcribing:
                title += "(transcribing)"
            case .failed(let hasAudio):
                title += hasAudio ? "(failed)" : "(failed, audio deleted)"
                if hasAudio { actions = [("Retry", #selector(retryRecent(_:)))] }
            case .noSpeech(let hasAudio):
                title += hasAudio ? "(no speech)" : "(no speech, audio deleted)"
                if hasAudio { actions = [("Retry", #selector(retryRecent(_:)))] }
            }
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            guard library.canDelete(r.id) else {
                i.isEnabled = false
                sub.addItem(i)
                continue
            }
            actions += [("Show in Finder", #selector(showRecentInFinder(_:))), ("Delete", #selector(deleteRecent(_:)))]
            let options = NSMenu()
            for (label, sel) in actions {
                if label == "Show in Finder" && options.items.count > 0 { options.addItem(.separator()) }
                let a = NSMenuItem(title: label, action: sel, keyEquivalent: "")
                a.target = self
                a.representedObject = r.id
                options.addItem(a)
            }
            i.submenu = options
            sub.addItem(i)
        }
        return sub
    }

    @discardableResult
    private func add(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        menu.addItem(i)
        return i
    }

    @discardableResult
    private func action(_ title: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        menu.addItem(i)
        return i
    }

    // MARK: actions

    @objc private func downloadModel() { models.download() }
    @objc private func cancelRecording() { controller.cancel() }

    @objc private func copyLast() {
        guard let text = library.latestText() else { return }
        paste.copy(text)
    }

    @objc private func showRecentInFinder(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        NSWorkspace.shared.activateFileViewerSelecting([library.folder(for: id)])
    }

    @objc private func deleteRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        library.delete(id)
    }

    @objc private func clearAll() {
        let n = library.deletableCount
        guard n > 0 else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Delete all \(n) recording\(n == 1 ? "" : "s")?"
        alert.informativeText = "Transcripts and any audio still kept are deleted. This can't be undone."
        alert.addButton(withTitle: "Delete All")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { library.clearAll() }
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let rec = library.recording(id) else { return }
        paste.copy(library.currentText(for: rec))
    }

    /// Runs the "LocalDictate to Note" shortcut (synced from the iPhone) with the transcript on the
    /// clipboard, the same handoff the iPhone app uses; it saves to Notes' "transcriptions" folder.
    @objc private func saveRecentToNote(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let rec = library.recording(id) else { return }
        paste.copy(library.currentText(for: rec))
        let url = URL(string: "shortcuts://run-shortcut?name=LocalDictate%20to%20Note&input=clipboard")!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            Log.write("save to note: \(id)")
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func retryRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Task { @MainActor in
            do {
                let text = try await self.library.retry(id)
                if text.isEmpty {
                    self.controller.setError("Retry found no speech")
                } else {
                    self.paste.copy(text)
                    self.controller.setError("Retry done; text copied")
                }
            } catch {
                self.controller.setError(error.localizedDescription)
            }
        }
    }

    @objc private func openRecordings() {
        try? FileManager.default.createDirectory(at: Config.recordingsRoot, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Config.recordingsRoot)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                Log.write("start at login: off")
            } else {
                try SMAppService.mainApp.register()
                Log.write("start at login: on")
            }
        } catch {
            Log.write("start at login failed: \(error)")
        }
    }

    @objc private func openMicrophone() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() { quit() }
}
