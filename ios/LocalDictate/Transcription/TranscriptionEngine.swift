import AVFoundation
import FluidAudio
import Foundation
import UIKit

struct PieceJob: Sendable {
    let recordingID: String
    let index: Int
    let startSample: Int
    let endSample: Int
    var samples: [Float]?
    var key: String { "\(recordingID)#\(index)" }
}

struct PieceResult: Sendable {
    let recordingID: String
    let index: Int
    let status: PieceStatus
    let text: String
    let error: String?
}

enum EngineEvent: Sendable {
    case result(PieceResult)
    case queueEmpty
    case deferred
}

enum EngineError: LocalizedError {
    case modelMissing
    var errorDescription: String? {
        "The speech model is not downloaded. Open LocalDictate and tap Download model."
    }
}

/// Loads the Cohere Transcribe 2.0 Nano models and works through the piece queue (plan 4.3).
actor TranscriptionEngine {
    static let shared = TranscriptionEngine()

    private let pipeline = CoherePipeline()
    private var models: CoherePipeline.LoadedModels?
    private var queue: [PieceJob] = []
    private var inFlight: Set<String> = []
    private var pumping = false
    private var deferUntilForeground = false
    private var modelMissing = false
    private var active = false
    private var unloadTask: Task<Void, Never>?

    private var sink: (@Sendable (EngineEvent) async -> Void)?
    private var sampleLoader: (@Sendable (String, Int, Int) async -> [Float]?)?
    private var isBackground: (@Sendable () async -> Bool)?

    func configure(
        sink: @escaping @Sendable (EngineEvent) async -> Void,
        sampleLoader: @escaping @Sendable (String, Int, Int) async -> [Float]?,
        isBackground: @escaping @Sendable () async -> Bool
    ) {
        self.sink = sink
        self.sampleLoader = sampleLoader
        self.isBackground = isBackground
        // Work queued before configuration waited; run it now.
        if !queue.isEmpty { Task { await self.pump() } }
    }

    var isIdle: Bool { queue.isEmpty && !pumping }
    var isDeferred: Bool { deferUntilForeground || modelMissing }
    func isQueued(_ key: String) -> Bool { inFlight.contains(key) }

    // MARK: loading

    var isLoaded: Bool { models != nil }

    func loadModelsIfNeeded() async throws {
        if models != nil { return }
        guard let dir = ModelStore.verifiedDirectory() else { throw EngineError.modelMissing }
        models = try await CoherePipeline.loadModels(
            encoderDir: dir, decoderDir: dir, vocabDir: dir, model: .transcribe2Nano)
    }

    /// While active (a recording is running or pieces are queued) the models stay loaded.
    /// 60 s after going inactive they are released.
    func setActive(_ value: Bool) {
        active = value
        unloadTask?.cancel()
        unloadTask = nil
        if !value {
            unloadTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
                if Task.isCancelled { return }
                await self?.unloadIfIdle()
            }
        }
    }

    private func unloadIfIdle() {
        if !active && isIdle { models = nil }
    }

    // MARK: queue

    func enqueue(_ job: PieceJob) {
        guard !inFlight.contains(job.key) else { return }
        inFlight.insert(job.key)
        queue.append(job)
        Task { await self.pump() }
    }

    /// Called when the app becomes active, or when the model becomes ready: allow work again.
    func clearDeferral() {
        deferUntilForeground = false
        modelMissing = false
    }

    private func pump() async {
        // Bootstrap configures the engine in a separate task: until it has, queued pieces wait
        // instead of failing with "audio missing" and dropping events.
        guard !pumping, sink != nil, sampleLoader != nil else { return }
        pumping = true
        while !queue.isEmpty && !(deferUntilForeground || modelMissing) {
            let job = queue.removeFirst()
            await process(job)
        }
        pumping = false
        // Checked after the loop, so a deferral set by the last piece still reports .deferred.
        if deferUntilForeground || modelMissing {
            await markAllPending()
        } else if queue.isEmpty {
            await sink?(.queueEmpty)
        }
    }

    private func markAllPending() async {
        let jobs = queue
        queue.removeAll()
        for j in jobs {
            inFlight.remove(j.key)
            await sink?(.result(PieceResult(recordingID: j.recordingID, index: j.index, status: .pending, text: "", error: nil)))
        }
        await sink?(.deferred)
    }

    private func process(_ job: PieceJob) async {
        let bg = await beginBackgroundTask("transcribe-piece")
        defer { Task { await self.endBackgroundTask(bg) } }

        let samples: [Float]
        if let s = job.samples {
            samples = s
        } else if let loaded = await sampleLoader?(job.recordingID, job.startSample, job.endSample) {
            samples = loaded
        } else {
            inFlight.remove(job.key)
            await sink?(.result(PieceResult(recordingID: job.recordingID, index: job.index, status: .failed, text: "", error: "audio missing")))
            return
        }

        if Silence.isEffectivelySilent(samples[...]) {
            inFlight.remove(job.key)
            await sink?(.result(PieceResult(recordingID: job.recordingID, index: job.index, status: .silent, text: "", error: nil)))
            return
        }

        var attempts = 0
        while true {
            attempts += 1
            do {
                try await loadModelsIfNeeded()
                let text = try await transcribePiece(samples)
                inFlight.remove(job.key)
                await sink?(.result(PieceResult(recordingID: job.recordingID, index: job.index, status: .done, text: text, error: nil)))
                return
            } catch EngineError.modelMissing {
                modelMissing = true
                inFlight.remove(job.key)
                await sink?(.result(PieceResult(recordingID: job.recordingID, index: job.index, status: .pending, text: "", error: nil)))
                return
            } catch {
                let background = await isBackground?() ?? false
                if background {
                    deferUntilForeground = true
                    inFlight.remove(job.key)
                    await sink?(.result(PieceResult(recordingID: job.recordingID, index: job.index, status: .pending, text: "", error: error.localizedDescription)))
                    return
                }
                if attempts >= 2 {
                    inFlight.remove(job.key)
                    await sink?(.result(PieceResult(recordingID: job.recordingID, index: job.index, status: .failed, text: "", error: error.localizedDescription)))
                    return
                }
            }
        }
    }

    // MARK: decoding

    private func decode(_ samples: [Float]) async throws -> (text: String, capped: Int) {
        guard let models else { throw EngineError.modelMissing }
        let r = try await pipeline.transcribe(audio: samples, models: models, language: .english, transcriptMode: .clean)
        return (r.text.trimmingCharacters(in: .whitespacesAndNewlines), r.cappedWindows)
    }

    /// One piece (D7), with the split retry of D8 when the result is empty or capped.
    private func transcribePiece(_ samples: [Float]) async throws -> String {
        let first = try await decode(samples)
        guard first.text.isEmpty || first.capped > 0 else { return first.text }
        let lo = samples.count * 3 / 8, hi = samples.count * 5 / 8
        let cut = Silence.quietestCutPoint(in: samples, range: lo..<hi) ?? samples.count / 2
        var parts: [String] = []
        for half in [Array(samples[0..<cut]), Array(samples[cut...])] {
            if Silence.isEffectivelySilent(half[...]) { continue }
            let t = try await decode(half).text
            if !t.isEmpty { parts.append(t) }
        }
        let joined = parts.joined(separator: " ")
        return joined.isEmpty ? first.text : joined
    }

    /// Whole recording: 35 s windows with 5 s overlap (D8 retry, TranscribeAudioFile).
    func transcribeWhole(_ samples: [Float]) async throws -> String {
        try await loadModelsIfNeeded()
        guard let models else { throw EngineError.modelMissing }
        let bg = await beginBackgroundTask("transcribe-whole")
        defer { Task { await self.endBackgroundTask(bg) } }
        let r = try await pipeline.transcribeLong(
            audio: samples, models: models, language: .english, transcriptMode: .clean, chunking: .sliding)
        return r.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: background time

    /// With an expiration handler: without one, iOS kills the app when background time runs out.
    /// On expiry the task is ended at once and further work waits for the foreground.
    private func beginBackgroundTask(_ name: String) async -> UIBackgroundTaskIdentifier {
        await MainActor.run {
            let box = BackgroundTaskBox()
            box.id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
                if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id); box.id = .invalid }
                Task { await self?.backgroundTimeExpired() }
            }
            return box.id
        }
    }

    private func backgroundTimeExpired() {
        deferUntilForeground = true
    }

    private func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) async {
        await MainActor.run { if id != .invalid { UIApplication.shared.endBackgroundTask(id) } }
    }
}

/// Decodes any audio file AVAudioFile can read to 16 kHz mono Float.
enum AudioFileLoader {
    static func floats(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        guard let converter = AVAudioConverter(from: inFormat, to: Recorder.outFormat) else { throw RecorderError.cannotConvert }
        var result: [Float] = []
        let chunk: AVAudioFrameCount = 65_536
        while file.framePosition < file.length {
            guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: chunk) else { break }
            try file.read(into: inBuf, frameCount: chunk)
            if inBuf.frameLength == 0 { break }
            let cap = AVAudioFrameCount(Double(inBuf.frameLength) * 16_000 / inFormat.sampleRate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: Recorder.outFormat, frameCapacity: cap) else { break }
            var consumed = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return inBuf
            }
            if let err { throw err }
            if let ch = out.floatChannelData?[0] {
                result.append(contentsOf: UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
            }
        }
        return result
    }
}

@MainActor
private final class BackgroundTaskBox {
    var id: UIBackgroundTaskIdentifier = .invalid
}
