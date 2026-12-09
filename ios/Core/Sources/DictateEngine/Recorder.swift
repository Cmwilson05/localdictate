import AVFoundation
#if canImport(DictateCore)
import DictateCore
#endif
import Foundation

public enum RecorderError: LocalizedError {
    case noInput
    case cannotConvert
    public var errorDescription: String? {
        switch self {
        case .noInput: return "No microphone input is available."
        case .cannotConvert: return "Cannot convert the microphone format to 16 kHz mono."
        }
    }
}

/// AVAudioEngine capture to 16 kHz mono, segment WAV files, and the piece cutter (plan 4.1).
/// Engine calls happen on the caller's thread (the main actor); file and cutter state live on `io`.
/// The callbacks are invoked on the main queue, in order.
public final class Recorder: @unchecked Sendable {
    public static let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    public static let segmentRolloverSamples = 5 * 60 * 16_000

    public var onPiece: (@Sendable (Piece) -> Void)?
    public var onSegmentOpened: (@Sendable (Segment) -> Void)?
    public var onSegmentProgress: (@Sendable (String, Int) -> Void)?
    public var onSegmentClosed: (@Sendable (String, Int) -> Void)?
    public var onError: (@Sendable (String) -> Void)?

    private var engine = AVAudioEngine()
    private let io = DispatchQueue(label: "recorder.io")
    private var configObserver: NSObjectProtocol?

    // main-thread state
    public private(set) var capturing = false
    private var lastRebuild = Date.distantPast

    // io-queue state
    private var folder: URL?
    private var writer: WAVWriter?
    private var segmentNumber = 0
    private var segmentFile = ""
    private var segmentSamples = 0
    private var totalSamples = 0
    private var cutter = PieceCutter()
    private var lastSync = Date()
    private var lastProgress = Date()
    private var rebuildScheduled = false
    private var captureStart = Date()      // diagnostics: when startCapture began (io queue)
    private var firstAudioDelay: TimeInterval?  // diagnostics: start to first buffer (io queue)
    private var retryArmed = false   // cleared by finish(), so a stop wins over a pending retry
    /// Capture stopped and could not restart (after a route change). Main queue.
    public var onCaptureLost: ((String) -> Void)?

    public init() {
        observeConfigurationChanges()
    }

