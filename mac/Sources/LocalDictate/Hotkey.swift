import Carbon
import Foundation

/// Carbon global hotkeys. No TCC permission is involved.
@MainActor
final class Hotkey {
    /// (hotkey id, isPressed, event time in seconds since boot)
    var handler: ((UInt32, Bool, TimeInterval) -> Void)?
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?

    init() {
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let me = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hk = EventHotKeyID()
            let st = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard st == noErr else { return st }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let when = GetEventTime(event)
            let id = hk.id
            let target = Unmanaged<Hotkey>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated {
                target.handler?(id, pressed, when)
            }
            return noErr
        }, 2, &specs, me, &handlerRef)
        if status != noErr { Log.write("InstallEventHandler failed: \(status)") }
    }

    @discardableResult
    func register(id: UInt32, keyCode: UInt32, mods: UInt32) -> Bool {
        if refs[id] != nil { return true }
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: Config.signature, id: id)
        let status = RegisterEventHotKey(keyCode, mods, hkID, GetApplicationEventTarget(), 0, &ref)
        if status != noErr || ref == nil {
            Log.write("RegisterEventHotKey id \(id) failed: \(status)")
            return false
        }
        refs[id] = ref
        return true
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }

    func unregisterAll() {
        for id in Array(refs.keys) { unregister(id: id) }
    }
}
