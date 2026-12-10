#if DEBUG
import Foundation
import UIKit

/// DEBUG-only launch arguments for the simulator checks (plan section 7, step 6).
/// Pass them as `-debugDownloadModel YES` and so on. Nothing here records from a microphone.
enum DebugLaunch {
    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func run() {
        let d = UserDefaults.standard
        if d.bool(forKey: "debugDownloadModel") {
            Task { @MainActor in ModelStore.shared.startDownload() }
        }
        if d.bool(forKey: "debugSelfTest") {
            Task { @MainActor in await selfTest() }
        }
        if d.bool(forKey: "debugFakeActivity") {
            Task { @MainActor in await fakeActivity() }
        }
        if d.bool(forKey: "debugCrashMidRecording") {
            Task { @MainActor in crashMidRecording() }
        }
        if d.bool(forKey: "debugSharePrompts") {
            // Shares the prompts through Documents/SharedPrompts, standing in for a folder picked in Files.
            Task { @MainActor in
                let folder = docs.appendingPathComponent("SharedPrompts", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                await PromptStore.shared.share(in: folder)
            }
        }
    }

    private static func write(_ text: String, to name: String) {
        try? text.write(to: docs.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// Runs the PieceCutter and TranscriptionEngine over Documents/selftest.wav as live audio:
    /// 4096-sample buffers, pieces, silence gate, split retry. Writes Documents/selftest.txt.
    @MainActor
    static func selfTest() async {
        let c = DictationController.shared
        do {
            let audio = try WAVWriter.readFloats(url: docs.appendingPathComponent("selftest.wav"))
            let (folder, rec0) = try c.store.create()
            var rec = rec0
            let w = try WAVWriter(url: folder.appendingPathComponent("segment-001.wav"))
            var cutter = PieceCutter()
            var jobs: [PieceJob] = []
            var i = 0
            while i < audio.count {
                let buf = Array(audio[i..<min(i + 4096, audio.count)])
                try w.append(floats: buf)
                for p in cutter.append(buf) { jobs.append(PieceJob(recordingID: rec.id, index: p.index, startSample: p.startSample, endSample: p.endSample, samples: p.samples)) }
                i += 4096
            }
            for p in cutter.flush() { jobs.append(PieceJob(recordingID: rec.id, index: p.index, startSample: p.startSample, endSample: p.endSample, samples: p.samples)) }
            try w.close()
            rec.segments = [Segment(file: "segment-001.wav", startSample: 0, sampleCount: audio.count, closed: true)]
            rec.pieces = jobs.map { PieceRecord(index: $0.index, startSample: $0.startSample, endSample: $0.endSample) }
            rec.status = .finishing
            rec.endedBy = .stop
            try c.store.save(rec, in: folder)
            c.cache[rec.id] = rec
            await c.engine.setActive(true)
            for j in jobs { await c.engine.enqueue(j) }
            // Wait for the queue to settle (up to 15 minutes on a simulator CPU).
            let deadline = Date().addingTimeInterval(900)
            while Date() < deadline {
                if let r = c.recording(rec.id), TranscriptAssembler.progress(for: r.pieces).pending == 0 { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            let final = c.composedTranscript(for: rec.id)
            let r = c.recording(rec.id)
            let detail = (r?.pieces ?? []).map { "piece \($0.index) [\($0.startSample)-\($0.endSample)] \($0.status.rawValue)\($0.error.map { " error: \($0)" } ?? "")" }.joined(separator: "\n")
            write(final + "\n\n---\n" + detail + "\n", to: "selftest.txt")
            await c.engine.setActive(false)
        } catch {
            write("ERROR: \(error)\n", to: "selftest.txt")
        }
    }

    /// Starts the Live Activity without recording and steps it through the four phases, 8 s each.
    @MainActor
    static func fakeActivity() async {
        let a = DictationController.shared.debugActivityManager()
        let now = Date()
        a.start(recordingID: "fake", state: .init(phase: .recording, runningSince: now, accumulatedSeconds: 0, piecesDone: 0, piecesTotal: 0))
        write("recording\n", to: "fakeactivity.txt")
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        a.update(.init(phase: .paused, accumulatedSeconds: 8, piecesDone: 0, piecesTotal: 0, pausedReason: "another app or a call took the mic"))
        write("paused\n", to: "fakeactivity.txt")
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        a.update(.init(phase: .finishing, accumulatedSeconds: 16, piecesDone: 2, piecesTotal: 5))
        write("finishing\n", to: "fakeactivity.txt")
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        a.update(.init(phase: .done, accumulatedSeconds: 16, piecesDone: 5, piecesTotal: 5))
        write("done\n", to: "fakeactivity.txt")
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        a.end(finalState: .init(phase: .done, accumulatedSeconds: 16, piecesDone: 5, piecesTotal: 5))
    }

    /// Writes a fake recording from selftest.wav with an unclosed segment, then exits without closing it.
    @MainActor
    static func crashMidRecording() {
        let c = DictationController.shared
        do {
            let audio = try WAVWriter.readFloats(url: docs.appendingPathComponent("selftest.wav"))
            let (folder, rec0) = try c.store.create()
            var rec = rec0
            let w = try WAVWriter(url: folder.appendingPathComponent("segment-001.wav"))
            try w.append(floats: audio)
            try w.sync()
            rec.segments = [Segment(file: "segment-001.wav", startSample: 0, sampleCount: 0, closed: false)]
            rec.status = .recording
            try c.store.save(rec, in: folder)
            write("crash recording \(rec.id)\n", to: "crash.txt")
            exit(0)
        } catch {
            write("ERROR: \(error)\n", to: "crash.txt")
        }
    }
}
#endif
