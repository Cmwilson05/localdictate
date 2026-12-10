import Foundation

/// Folder naming, recording.json read/write, discovery and launch recovery.
public struct RecordingStore {
    public let root: URL
    public static let manifestName = "recording.json"
    public static let transcriptName = "transcript.txt"
    public static let retryTranscriptName = "transcript-retry.txt"

    public init(root: URL) { self.root = root }

    public static func folderName(for date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HHmmss"
        return f.string(from: date)
    }

    public static func segmentFileName(_ n: Int) -> String { String(format: "segment-%03d.wav", n) }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Keeps the whole store out of backups: iCloud and Finder backups on the iPhone, Time Machine
    /// on the Mac. The flag goes on the root folder and covers everything in it, the transcripts
    /// and any audio still held. Safe to repeat; each app calls it at launch so a store made by an
    /// earlier version is covered too. Returns false if the flag could not be set.
    @discardableResult
    public func excludeFromBackup() -> Bool {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = root
            try url.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    /// Creates `root/<folder>/` and a fresh recording. A clash within the same second gets a suffix.
    public func create(date: Date = Date()) throws -> (folder: URL, recording: Recording) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        excludeFromBackup()
        let base = Self.folderName(for: date)
        var name = base
        var n = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) {
            name = "\(base) \(n)"
            n += 1
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rec = Recording(id: name, createdAt: date)
        try save(rec, in: folder)
        return (folder, rec)
    }

    /// Atomic write (temporary file, then rename).
    public func save(_ recording: Recording, in folder: URL) throws {
        let data = try Self.encoder.encode(recording)
        try data.write(to: folder.appendingPathComponent(Self.manifestName), options: .atomic)
    }

    public func load(folder: URL) throws -> Recording {
        let data = try Data(contentsOf: folder.appendingPathComponent(Self.manifestName))
        return try Self.decoder.decode(Recording.self, from: data)
    }

    public func folder(for recording: Recording) -> URL {
        root.appendingPathComponent(recording.id, isDirectory: true)
    }

    /// All readable recordings, newest first.
    public func list() -> [(folder: URL, recording: Recording)] {
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var out: [(URL, Recording)] = []
        for d in dirs {
            if let r = try? load(folder: d) { out.append((d, r)) }
        }
        return out.sorted { $0.1.createdAt > $1.1.createdAt }.map { (folder: $0.0, recording: $0.1) }
    }

    public func latest() -> (folder: URL, recording: Recording)? { list().first }

    /// Recordings still marked recording or paused, other than the live one.
    public func unclosed(excluding liveID: String? = nil) -> [(folder: URL, recording: Recording)] {
        list().filter { ($0.recording.status == .recording || $0.recording.status == .paused) && $0.recording.id != liveID }
    }

    public func writeTranscript(_ text: String, name: String = RecordingStore.transcriptName, in folder: URL) throws {
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// All segment audio, in order, as one Float array. Positions are cumulative sample counts.
    public func readAudio(of recording: Recording, in folder: URL) throws -> [Float] {
        var out: [Float] = []
        for seg in recording.segments {
            out.append(contentsOf: try WAVWriter.readFloats(url: folder.appendingPathComponent(seg.file)))
        }
        return out
    }

    /// Audio of one range of the recording (for a pending piece, without holding the whole recording).
    public func readSamples(of recording: Recording, in folder: URL, range: Range<Int>) throws -> [Float] {
        var out: [Float] = []
        for seg in recording.segments {
            let segRange = seg.startSample..<(seg.startSample + max(seg.sampleCount, 0))
            let lo = max(range.lowerBound, segRange.lowerBound)
            let hi = min(range.upperBound, segRange.upperBound)
            guard lo < hi else { continue }
            let floats = try WAVWriter.readFloats(url: folder.appendingPathComponent(seg.file))
            // The file can be shorter than sampleCount after a cut-off write: clamp, never trap.
            let a = min(max(lo - seg.startSample, 0), floats.count)
            let b = min(max(hi - seg.startSample, a), floats.count)
            out.append(contentsOf: floats[a..<b])
        }
        return out
    }

    /// True when `transcript-retry.txt` exists and holds text.
    public func retrySucceeded(in folder: URL) -> Bool {
        let url = folder.appendingPathComponent(Self.retryTranscriptName)
        guard let t = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True while the recording's audio has not been deleted and at least one segment file exists.
    public func hasAudio(_ recording: Recording, in folder: URL) -> Bool {
        guard recording.audioDeletedAt == nil else { return false }
        return recording.segments.contains {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.file).path)
        }
    }

    /// Removes the audio (segment files and any other .wav) and records when. Manifest and transcripts stay.
    @discardableResult
    public func deleteAudio(in folder: URL, now: Date = Date()) throws -> Recording {
        var rec = try load(folder: folder)
        let fm = FileManager.default
        var names = Set(rec.segments.map(\.file))
        for f in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where f.lowercased().hasSuffix(".wav") {
            names.insert(f)
        }
        for n in names {
            let url = folder.appendingPathComponent(n)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
        rec.audioDeletedAt = now
        try save(rec, in: folder)
        return rec
    }

    /// Applies `AudioRetention` to every recording not in `excluding`.
    /// `nextDue` is the earliest time a kept recording's audio expires.
    public func sweepAudio(now: Date = Date(), excluding: Set<String> = []) -> (deleted: [String], nextDue: Date?) {
        var deleted: [String] = []
        var nextDue: Date?
        for item in list() where !excluding.contains(item.recording.id) {
            switch AudioRetention.decide(item.recording, retrySucceeded: retrySucceeded(in: item.folder), now: now) {
            case .keep:
                break
            case .deleteNow:
                if (try? deleteAudio(in: item.folder, now: now)) != nil { deleted.append(item.recording.id) }
            case .keepUntil(let d):
                if nextDue == nil || d < nextDue! { nextDue = d }
            }
        }
        return (deleted, nextDue)
    }

    /// Launch recovery (plan 4.6) for one unclosed recording: repair the segments, mark it
    /// terminated, cut any audio past the last piece into queued pieces, and set status finishing.
    /// Returns the updated recording (already saved).
    @discardableResult
    public func recoverTerminated(folder: URL) throws -> Recording {
        var rec = try load(folder: folder)
        for i in rec.segments.indices {
            let url = folder.appendingPathComponent(rec.segments[i].file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if !rec.segments[i].closed {
                rec.segments[i].sampleCount = try WAVWriter.repair(url: url)
                rec.segments[i].closed = true
            }
        }
        rec.endedBy = .terminated
        let lastEnd = rec.pieces.map(\.endSample).max() ?? 0
        let total = rec.segments.map { $0.startSample + $0.sampleCount }.max() ?? 0
        if total > lastEnd {
            let audio = try readSamples(of: rec, in: folder, range: lastEnd..<total)
            var cutter = PieceCutter(startSample: lastEnd, startIndex: (rec.pieces.map(\.index).max() ?? -1) + 1)
            var pieces = cutter.append(audio)
            pieces += cutter.flush()
            for p in pieces {
                rec.pieces.append(PieceRecord(index: p.index, startSample: p.startSample, endSample: p.endSample))
            }
        }
        rec.status = .finishing
        try save(rec, in: folder)
        return rec
    }
}
