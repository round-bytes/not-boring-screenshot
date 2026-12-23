import Carbon
import KeyboardShortcuts

/// Whether macOS has let go of its screenshot keys ⇧⌘3, ⇧⌘4 and ⇧⌘5.
struct SystemShortcutState: Equatable {
    var fullscreenFree: Bool
    var areaFree: Bool
    var allInOneFree = true

    static let held = SystemShortcutState(fullscreenFree: false, areaFree: false, allInOneFree: false)
}

/// Reads (never writes) the system's own shortcut table.
@MainActor
protocol SystemShortcutReading {
    func screenshotState() -> SystemShortcutState
}

/// The system screenshot keys the guide can hand to the app.
enum SystemScreenshotKey: CaseIterable {
    case fullscreen, area, allInOne

    /// ⇧⌘3, ⇧⌘4 and ⇧⌘5.
    var shortcut: KeyboardShortcuts.Shortcut {
        switch self {
        case .fullscreen: return .init(.three, modifiers: [.command, .shift])
        case .area: return .init(.four, modifiers: [.command, .shift])
        case .allInOne: return .init(.five, modifiers: [.command, .shift])
        }
    }

    /// The app action that takes the key once it is free.
    var action: KeyboardShortcuts.Name {
        switch self {
        case .fullscreen: return .captureFullscreen
        case .area: return .captureArea
        case .allInOne: return .allInOne
        }
    }

    var label: String {
        switch self {
        case .fullscreen: return "⇧⌘3"
        case .area: return "⇧⌘4"
        case .allInOne: return "⇧⌘5"
        }
    }

    var carbonKeyCode: Int {
        switch self {
        case .fullscreen: return kVK_ANSI_3
        case .area: return kVK_ANSI_4
        case .allInOne: return kVK_ANSI_5
        }
    }
}

/// One entry of `CopySymbolicHotKeys`.
struct SymbolicHotKey: Equatable {
    let keyCode: Int
    /// Carbon modifier bits (`cmdKey`, `shiftKey`, ...).
    let modifiers: Int
    let isEnabled: Bool

    /// Parses the dictionaries `CopySymbolicHotKeys` returns; entries
    /// without a key code are skipped.
    static func parse(_ entries: [[String: Any]]) -> [SymbolicHotKey] {
        entries.compactMap { entry in
            guard let code = (entry[kHISymbolicHotKeyCode as String] as? NSNumber)?.intValue else { return nil }
            let modifiers = (entry[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.intValue ?? 0
            let enabled = (entry[kHISymbolicHotKeyEnabled as String] as? NSNumber)?.boolValue ?? false
            return SymbolicHotKey(keyCode: code, modifiers: modifiers, isEnabled: enabled)
        }
    }

    /// A key is free when no enabled entry uses its key code with exactly
    /// ⇧⌘. The ⌃⇧⌘ clipboard variants use other modifiers and may stay on.
    static func state(of hotKeys: [SymbolicHotKey]) -> SystemShortcutState {
        let mask = cmdKey | shiftKey | optionKey | controlKey
        func isFree(_ key: SystemScreenshotKey) -> Bool {
            !hotKeys.contains { $0.isEnabled && $0.keyCode == key.carbonKeyCode && ($0.modifiers & mask) == (cmdKey | shiftKey) }
        }
        return SystemShortcutState(fullscreenFree: isFree(.fullscreen), areaFree: isFree(.area),
                                   allInOneFree: isFree(.allInOne))
    }
}

/// The real reader. If the table cannot be read, every key counts as held,
/// so the app never takes a key macOS may still be using.
struct CarbonSystemShortcuts: SystemShortcutReading {
    func screenshotState() -> SystemShortcutState {
        var array: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&array) == noErr, let entries = array?.takeRetainedValue() as? [[String: Any]] else {
            return .held
        }
        return SymbolicHotKey.state(of: SymbolicHotKey.parse(entries))
    }
}

/// How the user wants to capture.
enum ShortcutChoice: String {
    /// Free ⇧⌘3, ⇧⌘4 and ⇧⌘5 in System Settings, then the app takes them.
    case replaceSystem
    /// Keep macOS's keys; use the app's own (⌥⇧3, ⌥⇧4, ⌥⇧5).
    case alongside
}

/// Where one system key stands, for the guide's live status.
enum SystemKeyStatus: Equatable {
    /// macOS still uses it.
    case heldBySystem
    /// Free, and now the app's.
    case yours
    /// Free, but the app action keeps a shortcut the user recorded.
    case keptCustom(String)
    /// Free and not yet taken (the app takes it on the next check).
    case free
}
