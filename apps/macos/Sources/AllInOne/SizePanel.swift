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
    private let row: SizeRow

    init() {
        let controls = SizeControls(style: .row)
        self.controls = controls
        row = SizeRow()
        super.init(content: row)
        for view in [controls.width, controls.times, controls.height, controls.expand, divider, controls.aspect] as [NSView] { row.addSubview(view) }
    }

    override var canBecomeKey: Bool { true }

    /// The size the panel wants for what it shows.
    override var size: CGSize {
        let length = row.arrange([(width, 0), (height, ChromeDrawing.sizeTimesGap), (expand, 8), (divider, 0), (aspect, 0)])
        row.centre(controls.times, between: width, and: height)
        return CGSize(width: length, height: ChromeDrawing.capturePanelHeight)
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

/// Lays the panel's controls out in a row.
@MainActor
private final class SizeRow: NSView {
    init() {
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Places `views` left to right, each after its gap, in the middle of
    /// the row's height; returns the width.
    func arrange(_ views: [(NSView, CGFloat)]) -> CGFloat {
        var x = ChromeDrawing.capturePanelInset * 2
        for (view, gap) in views {
            let width = (view as? Pill)?.naturalWidth ?? BarDivider.width
            let height = (view as? FieldPill)?.isWell == true ? ChromeDrawing.fieldWellHeight : ChromeDrawing.pillHeight
            x += gap
            view.frame = CGRect(x: x, y: (ChromeDrawing.capturePanelHeight - height) / 2, width: width, height: height)
            x += width
        }
        return x + ChromeDrawing.capturePanelInset
    }

    /// Puts `label` in the middle of the gap between `left` and `right`.
    func centre(_ label: LabelPill, between left: NSView, and right: NSView) {
        let width = label.naturalWidth, height = ChromeDrawing.pillHeight
        label.frame = CGRect(x: ((left.frame.maxX + right.frame.minX - width) / 2).rounded(), y: (ChromeDrawing.capturePanelHeight - height) / 2,
                             width: width, height: height)
    }
}
