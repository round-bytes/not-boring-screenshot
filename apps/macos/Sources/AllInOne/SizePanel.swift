import AppKit

/// All-In-One's right panel: the selection's width and height, to read and
/// to type, a button for the whole screen, and the shape to keep.
@MainActor
final class SizePanel: CapturePanel {
    /// What the panel shows and does; the panel puts it in a row.
    let controls: SizeControls
    var width: FieldPill { controls.width }
    var height: FieldPill { controls.height }
    var expand: PillButton { controls.expand }
    var aspect: MenuPill { controls.aspect }
    /// A side was typed.
    var onSize: ((_ width: Int?, _ height: Int?) -> Void)? {
        get { controls.onSize }
        set { controls.onSize = newValue }
    }
    var onExpand: (() -> Void)? {
        get { controls.onExpand }
        set { controls.onExpand = newValue }
    }
    var onAspect: ((AspectLock) -> Void)? {
        get { controls.onAspect }
        set { controls.onAspect = newValue }
    }
    /// Typing is over: the keyboard goes back to the overlay.
    var onDone: (() -> Void)? {
        get { controls.onDone }
        set { controls.onDone = newValue }
    }
    var onCancel: (() -> Void)? {
        get { controls.onCancel }
        set { controls.onCancel = newValue }
    }
    /// A key no field took.
    var onKey: ((NSEvent) -> Bool)? {
        get { controls.onKey }
        set { controls.onKey = newValue }
    }

    private let divider = BarDivider()

    init() {
        let controls = SizeControls(style: .row)
        self.controls = controls
        let row = NSView()
        divider.lineHeight = ChromeDrawing.modeDividerSize.height
        controls.aspect.body.padding = ChromeDrawing.sizeAspectPadding
        super.init(content: row)
        for view in [controls.width, controls.times, controls.height, controls.expand, divider, controls.aspect] as [NSView] { row.addSubview(view) }
    }

    override var canBecomeKey: Bool { true }

    /// The size the panel wants for what it shows.
    override var size: CGSize {
        let panel = ChromeDrawing.capturePanelHeight, pill = ChromeDrawing.pillHeight, field = ChromeDrawing.sizeFieldWidth
        let well = ChromeDrawing.fieldWellHeight, between = ChromeDrawing.sizeTimesGap
        func middle(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: (panel - height) / 2, width: width, height: height) }
        var x = ChromeDrawing.sizePanelInset
        width.frame = middle(x, field, well)
        x += field
        let times = controls.times.naturalWidth
        controls.times.frame = middle((x + (between - times) / 2).rounded(), times, pill)
        x += between
        height.frame = middle(x, field, well)
        x += field + ChromeDrawing.sizeBoxGap
        // The button is larger than the square drawn in it.
        expand.frame = middle(x - (pill - ChromeDrawing.sizeBoxSide) / 2, pill, pill)
        x += ChromeDrawing.sizeBoxSide + ChromeDrawing.sizeDividerGap
        divider.frame = CGRect(x: x, y: 0, width: ChromeDrawing.modeDividerSize.width, height: panel)
        x += ChromeDrawing.modeDividerSize.width + ChromeDrawing.sizeAspectGap
        aspect.frame = middle(x, aspect.naturalWidth, pill)
        return CGSize(width: aspect.frame.maxX, height: panel)
    }

    /// Shows a selection's size and shape; a field being typed in is left.
    func show(_ size: CGSize, aspect lock: AspectLock) { controls.show(size, aspect: lock) }

    /// Takes what is being typed as if it had been entered.
    func endEditing() { controls.endEditing() }

    /// Clicking back into the overlay ends the typing, before the click acts.
    override func resignKey() {
        endEditing()
        super.resignKey()
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}
