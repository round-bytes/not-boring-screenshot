import AppKit

/// What the user did with All-In-One's selection.
enum AllInOneResult: Equatable {
    case area, fullscreen, timer
    /// ⌘C: to the clipboard, no thumbnail.
    case copy
    /// The text in the selection, to the clipboard.
    case text
    case window(WindowInfo)
    /// The selection is to be recorded.
    case recording
    /// The selection's content is to be scrolled and stitched.
    case scrolling
    case cancelled
}

/// All-In-One: the adjustable selection with its panels.
@MainActor
protocol AllInOneProviding: AnyObject {
    /// Shows the selection on `rect` at once and returns when a mode was
    /// performed, with the selection as it was then (nil when cancelled).
    func choose(from rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async
        -> (result: AllInOneResult, selection: ChosenArea?)
}

/// Runs the overlay's adjustable selection with the mode and size panels
/// beside it. The overlay is the same one plain captures use; whoever
/// called takes it down (`SelectionProviding.dismiss`).
@MainActor
final class AllInOneController: AllInOneProviding {
    private let overlay: SelectionOverlayController
    private(set) lazy var modePanel = ModePanel()
    private lazy var panels = makePanels()
    /// The selection's size, beside the modes.
    private(set) lazy var sizePanel = SizePanel()
    var isOpen: Bool { panels.isOpen }
    /// Whether the panels are up (they are out of the way while a window is
    /// being picked).
    var showsPanels: Bool { panels.isShown }
    /// What Return performs.
    private(set) var highlighted = AllInOneMode.area {
        didSet { modePanel.highlighted = isChoosingByKey ? highlighted : nil }
    }
    /// Tab was pressed: only then is a mode lit, to show where it is.
    private var isChoosingByKey = false
    private var chosen = AllInOneResult.area

    init(overlay: SelectionOverlayController) {
        self.overlay = overlay
    }

    private func makePanels() -> SelectionPanels {
        let panels = SelectionPanels(overlay: overlay, leading: modePanel, size: sizePanel)
        modePanel.onPick = { [weak self] in self?.perform($0, modifiers: $1) }
        panels.onKey = { [weak self] in self?.handle($0) ?? false }
        panels.onPicking = { [weak self] in self?.highlighted = $0 ? .window : .area }
        return panels
    }

    func choose(from rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async -> (result: AllInOneResult, selection: ChosenArea?) {
        isChoosingByKey = false
        highlighted = .area
        chosen = .area
        let (result, last) = await panels.choose(from: rect, displayID: displayID, screenFrame: screenFrame)
        switch result {
        case .cancelled: return (.cancelled, nil)
        case .window(let window): return (.window(window), last)
        case let .area(rect, displayID, screenFrame): return (chosen, (rect, displayID, screenFrame))
        }
    }

    // MARK: Performing

    /// `modifiers` are those of the click or key that asked for it.
    func perform(_ mode: AllInOneMode, modifiers: NSEvent.ModifierFlags? = nil) {
        guard isOpen else { return }
        sizePanel.endEditing()
        switch mode {
        case .area: finish(.area, modifiers)
        case .fullscreen: finish(.fullscreen, modifiers)
        case .timer: finish(.timer, modifiers)
        case .window:
            highlighted = .window
            if overlay.mode == .area { overlay.toggleMode() }
        case .ocr: finish(.text, modifiers)
        case .recording: finish(.recording, modifiers)
        case .scrolling: finish(.scrolling, modifiers)
        }
    }

    private func finish(_ result: AllInOneResult, _ modifiers: NSEvent.ModifierFlags?) {
        chosen = result
        overlay.finishAdjusting(controlDown: modifiers?.contains(.control), modifiers: modifiers)
    }

    /// Return, Tab, a mode's letter and ⌘C; false for any other key.
    private func handle(_ event: NSEvent) -> Bool {
        guard overlay.mode == .area else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let character = event.charactersIgnoringModifiers?.lowercased()
        if flags == .command {
            guard character == "c" else { return false }
            sizePanel.endEditing()
            finish(.copy, flags)
            return true
        }
        guard flags.isDisjoint(with: [.command, .option]) else { return false }
        switch event.keyCode {
        case 36, 76:                                             // Return, Enter
            perform(highlighted, modifiers: flags)
            return true
        case 48:                                                 // Tab
            isChoosingByKey = true
            let modes = AllInOneMode.allCases
            let index = modes.firstIndex(of: highlighted) ?? 0
            highlighted = modes[(index + (flags.contains(.shift) ? modes.count - 1 : 1)) % modes.count]
            return true
        default:
            guard let mode = AllInOneMode.allCases.first(where: { String($0.key) == character }) else { return false }
            perform(mode, modifiers: flags)
            return true
        }
    }
}
