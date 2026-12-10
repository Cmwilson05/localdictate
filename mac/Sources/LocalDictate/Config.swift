import Carbon
import DictateEngine
import Foundation

enum Config {
    static let home = NSHomeDirectory()
    static let appLog = home + "/Library/Logs/LocalDictate.log"

    static let appSupport = URL(fileURLWithPath: home)
        .appendingPathComponent("Library/Application Support/LocalDictate", isDirectory: true)
    static let recordingsRoot = appSupport.appendingPathComponent("Recordings", isDirectory: true)
    static let modelBase = ModelLocation.defaultBase

    private static let env = ProcessInfo.processInfo.environment

    static let tapThreshold: TimeInterval = 0.3
    static let sweepInterval: TimeInterval = 300
    static let shutdownWait: TimeInterval = 10
    static let pasteGap: TimeInterval = 0.25
    static let transcribeTimeout: TimeInterval = 300   // CLI

    static var cliMode = false
    static var testFailPieces: Bool { cliMode && env["DICTATE_TEST_FAIL_PIECES"] == "1" }
    static var testNowOffset: TimeInterval { cliMode ? (Double(env["DICTATE_TEST_NOW_OFFSET"] ?? "") ?? 0) : 0 }
    static let noHotkey = env["DICTATE_NO_HOTKEY"] == "1"

    static func now() -> Date { Date().addingTimeInterval(testNowOffset) }

    // The dictation shortcut is `Shortcut` (Control-Space unless changed). While a recording is
    // latched: Esc stops and pastes, Shift-Esc cancels and discards (user decision 12-09; cancel
    // stays for a recording that shouldn't be kept).
    /// A paste within this many seconds of the last one, in the same app, starts with a space.
    static let joinWindow: TimeInterval = 60

    static let escCode = UInt32(kVK_Escape)
    static let hotkeyID: UInt32 = 1
    static let escID: UInt32 = 2
    static let shiftEscID: UInt32 = 3
    /// Registered for an instant to ask whether macOS will hand a combination over.
    static let probeID: UInt32 = 9
    static let signature: OSType = "LDct".utf8.reduce(0) { ($0 << 8) + OSType($1) }
}