    private func observeConfigurationChanges() {
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.capturing else { return }
            self.rebuild()
        }
    }

    /// Starts a fresh recording in `folder`.
    public func begin(folder: URL) {
        io.sync {
            self.folder = folder
            self.writer = nil
            self.segmentNumber = 0
            self.segmentSamples = 0
            self.totalSamples = 0
            self.cutter = PieceCutter()
        }
    }

    /// Opens a new segment, installs the tap at the current input's format, and starts the engine.
    public func startCapture() throws {
        // A fresh engine every time: an engine caches the input format from when it was first
        // touched, and after the session category or route changes (a headset mic) that stale
        // format makes installTap raise an Objective-C exception, which crashes the app.
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine = AVAudioEngine()
        observeConfigurationChanges()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else { throw RecorderError.noInput }
        guard let converter = AVAudioConverter(from: inFormat, to: Self.outFormat) else { throw RecorderError.cannotConvert }

        var openError: Error?
        let began = Date()
        io.sync {
            self.captureStart = began
            self.firstAudioDelay = nil
            do { try self.openSegmentLocked() } catch { openError = error }
        }
        if let openError { throw openError }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            self?.handle(buffer: buffer, converter: converter)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            io.sync { self.closeSegmentLocked() }
            throw error
        }
        capturing = true
    }

    /// Stops the engine and closes the current segment. Safe to call when already stopped.
    public func pauseCapture() {
        capturing = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        io.sync { self.closeSegmentLocked() }
    }

    /// Diagnostics for the log: seconds from the latest startCapture to its first audio buffer
    /// (nil if none has arrived yet).
    public func firstAudioAfter() -> TimeInterval? { io.sync { firstAudioDelay } }

    /// Stops capturing and flushes the cutter. Returns the final pieces.
    public func finish() -> [Piece] {
        retryArmed = false
        pauseCapture()
        return io.sync { self.cutter.flush() }
    }

    /// The input changed (headset connected or removed): close the segment, rebuild the tap and
    /// open a new segment. Debounced because a route change and an engine configuration change
    /// usually arrive together.
    /// Called on the main queue for a route change or an engine configuration change.
    /// A second call inside 0.5 s is not dropped: it runs once at the end of the window, so a
    /// configuration change that follows a route change still gets the settled format.
    public func rebuild(attempt: Int = 0) {
        guard capturing || (attempt > 0 && retryArmed) else { return }
        retryArmed = false
        let wait = 0.5 - Date().timeIntervalSince(lastRebuild)
        if attempt == 0 && wait > 0 {
            guard !rebuildScheduled else { return }
            rebuildScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self else { return }
                self.rebuildScheduled = false
                self.rebuild()
            }
            return
        }
        lastRebuild = Date()
        pauseCapture()
        do {
            try startCapture()
        } catch {
            // During a Bluetooth switch the new input can briefly report 0 Hz: try once more.
            if attempt == 0 {
                retryArmed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.rebuild(attempt: 1) }
                return
            }
            // Still no input: say so, so the controller pauses instead of showing a recording
            // that is capturing nothing.
            let msg = "Could not continue on the new input: \(error.localizedDescription)"
            DispatchQueue.main.async { [weak self] in self?.onCaptureLost?(msg) }
        }
    }

    /// After a media services reset the old engine is unusable: make a new one and carry on.
    public func rebuildAfterMediaServicesReset() throws {
        pauseCapture()
        engine = AVAudioEngine()
        observeConfigurationChanges()
        try startCapture()
    }

    // MARK: audio thread and io queue

    private func handle(buffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
        let ratio = Self.outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.outFormat, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let ch = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        io.async { [weak self] in self?.consume(samples) }
    }

    private func consume(_ samples: [Float]) {
        guard let writer else { return }  // between segments
        if firstAudioDelay == nil { firstAudioDelay = Date().timeIntervalSince(captureStart) }
        do {
            try writer.append(floats: samples)
        } catch {
            let msg = "Writing audio failed: \(error.localizedDescription)"
            if let cb = onError { DispatchQueue.main.async { cb(msg) } }
            return
        }
        totalSamples += samples.count
        segmentSamples += samples.count
        for piece in cutter.append(samples) {
            if let cb = onPiece { DispatchQueue.main.async { cb(piece) } }
        }
        let now = Date()
        if now.timeIntervalSince(lastSync) >= 5 {
            try? writer.sync()
            lastSync = now
        }
        if now.timeIntervalSince(lastProgress) >= 1 {
            lastProgress = now
            let file = segmentFile, count = segmentSamples
            if let cb = onSegmentProgress { DispatchQueue.main.async { cb(file, count) } }
        }
        if segmentSamples >= Self.segmentRolloverSamples {
            closeSegmentLocked()
            do { try openSegmentLocked() } catch {
                let msg = "Could not open the next segment: \(error.localizedDescription)"
                if let cb = onError { DispatchQueue.main.async { cb(msg) } }
            }
        }
    }

    private func openSegmentLocked() throws {
        guard let folder else { return }
        segmentNumber += 1
        let name = RecordingStore.segmentFileName(segmentNumber)
        writer = try WAVWriter(url: folder.appendingPathComponent(name))
        segmentFile = name
        segmentSamples = 0
        lastSync = Date()
        let seg = Segment(file: name, startSample: totalSamples)
        if let cb = onSegmentOpened { DispatchQueue.main.async { cb(seg) } }
    }

    private func closeSegmentLocked() {
        guard let w = writer else { return }
        try? w.close()
        writer = nil
        let file = segmentFile, count = segmentSamples
        if let cb = onSegmentClosed { DispatchQueue.main.async { cb(file, count) } }
    }
}
