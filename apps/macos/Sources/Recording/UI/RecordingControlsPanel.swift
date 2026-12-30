import AppKit

/// What can be done with a recording in progress.
enum RecordingControl: CaseIterable {
    case stop, pause, restart, discard

    /// Pause is Resume while the recording is paused.
    func title(isPaused: Bool) -> String {
        switch self {
        case .stop: String(localized: .recordingStop)
        case .pause: isPaused ? String(localized: .recordingResume) : String(localized: .recordingPause)
        case .restart: String(localized: .recordingRestart)
        case .discard: String(localized: .recordingDiscard)
        }
    }

    /// A recording that is starting again can already be ended.
    func isAvailable(in state: RecordingState) -> Bool {
        switch self {
        case .stop, .discard: state.isRunning
        case .pause, .restart: state == .recording || state == .paused
        }
    }

    var place: Icon.Place {
        switch self {
        case .stop, .pause: .controlRing
        case .restart, .discard: .control
        }
    }

    func role(isPaused: Bool) -> Icon.Role {
        switch self {
        case .stop: .controlStop
        case .pause: isPaused ? .controlResume : .controlPause
        case .restart: .restart
        case .discard: .discard
        }
    }
}

/// The small panel beside what is being recorded: a cell to stop it, with the
/// time recorded so far, one for each other control, and an end to move the
/// panel by.
@MainActor
final class RecordingControlsPanel: CapturePanel {
    var onControl: ((RecordingControl) -> Void)?
    /// The panel was dragged to a place of its own.
    var onMove: ((CGPoint) -> Void)?
    let buttons: [RecordingControl: PillButton]
    let grip = PanelGrip()
    /// Over the stop button, which takes its clicks.
    private let label = PassThroughLabel(labelWithString: "")
    /// Only once the microphone has been heard from.
    private(set) var meter: LevelMeterView?
    private let row = ControlsRow()

    var time: String { label.stringValue }

    init() {
        var buttons: [RecordingControl: PillButton] = [:]
        for control in RecordingControl.allCases {
            let button = PillButton(name: control.title(isPaused: false), parts: [], glass: false)
            button.body.worksWhileInactive = true
            button.body.fillShape = { ChromeDrawing.cellShape($0, corners: control == .stop ? .left : []) }
            buttons[control] = button
            row.addSubview(button)
        }
        self.buttons = buttons
        buttons[.stop]?.body.tint = .systemRed
        label.font = Typography.recordingTime
        label.setAccessibilityLabel(String(localized: .recordingRecordedTime))
        row.addSubview(label)
        row.addSubview(grip)
        super.init(content: row)
        for (control, button) in buttons {
            button.onPress = { [weak self] in self?.onControl?(control) }
        }
        grip.onDrag = { [weak self] by in
            guard let self else { return }
            onMove?(CGPoint(x: frame.minX + by.width, y: frame.minY + by.height))
        }
        show(.starting, elapsed: 0)
        setContentSize(size)
    }

    override var size: CGSize { arrange() }

    func show(_ state: RecordingState, elapsed: TimeInterval) {
        let isPaused = state == .paused
        let text = RecordingTime.text(elapsed)
        if time != text { label.stringValue = text }
        label.textColor = isPaused ? .secondaryLabelColor : .systemRed
        for (control, button) in buttons {
            let title = control.title(isPaused: isPaused)
            button.isEnabled = control.isAvailable(in: state)
            var parts = Icon.image(control.role(isPaused: isPaused), title, for: control.place).map { [PillPart.image($0)] } ?? []
            // Room for the time, which has its own font.
            if control == .stop { parts.append(.space(timeWidth)) }
            button.body.parts = parts
            button.body.toolTip = title
            button.body.setAccessibilityLabel(title)
        }
        label.alphaValue = buttons[.stop]?.isEnabled == false ? ChromeDrawing.disabledAlpha : 1
    }

    private var timeWidth: CGFloat { label.intrinsicContentSize.width.rounded(.up) }

    func showMicrophone(level: Float) {
        if meter == nil {
            let meter = LevelMeterView()
            self.meter = meter
            row.addSubview(meter)
        }
        meter?.level = level
    }

