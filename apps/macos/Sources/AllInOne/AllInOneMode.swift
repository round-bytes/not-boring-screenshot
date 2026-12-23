import KeyboardShortcuts

/// What All-In-One can do with its selection, in the panel's order.
enum AllInOneMode: CaseIterable {
    case area, fullscreen, window, timer, ocr

    var title: String {
        switch self {
        case .area: "Area"
        case .fullscreen: "Fullscreen"
        case .window: "Window"
        case .timer: "Timer"
        case .ocr: "OCR"
        }
    }

    var role: Icon.Role {
        switch self {
        case .area: .captureArea
        case .fullscreen: .captureFullscreen
        case .window: .captureWindow
        case .timer: .timer
        case .ocr: .recognizeText
        }
    }

    /// The key that performs it while the panels are up.
    var key: Character {
        switch self {
        case .area: "a"
        case .fullscreen: "f"
        case .window: "w"
        case .timer: "t"
        case .ocr: "o"
        }
    }

    /// The panel's groups; a thin line goes between two that have a button.
    private static let groups: [[AllInOneMode]] = [[.area, .fullscreen, .window, .timer], [.ocr]]

    /// Modes whose feature does not exist yet. They have no button and no key.
    private static let unavailable: Set<AllInOneMode> = [.ocr]

    /// The groups as shown, only with modes that work.
    static var availableGroups: [[AllInOneMode]] {
        groups.map { $0.filter { !unavailable.contains($0) } }.filter { !$0.isEmpty }
    }

    static var available: [AllInOneMode] { availableGroups.flatMap { $0 } }
}

/// All-In-One's own shortcut and how it came by its key.
enum AllInOneShortcut {
    /// ⌥⇧5 used to be Capture Window's. It moves here once, unless the user
    /// had changed Window's, or gave the key to something else.
    @MainActor
    static func moveFromWindow(in store: ShortcutStoring, settings: AppSettings) {
        guard !settings.movedWindowShortcut else { return }
        settings.movedWindowShortcut = true
        let key = KeyboardShortcuts.Name.allInOne.initialShortcut
        if store.shortcut(for: .captureWindow) == key {
            store.setShortcut(nil, for: .captureWindow)
            store.setShortcut(key, for: .allInOne)
        }
        let others = KeyboardShortcuts.Name.allNames.filter { $0 != .allInOne }
        if store.shortcut(for: .allInOne) == key, others.contains(where: { store.shortcut(for: $0) == key }) {
            store.setShortcut(nil, for: .allInOne)
        }
    }
}
