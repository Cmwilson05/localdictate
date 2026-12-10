import AppKit
import Carbon

/// The global shortcut that starts and stops dictation: one key and its modifiers.
/// Control-Space until Change Shortcut picks another.
struct Shortcut: Equatable {
    var keyCode: UInt32
    /// Carbon modifier flags (controlKey, optionKey, shiftKey, cmdKey), the form RegisterEventHotKey takes.
    var mods: UInt32

    static let standard = Shortcut(keyCode: UInt32(kVK_Space), mods: UInt32(controlKey))

    private static let codeKey = "shortcutKeyCode"
    private static let modsKey = "shortcutModifiers"
    private static let allMods = UInt32(controlKey | optionKey | shiftKey | cmdKey)

    /// The saved shortcut.
    static func load() -> Shortcut {
        let d = UserDefaults.standard
        return from(code: d.object(forKey: codeKey) as? Int, mods: d.object(forKey: modsKey) as? Int)
    }

    func save() {
        let d = UserDefaults.standard
        if let stored {
            d.set(stored.code, forKey: Self.codeKey)
            d.set(stored.mods, forKey: Self.modsKey)
        } else {
            d.removeObject(forKey: Self.codeKey)
            d.removeObject(forKey: Self.modsKey)
        }
    }

    /// The shortcut two saved numbers stand for: Control-Space when either is missing, or when
    /// they name one that could never work.
    static func from(code: Int?, mods: Int?) -> Shortcut {
        guard let code, let mods else { return standard }
        let s = Shortcut(keyCode: UInt32(truncatingIfNeeded: code), mods: UInt32(truncatingIfNeeded: mods) & allMods)
        return s.ruledOut == nil ? s : standard
    }

    /// The numbers to save, or nil for Control-Space, which is saved as nothing.
    var stored: (code: Int, mods: Int)? {
        self == .standard ? nil : (Int(keyCode), Int(mods))
    }

    init(keyCode: UInt32, mods: UInt32) {
        self.keyCode = keyCode
        self.mods = mods
    }

