import AppKit
import ApplicationServices
import Carbon

/// The one clipboard writer. Items run in order, one at a time (PORT-PLAN D12).
@MainActor
final class PasteQueue {
    private enum Item {
        case paste(String)
        case copy(String)
    }

    private var items: [Item] = []
    private var draining = false
    private var prompted = false
    // The last paste, so a dictation that follows straight on gets a space (user decision 12-09).
    private var lastPaste: (at: Date, app: String?, endsInSpace: Bool)?
    var onMessage: ((String) -> Void)?

    static var accessibilityAllowed: Bool { AXIsProcessTrusted() }

    var isBusy: Bool { draining || !items.isEmpty }

    func enqueue(_ text: String) {
        items.append(.paste(text))
        drain()
    }

    func copy(_ text: String) {
        items.append(.copy(text))
        drain()
    }

    private func drain() {
        guard !draining else { return }
        draining = true
        Task { @MainActor in
            while !items.isEmpty {
                let item = items.removeFirst()
                switch item {
                case .copy(let text):
                    setClipboard(text)
                case .paste(let raw):
                    let text = joined(raw)
                    setClipboard(text)
                    pasteNow()
                    lastPaste = (Date(), Self.frontApp(), text.last?.isWhitespace ?? true)
                }
                try? await Task.sleep(nanoseconds: UInt64(Config.pasteGap * 1_000_000_000))
            }
            draining = false
        }
    }

    /// Adds a leading space when this paste follows the previous one within 60 s in the same app,
    /// so back-to-back dictations don't run together ("dictation.And then"). Not when either side
    /// already has the space, or when the new text starts with punctuation.
    private func joined(_ text: String) -> String {
        guard let last = lastPaste,
              Date().timeIntervalSince(last.at) < Config.joinWindow,
              last.app == Self.frontApp(),
              !last.endsInSpace,
              let first = text.first,
              !first.isWhitespace, !first.isPunctuation
        else { return text }
        return " " + text
    }

    private static func frontApp() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    private func setClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private func pasteNow() {
        if AXIsProcessTrusted() {
            let src = CGEventSource(stateID: .privateState)
            let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
            let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        } else {
            if !prompted {
                prompted = true
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            onMessage?("Text copied. Allow LocalDictate in Accessibility to paste.")
        }
    }
}
