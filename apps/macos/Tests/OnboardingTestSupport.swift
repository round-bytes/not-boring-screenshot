import Foundation
import KeyboardShortcuts
@testable import NotBoringScreenshot

/// Shortcuts held in memory, so tests never change the real global ones.
@MainActor
final class FakeShortcutStore: ShortcutStoring {
    private var values: [String: KeyboardShortcuts.Shortcut?] = [:]
    private(set) var setCount = 0

    func shortcut(for name: KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? {
        if let value = values[name.rawValue] { return value }
        return name.initialShortcut
    }

    func setShortcut(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name) {
        setCount += 1
        values[name.rawValue] = .some(shortcut)
    }
}

/// A system shortcut table the test controls; counts reads.
@MainActor
final class FakeSystemShortcuts: SystemShortcutReading {
    var state = SystemShortcutState.held
    private(set) var reads = 0
    func screenshotState() -> SystemShortcutState {
        reads += 1
        return state
    }
}

/// A clock the test moves by hand.
final class FakeClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}
