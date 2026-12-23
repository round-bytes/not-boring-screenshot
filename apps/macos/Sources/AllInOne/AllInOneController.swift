import AppKit

/// What the user did with All-In-One's selection.
enum AllInOneResult: Equatable {
    case area, fullscreen, timer
    /// ⌘C: to the clipboard, no thumbnail.
    case copy
    /// The text in the selection, to the clipboard.
    case text
    case window(WindowInfo)
    case cancelled
}

/// All-In-One: the adjustable selection with its panels.
@MainActor
protocol AllInOneProviding: AnyObject {
    /// Shows the selection on `rect` at once and returns when a mode was
    /// performed, with the selection as it was then (nil when cancelled).
    func choose(from rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async
        -> (result: AllInOneResult, selection: (rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect)?)
}

/// Runs the overlay's adjustable selection with the mode and size panels
/// beside it. The overlay is the same one plain captures use; whoever
/// called takes it down (`SelectionProviding.dismiss`).
@MainActor
final class AllInOneController: AllInOneProviding {
    private let overlay: SelectionOverlayController
    private(set) lazy var modePanel = makeModePanel()
    private(set) lazy var sizePanel = makeSizePanel()
    private(set) var isOpen = false
    /// Whether the panels are up (they are out of the way while a window is
    /// being picked).
    private(set) var showsPanels = false
    /// What Return performs.
    private(set) var highlighted = AllInOneMode.area {
        didSet { modePanel.highlighted = highlighted }
    }
    private var chosen = AllInOneResult.area

    init(overlay: SelectionOverlayController) {
        self.overlay = overlay
    }

    func choose(from rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async
        -> (result: AllInOneResult, selection: (rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect)?) {
        highlighted = .area
        chosen = .area
        isOpen = true
        overlay.onAdjusted = { [weak self] in self?.follow() }
        overlay.onKey = { [weak self] in self?.handle($0) ?? false }
        overlay.panelFrames = { [weak self] in
            guard let self, self.showsPanels else { return [] }
            return [self.modePanel.frame, self.sizePanel.frame]
        }
        var opening = SelectionModel(screenFrame: screenFrame)
        opening.beginAdjusting(rect, in: screenFrame)
        show(opening)
        let result = await overlay.adjust(rect, displayID: displayID, screenFrame: screenFrame)
        // Before the overlay forgets it.
        let last = overlay.adjusted.flatMap { model in
            model.rect.map { (rect: $0, displayID: overlay.adjustedDisplayID, screenFrame: model.screenFrame) }
        }
        close()
        switch result {
        case .cancelled: return (.cancelled, nil)
        case .window(let window): return (.window(window), last)
        case let .area(rect, displayID, screenFrame): return (chosen, (rect, displayID, screenFrame))
        }
    }

    private func close() {
        isOpen = false
        hidePanels()
        overlay.onAdjusted = nil
        overlay.onKey = nil
        overlay.panelFrames = { [] }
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
        }
    }

    private func finish(_ result: AllInOneResult, _ modifiers: NSEvent.ModifierFlags?) {
        chosen = result
        overlay.finishAdjusting(controlDown: modifiers?.contains(.control), modifiers: modifiers)
    }

    /// Return, Tab, a mode's letter and ⌘C; false for any other key.
    private func handle(_ event: NSEvent) -> Bool {
        guard isOpen, overlay.mode == .area else { return false }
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

    // MARK: Panels

    /// The selection changed, or window picking began or ended.
    private func follow() {
        guard isOpen else { return }
        guard overlay.mode == .area else {
            highlighted = .window
            return hidePanels()
        }
        if !showsPanels { highlighted = .area }
        if let model = overlay.adjusted { show(model) }
    }

    private func show(_ model: SelectionModel) {
        // A new selection that has not been dragged out yet has no size.
        guard let rect = model.rect else { return }
        sizePanel.show(rect.size, aspect: model.aspect)
        let frames = PanelPlacement.frames(selection: rect, screen: model.screenFrame, mode: modePanel.size, size: sizePanel.size,
                                           gap: ChromeDrawing.capturePanelGap)
        modePanel.place(frames.mode)
        sizePanel.place(frames.size)
        guard !showsPanels else { return }
        showsPanels = true
        ScreenPresence.orderFront(modePanel)
        ScreenPresence.orderFront(sizePanel)
    }

    private func hidePanels() {
        showsPanels = false
        modePanel.orderOut(nil)
        sizePanel.orderOut(nil)
    }

    private func makeModePanel() -> ModePanel {
        let panel = ModePanel()
        panel.onPick = { [weak self] in self?.perform($0, modifiers: $1) }
        return panel
    }

    private func makeSizePanel() -> SizePanel {
        let panel = SizePanel()
        panel.onSize = { [weak self] width, height in self?.overlay.updateAdjusted { $0.setSize(width: width, height: height) } }
        panel.onExpand = { [weak self] in self?.overlay.updateAdjusted { $0.toggleFullScreen() } }
        panel.onAspect = { [weak self] lock in self?.overlay.updateAdjusted { $0.aspect = lock } }
        panel.onDone = { [weak self] in self?.overlay.takeKeyboard() }
        panel.onCancel = { [weak self] in self?.overlay.cancel() }
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.aroundMenu = { [weak self] in self?.openMenu($0) }
        return panel
    }

    /// Menus open at their own level, under the overlay's: everything goes
    /// below that level while one is open. Esc then closes the menu alone.
    private func openMenu(_ open: () -> Void) {
        sizePanel.endEditing()
        overlay.stepBehindMenus(true)
        let level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        [modePanel, sizePanel].forEach { $0.level = level }
        open()
        overlay.stepBehindMenus(false)
        [modePanel, sizePanel].forEach { $0.level = CapturePanel.usualLevel }
    }
}
