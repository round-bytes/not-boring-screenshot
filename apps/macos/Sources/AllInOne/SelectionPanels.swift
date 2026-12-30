import AppKit

/// An area someone chose, and the display it is on (global points).
typealias ChosenArea = (rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect)

/// The overlay's adjustable selection with panels by it: the caller's beside
/// one with the selection's size, or the record bar's stack, which has the
/// size fields in its upper panel. They follow the selection and are out of
/// the way while a window is being picked.
@MainActor
final class SelectionPanels {
    let overlay: SelectionOverlayController
    private let arrangement: Arrangement
    private(set) var isOpen = false
    /// Whether the panels are up.
    private(set) var isShown = false
    /// Picking a window began, or the panels came back.
    var onPicking: ((Bool) -> Void)?
    /// A key neither the overlay nor a field has a use for; true when it was
    /// used.
    var onKey: ((NSEvent) -> Bool)?

    private enum Arrangement {
        /// The caller's panel, and its size panel beside it (All-In-One).
        case beside(CapturePanel, SizePanel)
        /// The caller's panel alone, and a small one level with it at the
        /// area's right edge (Scrolling Capture).
        case alone(CapturePanel, corner: CapturePanel)
        /// The record bar's two panels, one above the other.
        case stack(RecordBar)
    }

    init(overlay: SelectionOverlayController, leading: CapturePanel, size sizePanel: SizePanel) {
        self.overlay = overlay
        arrangement = .beside(leading, sizePanel)
        wire(sizePanel.controls)
    }

    init(overlay: SelectionOverlayController, alone panel: CapturePanel, corner: CapturePanel) {
        self.overlay = overlay
        arrangement = .alone(panel, corner: corner)
    }

    init(overlay: SelectionOverlayController, stack: RecordBar) {
        self.overlay = overlay
        arrangement = .stack(stack)
        wire(stack.optionsPanel.sizeControls)
    }

    /// Every panel, in the order they come to the front.
    private var panels: [CapturePanel] {
        switch arrangement {
        case let .beside(leading, sizePanel): [leading, sizePanel]
        case let .alone(panel, corner): [panel, corner]
        case .stack(let bar): bar.panels
        }
    }

    /// The fields for the selection's size, wherever they are; nil for none.
    private var size: SizeControls? {
        switch arrangement {
        case .beside(_, let sizePanel): sizePanel.controls
        case .alone: nil
        case .stack(let bar): bar.optionsPanel.sizeControls
        }
    }

    /// Shows the selection on `rect` and returns when it ended, with the area
    /// as it was then. The overlay stays up; the caller takes it down.
    func choose(from rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async -> (result: SelectionResult, last: ChosenArea?) {
        isOpen = true
        overlay.onAdjusted = { [weak self] in self?.follow() }
        overlay.onKey = { [weak self] in self?.handle($0) ?? false }
        overlay.panelFrames = { [weak self] in
            guard let self, self.isShown else { return [] }
            return self.panels.map(\.frame)
        }
        var opening = SelectionModel(screenFrame: screenFrame)
        opening.beginAdjusting(rect, in: screenFrame)
        show(opening)
        let result = await overlay.adjust(rect, displayID: displayID, screenFrame: screenFrame)
        // Before the overlay forgets it.
        let last = overlay.adjusted.flatMap { model in
            model.rect.map { (rect: $0, displayID: overlay.adjustedDisplayID, screenFrame: model.screenFrame) }
        }
        isOpen = false
        hide()
        overlay.onAdjusted = nil
        overlay.onKey = nil
        overlay.panelFrames = { [] }
        return (result, last)
    }

    /// Takes what is being typed in a size field as if it had been entered.
    func endEditing() { size?.endEditing() }

    /// Menus open at their own level, under the overlay's: everything goes
    /// below that level while one is open. Esc then closes the menu alone.
    func openMenu(_ open: () -> Void) {
        endEditing()
        overlay.stepBehindMenus(true)
        let level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        panels.forEach { $0.level = level }
        open()
        overlay.stepBehindMenus(false)
        panels.forEach { $0.level = CapturePanel.usualLevel }
    }

    /// Takes the selection and its panels off the screen until `work` is
    /// done: a question the system asks would be under them, unseen.
    func stepAside(for work: () async -> Void) async {
        endEditing()
        overlay.stepAside(true)
        hide()
        await work()
        overlay.stepAside(false)
        // `work` may have ended the selection.
        if overlay.isSelecting { follow() }
    }

    private func handle(_ event: NSEvent) -> Bool { isOpen && onKey?(event) == true }

    /// The selection changed, or window picking began or ended.
    private func follow() {
        guard isOpen else { return }
        guard overlay.mode == .area else {
            onPicking?(true)
            return hide()
        }
        if !isShown { onPicking?(false) }
        if let model = overlay.adjusted { show(model) }
    }

    private func show(_ model: SelectionModel) {
        // A new selection that has not been dragged out yet has no size.
        guard let rect = model.rect else { return }
        size?.show(rect.size, aspect: model.aspect)
        switch arrangement {
        case let .beside(leading, sizePanel):
            let frames = PanelPlacement.frames(selection: rect, screen: model.screenFrame, mode: leading.frame.size, size: sizePanel.size,
                                               gap: ChromeDrawing.modePanelsGap)
            leading.place(frames.mode)
            sizePanel.place(frames.size)
        case let .alone(panel, corner):
            let frame = ControlsPlacement.frame(size: panel.size, area: rect, screen: model.screenFrame, others: [], gap: ChromeDrawing.floatingPillGap)
            panel.place(frame)
            corner.place(ControlsPlacement.cornerFrame(size: corner.size, area: rect, screen: model.screenFrame, panel: frame))
        case .stack(let bar):
            bar.place(PanelPlacement.stackFrame(selection: rect, screen: model.screenFrame, size: RecordBar.size, gap: ChromeDrawing.capturePanelGap,
                                                margin: ChromeDrawing.recordStackMargin))
        }
        guard !isShown else { return }
        isShown = true
        panels.forEach(ScreenPresence.orderFront)
    }

    private func hide() {
        isShown = false
        panels.forEach { $0.orderOut(nil) }
    }

    /// The size fields change the selection, and give the keyboard back.
    private func wire(_ size: SizeControls) {
        size.onSize = { [weak self] width, height in self?.overlay.updateAdjusted { $0.setSize(width: width, height: height) } }
        size.onExpand = { [weak self] in self?.overlay.updateAdjusted { $0.toggleFullScreen() } }
        size.onAspect = { [weak self] lock in self?.overlay.updateAdjusted { $0.aspect = lock } }
        size.onDone = { [weak self] in self?.overlay.takeKeyboard() }
        size.onCancel = { [weak self] in self?.overlay.cancel() }
        size.onKey = { [weak self] in self?.handle($0) ?? false }
        size.aspect.aroundMenu = { [weak self] in self?.openMenu($0) }
    }
}
