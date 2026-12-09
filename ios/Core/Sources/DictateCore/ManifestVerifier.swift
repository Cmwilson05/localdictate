import Foundation
import CryptoKit

public enum ManifestVerifier {
    /// Streaming SHA-256 of a file, lowercase hex.
    public static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let chunk = try h.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func fileSize(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
    }

    /// True when the file exists with the entry's size and SHA-256.
    public static func verify(_ url: URL, against file: ModelFile) -> Bool {
        guard fileSize(url) == file.size else { return false }
        return (try? sha256(of: url)) == file.sha256
    }
}
