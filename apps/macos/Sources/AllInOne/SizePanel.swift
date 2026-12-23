import AppKit

/// All-In-One's right panel: the selection's width and height, to read and
/// to type, a button for the whole screen, and the shape to keep.
@MainActor
final class SizePanel: CapturePanel {
    let width: FieldPill, height: FieldPill
    let expand: PillButton
    let aspect: MenuPill
    /// A side was typed.
    var onSize: ((_ width: Int?, _ height: Int?) -> Void)?
    var onExpand: (() -> Void)?
    var onAspect: ((AspectLock) -> Void)?
    /// Typing is over: the keyboard goes back to the overlay.
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    /// A key no field took.
    var onKey: ((NSEvent) -> Bool)?
    /// Runs the block that opens the menu, with the panels out of its way.
    var aroundMenu: (() -> Void) -> Void = { $0() }

    private let times = LabelPill(text: "×")
    private let divider = BarDivider()
    private let row = SizeRow()
    private var shownSize = CGSize.zero
    private var lock = AspectLock.freeform

    init() {
        width = FieldPill(name: "Width", glass: false)
        height = FieldPill(name: "Height", glass: false)
        expand = PillButton(name: "Whole Screen", parts: [], square: true, glass: false)
        aspect = MenuPill(name: "Aspect Ratio", glass: false)
        super.init(content: row)
        if let image = Icon.image(.expand, "Whole Screen") { expand.body.parts = [.image(image)] }
        for view in [width, times, height, expand, divider, aspect] as [NSView] { row.addSubview(view) }
        row.fields = [width, height]
        for field in [width, height] {
            field.takesFirstClick = true
            field.onReturn = { [weak self] in self?.onDone?() }
            field.onCancel = { [weak self] in self?.onCancel?() }
        }
        expand.body.worksWhileInactive = true
        aspect.body.worksWhileInactive = true
        width.onCommit = { [weak self] in self?.commit($0, isWidth: true) }
        height.onCommit = { [weak self] in self?.commit($0, isWidth: false) }
        width.field.nextKeyView = height.field
        height.field.nextKeyView = width.field
        expand.onPress = { [weak self] in self?.onExpand?() }
        aspect.makeMenu = { [weak self] in self?.aspectMenu() ?? NSMenu() }
        let open = aspect.body.onPress
        aspect.body.onPress = { [weak self] in self?.aroundMenu { open?() } }
        show(.zero, aspect: .freeform)
    }

    override var canBecomeKey: Bool { true }

    /// The size the panel wants for what it shows.
    var size: CGSize { CGSize(width: row.arrange([(width, 0), (times, 5), (height, 8), (expand, 8), (divider, 0), (aspect, 0)]),
                              height: ChromeDrawing.capturePanelHeight) }

    /// Shows a selection's size and shape; a field being typed in is left.
    func show(_ size: CGSize, aspect lock: AspectLock) {
        shownSize = size
        self.lock = lock
        width.show("\(Int(size.width))")
        height.show("\(Int(size.height))")
        let crop = Icon.image(.crop, "Aspect Ratio").map { [PillPart.image($0)] } ?? []
        aspect.shown = crop + (lock == .freeform ? [] : [.text(lock.title)])
        aspect.body.setAccessibilityValue(lock.title)
    }

    /// Takes what is being typed as if it had been entered.
    func endEditing() {
        guard width.isEditing || height.isEditing else { return }
        makeFirstResponder(nil)
    }

    private func commit(_ text: String, isWidth: Bool) {
        let shown = Int(isWidth ? shownSize.width : shownSize.height)
        let typed = Int(text.trimmingCharacters(in: .whitespaces))
        if let typed, typed > 0, typed != shown { onSize?(isWidth ? typed : nil, isWidth ? nil : typed) }
        // What the selection became, or what it was: never what was refused.
        (isWidth ? width : height).show("\(Int(isWidth ? shownSize.width : shownSize.height))", force: true)
    }

    private func aspectMenu() -> NSMenu {
        let menu = NSMenu()
        for option in AspectLock.allCases {
            menu.addItem(ActionMenuItem(title: option.title, checked: option == lock) { [weak self] in self?.onAspect?(option) })
        }
        return menu
    }

    /// Clicking back into the overlay ends the typing, before the click acts.
    override func resignKey() {
        endEditing()
        super.resignKey()
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

/// Lays the panel's controls out in a row and draws the wells its fields
/// sit in.
@MainActor
private final class SizeRow: NSView {
    var fields: [NSView] = []

    /// Places `views` left to right, each after its gap; returns the width.
    func arrange(_ views: [(NSView, CGFloat)]) -> CGFloat {
        var x = ChromeDrawing.capturePanelInset * 2
        let y = (ChromeDrawing.capturePanelHeight - ChromeDrawing.pillHeight) / 2
        for (view, gap) in views {
            let width = (view as? Pill)?.naturalWidth ?? BarDivider.width
            x += gap
            view.frame = CGRect(x: x, y: y, width: width, height: ChromeDrawing.pillHeight)
            x += width
        }
        return x + ChromeDrawing.capturePanelInset
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        for field in fields {
            NSBezierPath(roundedRect: field.frame, xRadius: field.frame.height / 2, yRadius: field.frame.height / 2).fill()
        }
    }
}
