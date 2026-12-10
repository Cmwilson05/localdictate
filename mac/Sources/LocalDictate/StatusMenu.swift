import AppKit
import AVFoundation
import DictateCore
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
    /// Read from Prompts.txt each time the menu opens, so edits show without a restart.
    private var prompts: [Prompt] = []

    static let localPromptsFile = Config.appSupport.appendingPathComponent(PromptFile.fileName)
    private static let sharedFolderKey = "promptsFolder"
    /// The folder the prompts are shared through, once Share Prompts in a Folder has been used.
    static var sharedFolder: URL? {
        UserDefaults.standard.string(forKey: sharedFolderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    static var promptsFile: URL { sharedFolder.map(SharedPrompts.fileURL(in:)) ?? localPromptsFile }
    /// The shared file's last good read, for when its folder is slow to answer.
    private static let sharedCache = PromptCache()

    init(controller: DictationController, models: ModelManager, library: RecordingLibrary, paste: PasteQueue,
         quit: @escaping () -> Void) {
        self.controller = controller
        self.models = models
        self.library = library
        self.paste = paste
        self.quit = quit
        super.init()
        menu.delegate = self
        // Each item says for itself whether it can be used. Left on, AppKit switches every item
        // with an action back on, so Cancel Recording looked usable with nothing recording.
        menu.autoenablesItems = false
        item.menu = menu
        refreshIcon()
        Self.primeSharedPrompts()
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
        let shortcut = controller.shortcut.spoken
        add(controller.hotkeyOK ? "Hold \(shortcut) to dictate, tap to latch" : "\(shortcut) is unavailable (in use)")
        if let err = controller.lastError, !err.isEmpty {
            let oneLine = err.replacingOccurrences(of: "\n", with: " ")
            add(oneLine.count > 80 ? String(oneLine.prefix(80)) + "..." : oneLine)
        }
        menu.addItem(.separator())

        prompts = Self.loadPrompts()
        let last = action("Copy Last Transcript", #selector(copyLast))
        last.isEnabled = library.latestText() != nil
        if !prompts.isEmpty {
            let with = NSMenuItem(title: "Copy Last with", action: nil, keyEquivalent: "")
            with.submenu = promptMenu(for: nil)
            with.isEnabled = last.isEnabled
            menu.addItem(with)
        }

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
        action("Edit Prompts...", #selector(editPrompts))
        if let folder = Self.sharedFolder {
            // The name comes from the path alone, so building the menu never touches a cloud folder.
            let name = folder.lastPathComponent == "com~apple~CloudDocs" ? "iCloud Drive" : folder.lastPathComponent
            action("Stop Sharing Prompts (\(name))", #selector(stopSharingPrompts))
        } else {
            action("Share Prompts in a Folder...", #selector(sharePrompts))
        }
        menu.addItem(.separator())

        menu.addItem(.sectionHeader(title: "Transcripts"))
        let style = TranscriptStyle.load()
        for s in TranscriptStyle.allCases {
            let i = action(s.title, #selector(setStyle(_:)))
            i.representedObject = s.rawValue
            i.state = s == style ? .on : .off
            i.toolTip = s.summary
        }
        menu.addItem(.separator())

        let change = action("Change Shortcut...", #selector(changeShortcut))
        change.isEnabled = !controller.isRecording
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
                actions = [("Copy", #selector(copyRecent(_:)))]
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
                if label == "Copy" && !prompts.isEmpty {
                    let with = NSMenuItem(title: "Copy with", action: nil, keyEquivalent: "")
                    with.submenu = promptMenu(for: r.id)
                    options.addItem(with)
                }
            }
            i.submenu = options
            sub.addItem(i)
        }
        return sub
    }

    /// What a Copy with item carries: the recording (nil for the newest) and the prompt.
    private struct PromptPick {
        let id: String?
        let prompt: Prompt
    }

    private func promptMenu(for id: String?) -> NSMenu {
        let sub = NSMenu()
        for p in prompts {
            // The shared folder's files come after the Prompts.txt ones, under a line.
            if p.file != nil, sub.items.last.map({ !$0.isSeparatorItem }) == true,
               (sub.items.last?.representedObject as? PromptPick)?.prompt.file == nil {
                sub.addItem(.separator())
            }
            let i = NSMenuItem(title: p.name, action: #selector(copyWithPrompt(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = PromptPick(id: id, prompt: p)
            sub.addItem(i)
        }
        return sub
    }

    /// This Mac's own Prompts.txt if it exists, else the built-in defaults until Edit Prompts first writes the file.
    static func loadLocalPrompts() -> [Prompt] {
        guard let s = try? String(contentsOf: localPromptsFile, encoding: .utf8) else { return Prompt.defaults }
        return PromptFile.parse(s)
    }

    /// With a shared folder, its file. The read runs off the main thread and the menu waits a
    /// moment for it, then falls back to the last good list (or, before any read has worked,
    /// this Mac's own file), so a file still coming down from the cloud can't hang the menu.
    static func loadPrompts() -> [Prompt] {
        guard let folder = sharedFolder else { return loadLocalPrompts() }
        let cache = sharedCache
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            if let read = readShared(folder) { cache.set(read) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 0.4)
        return cache.get() ?? loadLocalPrompts()
    }

    /// Reads the shared file once at launch, so the first time the menu opens it already has the list.
    private static func primeSharedPrompts() {
        guard let folder = sharedFolder else { return }
        let cache = sharedCache
        DispatchQueue.global(qos: .utility).async {
            if let read = readShared(folder) { cache.set(read) }
        }
    }

    /// The shared folder's prompts: the Prompts.txt list, then each other text file as a prompt
    /// of its own (`PromptFiles`). Nil when neither could be read.
    nonisolated static func readShared(_ folder: URL) -> [Prompt]? {
        let list = try? SharedPrompts.read(folder: folder)
        let files = try? PromptFiles.read(folder: folder)
        if list == nil, files == nil { return nil }
        return (list ?? []) + (files ?? [])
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

    /// Applies to whatever is transcribed after it, Retry included.
    @objc private func setStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let s = TranscriptStyle(rawValue: raw) else { return }
        s.save()
        Log.write("transcripts: \(s.rawValue)")
    }
    @objc private func cancelRecording() { controller.cancel() }

    @objc private func copyLast() {
        guard let text = library.latestText() else { return }
        paste.copy(text)
    }

    @objc private func copyWithPrompt(_ sender: NSMenuItem) {
        guard let pick = sender.representedObject as? PromptPick else { return }
        let text: String?
        if let id = pick.id {
            text = library.recording(id).map { library.currentText(for: $0) }
        } else {
            text = library.latestText()
        }
        guard let text, !text.isEmpty else { return }
        paste.copy(pick.prompt.applied(to: text))
    }

    /// Asks for a new dictation shortcut. The current one is let go while the window is open,
    /// so pressing it there shows it and doesn't start a recording.
    @objc private func changeShortcut() {
        guard !controller.isRecording else { return }
        controller.suspendHotkey()
        NSApp.activate()
        let recorder = ShortcutRecorder(current: controller.shortcut) { [controller] in controller.canRegister($0) }
        let asked = recorder.run()
        if !controller.resumeHotkey(with: asked), let asked {
            controller.setError("macOS wouldn't set up \(asked.spoken). The shortcut is still \(controller.shortcut.spoken).")
        }
    }

    /// Opens Prompts.txt in TextEdit, writing it from the defaults the first time.
    @objc private func editPrompts() {
        let url = Self.promptsFile
        do {
            if let folder = Self.sharedFolder {
                // Reading first brings down a file that is still in the cloud, so it is never taken for missing.
                if try SharedPrompts.read(folder: folder) == nil { try SharedPrompts.write(Prompt.defaults, folder: folder) }
            } else if !FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.createDirectory(at: Config.appSupport, withIntermediateDirectories: true)
                try PromptFile.document(Prompt.defaults).write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            controller.setError("Couldn't open Prompts.txt: \(error.localizedDescription)")
            return
        }
        if let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Puts the prompts in a folder the iPhone can reach too, such as one in iCloud Drive. If the
    /// folder already has a Prompts.txt, that list is taken and this Mac's extras are added to it.
    @objc private func sharePrompts() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose a folder your iPhone can see too, such as a LocalDictate folder in iCloud Drive. Prompts.txt goes in it."
        let iCloudDrive = URL(fileURLWithPath: Config.home)
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if FileManager.default.fileExists(atPath: iCloudDrive.path) { panel.directoryURL = iCloudDrive }
        NSApp.activate()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let list = try SharedPrompts.link(local: Self.loadLocalPrompts(), folder: folder)
            Self.sharedCache.set(list + ((try? PromptFiles.read(folder: folder)) ?? []))
            UserDefaults.standard.set(folder.path, forKey: Self.sharedFolderKey)
            Log.write("prompts: shared in a folder")
        } catch {
            controller.setError("Couldn't share prompts there: \(error.localizedDescription)")
        }
    }

    /// Back to this Mac's own file, which takes the shared list as it stands. The shared file stays where it is.
    @objc private func stopSharingPrompts() {
        guard let folder = Self.sharedFolder else { return }
        if let list = try? SharedPrompts.read(folder: folder) {
            let old = try? String(contentsOf: Self.localPromptsFile, encoding: .utf8)
            try? FileManager.default.createDirectory(at: Config.appSupport, withIntermediateDirectories: true)
            try? PromptFile.document(list, replacing: old).write(to: Self.localPromptsFile, atomically: true, encoding: .utf8)
        }
        UserDefaults.standard.removeObject(forKey: Self.sharedFolderKey)
        Log.write("prompts: sharing stopped")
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

/// The last list read from a shared prompts file, behind a lock so the read can run off the main thread.
private final class PromptCache: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [Prompt]?

    func get() -> [Prompt]? {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ v: [Prompt]) {
        lock.lock(); defer { lock.unlock() }
        value = v
    }
}
