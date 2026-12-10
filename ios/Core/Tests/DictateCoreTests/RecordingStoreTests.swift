import XCTest
@testable import DictateCore

final class RecordingStoreTests: XCTestCase {
    func testFolderNameFormat() {
        let tz = TimeZone(identifier: "UTC")!
        XCTAssertEqual(RecordingStore.folderName(for: Date(timeIntervalSince1970: 0), timeZone: tz), "1970-01-01 000000")
        XCTAssertEqual(RecordingStore.segmentFileName(7), "segment-007.wav")
    }

    func testCreateSaveLoadListLatest() throws {
        let store = RecordingStore(root: tempDir())
        let a = try store.create(date: Date(timeIntervalSince1970: 1_000_000))
        let b = try store.create(date: Date(timeIntervalSince1970: 2_000_000))
        XCTAssertEqual(store.list().map(\.recording.id), [b.recording.id, a.recording.id])
        XCTAssertEqual(store.latest()?.recording.id, b.recording.id)
        var r = try store.load(folder: a.folder)
        r.endedBy = .liveActivity
        try store.save(r, in: a.folder)
        XCTAssertEqual(try store.load(folder: a.folder).endedBy, .liveActivity)
    }

    private func isExcludedFromBackup(_ url: URL) throws -> Bool {
        // A fresh URL, so the answer comes from disk and not from this URL's cached values.
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        return try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup ?? false
    }

    func testStoreIsKeptOutOfBackups() throws {
        // A store that doesn't exist yet: the call makes the folder and flags it.
        let root = tempDir().appendingPathComponent("Recordings", isDirectory: true)
        let store = RecordingStore(root: root)
        XCTAssertTrue(store.excludeFromBackup())
        XCTAssertTrue(try isExcludedFromBackup(root))
    }

    func testCreateFlagsAnExistingStore() throws {
        // A store made by an earlier version has no flag until something sets it.
        let root = tempDir()
        XCTAssertFalse(try isExcludedFromBackup(root))
        _ = try RecordingStore(root: root).create()
        XCTAssertTrue(try isExcludedFromBackup(root))
    }

    func testSameSecondClashGetsSuffix() throws {
        let store = RecordingStore(root: tempDir())
        let d = Date(timeIntervalSince1970: 1_000_000)
        let a = try store.create(date: d), b = try store.create(date: d)
        XCTAssertNotEqual(a.folder, b.folder)
    }

    func testUnclosedDiscoveryExcludesLive() throws {
        let store = RecordingStore(root: tempDir())
        let a = try store.create(date: Date(timeIntervalSince1970: 1_000_000))
        let b = try store.create(date: Date(timeIntervalSince1970: 2_000_000))
        XCTAssertEqual(Set(store.unclosed().map(\.recording.id)), [a.recording.id, b.recording.id])
        XCTAssertEqual(store.unclosed(excluding: b.recording.id).map(\.recording.id), [a.recording.id])
    }

    /// Termination recovery: an unclosed segment is repaired, audio past the last piece is cut into queued pieces.
    func testTerminationRecoveryOfUnclosedSegment() throws {
        let store = RecordingStore(root: tempDir())
        var (folder, rec) = try store.create(date: Date(timeIntervalSince1970: 1_000_000))
        let w = try WAVWriter(url: folder.appendingPathComponent("segment-001.wav"))
        try w.append(floats: tone(seconds: 70))
        try w.sync()  // never closed
        rec.segments = [Segment(file: "segment-001.wav", startSample: 0, sampleCount: 0, closed: false)]
        // one piece was already cut and done before the "crash"
        rec.pieces = [PieceRecord(index: 0, startSample: 0, endSample: 480_000, status: .done, text: "done one")]
        try store.save(rec, in: folder)

        let out = try store.recoverTerminated(folder: folder)
        XCTAssertEqual(out.endedBy, .terminated)
        XCTAssertEqual(out.status, .finishing)
        XCTAssertTrue(out.segments[0].closed)
        XCTAssertEqual(out.segments[0].sampleCount, 70 * 16_000)
        XCTAssertEqual(out.pieces.first?.status, .done)
        let queued = out.pieces.filter { $0.status == .queued }
        XCTAssertGreaterThanOrEqual(queued.count, 2)  // 40 s of new audio: a 30 s cut plus a remainder
        XCTAssertEqual(queued.first?.startSample, 480_000)
        XCTAssertEqual(queued.last?.endSample, 70 * 16_000)
        XCTAssertEqual(try store.load(folder: folder), out)
        // the repaired file is readable at the right length
        XCTAssertEqual(try WAVWriter.readFloats(url: folder.appendingPathComponent("segment-001.wav")).count, 70 * 16_000)
        let audio = try store.readSamples(of: out, in: folder, range: 480_000..<481_600)
        XCTAssertEqual(audio.count, 1_600)
    }

