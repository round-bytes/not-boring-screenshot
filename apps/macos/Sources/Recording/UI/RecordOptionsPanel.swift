import AppKit

/// The record bar's upper panel, a grid of two rows. Above: the options
/// menu, the selection's size and the aspect menu. Below: what goes into the
/// recording, one toggle a cell.
@MainActor
final class RecordOptionsPanel: CapturePanel {
    /// Opens the menu with what has no cell of its own.
    let options = MenuPill(name: String(localized: .recordingOptions), glass: false)
    /// The selection's size: the fields, the whole-screen button and the aspect menu.
    let sizeControls: SizeControls
    let microphone = GridToggle(name: String(localized: .settingsRecordingMicrophone), role: .microphone)
    let computerAudio = GridToggle(name: String(localized: .recordingComputerAudio), role: .computerAudio)
    let camera = GridToggle(name: String(localized: .permissionCamera), role: .camera)
    let clicks = GridToggle(name: String(localized: .recordingClicks), role: .clicks)
    let keystrokes = GridToggle(name: String(localized: .permissionKeystrokes), role: .keystrokes)

    /// Left to right.
    var toggles: [GridToggle] { [microphone, computerAudio, camera, clicks, keystrokes] }

    init() {
        let size = SizeControls(style: .cell)
        sizeControls = size
        let grid = OptionsGrid()
        grid.frame.size = RecordBar.panelSize
        super.init(content: grid)
        let cell = ChromeDrawing.recordCellWidth, row = ChromeDrawing.recordRowHeight, width = ChromeDrawing.recordBarWidth
        options.frame = CGRect(x: 0, y: row, width: cell, height: row)
        size.aspect.frame = CGRect(x: width - cell, y: row, width: cell, height: row)
        for (pill, corner) in [(options, PanelCorners.topLeft), (size.aspect, .topRight)] {
            pill.body.fillShape = { ChromeDrawing.cellShape($0, corners: corner) }
        }
        options.showsChevron = false
        options.shown = Icon.image(.recordingOptions, String(localized: .recordingOptions), for: ChromeDrawing.recordCellGlyph).map { [.image($0)] } ?? []
        options.body.worksWhileInactive = true
        for (index, toggle) in toggles.enumerated() {
            toggle.frame = CGRect(x: CGFloat(index) * cell, y: 0, width: cell, height: row)
        }
        microphone.corners = .bottomLeft
        keystrokes.corners = .bottomRight
        arrangeSize(in: CGRect(x: cell, y: row, width: width - 2 * cell, height: row))
        ([options, size.width, size.times, size.height, size.expand, size.aspect] + toggles).forEach(grid.addSubview)
    }

    /// The fields, the × between them and the whole-screen button after
    /// them, centred in `area`.
    private func arrangeSize(in area: CGRect) {
        let size = sizeControls
        let field = ChromeDrawing.sizeFieldWidth, box = ChromeDrawing.sizeBoxSide, height = ChromeDrawing.pillHeight, between = ChromeDrawing.recordTimesGap
        let group = 2 * field + between + ChromeDrawing.recordBoxGap + box
        var x = (area.midX - group / 2).rounded()
        let y = (area.midY - height / 2).rounded(), wellY = (area.midY - ChromeDrawing.fieldWellHeight / 2).rounded()
        size.width.frame = CGRect(x: x, y: wellY, width: field, height: ChromeDrawing.fieldWellHeight)
        x += field
        let times = size.times.naturalWidth
        size.times.frame = CGRect(x: (x + (between - times) / 2).rounded(), y: y, width: times, height: height)
        x += between
        size.height.frame = CGRect(x: x, y: wellY, width: field, height: ChromeDrawing.fieldWellHeight)
        x += field + ChromeDrawing.recordBoxGap
        // The button is larger than the square drawn in it.
        size.expand.frame = CGRect(x: x - (height - box) / 2, y: y, width: height, height: height)
    }

    /// For typing a size.
    override var canBecomeKey: Bool { true }

    /// Clicking back into the overlay ends the typing, before the click acts.
    override func resignKey() {
        sizeControls.endEditing()
        super.resignKey()
    }

    override func keyDown(with event: NSEvent) {
        if sizeControls.onKey?(event) != true { super.keyDown(with: event) }
    }
}

/// Draws the hairlines between the grid's cells and rows.
@MainActor
private final class OptionsGrid: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let scale = window?.backingScaleFactor ?? 2
        let cell = ChromeDrawing.recordCellWidth, row = ChromeDrawing.recordRowHeight, width = ChromeDrawing.recordBarWidth
        ChromeDrawing.horizontalHairline(y: row, x: 0, width: width, scale: scale)
        // Above, after the options and before the aspect; below, between the toggles.
        for x in [cell, width - cell] { ChromeDrawing.verticalHairline(x: x, y: row, height: row, scale: scale) }
        for x in stride(from: cell, to: width, by: cell) { ChromeDrawing.verticalHairline(x: x, y: 0, height: row, scale: scale) }
    }
}

/// A cell of the grid that is on or off: its glyph alone, in the accent
/// colour while it is on.
@MainActor
final class GridToggle: RecordCell {
    let name: String
    private let role: Icon.Role
    var isOn = false {
        didSet {
            show()
            lookChanged(isOn != oldValue)
        }
    }
    /// The right button, or a click with Control: the menu of what it uses.
    var onSecondaryPress: (() -> Void)?

    init(name: String, role: Icon.Role) {
        self.name = name
        self.role = role
        super.init(name: name)
        setAccessibilityRole(.checkBox)
        show()
    }

    private func show() {
        toolTip = String(localized: .recordingToggleState(name: name, state: isOn ? String(localized: .commonOn) : String(localized: .commonOff)))
        setAccessibilityValue(isOn ? 1 : 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let image = Icon.image(role, name, for: ChromeDrawing.recordCellGlyph) else { return }
        ChromeDrawing.draw(image, in: ChromeDrawing.frame(of: image.size, centredOn: CGPoint(x: bounds.midX, y: bounds.midY), scale: scale),
                           tint: isOn ? .controlAccentColor : .secondaryLabelColor)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let onSecondaryPress else { return super.rightMouseDown(with: event) }
        onSecondaryPress()
    }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.control), let onSecondaryPress else { return super.mouseDown(with: event) }
        onSecondaryPress()
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let onSecondaryPress else { return super.accessibilityPerformShowMenu() }
        onSecondaryPress()
        return true
    }
}
