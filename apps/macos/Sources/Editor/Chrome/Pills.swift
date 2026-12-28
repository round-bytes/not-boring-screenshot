import AppKit

/// What a pill shows, left to right.
enum PillPart: Equatable {
    case image(NSImage)
    case text(String)
    /// A round swatch of a colour, with a hairline ring.
    case dot(NSColor)
    /// Room left for a subview (the colour pill's name label).
    case space(CGFloat)
    /// The small chevron that says a menu or popover opens.
    case chevron
}

/// The corners of a capture panel that a cell of it has too.
struct PanelCorners: OptionSet {
    let rawValue: Int
    static let topLeft = PanelCorners(rawValue: 1 << 0)
    static let topRight = PanelCorners(rawValue: 1 << 1)
    static let bottomLeft = PanelCorners(rawValue: 1 << 2)
    static let bottomRight = PanelCorners(rawValue: 1 << 3)
    static let top: PanelCorners = [.topLeft, .topRight]
    static let bottom: PanelCorners = [.bottomLeft, .bottomRight]
}

/// The drawing shared by the bars' controls.
@MainActor
enum ChromeDrawing {
    static let pillHeight: CGFloat = 28
    /// The width of a button that holds one glyph (panel and action buttons).
    static let glyphButtonWidth: CGFloat = 36
    static let dotSide: CGFloat = 16
    static let gap: CGFloat = 6

    // The Background panel.
    /// The panel's width, on the left of the canvas.
    static let backgroundPanelWidth: CGFloat = 250
    /// Between the panel's edges and its content.
    static let panelInset: CGFloat = 7
    /// A background swatch: a rounded square, five to a row.
    static let swatchSide: CGFloat = 44
    static let swatchCornerRadius: CGFloat = 10
    /// Between swatches, across and down: room for the chosen one's ring.
    static let swatchGap: CGFloat = 4
    /// The chosen swatch's ring: this wide, this far outside the swatch.
    static let ringWidth: CGFloat = 2
    static let ringGap: CGFloat = 2
    /// A plain colour dot, nine to a row.
    static let panelDotSide: CGFloat = 20
    /// An alignment button, three by three.
    static let alignmentButtonSide: CGFloat = 26
    /// What a control shows while it cannot be used, faded this far.
    static let disabledAlpha: CGFloat = 0.4
    /// A capture's thumbnail in the Add Screenshot menu, its longer side.
    static let menuThumbnailSide: CGFloat = 32

    // The panels over a selection (All-In-One).
    static let capturePanelHeight: CGFloat = 64
    /// The corner every floating piece shares: cards, pins, these panels.
    static let capturePanelCornerRadius = CornerRadius.floating
    /// Between a panel's edges and its buttons.
    static let capturePanelInset: CGFloat = 6
    /// Between two panels side by side, and between them and the selection.
    static let capturePanelSpacing: CGFloat = 8
    static let capturePanelGap: CGFloat = 12
    /// A mode's button: its symbol above its name.
    static let modeButtonSize = CGSize(width: 78, height: 52)
    /// Between a mode's name and the edges of its button, at least.
    static let modeNameInset: CGFloat = 9
    /// Follows the panel's own corner, an inset further in.
    static let modeButtonCornerRadius = capturePanelCornerRadius - capturePanelInset
    /// Between a field's ends and its text.
    static let fieldTextInset: CGFloat = 10
    /// A field sunk into a capture panel: as high as this, a little under a
    /// pill.
    static let fieldWellHeight: CGFloat = 24
    /// Its fill: darker than the panel, in light and in dark.
    static let fieldWell = NSColor(name: nil) { appearance in
        NSColor.black.withAlphaComponent(appearance.isDark ? 0.28 : 0.07)
    }
    /// Between the size panel's two fields, the × in its middle.
    static let sizeTimesGap: CGFloat = 22

