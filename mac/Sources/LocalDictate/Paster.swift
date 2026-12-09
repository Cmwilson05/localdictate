import ApplicationServices
import Carbon
import Foundation

@MainActor
enum Paster {
    private static var prompted = false

    /// The menu uses this; it never prompts.
    static var accessibilityAllowed: Bool { AXIsProcessTrusted() }

    /// Posts Cmd-V. The script has already put the text on the clipboard.
    /// Returns a message for the menu when the paste could not be posted.
    static func paste() -> String? {
        if AXIsProcessTrusted() {
            let src = CGEventSource(stateID: .combinedSessionState)
            let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
            let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            return nil
        } else {
            if !prompted {
                prompted = true
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            return "Text copied. Allow LocalDictate in Accessibility to paste."
        }
    }
}
