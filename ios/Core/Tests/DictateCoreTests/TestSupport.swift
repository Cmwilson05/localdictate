import Foundation
@testable import DictateCore

func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("dictate-test-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

/// Deterministic tone-ish signal at the given amplitude.
func tone(seconds: Double, amplitude: Float = 0.3, startSample: Int = 0) -> [Float] {
    let n = Int(seconds * 16_000)
    return (0..<n).map { i in amplitude * sin(Float(i + startSample) * 0.07) * (0.6 + 0.4 * sin(Float(i + startSample) * 0.0013)) }
}