    // The record bar: a grid of options above a list of the ways to record.
    /// A cell of the grid: the options and aspect buttons, and each toggle.
    static let recordCellWidth: CGFloat = 56
    /// Both panels: the five toggles of the grid's lower row.
    static let recordBarWidth = 5 * recordCellWidth
    /// Every row of both panels.
    static let recordRowHeight: CGFloat = 44
    /// The glyph in a cell.
    static let recordCellGlyph = Icon.Place.gridCell
    /// The glyph at the start of a row of the list.
    static let recordRowGlyph = Icon.Place.listRow
    /// Between a shortcut's modifiers and its key where a row shows it
    /// (a thin space): "⌥ ↩", not "⌥↩".
    static let shortcutKeyGap = "\u{2009}"
    /// The panels sit in the selection when it is at least this much larger
    /// than them on every side.
    static let recordStackMargin: CGFloat = 24
    /// A size field in the grid: narrower than the size panel's, its text
    /// nearer its ends, so "8888" fits.
    static let recordFieldWidth: CGFloat = 50
    static let recordFieldTextInset: CGFloat = 4
    /// Between the two size fields; the × is in its middle.
    static let recordTimesGap: CGFloat = 18
    /// Between the height field and the whole-screen button, a square as
    /// tall as a pill.
    static let recordExpandGap: CGFloat = 2
    /// A row of the list: the middle of its glyph and the start of its title
    /// from the left edge, the end of its shortcut from the right edge.
    static let recordRowGlyphCenter: CGFloat = 26
    static let recordRowTitleX: CGFloat = 48
    static let recordRowKeyInset: CGFloat = 16

    /// Over the parts of the screen that are not in the selection, or not
    /// being recorded.
    static let screenDim = NSColor.black.withAlphaComponent(0.25)

    /// The line round an area whose content is being scrolled, and how far
    /// outside it lies.
    static let areaOutlineWidth: CGFloat = 2
    static let areaOutlineGap: CGFloat = 1
    /// The picture so far beside it: at most this wide, or this tall when it
    /// is scrolled sideways.
    static let scrollPreviewWidth: CGFloat = 160
    static let scrollPreviewHeight: CGFloat = 120

    // What is put into the picture of a recording.
    /// Between it and the edges of the recorded area.
    static let inPictureInset: CGFloat = 20
    static let keystrokesInset = CGSize(width: 18, height: 10)

    // A notice.
    static let noticeInset: CGFloat = 14
    /// Its text wraps here.
    static let noticeTextWidth: CGFloat = 320

    // The question for a capture's name.
    /// Wide enough for the standard name.
    static let namePromptFieldWidth: CGFloat = 260

    // The Capture History strip, across the top of the screen.
    static let historyStripHeight: CGFloat = 300
    /// From the screen's edges to the strip.
    static let historyStripInset: CGFloat = 8
    /// The filter chips' row.
    static let historyHeaderHeight: CGFloat = 52
    /// A capture with its age under it.
    static let historyTileSize = CGSize(width: 220, height: 196)
    static let historyCaptionHeight: CGFloat = 36
    /// The source app's icon, over the picture's lower right corner.
    static let historyAppIconSide: CGFloat = 28
    static let historySpacing: CGFloat = 12
    static let historyInset: CGFloat = 16

    // The Trim window.
    static let trimBarHeight: CGFloat = 68
    static let trimStripHeight: CGFloat = 44
    static let trimHandleWidth: CGFloat = 12
    static let trimCornerRadius: CGFloat = 6
    /// Above and below what is kept, and the marks on the handles.
    static let trimFrameWidth: CGFloat = 3
    static let trimPlayheadWidth: CGFloat = 2

    // The self-timer.
    static let countdownSize = CGSize(width: 96, height: 96)
    static let countdownCornerRadius = CornerRadius.floating
    /// The line round the area, dark edges included.
    static let outlineWidth: CGFloat = 3

    // The adjustable selection's handles: white marks just outside its edges.
    /// How far a corner bracket's arms reach along the edges.
    static let selectionArm: CGFloat = 16
    static let selectionMarkThickness: CGFloat = 3
    /// The short bar at the middle of an edge.
    static let selectionEdgeBar: CGFloat = 24
    /// The dark edge round each mark, so it shows on white.
    static let selectionMarkEdge: CGFloat = 1
    /// How far from an edge or corner a press still takes its handle.
    static let selectionHandleReach: CGFloat = 8

