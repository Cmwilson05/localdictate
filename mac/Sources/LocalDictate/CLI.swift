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
        default:
            err("unknown mode \(mode)")
            return 1
        }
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
