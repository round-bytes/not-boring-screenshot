import AppKit

/// What is on the screen while an area is scrolled: the dimming
/// round the area, the buttons, and the picture so far.
@MainActor
final class ScrollingStage: AreaStage {
    private(set) var controls: ScrollingPanel?
    private(set) var preview: ScrollingPreviewPanel?
    private var shown: ScrollingPreview?

    override var panelGap: CGFloat { ChromeDrawing.floatingPillGap }

    override var panels: [CapturePanel] { super.panels + [preview].compactMap { $0 } }

    /// `key` does what Done does.
    func open(around area: ChosenArea, key: String?, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
        dim(around: area)
        let panel = ScrollingPanel.controls()
        panel.key = key
        panel.action.onPress = onDone
        panel.cancel?.onPress = onCancel
        controls = panel
        show(panel, beside: area)
    }

    func show(_ picture: ScrollingPreview) {
        guard controls != nil else { return }
        shown = picture
        if preview == nil {
            let panel = ScrollingPreviewPanel()
            preview = panel
            placePanels()
            ScreenPresence.orderFront(panel)
        } else {
            placePanels()
        }
    }

    override func placePanels() {
        super.placePanels()
        guard let preview, let shown, let controls else { return }
        let size = CGSize(width: shown.image.width, height: shown.image.height)
        preview.show(shown.image, at: ScrollingLayout.preview(of: size, along: shown.axis ?? .vertical, beside: area.rect, on: visibleFrame, avoiding: controls.frame))
    }

    override func clear() {
        super.clear()
        (controls, preview, shown) = (nil, nil, nil)
    }
}