    static let chevron = Icon.image(.chevronDown, "", for: .chevron)

    static func attributed(_ text: String, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Typography.toolbar, .foregroundColor: color])
    }

    static func size(of part: PillPart) -> NSSize {
        switch part {
        case .image(let image): image.size
        case .text(let text):
            NSSize(width: attributed(text, color: .labelColor).size().width.rounded(.up), height: Typography.toolbar.ascender)
        case .dot: NSSize(width: dotSide, height: dotSide)
        case .space(let width): NSSize(width: width, height: 0)
        case .chevron: chevron?.size ?? NSSize(width: 9, height: 9)
        }
    }

    static func width(of parts: [PillPart]) -> CGFloat {
        guard !parts.isEmpty else { return 0 }
        return parts.reduce(0) { $0 + size(of: $1).width } + gap * CGFloat(parts.count - 1)
    }

    /// Each part's frame in `bounds`, centred as a group.
    static func frames(of parts: [PillPart], in bounds: NSRect, scale: CGFloat) -> [NSRect] {
        var x = (bounds.midX - width(of: parts) / 2).rounded()
        return parts.map { part in
            let size = size(of: part)
            let y = ((bounds.height - size.height) / 2 * scale).rounded() / scale
            defer { x += size.width + gap }
            return NSRect(x: x, y: bounds.minY + y, width: size.width, height: size.height)
        }
    }

    /// Draws `text` in `font` from `x`, its capitals centred on the middle
    /// of `bounds`, so the words of every control in a row sit on one line.
    static func draw(_ text: NSAttributedString, font: NSFont, x: CGFloat, centredIn bounds: NSRect, scale: CGFloat) {
        let baseline = ((bounds.midY - font.capHeight / 2) * scale).rounded() / scale
        text.draw(at: NSPoint(x: x, y: baseline + font.descender))
    }

    /// Where something of `size` goes to be centred on `point`, on whole pixels.
    static func frame(of size: NSSize, centredOn point: CGPoint, scale: CGFloat) -> NSRect {
        NSRect(x: ((point.x - size.width / 2) * scale).rounded() / scale, y: ((point.y - size.height / 2) * scale).rounded() / scale,
               width: size.width, height: size.height)
    }

    /// An upright hairline between controls, centred on `x`, on whole pixels.
    static func verticalHairline(x: CGFloat, y: CGFloat, height: CGFloat, scale: CGFloat) {
        NSColor.separatorColor.setFill()
        NSRect(x: ((x - 0.5 / scale) * scale).rounded() / scale, y: y, width: 1 / scale, height: height).fill()
    }

    /// A level hairline between rows, centred on `y`, on whole pixels.
    static func horizontalHairline(y: CGFloat, x: CGFloat, width: CGFloat, scale: CGFloat) {
        NSColor.separatorColor.setFill()
        NSRect(x: x, y: ((y - 0.5 / scale) * scale).rounded() / scale, width: width, height: 1 / scale).fill()
    }

    /// A cell of a capture panel: its rectangle, rounded like the panel at
    /// the panel's corners that are its own too.
    static func cellShape(_ rect: NSRect, corners: PanelCorners) -> NSBezierPath {
        let largest = min(capturePanelCornerRadius, rect.width / 2, rect.height / 2)
        let radius = { (corner: PanelCorners) in corners.contains(corner) ? largest : 0 }
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + radius(.bottomLeft), y: rect.minY))
        for (corner, point, next) in [(PanelCorners.bottomRight, NSPoint(x: rect.maxX, y: rect.minY), NSPoint(x: rect.maxX, y: rect.maxY)),
                                      (.topRight, NSPoint(x: rect.maxX, y: rect.maxY), NSPoint(x: rect.minX, y: rect.maxY)),
                                      (.topLeft, NSPoint(x: rect.minX, y: rect.maxY), NSPoint(x: rect.minX, y: rect.minY)),
                                      (.bottomLeft, NSPoint(x: rect.minX, y: rect.minY), NSPoint(x: rect.maxX, y: rect.minY))] {
            if radius(corner) > 0 {
                path.appendArc(from: point, to: next, radius: radius(corner))
            } else {
                path.line(to: point)
            }
        }
        path.close()
        return path
    }

    /// Draws `parts` in `bounds` in `ink`.
    static func draw(_ parts: [PillPart], in bounds: NSRect, ink: NSColor, scale: CGFloat) {
        for (part, frame) in zip(parts, frames(of: parts, in: bounds, scale: scale)) {
            switch part {
            case .image(let image): draw(image, in: frame, tint: ink)
            case .text(let text):
                draw(attributed(text, color: ink), font: Typography.toolbar, x: frame.minX, centredIn: bounds, scale: scale)
            case .dot(let color):
                let path = NSBezierPath(ovalIn: frame)
                color.setFill()
                path.fill()
                NSColor.tertiaryLabelColor.setStroke()
                let ring = NSBezierPath(ovalIn: frame.insetBy(dx: 0.25, dy: 0.25))
                ring.lineWidth = 0.5
                ring.stroke()
            case .space: break
            case .chevron:
                if let chevron { draw(chevron, in: frame, tint: ink.withAlphaComponent(ink.alphaComponent * 0.7)) }
            }
        }
    }

    /// A template image drawn in `tint` and nothing else, its own ink only
    /// giving the shape: a half-clear tint draws a half-clear glyph. Other
    /// images as they are.
    static func draw(_ image: NSImage, in rect: NSRect, tint: NSColor) {
        guard image.isTemplate else {
            image.draw(in: rect)
            return
        }
        // Resolved now, for the appearance being drawn in.
        let color = tint.usingColorSpace(.sRGB) ?? tint
        let tinted = NSImage(size: image.size, flipped: false) { r in
            image.draw(in: r)
            color.set()
            r.fill(using: .sourceIn)
            return true
        }
        tinted.draw(in: rect)
    }

    /// The pressed look over a control.
    static func pressedOverlay(_ path: NSBezierPath) {
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        path.fill()
    }

    /// The fainter look under the pointer.
    static func hoverOverlay(_ path: NSBezierPath) {
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        path.fill()
    }
}

