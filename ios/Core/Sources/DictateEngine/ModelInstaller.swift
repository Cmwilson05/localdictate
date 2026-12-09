import Foundation
#if canImport(DictateCore)
import DictateCore
#endif

/// Where the model lives (PORT-PLAN 3.2).
public enum ModelLocation {
    /// iOS: Application Support. macOS: Application Support/LocalDictate.
    public static var defaultBase: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if os(iOS)
        return support
        #else
        return support.appendingPathComponent("LocalDictate", isDirectory: true)
        #endif
    }

    public static func directory(base: URL) -> URL {
        base.appendingPathComponent("Models/\(ModelManifest.folderName)", isDirectory: true)
    }

    public static func partial(base: URL) -> URL {
        base.appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent(ModelManifest.folderName + ".partial", isDirectory: true)
    }

    /// The model folder when verified.json names the pinned revision, else nil.
    public static func verifiedDirectory(base: URL) -> URL? {
        let dir = directory(base: base)
        let marker = dir.appendingPathComponent("verified.json")
        guard let data = try? Data(contentsOf: marker),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["revision"] as? String == ModelManifest.revision else { return nil }
        return dir
    }
}

public enum ModelInstallPhase: Equatable, Sendable {
    case downloading(Double)
    case verifying
}

public enum ModelInstallError: LocalizedError {
    case fileFailed(String)
    public var errorDescription: String? {
        switch self {
        case .fileFailed(let path): return "Model download failed: \(path)"
        }
    }
}

/// One URLSession download task at a time, with byte progress, moved into place on completion.
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var onProgress: (@Sendable (Int64) -> Void)?
    private var moveError: Error?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

    func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.continuation = cont
            self.destination = destination
            self.onProgress = progress
            self.moveError = nil
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress?(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let dest = destination else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            moveError = URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"])
            return
        }
        do {
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let cont = continuation
        continuation = nil
        if let error { cont?.resume(throwing: error) }
        else if let moveError { cont?.resume(throwing: moveError) }
        else { cont?.resume() }
    }
}

/// Downloads and verifies the model (plan 4.4). The only network use in the apps.
public struct ModelInstaller: Sendable {
    public let base: URL

    public init(base: URL = ModelLocation.defaultBase) { self.base = base }

    /// Returns the model folder. Returns at once when the model is already verified.
    public func install(progress: @escaping @Sendable (ModelInstallPhase) -> Void) async throws -> URL {
        if let dir = ModelLocation.verifiedDirectory(base: base) { return dir }
        let fm = FileManager.default
        let partial = ModelLocation.partial(base: base)
        let total = Double(ModelManifest.totalSize)
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        var doneBytes: Int64 = 0
        for file in ModelManifest.files {
            let local = partial.appendingPathComponent(ModelManifest.localPath(for: file))
            if fm.fileExists(atPath: local.path) {
                progress(.verifying)
                let ok = await Task.detached { ManifestVerifier.verify(local, against: file) }.value
                if ok {
                    doneBytes += Int64(file.size)
                    progress(.downloading(Double(doneBytes) / total))
                    continue
                }
                try? fm.removeItem(at: local)
            }
            var attempt = 0
            while true {
                attempt += 1
                do {
                    progress(.downloading(Double(doneBytes) / total))
                    let startBytes = doneBytes
                    let downloader = FileDownloader()
                    try await downloader.download(from: ModelManifest.downloadURL(for: file), to: local) { written in
                        progress(.downloading(Double(startBytes + written) / total))
                    }
                    progress(.verifying)
                    let ok = await Task.detached { ManifestVerifier.verify(local, against: file) }.value
                    if ok { break }
                    try? fm.removeItem(at: local)
                    throw URLError(.cannotDecodeContentData, userInfo: [NSLocalizedDescriptionKey: "checksum mismatch"])
                } catch {
                    if attempt >= 3 { throw ModelInstallError.fileFailed(file.path) }
                }
            }
            doneBytes += Int64(file.size)
        }
        // Finish: atomic rename, backup exclusion, marker.
        let dest = ModelLocation.directory(base: base)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: partial, to: dest)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var d = dest
        try d.setResourceValues(values)
        var parent = dest.deletingLastPathComponent()
        try? parent.setResourceValues(values)
        let marker = try JSONSerialization.data(withJSONObject: ["revision": ModelManifest.revision])
        try marker.write(to: dest.appendingPathComponent("verified.json"), options: .atomic)
        return dest
    }
}
