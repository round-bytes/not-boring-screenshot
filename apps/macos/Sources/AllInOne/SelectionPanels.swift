import AppKit

/// An area someone chose, and the display it is on (global points).
typealias ChosenArea = (rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect)

/// The overlay's adjustable selection with two panels beside it: the
/// caller's and the one with the selection's size. They follow the selection
/// and are out of the way while a window is being picked.
@MainActor
final class SelectionPanels {
    let overlay: SelectionOverlayController
    private let leading: CapturePanel
    private(set) lazy var sizePanel = makeSizePanel()
    private(set) var isOpen = false
    /// Whether the panels are up.
    private(set) var isShown = false
    /// Picking a window began, or the panels came back.
    var onPicking: ((Bool) -> Void)?
    /// A key neither the overlay nor a field has a use for; true when it was
    /// used.
    var onKey: ((NSEvent) -> Bool)?

    init(overlay: SelectionOverlayController, leading: CapturePanel) {
        self.overlay = overlay
        self.leading = leading
    }

    /// Shows the selection on `rect` and returns when it ended, with the area
    /// as it was then. The overlay stays up; the caller takes it down.
    func choose(from rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect) async -> (result: SelectionResult, last: ChosenArea?) {
        isOpen = true
        overlay.onAdjusted = { [weak self] in self?.follow() }
        overlay.onKey = { [weak self] in self?.handle($0) ?? false }
        overlay.panelFrames = { [weak self] in
            guard let self, self.isShown else { return [] }
            return [self.leading.frame, self.sizePanel.frame]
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

    /// Menus open at their own level, under the overlay's: everything goes
    /// below that level while one is open. Esc then closes the menu alone.
    func openMenu(_ open: () -> Void) {
        sizePanel.endEditing()
        overlay.stepBehindMenus(true)
        let level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        [leading, sizePanel].forEach { $0.level = level }
        open()
        overlay.stepBehindMenus(false)
        [leading, sizePanel].forEach { $0.level = CapturePanel.usualLevel }
    }

    /// Takes the selection and its panels off the screen until `work` is
    /// done: a question the system asks would be under them, unseen.
    func stepAside(for work: () async -> Void) async {
        sizePanel.endEditing()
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
        sizePanel.show(rect.size, aspect: model.aspect)
        let frames = PanelPlacement.frames(selection: rect, screen: model.screenFrame, mode: leading.frame.size, size: sizePanel.size,
                                           gap: ChromeDrawing.capturePanelGap)
        leading.place(frames.mode)
        sizePanel.place(frames.size)
        guard !isShown else { return }
        isShown = true
        ScreenPresence.orderFront(leading)
        ScreenPresence.orderFront(sizePanel)
    }

    private func hide() {
        isShown = false
        leading.orderOut(nil)
        sizePanel.orderOut(nil)
    }

    private func makeSizePanel() -> SizePanel {
        let panel = SizePanel()
        panel.onSize = { [weak self] width, height in self?.overlay.updateAdjusted { $0.setSize(width: width, height: height) } }
        panel.onExpand = { [weak self] in self?.overlay.updateAdjusted { $0.toggleFullScreen() } }
        panel.onAspect = { [weak self] lock in self?.overlay.updateAdjusted { $0.aspect = lock } }
        panel.onDone = { [weak self] in self?.overlay.takeKeyboard() }
        panel.onCancel = { [weak self] in self?.overlay.cancel() }
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.aspect.aroundMenu = { [weak self] in self?.openMenu($0) }
        return panel
    }
}