/// A button of the bars. It knows when the pointer is over it, and every
/// change of its look (lit, under the pointer, pressed, enabled) fades with
/// the app's motion on screen; off screen it changes at once.
@MainActor
class ChromeButton: NSButton {
    /// The pointer is over the button.
    private(set) var isHovered = false {
        didSet { lookChanged(isHovered != oldValue) }
    }
    private var hoverArea: NSTrackingArea?
    /// For a button in a panel over other apps: it shows the pointer and
    /// takes the first click though this app is not the active one.
    var worksWhileInactive = false { didSet { updateTrackingAreas() } }
    /// The pressed look last drawn: the button's own tracking changes it
    /// without telling, so `draw` compares.
    private var drawnPressed: Bool?

    override var isEnabled: Bool {
        didSet { lookChanged(isEnabled != oldValue) }
    }

    /// Fades to the next drawing when `changed`; subclasses call it when
    /// their own look changes.
    func lookChanged(_ changed: Bool = true) {
        guard changed else { return }
        Motion.fadeNextDrawing(of: self)
        needsDisplay = true
    }

    /// The fill for being pressed or under the pointer, in `shape`. Call
    /// from `draw` when nothing opaque is drawn there.
    func drawPointerFill(_ shape: NSBezierPath) {
        if isHighlighted {
            ChromeDrawing.pressedOverlay(shape)
        } else if isHovered, isEnabled {
            ChromeDrawing.hoverOverlay(shape)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let drawnPressed, drawnPressed != isHighlighted { Motion.fadeNextDrawing(of: self) }
        drawnPressed = isHighlighted
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let active: NSTrackingArea.Options = worksWhileInactive ? .activeAlways : .activeInActiveApp
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, active, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { worksWhileInactive || super.acceptsFirstMouse(for: event) }

    override func mouseEntered(with event: NSEvent) { isHovered = true }

    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// The pointer is no longer over it: its window went off the screen,
    /// where no exit comes.
    func forgetPointer() { isHovered = false }

    /// `forgetPointer` for every button in `view`.
    static func forgetPointer(in view: NSView) {
        (view as? ChromeButton)?.forgetPointer()
        view.subviews.forEach(forgetPointer(in:))
    }

    // Hidden or moved while under the pointer: no exit comes.
    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        isHovered = false
    }
}

/// The clickable face of a pill: parts drawn centred, on the glass behind
/// it, or on an opaque accent fill.
@MainActor
class PillBody: ChromeButton {
    var parts: [PillPart] = [] { didSet { needsDisplay = true } }
    /// An opaque accent fill with white content (Done, a lit panel button).
    var isAccent = false { didSet { lookChanged(isAccent != oldValue) } }
    var cornerRadius: CGFloat = ChromeDrawing.pillHeight / 2 { didSet { needsDisplay = true } }
    /// The shape of the fill under the pointer, for `bounds`; nil for the
    /// pill's own. A cell of a panel has its cell's.
    var fillShape: (@MainActor (NSRect) -> NSBezierPath)? { didSet { needsDisplay = true } }
    /// The colour of what it shows, for a cell that is on; nil for the
    /// label colour.
    var tint: NSColor? { didSet { lookChanged(tint != oldValue) } }
    var padding: CGFloat = 12
    var onPress: (() -> Void)?

