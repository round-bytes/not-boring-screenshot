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

/// The round question mark at the area's edge: how a scrolling capture is done.
@MainActor
final class ScrollingHelpPanel: CapturePanel {
    static let side: CGFloat = 20
    let button: PillButton

    init() {
        let title = String(localized: .scrollingHelp)
        button = PillButton(name: title, parts: [Icon.image(.help, title, for: .boxed).map(PillPart.image)].compactMap { $0 }, glass: false, cornerRadius: Self.side / 2)
        button.fixedWidth = Self.side
        button.body.solid = .light
        button.body.worksWhileInactive = true
        button.body.toolTip = title
        button.frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        super.init(content: button, glass: false)
        hasShadow = true
    }
}

/// The buttons beside the area, each a pill by itself, and under them a line
/// that says what to do, only while there is something to say.
@MainActor
final class ScrollingPanel: CapturePanel {
    /// Between the line's ends and its words.
    static let inset = ChromeDrawing.noticeInset
    /// Return presses it.
    let action: PillButton
    /// While it goes on only: before that Esc leaves.
    let cancel: PillButton?
    /// Before the capture only.
    let autoScroll: CheckPill?
    private let line = LabelPill(text: "")
    private let note: Pill
    private let row = NSView()
    /// What needs no saying: the buttons are enough.
    private let usual: Set<String>

    /// Before the capture.
    static func start() -> ScrollingPanel {
        let title = String(localized: .scrollingStartCapture), line = String(localized: .scrollingSelectArea)
        return ScrollingPanel(action: pill(title, Icon.image(.modeScrolling, title, for: .floating), .light), cancel: nil,
                              autoScroll: CheckPill(name: String(localized: .scrollingAutoScroll), glass: false), usual: [line], widest: [])
    }

    /// While it goes on.
    static func controls() -> ScrollingPanel {
        let done = String(localized: .commonDone), cancel = String(localized: .commonCancel)
        let lines = ScrollingHint.allCases.map(\.line) + AutoScroller.State.allCases.compactMap(\.line)
        return ScrollingPanel(action: pill(done, Icon.image(.done, done, for: .floating), .light), cancel: pill(cancel, Icon.image(.close, cancel, for: .floating).map(fainter), .dark),
                              autoScroll: nil, usual: [ScrollingHint.scroll.line] + [AutoScroller.State.scrolling.line].compactMap { $0 }, widest: lines)
    }

    private static func pill(_ title: String, _ glyph: NSImage?, _ solid: PillBody.Solid) -> PillButton {
        let glyph = glyph.map { PillPart.image(Icon.centred($0, side: ChromeDrawing.floatingPillGlyphSide)) }
        // The words end a little further from the edge than the glyph begins.
        let pill = PillButton(name: title, parts: [glyph, .text(title), .space(-1)].compactMap { $0 }, glass: false, cornerRadius: ChromeDrawing.floatingPillHeight / 2)
        float(pill.body, solid)
        return pill
    }

    private static func fainter(_ glyph: NSImage) -> NSImage {
        let faint = NSImage(size: glyph.size, flipped: false) { rect in
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: ChromeDrawing.floatingCancelAlpha)
            return true
        }
        faint.isTemplate = true
        return faint
    }

    private static func float(_ body: PillBody, _ solid: PillBody.Solid) {
        body.solid = solid
        body.wordFont = Typography.floatingPill
        body.padding = ChromeDrawing.floatingPillPadding
        body.worksWhileInactive = true
    }

    /// Wide enough for the longest of `widest`: a panel that changed its size
    /// with each would jump about.
    private init(action: PillButton, cancel: PillButton?, autoScroll: CheckPill?, usual: [String], widest: [String]) {
        (self.action, self.cancel, self.autoScroll, self.usual) = (action, cancel, autoScroll, Set(usual))
        line.label.font = Typography.toolbarSecondary
        line.label.textColor = PillBody.Solid.dark.ink
        line.label.alignment = .center
        note = Pill(content: line, cornerRadius: ChromeDrawing.scrollingLineHeight / 2, fill: PillBody.Solid.dark.fill, edge: .clear)
        note.isHidden = true
        if let autoScroll {
            Self.float(autoScroll.body, .dark)
            autoScroll.body.cornerRadius = ChromeDrawing.floatingPillHeight / 2
        }
        var most: CGFloat = 0
        for text in widest {
            line.label.stringValue = text
            most = max(most, line.naturalWidth)
        }
        line.label.stringValue = usual.first ?? ""
        let gap = ChromeDrawing.floatingPillSpacing, height = ChromeDrawing.floatingPillHeight
        // Start Capture is in the middle, with the switch beside it.
        let sides = autoScroll.map { 2 * ($0.naturalWidth + gap) } ?? 0, both = cancel.map { $0.naturalWidth + gap } ?? 0
        let buttons = action.naturalWidth + both + sides, width = max(buttons, most > 0 ? most + 2 * Self.inset : 0).rounded(.up)
        let under = widest.isEmpty ? 0 : ChromeDrawing.scrollingLineHeight + ChromeDrawing.capturePanelSpacing
        row.frame.size = CGSize(width: width, height: height + under)
        ([note, action] + [cancel, autoScroll].compactMap { $0 }).forEach(row.addSubview)
        super.init(content: row, glass: false)
        hasShadow = true
        var x = ((width - buttons) / 2).rounded() + sides / 2
        for button in [cancel, action, autoScroll].compactMap({ $0 as Pill? }) {
            button.frame = CGRect(x: x, y: under, width: button.naturalWidth, height: height)
            x = button.frame.maxX + gap
        }
        placeLine()
    }

    var text: String {
        get { line.label.stringValue }
        set {
            guard text != newValue else { return }
            line.label.stringValue = newValue
            placeLine()
        }
    }

    /// Whether the line shows.
    var saysSomething: Bool { !note.isHidden }

    var textWidth: CGFloat { line.naturalWidth }

    /// The key that presses the action, in its tooltip.
    var key: String? { didSet { action.body.toolTip = key.map { "\(action.name) (\($0))" } ?? action.name } }

    /// In pixels, for VoiceOver; nothing is said for 0.
    var length = 0 {
        didSet {
            guard length != oldValue else { return }
            lengthText = length > 0 ? "\(length.formatted()) px" : ""
            action.body.setAccessibilityHelp(lengthText)
        }
    }
    private(set) var lengthText = ""

    private func placeLine() {
        let width = min((line.naturalWidth + 2 * Self.inset).rounded(.up), max(row.frame.width, 1))
        note.frame = CGRect(x: ((row.frame.width - width) / 2).rounded(), y: 0, width: width, height: ChromeDrawing.scrollingLineHeight)
        let isHidden = text.isEmpty || usual.contains(text)
        if note.isHidden != isHidden { note.isHidden = isHidden }
        // The shadow follows what is drawn.
        invalidateShadow()
    }
}
