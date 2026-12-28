import KeyboardShortcuts

/// What All-In-One can do with its selection, in the panel's order.
enum AllInOneMode: CaseIterable {
    case area, fullscreen, window, scrolling, timer, ocr, recording

    var title: String {
        switch self {
        case .area: String(localized: .allInOneArea)
        case .fullscreen: String(localized: .allInOneFullscreen)
        case .window: String(localized: .allInOneWindow)
        case .scrolling: String(localized: .allInOneScrolling)
        case .timer: String(localized: .allInOneTimer)
        case .ocr: "OCR"
        case .recording: String(localized: .cardRecording)
        }
    }

    var role: Icon.Role {
        switch self {
        case .area: .captureArea
        case .fullscreen: .captureFullscreen
        case .window: .captureWindow
        case .scrolling: .captureScrolling
        case .timer: .timer
        case .ocr: .recognizeText
        case .recording: .record
        }
    }

    /// The key that performs it while the panels are up.
    var key: Character {
        switch self {
        case .area: "a"
        case .fullscreen: "f"
        case .window: "w"
        case .scrolling: "s"
        case .timer: "t"
        case .ocr: "o"
        case .recording: "r"
        }
    }

    /// The panel's groups; a thin line goes between two that have a button.
    static let groups: [[AllInOneMode]] = [[.area, .fullscreen, .window, .scrolling, .timer], [.ocr], [.recording]]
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
