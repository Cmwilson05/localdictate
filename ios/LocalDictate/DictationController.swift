import AVFoundation
import AppIntents
import Foundation
import SwiftUI
import UIKit

enum DictationError: LocalizedError {
    case micPermission
    case message(String)
    var errorDescription: String? {
        switch self {
        case .micPermission: return "Open LocalDictate once and allow the microphone."
        case .message(let m): return m
        }
    }
}

struct RecordingRow: Identifiable, Equatable {
    let id: String
    let createdAt: Date
    let duration: Double
    let status: RecordingStatus
    let firstLine: String
}

/// Owns the state machine, the Recorder, the engine, the store and the Live Activity.
/// Everything the intents and the UI do goes through here (plan section 2).
@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()

    @Published private(set) var state: DictationState = .idle {
        didSet { updateTimerBase(from: oldValue) }
    }
    /// For the main screen's running timer: while recording, the moment the count would have
    /// started from zero (recorded time so far subtracted), nil otherwise. Set once per change of
    /// state so the timer doesn't jitter, and a pause stops it (user decision 12-09).
    @Published private(set) var recordingSince: Date?
    /// Recorded seconds so far, shown while paused.
    @Published private(set) var pausedAt: Double = 0
    @Published private(set) var rows: [RecordingRow] = []
    @Published var message: String?
    @Published var handoffNotice: String?
    @Published private(set) var retryingID: String?
    @Published private(set) var liveStartedAt: Date?

    let store: RecordingStore
    var cache: [String: Recording] = [:]
    let engine = TranscriptionEngine.shared
    private let session = AudioSessionController()
    private let recorder = Recorder()
    private let activity = ActivityManager()

    private var machineID: String?   // the recording the state machine is following
    private var liveFolder: URL?
    private var flushedPieces: [Piece] = []
    private var bootstrapped = false
    private var sweepTimer: Timer?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        store = RecordingStore(root: docs.appendingPathComponent("Recordings", isDirectory: true))
        wireRecorder()
        wireSession()
    }

    // MARK: bootstrap and recovery

    /// Idempotent. Called from app launch and from every intent.
    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        let eng = engine
        // The controller is a process-wide singleton, so the engine's closures name it directly.
        Task {
            await eng.configure(
                sink: { event in await DictationController.shared.handleEngine(event) },
                sampleLoader: { id, start, end in await DictationController.shared.loadSamples(id: id, start: start, end: end) },
                isBackground: { await MainActor.run { UIApplication.shared.applicationState == .background } })
        }
        var newestRecovered: String?
        for item in store.unclosed(excluding: machineID) {
            if let rec = try? store.recoverTerminated(folder: item.folder) {
                cache[rec.id] = rec
                if newestRecovered == nil { newestRecovered = rec.id }
            }
        }
        if state == .idle && !activity.isRunning { activity.endAll() }
        sweepAudio()
        if sweepTimer == nil {
            sweepTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sweepAudio() }
            }
        }
        refreshRows()
        if let id = newestRecovered, state == .idle {
            machineID = id
            _ = try? send(.terminatedRecovered)
        }
        Task { await drainPending() }
    }

    /// Queue every queued or pending piece of every recording, oldest first. Finalizes recordings
    /// that have nothing left to do.
    func drainPending() async {
        let all = store.list().map { cache[$0.recording.id] ?? $0.recording }.sorted { $0.createdAt < $1.createdAt }
        for rec in all {
            cache[rec.id] = rec
            let todo = rec.pieces.filter { $0.status == .queued || $0.status == .pending }
            for p in todo {
                await engine.enqueue(PieceJob(recordingID: rec.id, index: p.index, startSample: p.startSample, endSample: p.endSample, samples: nil))
            }
            if todo.isEmpty { checkCompletion(rec.id) }
        }
    }

    fileprivate func loadSamples(id: String, start: Int, end: Int) -> [Float]? {
        guard let rec = recording(id), let folder = folder(for: id) else { return nil }
        return try? store.readSamples(of: rec, in: folder, range: start..<end)
    }

    // MARK: access

    func recording(_ id: String) -> Recording? {
        if let r = cache[id] { return r }
        guard let r = store.list().first(where: { $0.recording.id == id })?.recording else { return nil }
        cache[id] = r
        return r
    }

    func folder(for id: String) -> URL? {
        store.root.appendingPathComponent(id, isDirectory: true)
    }

    private func mutate(_ id: String, save: Bool = true, _ body: (inout Recording) -> Void) {
        guard var rec = recording(id) else { return }
        body(&rec)
        cache[id] = rec
        if save, let f = folder(for: id) { try? store.save(rec, in: f) }
    }

    func refreshRows() {
        rows = store.list().map { item in
            let rec = cache[item.recording.id] ?? item.recording
            let text = currentText(for: rec.id).text
            let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return RecordingRow(id: rec.id, createdAt: rec.createdAt, duration: rec.durationSeconds, status: rec.status, firstLine: first)
        }
    }

    /// Text and status line for a recording. A successful Retry replaces the piece-joined text.
    func currentText(for id: String) -> (text: String, statusLine: String?) {
        guard let rec = recording(id), let folder = folder(for: id) else { return ("", nil) }
        let retry = folder.appendingPathComponent(RecordingStore.retryTranscriptName)
        if let t = try? String(contentsOf: retry, encoding: .utf8), !t.isEmpty { return (t, nil) }
        let text = TranscriptAssembler.text(for: rec.pieces)
        return (text, StatusLine.line(for: rec.pieces, folder: rec.id, audioDeleted: rec.audioDeletedAt != nil))
    }

    func hasAudio(_ id: String) -> Bool {
        guard let rec = recording(id), let f = folder(for: id) else { return false }
        return store.hasAudio(rec, in: f)
    }

    /// A line about the audio for the detail view, or nil.
    func audioNote(for id: String) -> String? {
        guard let rec = recording(id), let f = folder(for: id) else { return nil }
        if rec.audioDeletedAt != nil { return "Audio deleted" }
        switch AudioRetention.decide(rec, retrySucceeded: store.retrySucceeded(in: f), now: Date()) {
        case .keepUntil(let d):
            return "Audio kept until \(d.formatted(date: .omitted, time: .shortened)) for Retry"
        default:
            return nil
        }
    }

    func composedTranscript(for id: String) -> String {
        let (text, line) = currentText(for: id)
        guard let line else { return text }
        return text.isEmpty ? line : text + "\n\n" + line
    }

    // MARK: state machine

    @discardableResult
    func send(_ event: DictationEvent) throws -> [DictationEffect] {
        let (next, effects) = DictationMachine.reduce(state, event)
        if next != state { state = next }
        for e in effects { try perform(e) }
        return effects
    }

    private func perform(_ effect: DictationEffect) throws {
        switch effect {
        case .createRecordingFolder:
            let (folder, rec) = try store.create()
            cache[rec.id] = rec
            machineID = rec.id
            liveFolder = folder
            liveStartedAt = Date()
            flushedPieces = []
            recorder.begin(folder: folder)
        case .startLiveActivity:
            if let id = machineID { activity.start(recordingID: id, state: activityState()) }
        case .activateSession:
            try session.activate()
        case .openSegmentAndStartEngine:
            try recorder.startCapture()
            logInput(from: nil)
            Task { await engine.setActive(true); try? await engine.loadModelsIfNeeded() }
        case .endLiveActivity:
            activity.end(finalState: finalActivityState())
        case .markIncompleteIfAnyFile:
            if let id = machineID { mutate(id) { $0.status = .incomplete } ; refreshRows() }
        case .surfaceError(let m):
            message = m
        case .closeSegment:
            recorder.pauseCapture()
        case .updateLiveActivity:
            activity.update(activityState())
        case .tryResume:
            do {
                try session.activate()
                try recorder.startCapture()
                logInput(from: nil)
                try send(.resumed)
            } catch {
                if let id = machineID {
                    mutate(id) { $0.errors.append("Resume failed: \(error.localizedDescription)") }
                }
                try send(.resumeFailed)
            }
        case .stopEngineCloseSegmentFlush(let handoff):
            flushedPieces = recorder.finish()
            if let id = machineID {
                mutate(id) { rec in
                    rec.status = .finishing
                    rec.endedBy = handoff ? .liveActivity : .stop
                    if handoff { rec.handoffPending = true }
                }
            }
            liveStartedAt = nil
        case .deactivateSession:
            session.deactivate()
        case .finalizeTranscript:
            if let id = machineID { finalize(id) }
        case .logResumeFailure:
            break  // logged by tryResume
        case .queueRecoveredPieces:
            break  // bootstrap queues them through drainPending
        }
    }

    // MARK: start and stop

    func startFromIntent() async throws {
        bootstrap()
        try await start()
    }

    func startFromUI() async {
        bootstrap()
        message = nil
        if AVAudioApplication.shared.recordPermission == .undetermined {
            _ = await AVAudioApplication.requestRecordPermission()
        }
        do { try await start() } catch { message = error.localizedDescription }
    }

    func requestMicrophone() async {
        _ = await AVAudioApplication.requestRecordPermission()
        objectWillChange.send()
    }

    var micPermissionGranted: Bool { AVAudioApplication.shared.recordPermission == .granted }

    func start() async throws {
        // A start that the machine would ignore does nothing.
        guard DictationMachine.reduce(state, .start).0 == .starting else { return }
        guard micPermissionGranted else { throw DictationError.micPermission }
        do {
            try send(.start)
            try send(.started)
        } catch {
            if state == .starting {
                _ = try? send(.startFailed(error.localizedDescription))
            } else {
                // The engine failed to start after .started: unwind the same way.
                state = .idle
                session.deactivate()   // or a Bluetooth headset stays in call-quality audio
                activity.end(finalState: finalActivityState())
                if let id = machineID { mutate(id) { $0.status = .incomplete } }
                message = error.localizedDescription
                refreshRows()
            }
            throw error
        }
        refreshRows()
    }

    func stop(source: StopSource) async {
        _ = try? send(.stop(source: source))
        guard state == .stopping else { return }
        // Let the piece callbacks that are already queued on the main queue run first.
        await drainMainQueue()
        let pieces = flushedPieces
        flushedPieces = []
        if let id = machineID { register(pieces, for: id) }
        _ = try? send(.flushed)
        if let id = machineID { checkCompletion(id) }
        refreshRows()
    }

    func stopFromLiveActivity() async {
        bootstrap()
        await stop(source: .liveActivity)
    }

    func resumeFromLiveActivity() async {
        bootstrap()
        if case .paused = state { _ = try? send(.resumeRequested) }
    }

    func stopFromIntent() async -> String {
        bootstrap()
        await stop(source: .intent)
        let id = machineID
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            guard let id, let rec = recording(id) else { break }
            if TranscriptAssembler.progress(for: rec.pieces).pending == 0 { break }
            if await engine.isDeferred { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return latestTranscriptForIntent()
    }

    func isDictatingForIntent() -> Bool {
        bootstrap()
        return state.isRecordingOrPaused
    }

    func latestTranscriptForIntent() -> String {
        bootstrap()
        guard let latest = store.latest() else { return "" }
        return composedTranscript(for: latest.recording.id)
    }

    func transcribeFileForIntent(_ file: IntentFile) async throws -> String {
        bootstrap()
        var url = file.fileURL
        var tmp: URL?
        var scoped = false
        if let u = url { scoped = u.startAccessingSecurityScopedResource() }
        else {
            let t = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + file.filename)
            try file.data.write(to: t)
            tmp = t
            url = t
        }
        defer {
            if scoped { url?.stopAccessingSecurityScopedResource() }
            if let tmp { try? FileManager.default.removeItem(at: tmp) }
        }
        guard let url else { throw DictationError.message("No file.") }
        let samples = try await Task.detached { try AudioFileLoader.floats(from: url) }.value
        await engine.setActive(true)
        defer { Task { await engine.setActive(false) } }
        return try await engine.transcribeWhole(samples)
    }

    // MARK: callbacks from the recorder and session

    private func wireRecorder() {
        recorder.onPiece = { [weak self] piece in
            MainActor.assumeIsolated {
                guard let self, let id = self.machineID else { return }
                self.register([piece], for: id)
            }
        }
        recorder.onSegmentOpened = { [weak self] seg in
            MainActor.assumeIsolated {
                guard let self, let id = self.machineID else { return }
                self.mutate(id) { $0.segments.append(seg) }
            }
        }
        recorder.onSegmentProgress = { [weak self] file, count in
            MainActor.assumeIsolated {
                guard let self, let id = self.machineID else { return }
                self.mutate(id, save: false) { rec in
                    if let i = rec.segments.firstIndex(where: { $0.file == file && !$0.closed }) { rec.segments[i].sampleCount = count }
                }
            }
        }
        recorder.onSegmentClosed = { [weak self] file, count in
            MainActor.assumeIsolated {
                guard let self, let id = self.machineID else { return }
                self.mutate(id) { rec in
                    if let i = rec.segments.firstIndex(where: { $0.file == file }) {
                        rec.segments[i].sampleCount = count
                        rec.segments[i].closed = true
                    }
                }
            }
        }
        recorder.onCaptureLost = { [weak self] msg in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let id = self.machineID { self.mutate(id) { $0.errors.append(msg) } }
                // Paused shows on the Live Activity with Resume, instead of a clock over silence.
                _ = try? self.send(.interrupted(reason: "the microphone changed; tap Resume"))
            }
        }
        recorder.onError = { [weak self] msg in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.message = msg
                if let id = self.machineID { self.mutate(id) { $0.errors.append(msg) } }
            }
        }
    }

    private func wireSession() {
        session.onInterruptionBegan = { [weak self] in
            guard let self, self.state == .recording || self.state == .starting else { return }
            _ = try? self.send(.interrupted(reason: "another app or a call took the mic"))
        }
        session.onInterruptionEnded = { [weak self] in
            guard let self else { return }
            if case .paused = self.state { _ = try? self.send(.resumeRequested) }
        }
        session.onRouteChange = { [weak self] old, new, reason in
            guard let self, self.state == .recording else { return }
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable, old != new else { return }
            self.recorder.rebuild()
            self.logInput(from: old)
        }
        session.onMediaServicesReset = { [weak self] in
            guard let self, self.state == .recording else { return }
            do {
                try self.session.activate()
                try self.recorder.rebuildAfterMediaServicesReset()
                self.logInput(from: nil)
            } catch {
                if let id = self.machineID { self.mutate(id) { $0.errors.append("Media services reset: \(error.localizedDescription)") } }
                _ = try? self.send(.interrupted(reason: "audio services restarted"))
            }
        }
    }

    private func logInput(from old: String?) {
        guard let id = machineID else { return }
        let to = session.inputName ?? "unknown"
        mutate(id) { rec in
            rec.inputs.append(InputChange(atSample: rec.totalSamples, from: old ?? rec.inputs.last?.to, to: to))
        }
    }

    /// Adds piece records (queued) and hands the pieces to the engine.
    private func register(_ pieces: [Piece], for id: String) {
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
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { c.resume() }
        }
    }

    // MARK: engine results

    fileprivate func handleEngine(_ event: EngineEvent) {
        switch event {
        case .result(let r):
            mutate(r.recordingID) { rec in
                if let i = rec.pieces.firstIndex(where: { $0.index == r.index }) {
                    rec.pieces[i].status = r.status
                    rec.pieces[i].text = r.text
                    rec.pieces[i].error = r.error
                }
            }
            if let rec = recording(r.recordingID), let f = folder(for: r.recordingID) {
                try? store.writeTranscript(TranscriptAssembler.text(for: rec.pieces), in: f)
                let progress = TranscriptAssembler.progress(for: rec.pieces)
                if r.recordingID == machineID {
                    if state == .finishing || (progress.done % 5 == 0 && state.isRecordingOrPaused) {
                        activity.update(activityState())
                    }
                    if r.status != .pending { _ = try? send(.pieceFinished) }
                }
            }
            refreshRows()
            checkCompletion(r.recordingID)
        case .queueEmpty:
            for item in store.list() { checkCompletion(item.recording.id) }
        case .deferred:
            if state == .finishing { _ = try? send(.deferred) }
        }
    }

    /// A finishing recording with nothing queued or pending is finished.
    private func checkCompletion(_ id: String) {
        guard let rec = recording(id), rec.status == .finishing else { return }
        guard TranscriptAssembler.progress(for: rec.pieces).pending == 0 else { return }
        if id == machineID && state == .finishing {
            _ = try? send(.queueEmpty)  // runs finalizeTranscript
        } else if id != machineID || state == .done || state == .idle {
            finalize(id)
        }
    }

    private func finalize(_ id: String) {
        guard let rec = recording(id), let f = folder(for: id) else { return }
        let failed = TranscriptAssembler.progress(for: rec.pieces).failed
        mutate(id) {
            $0.status = failed > 0 ? .incomplete : .done
            $0.finishedAt = Date()
        }
        do {
            try store.writeTranscript(TranscriptAssembler.text(for: rec.pieces), in: f)
            applyRetention(id)
        } catch {
            mutate(id) { $0.errors.append("Writing the transcript failed: \(error.localizedDescription)") }
        }
        refreshRows()
        if UIApplication.shared.applicationState == .active { Task { await checkHandoff() } }
        if state == .idle || state == .done || state == .finishing { Task { await engine.setActive(false) } }
    }

    // MARK: audio retention

    private func applyRetention(_ id: String) {
        guard id != retryingID, let rec = recording(id), let f = folder(for: id) else { return }
        if AudioRetention.decide(rec, retrySucceeded: store.retrySucceeded(in: f), now: Date()) == .deleteNow {
            cache[id] = try? store.deleteAudio(in: f)
        }
        refreshRows()
    }

    func sweepAudio() {
        var skip: Set<String> = []
        if let id = machineID, state != .idle, state != .done { skip.insert(id) }
        if let id = retryingID { skip.insert(id) }
        let result = store.sweepAudio(excluding: skip)
        for id in result.deleted { cache[id] = nil }
        refreshRows()
    }

    // MARK: foreground and handoff

    func handleDidBecomeActive() {
        bootstrap()
        sweepAudio()
        if case .paused = state { _ = try? send(.resumeRequested) }
        Task {
            await engine.clearDeferral()
            await drainPending()
            await checkHandoff()
        }
    }

    /// For the newest recording with handoffPending: when its transcript is complete, copy it and run the shortcut.
    func checkHandoff() async {
        guard UIApplication.shared.applicationState == .active else { return }
        guard let item = store.list().first(where: { (cache[$0.recording.id] ?? $0.recording).handoffPending }) else {
            handoffNotice = nil
            return
        }
        let id = item.recording.id
        guard let rec = recording(id) else { return }
        guard TranscriptAssembler.progress(for: rec.pieces).pending == 0, rec.status != .finishing else {
            handoffNotice = "Finishing, then making your note"
            return
        }
        handoffNotice = nil
        // With the status line, so a note from a recording with a failed piece says so.
        let text = composedTranscript(for: id)
        mutate(id) { $0.handoffPending = false }
        guard !text.isEmpty else {
            message = "No speech found, so no note was made."
            return
        }
        if let notice = await NoteHandoff.perform(text: text) { message = notice }
    }

    private func updateTimerBase(from old: DictationState) {
        // A resume continues from the recorded time; a fresh start counts from zero (machineID may
        // still name the previous recording at that point).
        var resuming = false
        if case .paused = old { resuming = true }
        let elapsed = resuming ? (machineID.flatMap { recording($0) }?.durationSeconds ?? 0) : 0
        switch state {
        case .recording, .starting:
            if recordingSince == nil { recordingSince = Date().addingTimeInterval(-elapsed) }
        case .paused:
            recordingSince = nil
            pausedAt = elapsed
        default:
            recordingSince = nil
            pausedAt = 0
        }
    }

    /// Deletes every recording that can be deleted: not recording, transcribing or being retried.
    /// Returns how many went (user decision 12-09: the app is not a place to keep things).
    @discardableResult
    func clearAll() -> Int {
        let ids = rows.map(\.id).filter { canDelete($0) && retryingID != $0 }
        for id in ids { delete(id) }
        return ids.count
    }

    var clearableCount: Int { rows.filter { canDelete($0.id) && retryingID != $0.id }.count }

    // MARK: delete and save to note

    /// The recording the machine is following can't be deleted while it is recording or finishing.
    func canDelete(_ id: String) -> Bool {
        guard id == machineID else { return true }
        switch state {
        case .idle, .done: return true
        default: return false
        }
    }

    /// Removes the recording's folder: audio, pieces and transcripts. A note already made stays in Notes.
    func delete(_ id: String) {
        guard canDelete(id), retryingID != id, let folder = folder(for: id) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
            cache[id] = nil
            if machineID == id { machineID = nil }
        } catch {
            message = "Could not delete: \(error.localizedDescription)"
        }
        refreshRows()
    }

    /// Runs "LocalDictate to Note" again with this recording's transcript.
    func saveToNote(_ id: String) async {
        let text = composedTranscript(for: id)
        guard !text.isEmpty else { message = "No text to save yet."; return }
        if let notice = await NoteHandoff.perform(text: text) { message = notice }
    }

    // MARK: retry

    func retry(_ id: String) async {
        guard retryingID == nil, let rec = recording(id), let folder = folder(for: id) else { return }
        guard store.hasAudio(rec, in: folder) else {
            message = "The audio was deleted, so Retry is not possible."
            return
        }
        retryingID = id
        defer { retryingID = nil }
        await engine.setActive(true)
        do {
            let audio = try store.readAudio(of: rec, in: folder)
            let text = try await engine.transcribeWhole(audio)
            try store.writeTranscript(text, name: RecordingStore.retryTranscriptName, in: folder)
            cache[id] = try? store.deleteAudio(in: folder)
            message = nil
        } catch {
            message = "Retry failed: \(error.localizedDescription)"
        }
        await engine.setActive(false)
        refreshRows()
    }

    // MARK: Live Activity states

    private func activityState() -> DictationActivityAttributes.State {
        let rec = machineID.flatMap { recording($0) }
        let elapsed = rec?.durationSeconds ?? 0
        let progress = TranscriptAssembler.progress(for: rec?.pieces ?? [])
        switch state {
        case .recording, .starting:
            return .init(phase: .recording, runningSince: Date().addingTimeInterval(-elapsed), accumulatedSeconds: elapsed,
                         piecesDone: progress.done, piecesTotal: progress.total)
        case .paused(let reason):
            return .init(phase: .paused, accumulatedSeconds: elapsed, piecesDone: progress.done, piecesTotal: progress.total, pausedReason: reason)
        case .stopping, .finishing:
            return .init(phase: .finishing, accumulatedSeconds: elapsed, piecesDone: progress.done, piecesTotal: progress.total)
        case .done, .idle:
            return .init(phase: .done, accumulatedSeconds: elapsed, piecesDone: progress.done, piecesTotal: progress.total)
        }
    }

    private func finalActivityState() -> DictationActivityAttributes.State {
        var s = activityState()
        s.phase = .done
        s.runningSince = nil
        return s
    }

    // MARK: debug access

    func debugActivityManager() -> ActivityManager { activity }
}
