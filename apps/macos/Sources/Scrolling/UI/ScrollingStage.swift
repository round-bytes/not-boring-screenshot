import AppKit

/// What is on the screen while an area is scrolled: the dimming with a line
/// round the area, the panel, and the picture so far.
@MainActor
final class ScrollingStage: AreaStage {
    private(set) var controls: ScrollingPanel?
    private(set) var preview: ScrollingPreviewPanel?
    private var shown: ScrollingPreview?

    override var panels: [CapturePanel] { super.panels + [preview].compactMap { $0 } }

    /// `key` does what Done does.
    func open(around area: ChosenArea, key: String?, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
        dim(around: area, outlined: true)
        let panel = ScrollingPanel.controls()
        panel.key = key
        panel.action.onPress = onDone
        panel.cancel.onPress = onCancel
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
        preview.show(shown.image, at: ScrollingLayout.preview(of: size, along: shown.axis, beside: area.rect, on: visibleFrame, avoiding: controls.frame))
    }

    override func clear() {
        super.clear()
        (controls, preview, shown) = (nil, nil, nil)
    }
}
