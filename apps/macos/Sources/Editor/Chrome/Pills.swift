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
    /// The same in the editor's bars: smaller and fainter, at the pill's end.
    case barChevron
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
    static let left: PanelCorners = [.topLeft, .bottomLeft]
    static let right: PanelCorners = [.topRight, .bottomRight]
}

/// The drawing shared by the bars' controls.
@MainActor
enum ChromeDrawing {
    static let pillHeight: CGFloat = 28
    /// The editor's bars: their pills, the tools' capsule, Drag Me, and the
    /// space between pills.
    static let barPillHeight: CGFloat = 26
    static let toolStripHeight: CGFloat = 24
    static let dragPillHeight: CGFloat = 31
    static let barPillGap: CGFloat = 6
    /// The ink of a title or a label beside a control.
    static let dimInk = NSColor(name: "nbs.dimInk") { NSColor(white: $0.isDark ? 1 : 0, alpha: 0.67) }
    /// Between groups of pills.
    static let barGroupGap: CGFloat = 12
    /// A pill that opens a menu: this wide where it shows one glyph, whose
    /// middle is this far in; the chevron's distance from the end.
    static let samplePillWidth: CGFloat = 40
    static let samplePillCenter: CGFloat = 15
    static let barChevronInset: CGFloat = 5
    /// A field of the crop bar, sunk into it.
    static let barFieldSize = CGSize(width: 44, height: 22)
    static let barFieldWell = NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor.white.withAlphaComponent(0.1) : NSColor.black.withAlphaComponent(0.06)
    }
    /// The width of a button that holds one glyph (panel and action buttons).
    static let glyphButtonWidth: CGFloat = 36
    static let dotSide: CGFloat = 15
    static let gap: CGFloat = 6

    // The Background panel.
    /// The panel's width, on the left of the canvas.
    static let backgroundPanelWidth: CGFloat = 250
    /// Between the panel's edges and its content.
    static let panelInset: CGFloat = 15.5
    /// A background swatch: a rounded square, five to a row.
    static let swatchSide: CGFloat = 35
    static let swatchCornerRadius: CGFloat = 8
    /// Between swatches, across and down: room for the chosen one's ring.
    static let swatchGap: CGFloat = 11
    /// The chosen swatch's ring: this wide, this far outside the swatch.
    static let swatchRingWidth: CGFloat = 3
    static let swatchRingGap: CGFloat = 1
    /// A plain colour dot, nine to a row.
    static let panelDotSide: CGFloat = 16
    /// From one row of them to the next.
    static let panelDotStep: CGFloat = 24
    /// An alignment button, three by three, and from one to the next.
    static let alignmentButtonSize = CGSize(width: 18, height: 14)
    static let alignmentStep = CGSize(width: 27, height: 23)
    /// A menu in the panel, and None.
    static let panelMenuHeight: CGFloat = 24
    static let panelNoneHeight: CGFloat = 30
    static let panelControlRadius: CGFloat = 7
    /// What a control shows while it cannot be used, faded this far.
    static let disabledAlpha: CGFloat = 0.4
    /// A capture's thumbnail in the Add Screenshot menu, its longer side.
    static let menuThumbnailSide: CGFloat = 32

    // The panels over a selection (All-In-One).
    static let capturePanelHeight: CGFloat = 54
    static let capturePanelCornerRadius = CornerRadius.panel
    /// The scrolling capture's buttons, how far apart they are and how far
    /// from the area; and the line of words that shows under them.
    static let floatingPillHeight: CGFloat = 32
    static let floatingPillSpacing: CGFloat = 20
    static let floatingPillGap: CGFloat = 19
    /// The cancel's glyph against its words.
    static let floatingCancelAlpha: CGFloat = 0.68
    static let floatingPillPadding: CGFloat = 10
    static let floatingPillGlyphSide: CGFloat = 17
    static let scrollingLineHeight: CGFloat = 28
    /// Between a panel's edges and its buttons.
    static let capturePanelInset: CGFloat = 4
    /// Between a panel and the screen's edges.
    static let capturePanelSpacing: CGFloat = 8
    /// Between a panel and what it stands beside.
    static let capturePanelGap: CGFloat = 12
    /// Between All-In-One's two panels, and between them and the selection.
    static let modePanelsBetween: CGFloat = 12
    static let modePanelsGap: CGFloat = 37
    /// A mode's button: its symbol above its name.
    static let modeButtonSize = CGSize(width: 62, height: 46)
    /// Between a mode's name and the edges of its button, at least.
    static let modeNameInset: CGFloat = 4
    /// From a mode's button's lower edge to its name's baseline.
    static let modeNameBaseline: CGFloat = 8
    /// The line between two groups of modes: the width it takes in the row
    /// (its line in the middle), and how long it is.
    static let modeDividerSize = CGSize(width: 7, height: 35)
    /// A mode's glyph, and its name under it, dimmer.
    static let modeGlyphInk = NSColor(name: nil) { $0.isDark ? .white : .labelColor }
    static let modeNameInk = NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor.white.withAlphaComponent(0.62) : NSColor.black.withAlphaComponent(0.6)
    }
    /// Follows the panel's own corner, an inset further in.
    static let modeButtonCornerRadius = capturePanelCornerRadius - capturePanelInset
    /// Between a field's ends and its text.
    static let fieldTextInset: CGFloat = 10
    /// A field sunk into a capture panel: as high as this, a little under a
    /// pill.
    static let fieldWellHeight: CGFloat = 22
    /// Its fill: darker than the panel, in light and in dark.
    static let fieldWell = NSColor(name: nil) { appearance in
        NSColor.black.withAlphaComponent(appearance.isDark ? 0.23 : 0.07)
    }
    /// A size field in a capture panel, its text near its ends, so "8888" fits.
    static let sizeFieldWidth: CGFloat = 44
    static let sizeFieldTextInset: CGFloat = 3
    /// The square a glyph of the menu bar item's menu is centred in; it
    /// makes a row 30 high.
    static let statusMenuIconSide: CGFloat = 24
    /// The outlined square round the whole-screen glyph, its corners and its line.
    static let sizeBoxSide: CGFloat = 18
    static let sizeBoxCornerRadius: CGFloat = 4
    static let sizeBoxEdge = NSColor(name: nil) { appearance in
        (appearance.isDark ? NSColor.white : .black).withAlphaComponent(0.12)
    }
    // The size panel, left to right: its edge to the width field, the two
    // fields apart with the × in the middle, to the square, to the line
    // before the aspect button.
    static let sizePanelInset: CGFloat = 12
    static let sizeTimesGap: CGFloat = 16
    static let sizeBoxGap: CGFloat = 10
    static let sizeDividerGap: CGFloat = 9
    /// From the line to the aspect button, and that button's own ends.
    static let sizeAspectGap: CGFloat = 5
    static let sizeAspectPadding: CGFloat = 7

    // The record bar: a grid of options above a list of the ways to record.
    /// A cell of the grid: the options and aspect buttons, and each toggle.
    static let recordCellWidth: CGFloat = 51
    /// Both panels: the five toggles of the grid's lower row.
    static let recordBarWidth = 5 * recordCellWidth
    /// Every row of both panels.
    static let recordRowHeight: CGFloat = 41
    /// Between the two panels, one above the other.
    static let recordPanelsBetween: CGFloat = 10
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
    /// Between the two size fields; the × is in its middle.
    static let recordTimesGap: CGFloat = 18
    /// Between the height field and the whole-screen button's square.
    static let recordBoxGap: CGFloat = 8
    /// A row of the list: the middle of its glyph and the start of its title
    /// from the left edge, the end of its shortcut from the right edge.
    static let recordRowGlyphCenter: CGFloat = 24
    static let recordRowTitleX: CGFloat = 45
    static let recordRowKeyInset: CGFloat = 16

    // The controls beside a recording: a row of cells, a line between two.
    static let recordingControlsHeight: CGFloat = 46
    static let recordingControlWidth: CGFloat = 43
    /// Either side of the stop glyph and the time, in their one cell.
    static let recordingStopInset: CGFloat = 11
    /// The darker end the panel is moved by.
    static let recordingGripWidth: CGFloat = 21
    static let recordingGripFill = NSColor(name: nil) { NSColor.black.withAlphaComponent($0.isDark ? 0.2 : 0.06) }
    /// Between the controls and the area being recorded.
    static let recordingControlsGap: CGFloat = 31

    /// Over the parts of the screen that are not in the selection, or not
    /// being recorded.
    static let screenDim = NSColor.black.withAlphaComponent(0.5)
    /// Over the area being dragged out for a capture, and its edge.
    static let areaFill = NSColor(white: 0.61, alpha: 0.26)
    static let areaEdge = NSColor.white.withAlphaComponent(0.9)

    /// The picture so far beside an area whose content is being scrolled: at
    /// most this wide, less inside the area, or this tall when it is scrolled
    /// sideways.
    static let scrollPreviewWidth: CGFloat = 300
    static let scrollPreviewWidthInside: CGFloat = 160
    static let scrollPreviewHeight: CGFloat = 120
    static let scrollPreviewGap: CGFloat = 10
    static let scrollPreviewCornerRadius: CGFloat = 6

    // What is put into the picture of a recording.
    /// Between it and the edges of the recorded area.
    static let inPictureInset: CGFloat = 20
    static let keystrokesInset = CGSize(width: 26, height: 8)
    /// Between the keys and the edges of the recorded area: more in a larger
    /// one.
    static func keystrokesMargin(in area: CGRect) -> CGFloat { max(inPictureInset, (area.height * 0.09).rounded()) }

    // A notice.
    static let noticeInset: CGFloat = 14
    /// Its text wraps here.
    static let noticeTextWidth: CGFloat = 320

    // The question for a capture's name.
    /// Wide enough for the standard name.
    static let namePromptFieldWidth: CGFloat = 260

    // The Capture History strip, across the top of the screen.
    static let historyStripHeight: CGFloat = 240
    /// From the screen's sides and from the menu bar to the strip.
    static let historyStripInset: CGFloat = 40
    static let historyStripTop: CGFloat = 7
    static let historyCornerRadius: CGFloat = 20
    /// The filter chips' row; the captures are under it, down to the strip's
    /// lower edge.
    static let historyHeaderHeight: CGFloat = 42
    /// From the strip's top to the middle of the chips.
    static let historyChipMiddle: CGFloat = 26
    /// A filter chip, at least this wide, and Restore.
    static let historyChipSize = CGSize(width: 42, height: 22)
    static let historyChipPadding: CGFloat = 10.75
    static let historyChipSpacing: CGFloat = 15
    static let historyRestoreSize = CGSize(width: 84, height: 25)
    static let historyButtonRadius: CGFloat = 8
    /// The "…" button, its dots, and from its middle to the strip's side.
    static let historyMoreSize = CGSize(width: 32, height: 24)
    static let historyDotSide: CGFloat = 4
    static let historyDotStep: CGFloat = 7
    static let historyMoreInset: CGFloat = 33.5
    /// A capture's picture, and the ring round the chosen one: this wide, this
    /// far outside it.
    static let historyPictureSize = CGSize(width: 185, height: 130)
    static let historyPictureRadius: CGFloat = 12
    static let historyRingWidth: CGFloat = 4
    static let historyRingGap: CGFloat = 1
    /// A picture with its age under it and room for its shadow.
    static let historyTileSize = CGSize(width: 215, height: 198)
    /// From the foot of a tile to its picture.
    static let historyPictureBottom: CGFloat = 51
    /// From the strip's lower edge to the middle of the age, and of Restore.
    static let historyCaptionMiddle: CGFloat = 27
    static let historyRestoreMiddle: CGFloat = 23
    /// The source app's icon, over the picture's lower right corner.
    static let historyAppIconSide: CGFloat = 28
    /// Between tiles, and from the strip's sides to them.
    static let historySpacing: CGFloat = 40

    // The Trim window.
    static let trimBarHeight: CGFloat = 68
    static let trimStripHeight: CGFloat = 44
    /// The row with Cancel and Done.
    static let trimFooterHeight: CGFloat = 52
    /// The zoomed parts under the strip.
    static let zoomLaneHeight: CGFloat = 18, zoomLaneGap: CGFloat = 6
    static let trimHandleWidth: CGFloat = 12
    static let trimCornerRadius: CGFloat = 6
    /// Above and below what is kept, and the marks on the handles.
    static let trimFrameWidth: CGFloat = 3
    static let trimPlayheadWidth: CGFloat = 2

    // The self-timer.
    /// The guide lines of crosshair mode and their light sides.
    static let guideLine = NSColor.black.withAlphaComponent(0.4)
    static let guideLineEdge = NSColor.white.withAlphaComponent(0.18)
    static let countdownHeight: CGFloat = 64
    /// With one digit; each further one makes it wider.
    static let countdownWidth: CGFloat = 111
    /// From the top of the screen, the menu bar included.
    static let countdownTop: CGFloat = 58
    /// The middle of the clock and the start of the digits, from the left end.
    static let countdownGlyphCenter: CGFloat = 31.5
    static let countdownDigitsX: CGFloat = 61.5
    static let countdownFill = NSColor(displayP3Red: 0.922, green: 0.369, blue: 0.306, alpha: 1)
    static let countdownRim = NSColor(displayP3Red: 0.929, green: 0.471, blue: 0.408, alpha: 1)
    static let countdownEdge = NSColor(displayP3Red: 0.651, green: 0.224, blue: 0.165, alpha: 1)
    static let countdownGlyphInk = NSColor(displayP3Red: 0.933, green: 0.58, blue: 0.478, alpha: 1)
    /// The clock across its ring, and its lines.
    static let countdownGlyphSide: CGFloat = 26
    static let countdownGlyphLine: CGFloat = 3.2

    // The adjustable selection's handles: white marks with round ends, centred on its edges.
    /// How far a corner bracket's arms reach along the edges.
    static let selectionArm: CGFloat = 16
    static let selectionMarkThickness: CGFloat = 4
    /// The short bar at the middle of an edge.
    static let selectionEdgeBar: CGFloat = 18
    /// The dark edge round each mark, so it shows on white.
    static let selectionMarkEdge: CGFloat = 1
    static let selectionMarkEdgeInk = NSColor.black.withAlphaComponent(0.3)
    /// How far from an edge or corner a press still takes its handle.
    static let selectionHandleReach: CGFloat = 8

    static let chevron = Icon.image(.chevronDown, "", for: .chevron)
    static let barChevron = Icon.image(.chevronDown, "", for: .barChevron)

    static func attributed(_ text: String, color: NSColor, font: NSFont = Typography.toolbar) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    static func size(of part: PillPart, font: NSFont = Typography.toolbar) -> NSSize {
        switch part {
        case .image(let image): image.size
        case .text(let text):
            NSSize(width: attributed(text, color: .labelColor, font: font).size().width.rounded(.up), height: font.ascender)
        case .dot: NSSize(width: dotSide, height: dotSide)
        case .space(let width): NSSize(width: width, height: 0)
        case .chevron: chevron?.size ?? NSSize(width: 9, height: 9)
        case .barChevron: barChevron?.size ?? NSSize(width: 7, height: 7)
        }
    }

    static func width(of parts: [PillPart], font: NSFont = Typography.toolbar) -> CGFloat {
        guard !parts.isEmpty else { return 0 }
        return parts.reduce(0) { $0 + size(of: $1, font: font).width } + gap * CGFloat(parts.count - 1)
    }

    /// Each part's frame in `bounds`, centred as a group.
    static func frames(of parts: [PillPart], in bounds: NSRect, scale: CGFloat, font: NSFont = Typography.toolbar) -> [NSRect] {
        var x = (bounds.midX - width(of: parts, font: font) / 2).rounded()
        return parts.map { part in
            let size = size(of: part, font: font)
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

    /// Draws `parts` in `bounds` in `ink`, at `places` or centred as a group.
    static func draw(_ parts: [PillPart], in bounds: NSRect, ink: NSColor, scale: CGFloat, font: NSFont = Typography.toolbar,
                     places: [NSRect]? = nil) {
        for (part, frame) in zip(parts, places ?? frames(of: parts, in: bounds, scale: scale, font: font)) {
            switch part {
            case .image(let image): draw(image, in: frame, tint: ink)
            case .text(let text):
                draw(attributed(text, color: ink, font: font), font: font, x: frame.minX, centredIn: bounds, scale: scale)
            case .dot(let color):
                let path = NSBezierPath(ovalIn: frame)
                color.setFill()
                path.fill()
                NSColor.white.withAlphaComponent(0.9).setStroke()
                let ring = NSBezierPath(ovalIn: frame.insetBy(dx: 0.5, dy: 0.5))
                ring.lineWidth = 1
                ring.stroke()
            case .space: break
            case .chevron:
                if let chevron { draw(chevron, in: frame, tint: ink.withAlphaComponent(ink.alphaComponent * 0.7)) }
            case .barChevron:
                if let barChevron { draw(barChevron, in: frame, tint: ink.withAlphaComponent(ink.alphaComponent * 0.45)) }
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
    /// The colour of a thin line round `fillShape`; nil for none.
    var outline: NSColor? { didSet { needsDisplay = true } }
    /// The colour of what it shows, for a cell that is on; nil for the
    /// label colour.
    var tint: NSColor? { didSet { lookChanged(tint != oldValue) } }
    var padding: CGFloat = 12
    /// The words' font.
    var wordFont = Typography.toolbar { didSet { needsDisplay = true } }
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

    /// A fill of its own that hides what is behind it, for a pill that
    /// floats over the screen; nil for none.
    enum Solid {
        case light, dark
        var fill: NSColor { NSColor(white: self == .light ? 0.89 : 0.16, alpha: 1) }
        var ink: NSColor { self == .light ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1) }
    }
    var solid: Solid? { didSet { lookChanged(solid != oldValue) } }

    /// The least the pill is wide.
    var minimumWidth: CGFloat = 0
    /// From the pill's end to the chevron of a bar's menu.
    var chevronInset = ChromeDrawing.barChevronInset

    /// One glyph or dot before a bar's chevron: every such pill is as wide.
    private var showsSample: Bool {
        guard parts.count == 2, parts[1] == .barChevron else { return false }
        return switch parts[0] {
        case .image, .dot: true
        default: false
        }
    }

    var naturalWidth: CGFloat {
        if showsSample { return ChromeDrawing.samplePillWidth }
        let end = parts.last == .barChevron ? chevronInset : padding
        return max(minimumWidth, padding + ChromeDrawing.width(of: parts, font: wordFont) + end)
    }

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
        if let solid {
            solid.fill.setFill()
            shape.fill()
            ink = solid.ink
        }
        drawPointerFill(shape)
        if let outline {
            outline.setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
        guard !isEnabled, let context = NSGraphicsContext.current?.cgContext else {
            return ChromeDrawing.draw(parts, in: bounds, ink: ink, scale: scale, font: wordFont, places: frames())
        }
        // Faded as one layer, so symbols fade as much as words.
        context.saveGState()
        context.setAlpha(ChromeDrawing.disabledAlpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        ChromeDrawing.draw(parts, in: bounds, ink: ink, scale: scale, font: wordFont, places: frames())
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Where each part is drawn: centred as a group, or before a bar's
    /// chevron from the pill's start, the chevron at its end.
    func frames() -> [NSRect] {
        var frames = ChromeDrawing.frames(of: parts, in: bounds, scale: scale, font: wordFont)
        guard parts.last == .barChevron, let first = frames.first, let last = frames.last else { return frames }
        let shift = showsSample ? ChromeDrawing.samplePillCenter - first.midX : padding - first.minX
        for i in frames.indices.dropLast() { frames[i].origin.x = ((frames[i].minX + shift) * scale).rounded() / scale }
        frames[frames.count - 1].origin.x = bounds.maxX - chevronInset - last.width
        return frames
    }
}

/// A capsule (or rounded square) in the bar: glass under `content`.
@MainActor
class Pill: NSView {
    let content: NSView
    private let plate: NSView?

    init(content: NSView, cornerRadius: CGFloat = ChromeDrawing.pillHeight / 2, glass: Bool = true,
         fill: NSColor = Glass.plateFill, edge: NSColor = Glass.plateEdge) {
        self.content = content
        plate = glass ? Glass.plate(cornerRadius: cornerRadius, content: content, fill: fill, edge: edge) : nil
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

    init(name: String, parts: [PillPart], accent: Bool = false, square: Bool = false, glass: Bool = true,
         cornerRadius: CGFloat = ChromeDrawing.pillHeight / 2, fill: NSColor = Glass.plateFill) {
        self.name = name
        body = PillBody(name: name)
        body.parts = parts
        body.isAccent = accent
        body.cornerRadius = cornerRadius
        if glass {
            body.wordFont = Typography.bar
            body.padding = 10
        }
        fixedWidth = square ? ChromeDrawing.glyphButtonWidth : nil
        // An accent button is opaque: no glass under it.
        super.init(content: body, cornerRadius: cornerRadius, glass: glass && !accent, fill: fill)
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
    /// What the item is called, also when only its image shows.
    let name: String

    /// `key` is shown beside the title, for what the window itself answers to.
    init(title: String, image: NSImage? = nil, checked: Bool = false, showsTitle: Bool = true, key: String = "",
         modifiers: NSEvent.ModifierFlags = .command, handler: @escaping () -> Void) {
        self.handler = handler
        name = title
        super.init(title: showsTitle ? title : "", action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        if !showsTitle {
            toolTip = title
            setAccessibilityLabel(title)
        }
        target = self
        self.image = image
        // macOS 27 hides the pictures of menu items unless asked not to.
        if image != nil, #available(macOS 27.0, *) { preferredImageVisibility = .visible }
        state = checked ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func fire() { handler() }
}

extension NSMenu {
    /// A grey line over a group: as large as the items, not the system's
    /// small bold heading.
    func addHeading(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }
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

    private let chevron: PillPart

    init(name: String, glass: Bool = true, cornerRadius: CGFloat = ChromeDrawing.pillHeight / 2) {
        body = PillBody(name: name)
        body.setAccessibilityRole(.popUpButton)
        chevron = glass ? .barChevron : .chevron
        if glass {
            body.wordFont = Typography.bar
            body.padding = 8
            body.cornerRadius = cornerRadius
        }
        super.init(content: body, cornerRadius: cornerRadius, glass: glass)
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

    private func showParts() { body.parts = shown + (showsChevron ? [chevron] : []) }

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

    override var naturalWidth: CGFloat { ChromeDrawing.barFieldSize.width }

    /// For a field in a panel over other apps: one click is enough to type.
    var takesFirstClick: Bool {
        get { (field as? FirstClickField)?.takesFirstClick ?? false }
        set { (field as? FirstClickField)?.takesFirstClick = newValue }
    }

    /// True from the first change made by hand until editing ends.
    private var hasTyped = false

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

    /// The well's fill.
    var wellFill: NSColor {
        get { body.wellFill }
        set { body.wellFill = newValue }
    }

    /// Shows `text`. A field being typed in keeps its text unless `force`; one
    /// that only has the keyboard, as a panel's first field gets it, does not:
    /// the old text would be committed as if it had been typed.
    func show(_ text: String, force: Bool = false) {
        guard force || !(isEditing && hasTyped) else { return }
        hasTyped = false
        guard field.stringValue != text else { return }
        let editor = field.currentEditor() as? NSTextView
        let wasAllSelected = editor.map { $0.selectedRange().length == ($0.string as NSString).length } ?? false
        field.stringValue = text
        editor?.string = text
        if wasAllSelected { editor?.selectAll(nil) }
    }

    func controlTextDidChange(_ obj: Notification) {
        hasTyped = true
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
        hasTyped = false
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
    var wellFill = ChromeDrawing.fieldWell { didSet { needsDisplay = true } }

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
            wellFill.setFill()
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
        body.wordFont = Typography.bar
        body.padding = 7.5
        nameLabel.font = Typography.bar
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
        let label = nameLabel.isHidden ? [] : [PillPart.space(ChromeDrawing.size(of: .text(nameLabel.stringValue), font: Typography.bar).width)]
        body.parts = [.dot(color)] + label + [.barChevron]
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
        label.font = Typography.barLabel
        label.textColor = ChromeDrawing.dimInk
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
    var lineHeight: CGFloat = ChromeDrawing.pillHeight - 12

    override func draw(_ dirtyRect: NSRect) {
        ChromeDrawing.verticalHairline(x: bounds.midX, y: ((bounds.height - lineHeight) / 2).rounded(), height: lineHeight,
                                       scale: window?.backingScaleFactor ?? 2)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
