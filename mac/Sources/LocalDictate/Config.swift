import Foundation
import Carbon

enum Config {
    static let home = NSHomeDirectory()
    static let pttPath = home + "/.local/bin/ptt-dictate"
    static let uiPath = home + "/.local/bin/transcribe-ui"
    static let serverLog = home + "/Library/Logs/cohere-transcribe.log"
    static let appLog = home + "/Library/Logs/LocalDictate.log"
    static let serverPidFile = home + "/Library/Caches/cohere-transcribe/server.pid"
    static let ffmpegPidFile = home + "/Library/Caches/ptt-dictate/ffmpeg.pid"

    private static let env = ProcessInfo.processInfo.environment

    static let tapThreshold: TimeInterval = 0.3
    static let idleSeconds: Double = Double(env["DICTATE_IDLE_SECONDS"] ?? "") ?? 600
    static let pollReady: Double = 2
    static let pollIdle: Double = min(30, idleSeconds / 4)
    static let testStartServer = env["DICTATE_TEST_START_SERVER"] == "1"

    static let modeKey = "mode"
    static var mode: String {
        get { UserDefaults.standard.string(forKey: modeKey) ?? "clean" }
        set { UserDefaults.standard.set(newValue, forKey: modeKey) }
    }

    // Control-Space; Esc is registered only while a recording is latched.
    static let hotkeyCode = UInt32(kVK_Space)
    static let hotkeyMods = UInt32(controlKey)
    static let escCode = UInt32(kVK_Escape)
    static let hotkeyID: UInt32 = 1
    static let escID: UInt32 = 2
    static let signature: OSType = "LDct".utf8.reduce(0) { ($0 << 8) + OSType($1) }
}