    func testReadSamplesAcrossSegments() throws {
        let store = RecordingStore(root: tempDir())
        var (folder, rec) = try store.create()
        for (n, start) in [(1, 0), (2, 16_000)] {
            let w = try WAVWriter(url: folder.appendingPathComponent(RecordingStore.segmentFileName(n)))
            try w.append(floats: tone(seconds: 1, startSample: start))
            try w.close()
            rec.segments.append(Segment(file: RecordingStore.segmentFileName(n), startSample: start, sampleCount: 16_000, closed: true))
        }
        let got = try store.readSamples(of: rec, in: folder, range: 15_000..<17_000)
        XCTAssertEqual(got.count, 2_000)
        XCTAssertEqual(try store.readAudio(of: rec, in: folder).count, 32_000)
    }

    func testDeleteAudioKeepsManifestAndTranscript() throws {
        let store = RecordingStore(root: tempDir())
        var (folder, rec) = try store.create()
        let w = try WAVWriter(url: folder.appendingPathComponent(RecordingStore.segmentFileName(1)))
        try w.append(floats: tone(seconds: 1))
        try w.close()
        rec.segments.append(Segment(file: RecordingStore.segmentFileName(1), startSample: 0, sampleCount: 16_000, closed: true))
        try store.save(rec, in: folder)
        try store.writeTranscript("hello", in: folder)
        XCTAssertTrue(store.hasAudio(rec, in: folder))
        let now = Date(timeIntervalSince1970: 5_000_000)
        let after = try store.deleteAudio(in: folder, now: now)
        XCTAssertEqual(after.audioDeletedAt, now)
        XCTAssertFalse(store.hasAudio(after, in: folder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("segment-001.wav").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(RecordingStore.manifestName).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(RecordingStore.transcriptName).path))
    }

    func testSweepAudioSkipsExcludedAndReportsNextDue() throws {
        let store = RecordingStore(root: tempDir())
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var ids: [String] = []
        for k in 0..<2 {
            var (folder, rec) = try store.create(date: t0.addingTimeInterval(Double(k) * 10))
            let w = try WAVWriter(url: folder.appendingPathComponent("segment-001.wav"))
            try w.append(floats: tone(seconds: 1))
            try w.close()
            rec.segments = [Segment(file: "segment-001.wav", startSample: 0, sampleCount: 16_000, closed: true)]
            rec.status = .incomplete
            rec.finishedAt = t0.addingTimeInterval(Double(k) * 10)
            try store.save(rec, in: folder)
            ids.append(rec.id)
        }
        let now = t0.addingTimeInterval(3_605)   // first expired, second due at +3610
        let r1 = store.sweepAudio(now: now, excluding: [ids[0]])
        XCTAssertEqual(r1.deleted, [])
        XCTAssertEqual(r1.nextDue, t0.addingTimeInterval(3_610))
        let r2 = store.sweepAudio(now: now)
        XCTAssertEqual(r2.deleted, [ids[0]])
        XCTAssertEqual(r2.nextDue, t0.addingTimeInterval(3_610))
    }
}
