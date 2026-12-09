import AppKit
import ServiceManagement

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let server: ServerManager
    private let controller: DictationController
    private let quit: () -> Void

    init(server: ServerManager, controller: DictationController, quit: @escaping () -> Void) {
        self.server = server
        self.controller = controller
        self.quit = quit
        super.init()
        menu.delegate = self
        item.menu = menu
        refreshIcon()
    }

    private var symbol: String {
        if controller.isRecording { return "mic.fill" }
        if controller.state == .stopping || controller.inflight > 0 { return "waveform" }
        if server.state == .loading { return "hourglass" }
        if let at = controller.lastErrorAt, Date().timeIntervalSince(at) < 5 { return "exclamationmark.triangle" }
        return "mic"
    }

    func refreshIcon() {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LocalDictate")
        image?.isTemplate = true
        item.button?.image = image
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        server.refreshNow()
        menu.removeAllItems()

        var status = "Server: \(server.state.rawValue)"
        if controller.isRecording { status += " - recording" }
        if controller.inflight > 0 { status += " - transcribing (\(controller.inflight))" }
        add(status)
        add(controller.hotkeyOK ? "Hold Ctrl-Space to dictate, tap to latch" : "Hotkey unavailable (in use)")
        if let err = controller.lastError, !err.isEmpty {
            let oneLine = err.replacingOccurrences(of: "\n", with: " ")
            add(oneLine.count > 80 ? String(oneLine.prefix(80)) + "..." : oneLine)
        }
        menu.addItem(.separator())

        let running = server.state != .stopped
        let startStop = NSMenuItem(title: running ? "Stop Server" : "Start Server",
                                   action: #selector(toggleServer), keyEquivalent: "")
        startStop.target = self
        startStop.isEnabled = running ? !controller.isBusy : true
        menu.addItem(startStop)

        action("Open Transcribe Page", #selector(openPage))
        action("Open Recordings Folder", #selector(openRecordings))
        let cancel = action("Cancel Recording", #selector(cancelRecording))
        cancel.isEnabled = controller.isRecording
        menu.addItem(.separator())

        let clean = action("Clean", #selector(setClean))
        clean.state = Config.mode == "clean" ? .on : .off
        let verbatim = action("Verbatim", #selector(setVerbatim))
        verbatim.state = Config.mode == "verbatim" ? .on : .off

        let login = action("Start at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off

        if Paster.accessibilityAllowed {
            add("Accessibility: Allowed")
        } else {
            action("Accessibility: Not allowed - open settings", #selector(openAccessibility))
        }
        menu.addItem(.separator())
        action("Quit LocalDictate", #selector(quitApp))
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

    @objc private func toggleServer() {
        Task { @MainActor in
            if self.server.state == .stopped { await self.server.start() } else { await self.server.stop() }
        }
    }

    @objc private func openPage() { Shell.fire(Config.uiPath) }
    @objc private func openRecordings() { Shell.fire(Config.pttPath, ["--open"]) }
    @objc private func cancelRecording() { controller.cancel() }
    @objc private func setClean() { Config.mode = "clean" }
    @objc private func setVerbatim() { Config.mode = "verbatim" }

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

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() { quit() }
}
