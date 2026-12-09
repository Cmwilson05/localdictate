import DictateCore
import DictateEngine
import Foundation

/// The storage half of a dictation: recordings, piece results, retention, Retry (PORT-PLAN 4.3).
@MainActor
final class RecordingLibrary {
    enum Outcome { case text(String), noSpeech, failed(String) }
    enum RecentKind {
        case text(String)
        case transcribing
        case failed(hasAudio: Bool)
        case noSpeech(hasAudio: Bool)
    }
    struct RecentItem {
        let id: String
        let createdAt: Date
        let kind: RecentKind
        let text: String
        let seconds: Int
    }
    struct LibraryError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let store: RecordingStore
    private let engine: TranscriptionEngine
    private(set) var cache: [String: Recording] = [:]
    var liveID: String?
    private(set) var retryingID: String?
    var onFinished: ((String, Outcome) -> Void)?
    var onChange: (() -> Void)?
    private var timer: Timer?
    private var bootstrapped = false

    init(root: URL = Config.recordingsRoot, engine: TranscriptionEngine = MacEngine.shared) {
        store = RecordingStore(root: root)
        self.engine = engine
    }

    // MARK: bootstrap

    func bootstrap(startTimer: Bool = true) {
        guard !bootstrapped else { return }
        bootstrapped = true
        let eng = engine
        Task { [self] in
            await eng.configure(
                sink: { [weak self] event in await self?.handleEngine(event) },
                sampleLoader: { [weak self] id, start, end in await self?.loadSamples(id: id, start: start, end: end) },
                isBackground: { false })
        }
        for item in store.list() { cache[item.recording.id] = item.recording }
        for item in store.unclosed(excluding: liveID) {
            if let rec = try? store.recoverTerminated(folder: item.folder) {
                cache[rec.id] = rec
                Log.write("recovered unfinished recording \(rec.id)")
            }
        }
        Task { await drainPending() }
        _ = sweep()
        if startTimer {
            timer = Timer.scheduledTimer(withTimeInterval: Config.sweepInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.sweep() }
            }
        }
    }

    /// Queues every queued or pending piece of every finishing recording, oldest first.
    /// Finalizes the ones with nothing left.
    func drainPending() async {
        let all = cache.values.filter { $0.status == .finishing }.sorted { $0.createdAt < $1.createdAt }
        for rec in all {
            let todo = rec.pieces.filter { $0.status == .queued || $0.status == .pending }
            if todo.isEmpty {
                checkCompletion(rec.id)
                continue
            }
            await engine.setActive(true)
            for p in todo {
                await engine.enqueue(PieceJob(recordingID: rec.id, index: p.index, startSample: p.startSample,
                                              endSample: p.endSample, samples: nil))
            }
        }
    }

    private func loadSamples(id: String, start: Int, end: Int) -> [Float]? {
        guard let rec = recording(id) else { return nil }
        return try? store.readSamples(of: rec, in: folder(for: id), range: start..<end)
    }

    // MARK: access

    func folder(for id: String) -> URL { store.root.appendingPathComponent(id, isDirectory: true) }

    func recording(_ id: String) -> Recording? {
        if let r = cache[id] { return r }
        guard let r = try? store.load(folder: folder(for: id)) else { return nil }
        cache[id] = r
        return r
    }

    private func mutate(_ id: String, save: Bool = true, _ body: (inout Recording) -> Void) {
        guard var rec = recording(id) else { return }
        body(&rec)
        cache[id] = rec
        if save { try? store.save(rec, in: folder(for: id)) }
    }

    var pendingCount: Int { cache.values.filter { $0.status == .finishing }.count }

    // MARK: recording lifecycle

    func create() throws -> (URL, String) {
        let (folder, rec) = try store.create()
        cache[rec.id] = rec
        onChange?()
        return (folder, rec.id)
    }

    /// Removes a recording that never got going (start failed).
    func remove(_ id: String) {
        try? FileManager.default.removeItem(at: folder(for: id))
        cache[id] = nil
        onChange?()
    }

    func segmentOpened(_ seg: Segment, for id: String) {
        mutate(id) { $0.segments.append(seg) }
    }

    func segmentProgress(_ file: String, _ count: Int, for id: String) {
        mutate(id, save: false) { rec in
            if let i = rec.segments.firstIndex(where: { $0.file == file && !$0.closed }) { rec.segments[i].sampleCount = count }
        }
    }

    func segmentClosed(_ file: String, _ count: Int, for id: String) {
        mutate(id) { rec in
            if let i = rec.segments.firstIndex(where: { $0.file == file }) {
                rec.segments[i].sampleCount = count
                rec.segments[i].closed = true
            }
        }
    }

    func note(_ message: String, for id: String) {
        mutate(id) { $0.errors.append(message) }
    }

    /// Adds piece records (queued) and hands the pieces to the engine.
    func register(_ pieces: [Piece], for id: String) {
        guard !pieces.isEmpty else { return }
        mutate(id) { rec in
            for p in pieces where !rec.pieces.contains(where: { $0.index == p.index }) {
                rec.pieces.append(PieceRecord(index: p.index, startSample: p.startSample, endSample: p.endSample))
            }
        }
        for p in pieces {
            let job = PieceJob(recordingID: id, index: p.index, startSample: p.startSample, endSample: p.endSample, samples: p.samples)
            Task { await engine.enqueue(job) }
        }
        onChange?()
    }

    func markFinishing(_ id: String) {
        mutate(id) {
            $0.status = .finishing
            $0.endedBy = .stop
        }
        onChange?()
        checkCompletion(id)
    }

    func cancel(_ id: String) async {
        await engine.cancel(recordingID: id)
        try? FileManager.default.removeItem(at: folder(for: id))
        cache[id] = nil
        onChange?()
        if liveID == nil && pendingCount == 0 { await engine.setActive(false) }
    }

    // MARK: engine results

    private func handleEngine(_ event: EngineEvent) {
        switch event {
        case .result(var r):
            if Config.testFailPieces && r.status == .done {
                r = PieceResult(recordingID: r.recordingID, index: r.index, status: .failed, text: "", error: "test failure")
            }
            mutate(r.recordingID) { rec in
                if let i = rec.pieces.firstIndex(where: { $0.index == r.index }) {
                    rec.pieces[i].status = r.status
                    rec.pieces[i].text = r.text
                    rec.pieces[i].error = r.error
                }
            }
            checkCompletion(r.recordingID)
        case .queueEmpty:
            for id in cache.keys { checkCompletion(id) }
        case .deferred:
            break
        }
        onChange?()
    }

    private func checkCompletion(_ id: String) {
        guard let rec = recording(id), rec.status == .finishing else { return }
        guard TranscriptAssembler.progress(for: rec.pieces).pending == 0 else { return }
        finalize(id)
    }

    private func finalize(_ id: String) {
        guard let rec = recording(id) else { return }
        let f = folder(for: id)
        let failed = rec.pieces.filter { $0.status == .failed }
        let text = TranscriptAssembler.text(for: rec.pieces)
        mutate(id) {
            $0.status = failed.isEmpty ? .done : .incomplete
            $0.finishedAt = Config.now()
        }
        do {
            try store.writeTranscript(text, in: f)
            applyRetention(id)
        } catch {
            note("Writing the transcript failed: \(error.localizedDescription)", for: id)
        }
        let outcome: Outcome
        if let first = failed.first {
            outcome = .failed(first.error ?? "transcription failed")
        } else if text.isEmpty {
            outcome = .noSpeech
        } else {
            outcome = .text(text)
        }
        Log.write("finished \(id): \(failed.isEmpty ? (text.isEmpty ? "no speech" : "done") : "failed")")
        onChange?()
        onFinished?(id, outcome)
        if liveID == nil && pendingCount == 0 && retryingID == nil { Task { await engine.setActive(false) } }
    }

    // MARK: retention

    private func applyRetention(_ id: String) {
        guard id != retryingID, let rec = recording(id) else { return }
        let f = folder(for: id)
        if AudioRetention.decide(rec, retrySucceeded: store.retrySucceeded(in: f), now: Config.now()) == .deleteNow {
            if let updated = try? store.deleteAudio(in: f, now: Config.now()) { cache[id] = updated }
        }
    }

    /// Deletes audio that is due. Returns the ids.
    @discardableResult
    func sweep() -> [String] {
        var skip = Set<String>()
        if let id = liveID { skip.insert(id) }
        if let id = retryingID { skip.insert(id) }
        let result = store.sweepAudio(now: Config.now(), excluding: skip)
        for id in result.deleted {
            if let rec = try? store.load(folder: folder(for: id)) { cache[id] = rec }
        }
        Log.write("sweep: \(result.deleted.count) audio deleted")
        if !result.deleted.isEmpty { onChange?() }
        return result.deleted
    }

    // MARK: retry

    func hasAudio(_ id: String) -> Bool {
        guard let rec = recording(id) else { return false }
        return store.hasAudio(rec, in: folder(for: id))
    }

    func retry(_ id: String) async throws -> String {
        guard let rec = recording(id) else { throw LibraryError(message: "Recording not found.") }
        let f = folder(for: id)
        guard store.hasAudio(rec, in: f) else {
            throw LibraryError(message: "The audio was deleted, so Retry is not possible.")
        }
        guard retryingID == nil else { throw LibraryError(message: "A Retry is already running.") }
        retryingID = id
        onChange?()
        await engine.setActive(true)
        defer {
            retryingID = nil
            onChange?()
            Task { [self] in
                if liveID == nil && pendingCount == 0 { await engine.setActive(false) }
            }
        }
        let audio = try store.readAudio(of: rec, in: f)
        let text = try await engine.transcribeWhole(audio)
        try store.writeTranscript(text, name: RecordingStore.retryTranscriptName, in: f)
        if let updated = try? store.deleteAudio(in: f, now: Config.now()) { cache[id] = updated }
        return text
    }

    // MARK: recent

    func currentText(for rec: Recording) -> String {
        let retry = folder(for: rec.id).appendingPathComponent(RecordingStore.retryTranscriptName)
        if let t = try? String(contentsOf: retry, encoding: .utf8) {
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return TranscriptAssembler.text(for: rec.pieces)
    }

    func recent(limit: Int = 10) -> [RecentItem] {
        cache.values.sorted { $0.createdAt > $1.createdAt }.prefix(limit).map { rec in
            let text = currentText(for: rec)
            let kind: RecentKind
            switch rec.status {
            case .recording, .paused, .finishing:
                kind = .transcribing
            case .done, .incomplete:
                if store.retrySucceeded(in: folder(for: rec.id)) {
                    kind = .text(text)
                } else if rec.status == .incomplete {
                    kind = .failed(hasAudio: hasAudio(rec.id))
                } else if text.isEmpty {
                    kind = .noSpeech(hasAudio: hasAudio(rec.id))
                } else {
                    kind = .text(text)
                }
            }
            let samples = rec.segments.reduce(0) { $0 + $1.sampleCount }
            return RecentItem(id: rec.id, createdAt: rec.createdAt, kind: kind, text: text,
                              seconds: samples / 16000)
        }
    }

    // MARK: delete and clear (user decisions 12-09: the app is not a place to keep things)

    /// False while the recording is live, transcribing or being retried.
    func canDelete(_ id: String) -> Bool {
        guard let rec = cache[id], id != liveID, id != retryingID else { return false }
        switch rec.status {
        case .recording, .paused, .finishing: return false
        case .done, .incomplete: return true
        }
    }

    /// Deletes the recording's folder: transcript, record and any audio still kept.
    @discardableResult
    func delete(_ id: String) -> Bool {
        guard canDelete(id) else { return false }
        try? FileManager.default.removeItem(at: folder(for: id))
        cache[id] = nil
        Log.write("deleted \(id)")
        onChange?()
        return true
    }

    var deletableCount: Int { cache.keys.filter { canDelete($0) }.count }

    /// Deletes every recording that isn't live or transcribing. Returns how many went.
    @discardableResult
    func clearAll() -> Int {
        let ids = cache.keys.filter { canDelete($0) }
        for id in ids { try? FileManager.default.removeItem(at: folder(for: id)) ; cache[id] = nil }
        Log.write("cleared \(ids.count) recordings")
        onChange?()
        return ids.count
    }

    /// The newest recording with text, for Copy Last Transcript.
    func latestText() -> String? {
        for item in recent(limit: cache.count) {
            if case .text(let t) = item.kind, !t.isEmpty { return t }
        }
        return nil
    }
}
