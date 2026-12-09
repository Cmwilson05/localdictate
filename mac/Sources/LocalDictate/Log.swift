import Foundation

enum Log {
    private static let queue = DispatchQueue(label: "localdictate.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        queue.sync {
            let path = Config.appLog
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            guard let fh = FileHandle(forWritingAtPath: path), let data = line.data(using: .utf8) else { return }
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        }
    }
}
