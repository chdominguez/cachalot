import AppKit
import Carbon.HIToolbox

/// A global key combination, stored as a Carbon key code and modifier mask.
struct Hotkey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon: cmdKey, optionKey, controlKey, shiftKey

    /// ⌃⌥Space. Option alone is off-limits: Spanish layouts type @ # [ { with it.
    static let defaultValue = Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        let isFunctionKey = (0x60...0x7A).contains(Int(event.keyCode)) // F1–F20 range
        // Shift alone or Option alone would steal ordinary typing.
        let onlyShiftOrOption = mods == UInt32(shiftKey) || mods == UInt32(optionKey) || mods == UInt32(shiftKey | optionKey)
        guard isFunctionKey || (mods != 0 && !onlyShiftOrOption) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: mods)
    }

    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    private static func keyName(_ code: UInt32) -> String {
        switch Int(code) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        default: break
        }
        let fKeys: [Int: String] = [kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
                                    kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
                                    kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
                                    kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
                                    kVK_F19: "F19", kVK_F20: "F20"]
        if let f = fKeys[Int(code)] { return f }
        // Ask the current keyboard layout what the key types.
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "#\(code)" }
            var dead: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var len = 0
            UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
            return len > 0 ? String(utf16CodeUnits: chars, count: len).uppercased() : "#\(code)"
        }
    }
}

/// Registers one global hotkey and reports press and release (for push-to-talk).
@MainActor
final class HotkeyCenter {
    static let shared = HotkeyCenter()

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var isDown = false

    private init() {
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            let kind = GetEventKind(event)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    HotkeyCenter.shared.handle(pressed: kind == UInt32(kEventHotKeyPressed))
                }
            }
            return noErr
        }, types.count, &types, nil, &handler)
    }

    private func handle(pressed: Bool) {
        // Carbon repeats "pressed" while held on some setups; report edges only.
        guard pressed != isDown else { return }
        isDown = pressed
        pressed ? onPress?() : onRelease?()
    }

    func register(_ hotkey: Hotkey?) {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        if isDown { isDown = false; onRelease?() }
        guard let hotkey else { return }
        let id = EventHotKeyID(signature: OSType(0x4343484C), id: 1) // 'CCHL'
        RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}
