import Foundation

/// Reads signs of use from outside the app: open connections to the server and new log lines.
final class ActivityMonitor {
    private var offset: UInt64 = 0

    init() { resetOffset() }

    /// Skip everything already in the server log (called at launch and whenever the server starts).
    func resetOffset() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: Config.serverLog)
        offset = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// True if new log lines show a transcribe request, a page load or a live session.
    func scanLog() -> Bool {
        guard let fh = FileHandle(forReadingAtPath: Config.serverLog) else { return false }
        defer { try? fh.close() }
        let size = fh.seekToEndOfFile()
        if size < offset { offset = 0 }
        if size == offset { return false }
        fh.seek(toFileOffset: offset)
        let data = fh.readDataToEndOfFile()
        offset = size
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n") {
            if line.contains("\"POST /transcribe") || line.contains("\"GET / HTTP") || line.contains("WebSocket /live") {
                return true
            }
        }
        return false
    }

    /// True if the server has an established connection on its own port 8777 (a /live socket or a request in flight).
    /// Port-filtered: the server also keeps an outbound HTTPS connection open to Hugging Face, which must not count.
    func hasOpenConnections() -> Bool {
        guard let raw = try? String(contentsOfFile: Config.serverPidFile, encoding: .utf8) else { return false }
        let pid = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pid.isEmpty, Int32(pid) != nil else { return false }
        let r = Shell.runSync("/usr/sbin/lsof", ["-nP", "-a", "-p", pid, "-iTCP:8777", "-sTCP:ESTABLISHED", "-t"])
        return !r.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
