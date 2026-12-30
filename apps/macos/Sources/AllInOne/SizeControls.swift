import AppKit

/// The fields for the selection's size, the whole-screen button and the
/// aspect menu. Used by SizePanel and RecordOptionsPanel, which each put them
/// in their own place.
@MainActor
final class SizeControls {
    /// Where the controls are, which decides how the aspect button looks.
    enum Style {
        /// A row of their own (All-In-One's size panel): the crop glyph, the
        /// shape kept, and a chevron.
        case row
        /// A cell of the record bar's grid: the crop glyph alone, as large as
        /// the glyphs of the cells beside it.
        case cell
    }

    let width: FieldPill, height: FieldPill
    /// Between the two fields.
    let times = LabelPill(text: "×")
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

    private let style: Style
    private var shownSize = CGSize.zero
    private var lock = AspectLock.freeform

    init(style: Style) {
        self.style = style
        width = FieldPill(name: String(localized: .editorWidth), glass: false)
        height = FieldPill(name: String(localized: .editorHeight), glass: false)
        expand = PillButton(name: String(localized: .allInOneWholeScreen), parts: [], square: true, glass: false)
        aspect = MenuPill(name: String(localized: .editorAspectRatio), glass: false)
        if let image = Icon.image(.expand, String(localized: .allInOneWholeScreen), for: .boxed) { expand.body.parts = [.image(image)] }
        expand.body.fillShape = { bounds in
            let side = ChromeDrawing.sizeBoxSide, radius = ChromeDrawing.sizeBoxCornerRadius
            return NSBezierPath(roundedRect: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side).insetBy(dx: 0.5, dy: 0.5),
                                xRadius: radius, yRadius: radius)
        }
        expand.body.outline = ChromeDrawing.sizeBoxEdge
        times.label.font = Typography.sizeTimes
        for field in [width, height] {
            field.isWell = true
            field.field.font = Typography.sizeField
            field.textInset = ChromeDrawing.sizeFieldTextInset
            field.takesFirstClick = true
            field.onReturn = { [weak self] in self?.onDone?() }
            field.onCancel = { [weak self] in self?.onCancel?() }
        }
        expand.body.worksWhileInactive = true
        aspect.body.worksWhileInactive = true
        aspect.showsChevron = style == .row
        width.onCommit = { [weak self] in self?.commit($0, isWidth: true) }
        height.onCommit = { [weak self] in self?.commit($0, isWidth: false) }
        width.field.nextKeyView = height.field
        height.field.nextKeyView = width.field
        expand.onPress = { [weak self] in self?.onExpand?() }
        aspect.makeMenu = { [weak self] in self?.aspectMenu() ?? NSMenu() }
        show(.zero, aspect: .freeform)
    }

    /// Shows a selection's size and shape; a field being typed in is left.
    func show(_ size: CGSize, aspect lock: AspectLock) {
        shownSize = size
        self.lock = lock
        width.show("\(Int(size.width))")
        height.show("\(Int(size.height))")
        let crop = Icon.image(.crop, String(localized: .editorAspectRatio), for: ChromeDrawing.recordCellGlyph).map { [PillPart.image($0)] } ?? []
        aspect.shown = crop + (lock == .freeform || style == .cell ? [] : [.text(lock.title)])
        // A cell has no room for the shape's name: the glyph is lit, as a toggle that is on.
        aspect.body.tint = lock == .freeform ? .secondaryLabelColor : style == .cell ? .controlAccentColor : nil
        aspect.body.setAccessibilityValue(lock.title)
    }

    /// Takes what is being typed as if it had been entered.
    func endEditing() {
        guard width.isEditing || height.isEditing else { return }
        (width.window ?? height.window)?.makeFirstResponder(nil)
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
            menu.addItem(ActionMenuItem(title: option.menuTitle, checked: option == lock) { [weak self] in self?.onAspect?(option) })
            if option == .freeform { menu.addItem(.separator()) }
        }
        return menu
    }
}