    /// Places everything in a row; returns the size it takes.
    @discardableResult
    private func arrange() -> CGSize {
        let height = ChromeDrawing.recordingControlsHeight
        var x: CGFloat = 0, lines: [CGFloat] = []
        for control in RecordingControl.allCases {
            guard let button = buttons[control] else { continue }
            let width = control == .stop ? ChromeDrawing.width(of: button.body.parts) + 2 * ChromeDrawing.recordingStopInset : ChromeDrawing.recordingControlWidth
            button.frame = CGRect(x: x, y: 0, width: width, height: height)
            x += width
            lines.append(x)
        }
        let text = label.intrinsicContentSize
        label.frame = label.frame(forAlignmentRect: CGRect(x: lines[0] - ChromeDrawing.recordingStopInset - timeWidth, y: ((height - text.height) / 2).rounded(),
                                                           width: timeWidth, height: text.height))
        if let meter {
            meter.frame = CGRect(x: x + ChromeDrawing.gap, y: 0, width: LevelMeterView.width, height: height)
            x = meter.frame.maxX + ChromeDrawing.gap
        }
        grip.frame = CGRect(x: x, y: 0, width: ChromeDrawing.recordingGripWidth, height: height)
        row.lines = lines.filter { $0 < x }
        return CGSize(width: grip.frame.maxX, height: height)
    }
}

/// Draws the hairlines between the cells.
@MainActor
private final class ControlsRow: NSView {
    var lines: [CGFloat] = [] { didSet { if lines != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        for x in lines { ChromeDrawing.verticalHairline(x: x, y: 0, height: bounds.height, scale: window?.backingScaleFactor ?? 2) }
    }
}

/// The darker right end of a panel: dragging it moves the panel.
@MainActor
final class PanelGrip: NSView {
    /// How far the pointer went since the last call, on the screen.
    var onDrag: ((CGSize) -> Void)?
    private var last: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) { last = NSEvent.mouseLocation }

    override func mouseUp(with event: NSEvent) { last = nil }

    override func mouseDragged(with event: NSEvent) { drag(to: NSEvent.mouseLocation) }

    func drag(to point: CGPoint) {
        if let last { onDrag?(CGSize(width: point.x - last.x, height: point.y - last.y)) }
        last = point
    }

    override func draw(_ dirtyRect: NSRect) {
        ChromeDrawing.recordingGripFill.setFill()
        ChromeDrawing.cellShape(bounds, corners: .right).fill()
        guard let image = Icon.image(.grip, "", for: .control) else { return }
        ChromeDrawing.draw(image, in: ChromeDrawing.frame(of: image.size, centredOn: CGPoint(x: bounds.midX, y: bounds.midY), scale: window?.backingScaleFactor ?? 2),
                           tint: .tertiaryLabelColor)
    }
}

/// Where the controls go.
enum ControlsPlacement {
    /// Level with `panel`, a little inside the area's right edge; clear of
    /// the panel when the area is narrow, on its other side when the screen
    /// ends there.
    static func cornerFrame(size: CGSize, area: CGRect, screen: CGRect, panel: CGRect) -> CGRect {
        let gap = ChromeDrawing.capturePanelSpacing, inset: CGFloat = 15
        var x = max(area.maxX - inset - size.width, panel.maxX + gap)
        if x + size.width > screen.maxX - gap { x = min(screen.maxX - gap - size.width, panel.minX - gap - size.width) }
        return CGRect(x: x.rounded(), y: (panel.midY - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    /// Below `area` by `gap`; above it when there is no room below; with
    /// `beside`, right of it or left of it when there is none above either;
    /// then on another display; inside its bottom edge when there is no
    /// other display. `screen` and `others` are the parts of the displays
    /// that windows may use.
    static func frame(size: CGSize, area: CGRect, screen: CGRect, others: [CGRect], gap: CGFloat, beside: Bool = false) -> CGRect {
        // A little off the screen's edges.
        let edge = ChromeDrawing.capturePanelSpacing
        let room = screen.insetBy(dx: min(edge, screen.width / 4), dy: min(edge, screen.height / 4))
        let x = min(max((area.midX - size.width / 2).rounded(), room.minX), max(room.maxX - size.width, room.minX))
        func at(_ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: size) }

        let below = area.minY - gap - size.height, above = area.maxY + gap
        if below >= room.minY { return at(min(below, room.maxY - size.height)) }
        if above + size.height <= room.maxY { return at(max(above, room.minY)) }
        if beside {
            let y = min(max((area.midY - size.height / 2).rounded(), room.minY), max(room.maxY - size.height, room.minY))
            let right = area.maxX + gap, left = area.minX - gap - size.width
            if right + size.width <= room.maxX { return CGRect(origin: CGPoint(x: max(right, room.minX), y: y), size: size) }
            if left >= room.minX { return CGRect(origin: CGPoint(x: min(left, room.maxX - size.width), y: y), size: size) }
        }
        if let other = others.first {
            return CGRect(origin: CGPoint(x: (other.midX - size.width / 2).rounded(), y: other.minY + gap), size: size)
        }
        return at(min(max(area.minY, screen.minY) + gap, room.maxY - size.height))
    }
}
