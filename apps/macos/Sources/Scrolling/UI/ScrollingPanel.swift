import AppKit

extension ScrollingHint {
    var line: String {
        switch self {
        case .scroll: "Scroll slowly. Press Done when you reach the end."
        case .lost: "Lost track. Scroll back a little."
        case .uncertain: "Nothing to line up here. Keep scrolling slowly."
        case .stuck: "Can't line this part up. Pause any video, or press Done."
        case .full: "This is the longest capture the app can keep."
        }
    }

    /// Often over with the next frame.
    var isPassing: Bool { self == .lost || self == .uncertain }
}

/// The small panel beside the area: one line that says what to do, and under
/// it the two buttons.
@MainActor
final class ScrollingPanel: CapturePanel {
    /// Between its edges and what is in it.
    static let inset = ChromeDrawing.noticeInset
    /// Return presses it.
    let action: PillButton
    let cancel = PillButton(name: "Cancel", parts: [.text("Cancel")], glass: false)
    private let line = LabelPill(text: "")
    private let count = LabelPill(text: "")
    private let row = NSView()

    /// Before the capture.
    static func start() -> ScrollingPanel {
        let line = "Select the area that scrolls, then start."
        let panel = ScrollingPanel(action: "Start Capture", lines: [line])
        panel.text = line
        return panel
    }

    /// While it goes on.
    static func controls() -> ScrollingPanel {
        let panel = ScrollingPanel(action: "Done", lines: ScrollingHint.allCases.map(\.line))
        panel.text = ScrollingHint.scroll.line
        return panel
    }

    /// Wide enough for the longest of `lines`: a panel that changed its size
    /// with each would jump about.
    private init(action title: String, lines: [String]) {
        action = PillButton(name: title, parts: [.text(title)], accent: true, glass: false)
        line.label.font = Typography.toolbarSecondary
        count.label.font = Typography.toolbarDigits
        count.label.textColor = .secondaryLabelColor
        count.label.setAccessibilityLabel("Length")
        var widest: CGFloat = 0
        for text in lines {
            line.label.stringValue = text
            widest = max(widest, line.naturalWidth)
        }
        row.frame.size = CGSize(width: widest + 2 * Self.inset, height: ChromeDrawing.capturePanelHeight)
        [line, count, action, cancel].forEach(row.addSubview)
        super.init(content: row)
        for button in [action, cancel] { button.body.worksWhileInactive = true }
        arrange()
    }

    var text: String {
        get { line.label.stringValue }
        set { if text != newValue { line.label.stringValue = newValue } }
    }

    var textWidth: CGFloat { line.naturalWidth }

    /// The key that presses the action, shown on it.
    var key: String? {
        didSet {
            action.body.parts = [.text(action.name)] + (key.map { [.text($0)] } ?? [])
            action.body.toolTip = key.map { "\(action.name) (\($0))" } ?? action.name
            arrange()
        }
    }

    /// In pixels; nothing is shown for 0.
    var length = 0 { didSet { if length != oldValue { count.label.stringValue = length > 0 ? "\(length.formatted()) px" : "" } } }
    var lengthText: String { count.label.stringValue }

    private func arrange() {
        let bounds = CGRect(origin: .zero, size: row.frame.size).insetBy(dx: Self.inset, dy: 0), height = ChromeDrawing.pillHeight
        let bottom = ChromeDrawing.capturePanelSpacing
        var x = bounds.maxX
        for button in [action, cancel] {
            x -= button.naturalWidth
            button.frame = CGRect(x: x, y: bottom, width: button.naturalWidth, height: height)
        }
        count.frame = CGRect(x: bounds.minX, y: bottom, width: max(x - bounds.minX, 0), height: height)
        line.frame = CGRect(x: bounds.minX, y: bottom + height, width: bounds.width, height: row.frame.height - 2 * bottom - height + 4)
    }
}
