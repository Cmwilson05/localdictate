import XCTest
@testable import DictateCore

final class WAVWriterTests: XCTestCase {
    func testHeaderIs44BytesAndSizesPatchedOnClose() throws {
        let dir = tempDir(); let url = dir.appendingPathComponent("a.wav")
        let w = try WAVWriter(url: url)
        try w.append(floats: tone(seconds: 1))
        try w.close()
        let data = try Data(contentsOf: url)
        XCTAssertEqual(data.count, 44 + 32_000)
        XCTAssertEqual(String(data: data[0..<4], encoding: .ascii), "RIFF")
        XCTAssertEqual(data.subdata(in: 40..<44).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }, 32_000)
    }

    func testRoundTripReadsSameSamples() throws {
        let dir = tempDir(); let url = dir.appendingPathComponent("a.wav")
        let src = tone(seconds: 0.5)
        let w = try WAVWriter(url: url)
        try w.append(floats: src)
        try w.close()
        let back = try WAVWriter.readFloats(url: url)
        XCTAssertEqual(back.count, src.count)
        XCTAssertEqual(back[1234], src[1234], accuracy: 1.0 / 16_000)
    }

    /// Write, drop without closing, repair, then afinfo must read the right duration.
    func testUnclosedFileIsRepairedAndAfinfoReadsDuration() throws {
        let dir = tempDir(); let url = dir.appendingPathComponent("crash.wav")
        do {
            let w = try WAVWriter(url: url)
            try w.append(floats: tone(seconds: 3))
            try w.sync()
            // dropped without close(): header still says 0 bytes
        }
        let n = try WAVWriter.repair(url: url)
        XCTAssertEqual(n, 48_000)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afinfo")
        p.arguments = [url.path]
        let pipe = Pipe(); p.standardOutput = pipe
        try p.run(); p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(out.contains("estimated duration: 3.000000 sec"), out)
    }

    func testRepairDropsAHalfWrittenSample() throws {
        let dir = tempDir(); let url = dir.appendingPathComponent("odd.wav")
        var d = WAVWriter.header(dataBytes: 0)
        d.append(Data(repeating: 1, count: 11))
        try d.write(to: url)
        XCTAssertEqual(try WAVWriter.repair(url: url), 5)
        XCTAssertEqual(try Data(contentsOf: url).count, 44 + 10)
    }

    func testRepairOfEmptyHeaderOnlyFile() throws {
        let dir = tempDir(); let url = dir.appendingPathComponent("empty.wav")
        let w = try WAVWriter(url: url)
        _ = w
        XCTAssertEqual(try WAVWriter.repair(url: url), 0)
    }
}
