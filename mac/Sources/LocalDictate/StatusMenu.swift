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
        if controller.isRecording { return "Recording" }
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        statusItem = add(statusText)
        add(controller.hotkeyOK ? "Hold Ctrl-Space to dictate, tap to latch" : "Hotkey unavailable (in use)")
        if let err = controller.lastError, !err.isEmpty {
            let oneLine = err.replacingOccurrences(of: "\n", with: " ")
            add(oneLine.count > 80 ? String(oneLine.prefix(80)) + "..." : oneLine)
        }
        menu.addItem(.separator())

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
            let time = Self.timeFormatter.string(from: r.createdAt)
            var title = "\(time)  "
            var sel: Selector?
            switch r.kind {
            case .text(let t):
                let oneLine = t.replacingOccurrences(of: "\n", with: " ")
                title += String(oneLine.prefix(50))
                sel = #selector(copyRecent(_:))
            case .transcribing:
                title += "(transcribing)"
            case .failed(let hasAudio):
                title += hasAudio ? "(failed - click to Retry)" : "(failed, audio deleted)"
                if hasAudio { sel = #selector(retryRecent(_:)) }
            case .noSpeech(let hasAudio):
                title += hasAudio ? "(no speech - click to Retry)" : "(no speech, audio deleted)"
                if hasAudio { sel = #selector(retryRecent(_:)) }
            }
            if case .text = r.kind {
                // A text item opens a submenu: Copy, or Save to Note (user decision 12-09).
                let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let actions = NSMenu()
                for (label, act) in [("Copy", #selector(copyRecent(_:))), ("Save to Note", #selector(saveRecentToNote(_:)))] {
                    let a = NSMenuItem(title: label, action: act, keyEquivalent: "")
                    a.target = self
                    a.representedObject = r.id
                    actions.addItem(a)
                }
                i.submenu = actions
                sub.addItem(i)
                continue
            }
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            if sel != nil {
                i.target = self
                i.representedObject = r.id
            } else {
                i.isEnabled = false
            }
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