    /// From a key press, as the Change Shortcut window sees it.
    init(event: NSEvent) {
        var m: UInt32 = 0
        let f = event.modifierFlags
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.command) { m |= UInt32(cmdKey) }
        self.init(keyCode: UInt32(event.keyCode), mods: m)
    }

    var isFunctionKey: Bool { Self.functionKeys[Int(keyCode)] != nil }

    /// True with Control, Option or Command held. Shift alone only makes a capital letter.
    var hasStrongModifier: Bool { mods & UInt32(controlKey | optionKey | cmdKey) != 0 }

    /// Why this could never be the shortcut, whatever else is running, or nil.
    var ruledOut: String? {
        if keyCode == UInt32(kVK_Escape) { return "Esc is taken: it stops a hands-free recording." }
        // The app pastes by sending Command-V, and a global shortcut fires on that too.
        if keyCode == UInt32(kVK_ANSI_V), mods == UInt32(cmdKey) { return "Command-V is taken: LocalDictate pastes with it." }
        if !hasStrongModifier && !isFunctionKey { return "Add Control, Option or Command, or use a function key." }
        return nil
    }

    /// Why this can't be picked right now, or nil when it can. Only the Change Shortcut window
    /// asks: a shortcut already in use is never dropped because macOS took the keys up later.
    var problem: String? {
        if let ruledOut { return ruledOut }
        if usedByMacOS { return "macOS uses \(spoken) itself. Pick another, or turn that one off in Keyboard settings." }
        return nil
    }

    /// True when macOS has this combination switched on for a shortcut of its own (Spotlight,
    /// input sources, Mission Control, screenshots and so on). Those never reach an app.
    var usedByMacOS: Bool {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
              let list = unmanaged?.takeRetainedValue() as? [[String: Any]] else { return false }
        return list.contains { hk in
            guard (hk[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = hk[kHISymbolicHotKeyCode as String] as? Int,
                  let flags = hk[kHISymbolicHotKeyModifiers as String] as? Int else { return false }
            return UInt32(truncatingIfNeeded: code) == keyCode
                && UInt32(truncatingIfNeeded: flags) & Self.allMods == mods
        }
    }

    // MARK: names

    /// "⌃Space": the way menus write it.
    var display: String {
        var s = ""
        if mods & UInt32(controlKey) != 0 { s += "⌃" }
        if mods & UInt32(optionKey) != 0 { s += "⌥" }
        if mods & UInt32(shiftKey) != 0 { s += "⇧" }
        if mods & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyName
    }

    /// "Control-Space": spelled out, for sentences and the log.
    var spoken: String {
        var parts: [String] = []
        if mods & UInt32(controlKey) != 0 { parts.append("Control") }
        if mods & UInt32(optionKey) != 0 { parts.append("Option") }
        if mods & UInt32(shiftKey) != 0 { parts.append("Shift") }
        if mods & UInt32(cmdKey) != 0 { parts.append("Command") }
        return (parts + [keyName]).joined(separator: "-")
    }

    var keyName: String {
        Self.functionKeys[Int(keyCode)] ?? Self.named[Int(keyCode)] ?? Self.layoutName(keyCode) ?? "Key \(keyCode)"
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
        kVK_F20: "F20",
    ]

    /// Keys whose name doesn't come from the keyboard layout.
    private static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete",
        kVK_ForwardDelete: "Forward Delete", kVK_Escape: "Esc", kVK_Help: "Help",
        kVK_LeftArrow: "Left Arrow", kVK_RightArrow: "Right Arrow", kVK_UpArrow: "Up Arrow",
        kVK_DownArrow: "Down Arrow", kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up",
        kVK_PageDown: "Page Down", kVK_ANSI_KeypadEnter: "Enter", kVK_ANSI_KeypadClear: "Clear",
        kVK_ANSI_Keypad0: "Keypad 0", kVK_ANSI_Keypad1: "Keypad 1", kVK_ANSI_Keypad2: "Keypad 2",
        kVK_ANSI_Keypad3: "Keypad 3", kVK_ANSI_Keypad4: "Keypad 4", kVK_ANSI_Keypad5: "Keypad 5",
        kVK_ANSI_Keypad6: "Keypad 6", kVK_ANSI_Keypad7: "Keypad 7", kVK_ANSI_Keypad8: "Keypad 8",
        kVK_ANSI_Keypad9: "Keypad 9", kVK_ANSI_KeypadDecimal: "Keypad .", kVK_ANSI_KeypadPlus: "Keypad +",
        kVK_ANSI_KeypadMinus: "Keypad -", kVK_ANSI_KeypadMultiply: "Keypad *",
        kVK_ANSI_KeypadDivide: "Keypad /", kVK_ANSI_KeypadEquals: "Keypad =",
    ]

    /// What the key types on the current keyboard layout with no modifiers, in capitals: "D", ";", "7".
    private static func layoutName(_ keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(layout, UInt16(truncatingIfNeeded: keyCode), UInt16(kUCKeyActionDisplay), 0,
                                  UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                  &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let name = String(utf16CodeUnits: chars, count: length).uppercased()
        return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
    }
}

/// The Change Shortcut window: an alert that shows whatever combination is pressed while it is
/// open. Save hands it back; nothing is saved or registered here.
@MainActor
final class ShortcutRecorder {
    private let alert = NSAlert()
    private let field = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let current: Shortcut
    /// Whether macOS will set a combination up. It says yes even when another app has the same
    /// one (checked 12-10 against a running copy of this app), so this catches little; a press
    /// another app takes never reaches the window at all.
    private let canRegister: (Shortcut) -> Bool
    private(set) var picked: Shortcut?

    var shownShortcut: String { field.stringValue }
    var shownNote: String { note.stringValue }
    var canSave: Bool { alert.buttons[0].isEnabled }

    init(current: Shortcut, canRegister: @escaping (Shortcut) -> Bool) {
        self.current = current
        self.canRegister = canRegister

        alert.messageText = "Press the shortcut you want"
        alert.informativeText = "Use a key with Control, Option or Command, or a function key on its own. "
            + "Hold it to talk, or tap it to keep recording.\n\n"
            + "If nothing shows when you press one, macOS or another app already uses it."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use \(Shortcut.standard.spoken)")
        alert.buttons[0].isEnabled = false
        alert.buttons[2].isEnabled = current != .standard

        field.stringValue = current.display
        field.font = .systemFont(ofSize: 24, weight: .medium)
        field.alignment = .center
        note.stringValue = "Now: \(current.spoken)"
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.alignment = .center
        note.preferredMaxLayoutWidth = 260

        let stack = NSStackView(views: [field, note])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: 78)
        // Full-width labels, so the centered text sits in the middle of the window whatever its length.
        field.widthAnchor.constraint(equalToConstant: 260).isActive = true
        note.widthAnchor.constraint(equalToConstant: 260).isActive = true
        alert.accessoryView = stack
    }

    /// Shows the window and waits. Returns the shortcut to use, or nil to keep the current one.
    func run() -> Shortcut? {
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.consider(event) ? nil : event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return picked
        case .alertThirdButtonReturn: return .standard
        default: return nil
        }
    }

    /// Takes a key press and shows it. Returns false for the plain keys that work the window's
    /// own buttons (Return, Esc, Tab, Space), which are passed on.
    @discardableResult
    func consider(_ event: NSEvent) -> Bool {
        let s = Shortcut(event: event)
        let windowKeys = [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape, kVK_Tab, kVK_Space]
        if !s.hasStrongModifier, windowKeys.contains(Int(s.keyCode)) { return false }
        if event.isARepeat { return true }

        field.stringValue = s.display
        if let problem = s.problem {
            picked = nil
            note.stringValue = problem
        } else if s == current {
            picked = nil
            note.stringValue = "That's the one you have now."
        } else if !canRegister(s) {
            picked = nil
            note.stringValue = "macOS wouldn't set up \(s.spoken). Try a different one."
        } else {
            picked = s
            note.stringValue = "Save to use \(s.spoken)."
        }
        alert.buttons[0].isEnabled = picked != nil
        return true
    }

    /// For the test mode: presses one of the window's buttons (0 Save, 1 Cancel, 2 Use Control-Space).
    func press(button index: Int) { alert.buttons[index].performClick(nil) }
    var windowNumber: Int { alert.window.windowNumber }

    /// For the test mode: a picture of the window's contents, as PNG data.
    func snapshot() -> Data? {
        guard let view = alert.window.contentView, let layer = view.layer else { return nil }
        let scale = alert.window.backingScaleFactor
        let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        layer.render(in: ctx)
        return rep.representation(using: .png, properties: [:])
    }
}
