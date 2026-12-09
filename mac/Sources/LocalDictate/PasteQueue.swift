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
                case .paste(let text):
                    setClipboard(text)
                    pasteNow()
                }
                try? await Task.sleep(nanoseconds: UInt64(Config.pasteGap * 1_000_000_000))
            }
            draining = false
        }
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
