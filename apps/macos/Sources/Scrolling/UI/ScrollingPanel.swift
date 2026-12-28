import AppKit

extension ScrollingHint {
    var line: String {
        switch self {
        case .scroll: String(localized: .scrollingHintScroll)
        case .lost: String(localized: .scrollingHintLost)
        case .uncertain: String(localized: .scrollingHintUncertain)
        case .stuck: String(localized: .scrollingHintStuck)
        case .full: String(localized: .scrollingHintFull)
        }
    }

    /// Often over with the next frame.
    var isPassing: Bool { self == .lost || self == .uncertain }
}

extension AutoScroller.State {
    /// What to do now, instead of scrolling; nil when that is all there is.
    var line: String? {
        switch self {
        case .off: nil
        case .scrolling: String(localized: .scrollingAuto)
        case .pointerOutside: String(localized: .scrollingPointerOutside)
        case .ended: String(localized: .scrollingEnded)
        }
    }
}

/// The small panel beside the area: one line that says what to do, and under
/// it the two buttons.
@MainActor
final class ScrollingPanel: CapturePanel {
    /// Between its edges and what is in it.
    static let inset = ChromeDrawing.noticeInset
    /// Return presses it.
    let action: PillButton
    let cancel = PillButton(name: String(localized: .commonCancel), parts: [.text(String(localized: .commonCancel))], glass: false)
    /// Before the capture only.
    let autoScroll: CheckPill?
    private let line = LabelPill(text: "")
    private let count = LabelPill(text: "")
    private let row = NSView()
    private let widest: CGFloat

    /// Before the capture.
    static func start() -> ScrollingPanel {
        let line = String(localized: .scrollingSelectArea)
        let panel = ScrollingPanel(action: String(localized: .scrollingStartCapture), lines: [line], autoScroll: CheckPill(name: String(localized: .scrollingAutoScroll), glass: false))
        panel.text = line
        return panel
    }

    /// While it goes on.
    static func controls() -> ScrollingPanel {
        let panel = ScrollingPanel(action: String(localized: .commonDone), lines: ScrollingHint.allCases.map(\.line) + AutoScroller.State.allCases.compactMap(\.line))
        panel.text = ScrollingHint.scroll.line
        return panel
    }

    /// Wide enough for the longest of `lines`: a panel that changed its size
    /// with each would jump about.
    private init(action title: String, lines: [String], autoScroll: CheckPill? = nil) {
        self.autoScroll = autoScroll
        action = PillButton(name: title, parts: [.text(title)], accent: true, glass: false)
        line.label.font = Typography.toolbarSecondary
        count.label.font = Typography.toolbarDigits
        count.label.textColor = .secondaryLabelColor
        count.label.setAccessibilityLabel(String(localized: .scrollingLength))
        var widest: CGFloat = 0
        for text in lines {
            line.label.stringValue = text
            widest = max(widest, line.naturalWidth)
        }
        self.widest = widest
        row.frame.size = CGSize(width: widest + 2 * Self.inset, height: ChromeDrawing.capturePanelHeight)
        ([line, count, action, cancel] + [autoScroll].compactMap { $0 }).forEach(row.addSubview)
        super.init(content: row)
        for body in [action.body, cancel.body, autoScroll?.body] { body?.worksWhileInactive = true }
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
        let size = CGSize(width: naturalWidth, height: ChromeDrawing.capturePanelHeight)
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: Self.inset, dy: 0), height = ChromeDrawing.pillHeight
        let bottom = ChromeDrawing.capturePanelSpacing
        var x = bounds.maxX
        for button in [action, cancel] {
            x -= button.naturalWidth
            button.frame = CGRect(x: x, y: bottom, width: button.naturalWidth, height: height)
        }
        count.frame = CGRect(x: bounds.minX, y: bottom, width: max(x - bounds.minX, 0), height: height)
        line.frame = CGRect(x: bounds.minX, y: bottom + height, width: bounds.width, height: size.height - 2 * bottom - height + 4)
        // Its box is in line with the text above it.
        if let autoScroll {
            autoScroll.frame = CGRect(x: bounds.minX - autoScroll.body.padding, y: bottom, width: autoScroll.naturalWidth, height: height)
        }
        if size != frame.size { setContentSize(size) }
    }

    /// With the switch it is wider for a long key: the switch keeps its place
    /// beside the buttons.
    private var naturalWidth: CGFloat {
        let buttons = autoScroll.map { $0.naturalWidth - $0.body.padding + action.naturalWidth + cancel.naturalWidth } ?? 0
        return max(widest, buttons) + 2 * Self.inset
    }
}
