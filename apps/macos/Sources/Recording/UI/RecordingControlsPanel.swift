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

    func role(isPaused: Bool) -> Icon.Role {
        switch self {
        case .stop: .stop
        case .pause: isPaused ? .play : .pause
        case .restart: .restart
        case .discard: .discard
        }
    }
}

/// The small panel beside what is being recorded: its controls and the time
/// recorded so far.
@MainActor
final class RecordingControlsPanel: CapturePanel {
    var onControl: ((RecordingControl) -> Void)?
    let buttons: [RecordingControl: PillButton]
    private let label = LabelPill(text: "")
    /// Only once the microphone has been heard from.
    private(set) var meter: LevelMeterView?
    private let row = NSView()

    var time: String { label.label.stringValue }

    init() {
        var buttons: [RecordingControl: PillButton] = [:]
        for control in RecordingControl.allCases {
            let button = PillButton(name: control.title(isPaused: false), parts: [], accent: control == .stop, square: true, glass: false)
            button.body.worksWhileInactive = true
            buttons[control] = button
            row.addSubview(button)
        }
        self.buttons = buttons
        label.label.font = Typography.recordingTime
        row.addSubview(label)
        super.init(content: row)
        for (control, button) in buttons {
            button.onPress = { [weak self] in self?.onControl?(control) }
        }
        show(.starting, elapsed: 0)
        setContentSize(size)
    }

    override var size: CGSize { arrange() }

    func show(_ state: RecordingState, elapsed: TimeInterval) {
        let isPaused = state == .paused
        for (control, button) in buttons {
            let title = control.title(isPaused: isPaused)
            button.isEnabled = control.isAvailable(in: state)
            guard button.body.toolTip != title || button.body.parts.isEmpty else { continue }
            button.body.parts = Icon.image(control.role(isPaused: isPaused), title).map { [.image($0)] } ?? []
            button.body.toolTip = title
            button.body.setAccessibilityLabel(title)
        }
        let text = RecordingTime.text(elapsed)
        if time != text { label.label.stringValue = text }
        label.label.textColor = isPaused ? .secondaryLabelColor : .labelColor
        label.label.setAccessibilityLabel(String(localized: .recordingRecordedTime))
    }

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
        let inset = ChromeDrawing.capturePanelInset
        var x = inset
        for control in RecordingControl.allCases {
            guard let button = buttons[control] else { continue }
            button.frame = CGRect(x: x, y: inset, width: button.naturalWidth, height: ChromeDrawing.pillHeight)
            x += button.naturalWidth + (control == .stop ? ChromeDrawing.gap : 0)
        }
        x += ChromeDrawing.gap
        label.frame = CGRect(x: x, y: inset, width: label.naturalWidth, height: ChromeDrawing.pillHeight)
        var end = label.frame.maxX
        if let meter {
            meter.frame = CGRect(x: end + ChromeDrawing.gap, y: inset, width: LevelMeterView.width, height: ChromeDrawing.pillHeight)
            end = meter.frame.maxX
        }
        return CGSize(width: end + inset * 2, height: ChromeDrawing.pillHeight + inset * 2)
    }
}

/// Where the controls go.
enum ControlsPlacement {
    /// Below `area` by `gap`; above it when there is no room below; on
    /// another display when there is none above either; inside its bottom edge
    /// when there is no other display. `screen` and `others` are the parts
    /// of the displays that windows may use.
    static func frame(size: CGSize, area: CGRect, screen: CGRect, others: [CGRect], gap: CGFloat) -> CGRect {
        // A little off the screen's edges.
        let edge = ChromeDrawing.capturePanelSpacing
        let room = screen.insetBy(dx: min(edge, screen.width / 4), dy: min(edge, screen.height / 4))
        let x = min(max((area.midX - size.width / 2).rounded(), room.minX), max(room.maxX - size.width, room.minX))
        func at(_ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: size) }

        let below = area.minY - gap - size.height, above = area.maxY + gap
        if below >= room.minY { return at(min(below, room.maxY - size.height)) }
        if above + size.height <= room.maxY { return at(max(above, room.minY)) }
        if let other = others.first {
            return CGRect(origin: CGPoint(x: (other.midX - size.width / 2).rounded(), y: other.minY + gap), size: size)
        }
        return at(min(max(area.minY, screen.minY) + gap, room.maxY - size.height))
    }
}
