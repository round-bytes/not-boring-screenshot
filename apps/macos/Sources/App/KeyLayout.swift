import AppKit
import Carbon.HIToolbox

/// A local shortcut names what is typed; a system-wide key is asked for by
/// its place on the keyboard.
enum KeyLayout {
    /// What a key types, with or without Shift; nil for one that types
    /// nothing.
    typealias Typed = (_ keyCode: Int, _ shift: Bool) -> String?

    /// Every key that types `shortcut` on this keyboard, the keypad's
    /// included. None when it was set on another one.
    static func codes(for shortcut: LocalShortcut, typed: Typed = current) -> [Int] {
        (0..<128).filter { code in
            guard let key = typed(code, shortcut.modifiers.contains(.shift)) else { return false }
            return LocalShortcut(key: key == LocalShortcut.enter ? "\r" : key).key == shortcut.key
        }
    }

    static func carbonModifiers(_ modifiers: NSEvent.ModifierFlags) -> Int {
        [(NSEvent.ModifierFlags.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)]
            .reduce(0) { modifiers.contains($1.0) ? $0 | $1.1 : $0 }
    }

    /// The keyboard in use now.
    static func current(_ keyCode: Int, _ shift: Bool) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDown), UInt32(shift ? (shiftKey >> 8) & 0xFF : 0),
                                  UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
