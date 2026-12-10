import AppKit
import Carbon
import DictateCore
import DictateEngine
import Foundation

/// Test modes that run the real library, engine and retention code with no microphone,
/// no hotkey, no pasteboard and no NSApplication (PORT-PLAN 4.7).
enum CLI {
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var lastDecile = -1
        func report(_ f: Double) {
            lock.lock(); defer { lock.unlock() }
            let d = Int(f * 10)
            if d != lastDecile {
                lastDecile = d
                FileHandle.standardError.write(Data("download \(d * 10)%\n".utf8))
            }
        }
    }

    private static func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

    private static func value(of flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    @MainActor
    static func run(_ args: [String]) async -> Int32 {
        let mode = args.first ?? ""
        switch mode {
        case "--download-model": return await downloadModel()
        case "--transcribe-file":
            guard let file = args.count > 1 ? args[1] : nil, let store = value(of: "--store", in: args) else {
                err("usage: --transcribe-file <audio> --store <dir>"); return 1
            }
            return await transcribeFile(file, store: store)
        case "--sweep":
            guard let store = value(of: "--store", in: args) else { err("usage: --sweep --store <dir>"); return 1 }
            let lib = RecordingLibrary(root: URL(fileURLWithPath: store))
            for id in lib.sweep() { print(id) }
            return 0
        case "--retry":
            guard let id = args.count > 1 ? args[1] : nil, let store = value(of: "--store", in: args) else {
                err("usage: --retry <id> --store <dir>"); return 1
            }
            let lib = RecordingLibrary(root: URL(fileURLWithPath: store))
            do {
                let text = try await lib.retry(id)
                print(text)
                return 0
            } catch {
                err("retry failed: \(error.localizedDescription)")
                return 1
            }
        case "--share-prompts":
            // The join the Share Prompts menu item runs, on this Mac's own list, without saving the folder.
            guard let dir = args.count > 1 ? args[1] : nil else { err("usage: --share-prompts <dir>"); return 1 }
            do {
                let folder = URL(fileURLWithPath: dir)
                let list = try SharedPrompts.link(local: StatusMenu.loadLocalPrompts(), folder: folder)
                for p in list { print(p.name) }
                // The folder's other text files, each a prompt of its own.
                for p in (try? PromptFiles.read(folder: folder)) ?? [] { print("\(p.name)  [file \(p.file ?? ""), \(p.text.utf8.count) bytes]") }
                return 0
            } catch {
                err("share failed: \(error.localizedDescription)")
                return 1
            }
        case "--shortcut":
            // How a combination is named and judged: key code, then Carbon modifier flags
            // (control 4096, option 2048, shift 512, command 256, added together).
            guard args.count > 2, let code = UInt32(args[1]), let mods = UInt32(args[2]) else {
                err("usage: --shortcut <key code> <modifier flags>"); return 1
            }
            let s = Shortcut(keyCode: code, mods: mods)
            let hotkey = Hotkey()
            let free = hotkey.register(id: Config.probeID, keyCode: s.keyCode, mods: s.mods)
            hotkey.unregister(id: Config.probeID)
            print("\(s.display) | \(s.spoken) | \(s.problem ?? "usable") | macOS hands it over: \(free)")
            return 0
        case "--test-shortcut-window":
            return testShortcutWindow(pictures: args.count > 1 ? URL(fileURLWithPath: args[1], isDirectory: true) : nil)
        default:
            err("unknown mode \(mode)")
            return 1
        }
    }

    /// Shows the Change Shortcut window for about three seconds and works it with made-up key
    /// presses: a bare letter, the current shortcut, a taken one, then a free one and Save.
    /// Saves nothing and registers nothing. With a folder, leaves two pictures of the window there.
    @MainActor
    private static func testShortcutWindow(pictures: URL?) -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let taken = Shortcut(keyCode: UInt32(kVK_ANSI_K), mods: UInt32(cmdKey))
        let recorder = ShortcutRecorder(current: .standard) { $0 != taken }
        func key(_ code: Int, _ flags: NSEvent.ModifierFlags) {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: recorder.windowNumber, context: nil, characters: "",
                                           charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code)) else { return }
            NSApp.postEvent(e, atStart: false)
        }
        var failures = 0
        func expect(_ what: String, shown: String, noteHas: String, canSave: Bool) {
            let ok = recorder.shownShortcut == shown && recorder.shownNote.contains(noteHas) && recorder.canSave == canSave
            if !ok { failures += 1 }
            print("\(ok ? "ok  " : "FAIL") \(what): shows \"\(recorder.shownShortcut)\", note \"\(recorder.shownNote)\", Save \(recorder.canSave ? "on" : "off")")
        }
        func picture(_ name: String) {
            guard let pictures, let png = recorder.snapshot() else { return }
            try? png.write(to: pictures.appendingPathComponent(name))
        }
        let steps: [(Double, () -> Void)] = [
            (0.3, { expect("opens", shown: "⌃Space", noteHas: "Now: Control-Space", canSave: false) }),
            (0.4, { key(kVK_ANSI_D, []) }),
            (0.6, { expect("bare D", shown: "D", noteHas: "Add Control", canSave: false) }),
            (0.7, { key(kVK_Space, .control) }),
            (0.9, { expect("the current one", shown: "⌃Space", noteHas: "the one you have now", canSave: false) }),
            (1.0, { key(kVK_ANSI_K, .command) }),
            (1.2, { expect("one macOS refuses", shown: "⌘K", noteHas: "macOS wouldn't set up Command-K", canSave: false) }),
            (1.3, { key(kVK_Escape, .option) }),
            (1.5, { expect("Esc with a modifier", shown: "⌥Esc", noteHas: "Esc is taken", canSave: false) }),
            (1.6, { key(kVK_ANSI_V, .command) }),
            (1.8, { expect("the paste keys", shown: "⌘V", noteHas: "LocalDictate pastes with it", canSave: false) }),
            (1.9, { key(kVK_F5, []) }),
            (2.1, { expect("a function key alone", shown: "F5", noteHas: "Save to use F5", canSave: true) }),
            (2.2, { key(kVK_ANSI_D, [.option, .command]) }),   // the Dock's own, where that is switched on
            (2.4, { picture("shortcut-window-refused.png") }),
            (2.5, { key(kVK_Space, [.option, .shift]) }),
            (2.7, { expect("a free one", shown: "⌥⇧Space", noteHas: "Save to use Option-Shift-Space", canSave: true) }),
            (2.8, { picture("shortcut-window-picked.png") }),
            (2.9, { recorder.press(button: 0) }),
        ]
        for (delay, step) in steps {
            let t = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { step() } }
            RunLoop.main.add(t, forMode: .common)
        }
        // If the keys never arrive, Cancel ends the window so the test can't hang.
        let bail = Timer(timeInterval: 5, repeats: false) { _ in MainActor.assumeIsolated { recorder.press(button: 1) } }
        RunLoop.main.add(bail, forMode: .common)
        let result = recorder.run()
        let saved = result?.spoken ?? "nothing"
        if saved != "Option-Shift-Space" { failures += 1 }
        print("\(saved == "Option-Shift-Space" ? "ok  " : "FAIL") Save returned: \(saved)")

        // What gets saved for a shortcut, and what saved numbers are read as.
        func check(_ what: String, _ ok: Bool) {
            if !ok { failures += 1 }
            print("\(ok ? "ok  " : "FAIL") \(what)")
        }
        let picked = Shortcut(keyCode: UInt32(kVK_ANSI_D), mods: UInt32(controlKey | optionKey))
        check("nothing saved reads as Control-Space", Shortcut.from(code: nil, mods: nil) == .standard)
        check("a saved shortcut reads back", picked.stored.map { Shortcut.from(code: $0.code, mods: $0.mods) } == picked)
        check("Control-Space is saved as nothing", Shortcut.standard.stored == nil)
        check("a saved Esc reads as Control-Space", Shortcut.from(code: kVK_Escape, mods: optionKey) == .standard)
        return failures == 0 ? 0 : 1
    }

    @MainActor
    private static func downloadModel() async -> Int32 {
        do {
            let p = Progress()
            let dir = try await ModelInstaller(base: Config.modelBase).install { phase in
                if case .downloading(let f) = phase { p.report(f) }
            }
            try await MacEngine.shared.loadModelsIfNeeded()
            print(dir.path)
            return 0
        } catch {
            err("download failed: \(error.localizedDescription)")
            return 1
        }
    }

    @MainActor
    private static func transcribeFile(_ file: String, store: String) async -> Int32 {
        let lib = RecordingLibrary(root: URL(fileURLWithPath: store))
        var outcome: RecordingLibrary.Outcome?
        lib.onFinished = { _, o in outcome = o }
        lib.bootstrap(startTimer: false)
        do {
            let samples = try AudioFileLoader.floats(from: URL(fileURLWithPath: file))
            let (folder, id) = try lib.create()
            let wav = try WAVWriter(url: folder.appendingPathComponent(RecordingStore.segmentFileName(1)))
            var cutter = PieceCutter()
            var pieces: [Piece] = []
            var i = 0
            while i < samples.count {
                let chunk = Array(samples[i..<min(i + 16_000, samples.count)])
                try wav.append(floats: chunk)
                pieces += cutter.append(chunk)
                i += 16_000
            }
            pieces += cutter.flush()
            try wav.sync()
            try wav.close()
            lib.segmentOpened(Segment(file: RecordingStore.segmentFileName(1), startSample: 0), for: id)
            lib.segmentClosed(RecordingStore.segmentFileName(1), samples.count, for: id)
            lib.register(pieces, for: id)
            lib.markFinishing(id)
            let deadline = Date().addingTimeInterval(Config.transcribeTimeout)
            while outcome == nil && Date() < deadline {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard let outcome else { err("timeout"); return 1 }
            let rec = lib.recording(id)
            let audio = (rec.map { lib.hasAudio($0.id) } ?? false) ? "kept" : "deleted"
            err("result id=\(id) status=\(rec?.status.rawValue ?? "?") pieces=\(rec?.pieces.count ?? 0) audio=\(audio)")
            switch outcome {
            case .text(let t): print(t); return 0
            case .noSpeech: return 2
            case .failed(let e): err("failed: \(e)"); return 1
            }
        } catch {
            err("error: \(error.localizedDescription)")
            return 1
        }
    }
}
