import AVFoundation
#if canImport(DictateCore)
import DictateCore
#endif
import FluidAudio
import Foundation
#if os(iOS)
import UIKit
#endif

public struct PieceJob: Sendable {
    public let recordingID: String
    public let index: Int
    public let startSample: Int
    public let endSample: Int
    public var samples: [Float]?
    public var key: String { "\(recordingID)#\(index)" }
    public init(recordingID: String, index: Int, startSample: Int, endSample: Int, samples: [Float]?) {
        self.recordingID = recordingID
        self.index = index
        self.startSample = startSample
        self.endSample = endSample
        self.samples = samples
    }
}

public struct PieceResult: Sendable {
    public let recordingID: String
    public let index: Int
    public let status: PieceStatus
    public let text: String
    public let error: String?
    public init(recordingID: String, index: Int, status: PieceStatus, text: String, error: String?) {
        self.recordingID = recordingID
        self.index = index
        self.status = status
        self.text = text
        self.error = error
    }
}

public enum EngineEvent: Sendable {
    case result(PieceResult)
    case queueEmpty
    case deferred
}

public enum EngineError: LocalizedError {
    case modelMissing
    public var errorDescription: String? {
        #if os(iOS)
        "The speech model is not downloaded. Open LocalDictate and tap Download model."
        #else
        "The speech model is not ready. See the LocalDictate menu."
        #endif
    }
}

/// Loads the Cohere Transcribe 2.0 Nano models and works through the piece queue (plan 4.3).
public actor TranscriptionEngine {
    public static let shared = TranscriptionEngine()

    /// nil keeps the models loaded once they are (the Mac, user decision 12-09).
    private let unloadDelay: TimeInterval?

    public init(unloadDelay: TimeInterval? = 60) {
        self.unloadDelay = unloadDelay
    }

    private let pipeline = CoherePipeline()
    private var models: CoherePipeline.LoadedModels?
    private var loading: Task<CoherePipeline.LoadedModels, Error>?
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

    public func configure(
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

    public var isIdle: Bool { queue.isEmpty && !pumping }
    public var isDeferred: Bool { deferUntilForeground || modelMissing }
    public func isQueued(_ key: String) -> Bool { inFlight.contains(key) }

    // MARK: loading

    public var isLoaded: Bool { models != nil }

    public func loadModelsIfNeeded() async throws {
        if models != nil { return }
        if let loading {
            models = try await loading.value
            return
        }
        guard let dir = ModelLocation.verifiedDirectory(base: ModelLocation.defaultBase) else { throw EngineError.modelMissing }
        let task = Task {
            try await CoherePipeline.loadModels(
                encoderDir: dir, decoderDir: dir, vocabDir: dir, model: .transcribe2Nano)
        }
        loading = task
        defer { loading = nil }
        models = try await task.value
    }

    /// While active (a recording is running or pieces are queued) the models stay loaded.
    /// `unloadDelay` after going inactive they are released, unless it is nil.
    public func setActive(_ value: Bool) {
        active = value
        unloadTask?.cancel()
        unloadTask = nil
        if !value, let delay = unloadDelay {
            unloadTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { return }
                await self?.unloadIfIdle()
            }
        }
    }

    private func unloadIfIdle() {
        if !active && isIdle { models = nil }
    }

    // MARK: queue

    public func enqueue(_ job: PieceJob) {
        guard !inFlight.contains(job.key) else { return }
        inFlight.insert(job.key)
        queue.append(job)
        Task { await self.pump() }
    }

    /// Drops queued jobs for a recording, with no sink events.
    public func cancel(recordingID: String) {
        for j in queue where j.recordingID == recordingID { inFlight.remove(j.key) }
        queue.removeAll { $0.recordingID == recordingID }
    }

    /// Called when the app becomes active, or when the model becomes ready: allow work again.
    public func clearDeferral() {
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

    private func decode(_ samples: [Float], mode: CohereAsrConfig.TranscriptMode) async throws -> (text: String, capped: Int) {
        guard let models else { throw EngineError.modelMissing }
        let r = try await pipeline.transcribe(audio: samples, models: models, language: .english, transcriptMode: mode)
        return (r.text.trimmingCharacters(in: .whitespacesAndNewlines), r.cappedWindows)
    }

    /// One piece (D7), with the split retry of D8 when the result is empty or capped.
    private func transcribePiece(_ samples: [Float]) async throws -> String {
        let mode = TranscriptStyle.load().cohereMode
        let first = try await decode(samples, mode: mode)
        guard first.text.isEmpty || first.capped > 0 else { return first.text }
        let lo = samples.count * 3 / 8, hi = samples.count * 5 / 8
        let cut = Silence.quietestCutPoint(in: samples, range: lo..<hi) ?? samples.count / 2
        var parts: [String] = []
        for half in [Array(samples[0..<cut]), Array(samples[cut...])] {
            if Silence.isEffectivelySilent(half[...]) { continue }
            let t = try await decode(half, mode: mode).text
            if !t.isEmpty { parts.append(t) }
        }
        let joined = parts.joined(separator: " ")
        return joined.isEmpty ? first.text : joined
    }

    /// Whole recording: 35 s windows with 5 s overlap (D8 retry, TranscribeAudioFile).
    public func transcribeWhole(_ samples: [Float]) async throws -> String {
        try await loadModelsIfNeeded()
        guard let models else { throw EngineError.modelMissing }
        let bg = await beginBackgroundTask("transcribe-whole")
        defer { Task { await self.endBackgroundTask(bg) } }
        let r = try await pipeline.transcribeLong(
            audio: samples, models: models, language: .english, transcriptMode: TranscriptStyle.load().cohereMode,
            chunking: .sliding)
        return r.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: background time

    #if os(iOS)
    typealias BackgroundID = UIBackgroundTaskIdentifier

    /// With an expiration handler: without one, iOS kills the app when background time runs out.
    /// On expiry the task is ended at once and further work waits for the foreground.
    private func beginBackgroundTask(_ name: String) async -> BackgroundID {
        await MainActor.run {
            let box = BackgroundTaskBox()
            box.id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
                if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id); box.id = .invalid }
                Task { await self?.backgroundTimeExpired() }
            }
            return box.id
        }
    }

    private func endBackgroundTask(_ id: BackgroundID) async {
        await MainActor.run { if id != .invalid { UIApplication.shared.endBackgroundTask(id) } }
    }
    #else
    typealias BackgroundID = Int
    private func beginBackgroundTask(_ name: String) async -> BackgroundID { 0 }
    private func endBackgroundTask(_ id: BackgroundID) async {}
    #endif

    private func backgroundTimeExpired() {
        deferUntilForeground = true
    }
}

#if os(iOS)
@MainActor
private final class BackgroundTaskBox {
    var id: UIBackgroundTaskIdentifier = .invalid
}
#endif

private extension TranscriptStyle {
    var cohereMode: CohereAsrConfig.TranscriptMode {
        switch self {
        case .clean: return .clean
        case .verbatim: return .verbatim
        }
    }
}
