import Foundation

enum Log {
    private static let queue = DispatchQueue(label: "localdictate.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// CLI test modes log to stderr only.
    nonisolated(unsafe) static var toStderr = false

    /// A line that can't be written is dropped. Every call here is the throwing kind:
    /// `seekToEndOfFile()` and `write(_:)` raise an Objective-C exception when they fail,
    /// which Swift can't catch, and on 12-10 a full disk ended the app that way while it
    /// was logging the "not enough space" error it had just shown.
    static func write(_ message: String) {
        let data = Data("\(formatter.string(from: Date())) \(message)\n".utf8)
        if toStderr {
            try? FileHandle.standardError.write(contentsOf: data)
            return
        }
        queue.sync {
            let path = Config.appLog
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            guard let fh = FileHandle(forWritingAtPath: path) else { return }
            defer { try? fh.close() }
            // No seek, no write: writing from the start would overwrite the oldest lines.
            guard (try? fh.seekToEnd()) != nil else { return }
            try? fh.write(contentsOf: data)
        }
    }
}