    init(name: String) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(pressed)
        toolTip = name
        setAccessibilityLabel(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func pressed() { onPress?() }

    var naturalWidth: CGFloat { padding * 2 + ChromeDrawing.width(of: parts) }

    var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// Drawn bottom-up like every other part of the bar, so text sits on
    /// the same line as in the Drag Me pill.
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let radius = min(cornerRadius, bounds.height / 2)
        let shape = fillShape?(bounds) ?? NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        var ink = tint ?? NSColor.labelColor
        if isAccent {
            NSColor.controlAccentColor.setFill()
            shape.fill()
            ink = .white
        }
        drawPointerFill(shape)
        guard !isEnabled, let context = NSGraphicsContext.current?.cgContext else {
            return ChromeDrawing.draw(parts, in: bounds, ink: ink, scale: scale)
        }
        // Faded as one layer, so symbols fade as much as words.
        context.saveGState()
        context.setAlpha(ChromeDrawing.disabledAlpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        ChromeDrawing.draw(parts, in: bounds, ink: ink, scale: scale)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    func frames() -> [NSRect] { ChromeDrawing.frames(of: parts, in: bounds, scale: scale) }
}

/// A capsule (or rounded square) in the bar: glass under `content`.
@MainActor
class Pill: NSView {
    let content: NSView
    private let plate: NSView?

    init(content: NSView, cornerRadius: CGFloat = ChromeDrawing.pillHeight / 2, glass: Bool = true) {
        self.content = content
        plate = glass ? Glass.plate(cornerRadius: cornerRadius, content: content) : nil
        super.init(frame: .zero)
        addSubview(plate ?? content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The width the pill wants at its height.
    var naturalWidth: CGFloat { ChromeDrawing.pillHeight }

    override func layout() {
        super.layout()
        plate?.frame = bounds
        content.frame = NSRect(origin: .zero, size: bounds.size)
    }
}

/// A pill or a rounded-square button that runs an action.
@MainActor
final class PillButton: Pill {
    let body: PillBody
    /// What the button does, as its tooltip and accessibility label say.
    let name: String
    /// A fixed width (the one-glyph panel and action buttons), or nil to fit the content.
    var fixedWidth: CGFloat?

    init(name: String, parts: [PillPart], accent: Bool = false, square: Bool = false, glass: Bool = true) {
        self.name = name
        body = PillBody(name: name)
        body.parts = parts
        body.isAccent = accent
        body.cornerRadius = ChromeDrawing.pillHeight / 2
        fixedWidth = square ? ChromeDrawing.glyphButtonWidth : nil
        // An accent button is opaque: no glass under it.
        super.init(content: body, cornerRadius: body.cornerRadius, glass: glass && !accent)
    }

    override var naturalWidth: CGFloat { fixedWidth ?? body.naturalWidth }

    var onPress: (() -> Void)? {
        get { body.onPress }
        set { body.onPress = newValue }
    }

    var isLit: Bool {
        get { body.isAccent }
        set { body.isAccent = newValue }
    }

    var isEnabled: Bool {
        get { body.isEnabled }
        set { body.isEnabled = newValue }
    }

    func performClick() { body.performClick(nil) }
}

/// A pill that is on or off, its box ticked while it is on.
@MainActor
final class CheckPill: Pill {
    let body: PillBody
    let name: String
    var isOn = false { didSet { show() } }

    init(name: String, glass: Bool = true) {
        self.name = name
        body = PillBody(name: name)
        super.init(content: body, glass: glass)
        body.setAccessibilityRole(.checkBox)
        show()
    }

    override var naturalWidth: CGFloat { body.naturalWidth }

    var onPress: (() -> Void)? {
        get { body.onPress }
        set { body.onPress = newValue }
    }

    func performClick() { body.performClick(nil) }

    private func show() {
        body.lookChanged()
        body.parts = [Icon.image(isOn ? .checked : .unchecked, name).map(PillPart.image), .text(name)].compactMap { $0 }
        body.setAccessibilityValue(isOn ? 1 : 0)
    }
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, image: NSImage? = nil, checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        self.image = image
        state = checked ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func fire() { handler() }
}

/// A pill that opens a menu: its content, then a chevron.
@MainActor
final class MenuPill: Pill {
    let body: PillBody
    /// Builds the menu from the current state when the pill is clicked.
    var makeMenu: () -> NSMenu = { NSMenu() }
    /// Runs the block that opens the menu, for a panel that has to get out
    /// of its way.
    var aroundMenu: (() -> Void) -> Void = { $0() }

    init(name: String, glass: Bool = true) {
        body = PillBody(name: name)
        body.setAccessibilityRole(.popUpButton)
        super.init(content: body, glass: glass)
        body.onPress = { [weak self] in
            guard let self else { return }
            self.aroundMenu { ScreenPresence.popUp(self.makeMenu(), below: self) }
        }
    }

    /// What the pill shows before its chevron.
    var shown: [PillPart] = [] {
        didSet { showParts() }
    }

    /// False for a pill that is a cell of a panel: what it shows, alone.
    var showsChevron = true {
        didSet { showParts() }
    }

    private func showParts() { body.parts = shown + (showsChevron ? [.chevron] : []) }

    override var naturalWidth: CGFloat { body.naturalWidth }

    func menu() -> NSMenu { makeMenu() }

    func performClick() { body.performClick(nil) }
}

/// A number field in a capsule (the crop's width or height). Return,
/// Tab or clicking away commits what was typed; Esc gives up.
@MainActor
final class FieldPill: Pill, NSTextFieldDelegate {
    let field: NSTextField = FirstClickField()
    let name: String
    /// The text when editing ends, to check and apply.
    var onCommit: ((String) -> Void)?
    /// Return was pressed (after `onCommit`).
    var onReturn: (() -> Void)?
    /// Esc was pressed.
    var onCancel: (() -> Void)?
    private let body: FieldBody
    /// Set when a commit or cancel has been handled, so the end of editing
    /// that follows does not commit again.
    private var settled = false
    static let width: CGFloat = 72

    init(name: String, glass: Bool = true) {
        self.name = name
        body = FieldBody(field: field)
        super.init(content: body, glass: glass)
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .center
        field.font = Typography.toolbar
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.toolTip = name
        field.setAccessibilityLabel(name)
        field.delegate = self
    }

    override var naturalWidth: CGFloat { Self.width }

    /// For a field in a panel over other apps: one click is enough to type.
    var takesFirstClick: Bool {
        get { (field as? FirstClickField)?.takesFirstClick ?? false }
        set { (field as? FirstClickField)?.takesFirstClick = newValue }
    }

    /// True while the field has the keyboard.
    var isEditing: Bool { field.currentEditor() != nil }

    /// Between the capsule's ends and the text: less in a narrow field.
    var textInset: CGFloat {
        get { body.textInset }
        set { body.textInset = newValue }
    }

    /// Sunk into a capture panel: a darker well with small corners, not a
    /// capsule (the editor's glass fields).
    var isWell: Bool {
        get { body.isWell }
        set { body.isWell = newValue }
    }

    /// Shows `text`. A field being typed in keeps its text unless `force`.
    func show(_ text: String, force: Bool = false) {
        guard force || !isEditing else { return }
        field.stringValue = text
        if let editor = field.currentEditor() as? NSTextView { editor.string = text }
    }

    /// Commits what is typed now, as leaving the field would.
    func commit() {
        settled = true
        onCommit?(field.stringValue)
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        settled = false
        body.isEditing = true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        body.isEditing = false
        if settled {
            settled = false
        } else {
            onCommit?(field.stringValue)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            commit()
            onReturn?()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            settled = true
            onCancel?()
            return true
        default:
            return false
        }
    }
}

/// A text field that can take the click that also gives its panel the keyboard.
private final class FirstClickField: NSTextField {
    var takesFirstClick = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesFirstClick || super.acceptsFirstMouse(for: event) }
    override var needsPanelToBecomeKey: Bool { true }
}

/// Holds a field, centred, and rings the capsule in the accent while it is
/// typed in.
@MainActor
private final class FieldBody: NSView {
    let field: NSTextField
    var isEditing = false { didSet { needsDisplay = true } }
    var textInset = ChromeDrawing.fieldTextInset { didSet { needsLayout = true } }
    var isWell = false { didSet { needsDisplay = true } }

    init(field: NSTextField) {
        self.field = field
        super.init(frame: .zero)
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        let height = field.intrinsicContentSize.height
        field.frame = NSRect(x: textInset, y: ((bounds.height - height) / 2).rounded(), width: bounds.width - 2 * textInset, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = isWell ? CornerRadius.well : bounds.height / 2
        if isWell {
            ChromeDrawing.fieldWell.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        guard isEditing else { return }
        let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1)
        ring.lineWidth = 2
        NSColor.keyboardFocusIndicatorColor.setStroke()
        ring.stroke()
    }
}

/// A label that lets clicks through to the control under it.
final class PassThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The colour pill: a dot of the colour, its name when names are on, a
/// chevron. Opens the palette.
@MainActor
final class ColorPill: Pill {
    let body: PillBody
    /// The colour's name (Settings › Annotate › Show color names).
    let nameLabel = PassThroughLabel(labelWithString: "")
    var onPress: (() -> Void)? {
        get { body.onPress }
        set { body.onPress = newValue }
    }

    init(name: String = String(localized: .commonColour)) {
        body = PillBody(name: name)
        body.setAccessibilityRole(.popUpButton)
        super.init(content: body)
        nameLabel.font = Typography.toolbar
        nameLabel.textColor = .labelColor
        nameLabel.isHidden = true
        nameLabel.setAccessibilityLabel(name)
        body.addSubview(nameLabel)
        update(color: .red, name: "")
    }

    private var color = NSColor.red

    func update(color: NSColor, name: String) {
        self.color = color
        nameLabel.stringValue = name
        body.setAccessibilityValue(name)
        refreshParts()
    }

    var showsName: Bool {
        get { !nameLabel.isHidden }
        set {
            nameLabel.isHidden = !newValue
            refreshParts()
        }
    }

    private func refreshParts() {
        let label = nameLabel.isHidden ? [] : [PillPart.space(ChromeDrawing.size(of: .text(nameLabel.stringValue)).width)]
        body.parts = [.dot(color)] + label + [.chevron]
        needsLayout = true
    }

    override var naturalWidth: CGFloat { body.naturalWidth }

    override func layout() {
        super.layout()
        guard !nameLabel.isHidden else { return }
        let frames = body.frames()
        guard frames.count == 3 else { return }
        let size = nameLabel.intrinsicContentSize
        nameLabel.frame = NSRect(x: frames[1].minX - 2, y: ((bounds.height - size.height) / 2).rounded(),
                                 width: frames[1].width + 4, height: size.height)
    }

    func performClick() { body.performClick(nil) }
}

/// A strength slider in a capsule, with one tick under it at the default.
@MainActor
final class SliderPill: Pill {
    let slider: NSSlider
    let defaultValue: Double
    var onChange: ((Float) -> Void)?
    private let body: SliderBody
    static let sliderWidth: CGFloat = 120

    init(name: String, range: ClosedRange<Double>, defaultValue: Double) {
        slider = NSSlider(value: defaultValue, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        self.defaultValue = defaultValue
        body = SliderBody(slider: slider, defaultValue: defaultValue)
        super.init(content: body)
        slider.controlSize = .small
        // One change when the knob is let go: one undo step per drag.
        slider.isContinuous = false
        slider.target = self
        slider.action = #selector(changed)
        slider.toolTip = name
        slider.setAccessibilityLabel(name)
    }

    @objc private func changed() { onChange?(slider.floatValue) }

    var value: Float {
        get { slider.floatValue }
        set { slider.floatValue = newValue }
    }

    override var naturalWidth: CGFloat { Self.sliderWidth + 28 }
}

/// Holds the slider and draws the default's tick.
@MainActor
private final class SliderBody: NSView {
    let slider: NSSlider
    let defaultValue: Double

    init(slider: NSSlider, defaultValue: Double) {
        self.slider = slider
        self.defaultValue = defaultValue
        super.init(frame: .zero)
        addSubview(slider)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        let height = slider.fittingSize.height
        slider.frame = NSRect(x: ((bounds.width - SliderPill.sliderWidth) / 2).rounded(),
                              y: ((bounds.height - height) / 2 + 2).rounded(),
                              width: SliderPill.sliderWidth, height: height)
        needsDisplay = true
    }

    /// Where the knob's centre sits at the default value.
    var tickX: CGFloat {
        let knob = (slider.cell as? NSSliderCell)?.knobThickness ?? 14
        let span = slider.maxValue - slider.minValue
        let t = span > 0 ? (defaultValue - slider.minValue) / span : 0
        let travel = slider.frame.width - knob
        return slider.frame.minX + knob / 2 + travel * CGFloat(min(max(t, 0), 1))
    }

    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? 2
        let x = (tickX * scale).rounded() / scale
        let tick = NSRect(x: x - 0.75, y: slider.frame.minY - 5, width: 1.5, height: 4)
        NSColor.secondaryLabelColor.setFill()
        NSBezierPath(roundedRect: tick, xRadius: 0.75, yRadius: 0.75).fill()
    }
}

/// Words in the bar ("Image size:"), as tall as a pill, without a plate.
@MainActor
final class LabelPill: Pill {
    let label: PassThroughLabel

    init(text: String) {
        label = PassThroughLabel(labelWithString: text)
        label.font = Typography.toolbar
        label.textColor = .labelColor
        super.init(content: NSView(), glass: false)
        content.addSubview(label)
    }

    override var naturalWidth: CGFloat { ceil(label.intrinsicContentSize.width) }

    override func layout() {
        super.layout()
        let size = label.intrinsicContentSize
        // The label's own frame is a little wider than its text; without
        // that room the last letter is cut.
        label.frame = label.frame(forAlignmentRect: NSRect(x: 0, y: ((bounds.height - size.height) / 2).rounded(),
                                                           width: bounds.width, height: size.height))
    }
}

/// A short upright hairline between groups of controls in a bar.
@MainActor
final class BarDivider: NSView {
    /// The width it takes in a row, its line in the middle.
    static let width: CGFloat = 17
    /// As long as the tool strip's own dividers.
    static let lineHeight: CGFloat = ChromeDrawing.pillHeight - 12

    override func draw(_ dirtyRect: NSRect) {
        ChromeDrawing.verticalHairline(x: bounds.midX, y: ((bounds.height - Self.lineHeight) / 2).rounded(), height: Self.lineHeight,
                                       scale: window?.backingScaleFactor ?? 2)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
