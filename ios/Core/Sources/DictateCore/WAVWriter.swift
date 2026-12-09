import Foundation

/// Writes 16 kHz mono 16-bit little-endian PCM WAV. The 44-byte header is written first with
/// placeholder sizes; `close()` patches them. A file that was never closed can be repaired
/// with `repair(url:)`, which derives the sizes from the file length.
public final class WAVWriter {
    public static let headerSize = 44
    public static let sampleRate = 16_000

    public let url: URL
    private var handle: FileHandle?
    public private(set) var sampleCount: Int = 0

    public init(url: URL) throws {
        self.url = url
        FileManager.default.createFile(atPath: url.path, contents: WAVWriter.header(dataBytes: 0))
        self.handle = try FileHandle(forWritingTo: url)
        try handle?.seekToEnd()
    }

    public static func header(dataBytes: UInt32, sampleRate: UInt32 = UInt32(WAVWriter.sampleRate)) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!)
        u32(36 &+ dataBytes)
        d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!)
        u32(16)
        u16(1)  // PCM
        u16(1)  // mono
        u32(sampleRate)
        u32(sampleRate * 2)  // byte rate
        u16(2)  // block align
        u16(16)  // bits per sample
        d.append("data".data(using: .ascii)!)
        u32(dataBytes)
        return d
    }

    public func append(_ samples: [Int16]) throws {
        guard let handle, !samples.isEmpty else { return }
        let data = samples.withUnsafeBufferPointer { buf -> Data in
            var out = Data(capacity: buf.count * 2)
            for s in buf {
                var le = s.littleEndian
                withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
            }
            return out
        }
        try handle.write(contentsOf: data)
        sampleCount += samples.count
    }

    /// Converts Float samples (-1...1) to Int16 and appends them.
    public func append(floats: [Float]) throws {
        try append(floats.map { WAVWriter.int16(from: $0) })
    }

    public static func int16(from f: Float) -> Int16 {
        let c = max(-1, min(1, f))
        return Int16((c * 32767).rounded())
    }

    public func sync() throws {
        try handle?.synchronize()
    }

    /// Patches the header sizes and closes the file.
    public func close() throws {
        guard let handle else { return }
        try handle.synchronize()
        let bytes = UInt32(sampleCount * 2)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: WAVWriter.header(dataBytes: bytes))
        try handle.synchronize()
        try handle.close()
        self.handle = nil
    }

    /// Patches the header of an unclosed file from its length. Returns the sample count.
    @discardableResult
    public static func repair(url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size >= headerSize else {
            // Not even a header: rewrite an empty, valid file.
            try header(dataBytes: 0).write(to: url)
            return 0
        }
        let dataBytes = (size - headerSize) & ~1  // whole samples only
        let h = try FileHandle(forUpdating: url)
        defer { try? h.close() }
        try h.seek(toOffset: 0)
        try h.write(contentsOf: header(dataBytes: UInt32(dataBytes)))
        if size - headerSize != dataBytes { try h.truncate(atOffset: UInt64(headerSize + dataBytes)) }
        try h.synchronize()
        return dataBytes / 2
    }

    /// Reads a 16-bit mono WAV as Float samples. Uses the file length, not the header, so
    /// an unclosed file is readable too.
    public static func readFloats(url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count > headerSize else { return [] }
        let n = (data.count - headerSize) / 2
        var out = [Float](repeating: 0, count: n)
        data.withUnsafeBytes { raw in
            let base = raw.baseAddress!.advanced(by: headerSize)
            for i in 0..<n {
                let lo = base.load(fromByteOffset: i * 2, as: UInt8.self)
                let hi = base.load(fromByteOffset: i * 2 + 1, as: UInt8.self)
                let v = Int16(bitPattern: UInt16(lo) | (UInt16(hi) << 8))
                out[i] = Float(v) / 32768
            }
        }
        return out
    }
}
