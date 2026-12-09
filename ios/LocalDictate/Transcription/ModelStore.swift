import Foundation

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

/// Downloads, verifies and prepares the model (plan 4.4). The only network use in the app.
@MainActor
final class ModelStore: ObservableObject {
    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case verifying
        case preparing
        case ready
        case failed(String)
    }

    static let shared = ModelStore()
    @Published private(set) var state: State
    private var task: Task<Void, Never>?

    nonisolated static var destination: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Models/\(ModelManifest.folderName)", isDirectory: true)
    }

    nonisolated static var partial: URL {
        destination.deletingLastPathComponent().appendingPathComponent(ModelManifest.folderName + ".partial", isDirectory: true)
    }

    /// The model folder when verified.json names the pinned revision, else nil.
    nonisolated static func verifiedDirectory() -> URL? {
        let marker = destination.appendingPathComponent("verified.json")
        guard let data = try? Data(contentsOf: marker),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["revision"] as? String == ModelManifest.revision else { return nil }
        return destination
    }

    init() {
        state = Self.verifiedDirectory() != nil ? .ready : .notDownloaded
    }

    var isReady: Bool { state == .ready }

    func startDownload() {
        guard task == nil else { return }
        if Self.verifiedDirectory() != nil {
            prepareOnly()
            return
        }
        state = .downloading(0)
        task = Task { await self.run() }
    }

    private func prepareOnly() {
        task = Task {
            state = .preparing
            do {
                try await TranscriptionEngine.shared.loadModelsIfNeeded()
                state = .ready
                await TranscriptionEngine.shared.clearDeferral()
                await DictationController.shared.drainPending()
            } catch {
                state = .failed("Preparing the model failed: \(error.localizedDescription)")
            }
            task = nil
        }
    }

    private func run() async {
        defer { task = nil }
        let fm = FileManager.default
        let partial = Self.partial
        let total = Double(ModelManifest.totalSize)
        do {
            try fm.createDirectory(at: partial, withIntermediateDirectories: true)
            var doneBytes: Int64 = 0
            for file in ModelManifest.files {
                let local = partial.appendingPathComponent(ModelManifest.localPath(for: file))
                if fm.fileExists(atPath: local.path) {
                    state = .verifying
                    let ok = await Task.detached { ManifestVerifier.verify(local, against: file) }.value
                    if ok {
                        doneBytes += Int64(file.size)
                        state = .downloading(Double(doneBytes) / total)
                        continue
                    }
                    try? fm.removeItem(at: local)
                }
                var attempt = 0
                while true {
                    attempt += 1
                    do {
                        state = .downloading(Double(doneBytes) / total)
                        let base = doneBytes
                        let downloader = FileDownloader()
                        try await downloader.download(from: ModelManifest.downloadURL(for: file), to: local) { [weak self] written in
                            Task { @MainActor in self?.state = .downloading(Double(base + written) / total) }
                        }
                        state = .verifying
                        let ok = await Task.detached { ManifestVerifier.verify(local, against: file) }.value
                        if ok { break }
                        try? fm.removeItem(at: local)
                        throw URLError(.cannotDecodeContentData, userInfo: [NSLocalizedDescriptionKey: "checksum mismatch"])
                    } catch {
                        if attempt >= 3 {
                            state = .failed("Model download failed: \(file.path)")
                            return
                        }
                    }
                }
                doneBytes += Int64(file.size)
            }
            // Finish: atomic rename, backup exclusion, marker.
            let dest = Self.destination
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

            state = .preparing
            do {
                try await TranscriptionEngine.shared.loadModelsIfNeeded()
                state = .ready
            } catch {
                state = .failed("Preparing the model failed: \(error.localizedDescription)")
                return
            }
            await TranscriptionEngine.shared.clearDeferral()
            await DictationController.shared.drainPending()
        } catch {
            state = .failed("Model download failed: \(error.localizedDescription)")
        }
    }
}
