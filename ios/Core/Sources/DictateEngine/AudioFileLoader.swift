import AVFoundation
#if canImport(DictateCore)
import DictateCore
#endif
import Foundation

/// Decodes any audio file AVAudioFile can read to 16 kHz mono Float.
public enum AudioFileLoader {
    public static func floats(from url: URL) throws -> [Float] {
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
