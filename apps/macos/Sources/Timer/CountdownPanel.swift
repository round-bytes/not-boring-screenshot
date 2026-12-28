import AppKit

/// The seconds left, in large digits on glass. A click cancels.
@MainActor
final class CountdownPanel: CapturePanel {
    private let digits: DigitsView
    var onClick: (() -> Void)? {
        get { digits.onClick }
        set { digits.onClick = newValue }
    }

    var text: String {
        get { digits.text }
        set { digits.text = newValue }
    }

    init(name: String = String(localized: .menuSelfTimer)) {
        digits = DigitsView(name: name)
        super.init(content: digits, cornerRadius: ChromeDrawing.countdownCornerRadius)
    }

    func click() { digits.onClick?() }

    /// The panel in the middle of `area`, wholly on `screen`.
    static func frame(over area: CGRect, screen: CGRect) -> CGRect {
        let size = ChromeDrawing.countdownSize
        let x = min(max((area.midX - size.width / 2).rounded(), screen.minX), screen.maxX - size.width)
        let y = min(max((area.midY - size.height / 2).rounded(), screen.minY), screen.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

@MainActor
private final class DigitsView: NSView {
    var onClick: (() -> Void)?
    private let name: String
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            Motion.fadeNextDrawing(of: self)
            needsDisplay = true
            setAccessibilityLabel(String(localized: .timerCountdownLabel(name: name, seconds: text)))
        }
    }

    init(name: String) {
        self.name = name
        super.init(frame: CGRect(origin: .zero, size: ChromeDrawing.countdownSize))
        toolTip = String(localized: .timerCancelHint)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = Typography.countdown
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        // The digits themselves centred, not their line.
        string.draw(at: CGPoint(x: bounds.midX - string.size().width / 2, y: bounds.midY - font.capHeight / 2 + font.descender))
    }
}

/// A thin line just outside the area the timer will capture. Clicks go
/// through it, and through the area.
@MainActor
final class OutlinePanel: NSPanel {
    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = CapturePanel.usualLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        animationBehavior = .none
        contentView = OutlineView()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// `area` with room for the line round it, cut at the screen's edges
    /// (where the line runs just inside instead).
    static func frame(around area: CGRect, screen: CGRect) -> CGRect {
        area.insetBy(dx: -ChromeDrawing.outlineWidth, dy: -ChromeDrawing.outlineWidth).intersection(screen)
    }
}

/// A white line with a dark edge inside and out, to read on any content.
final class OutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let width = MainActor.assumeIsolated { ChromeDrawing.outlineWidth }
        NSColor.black.withAlphaComponent(0.45).setStroke()
        let dark = NSBezierPath(rect: bounds.insetBy(dx: width / 2, dy: width / 2))
        dark.lineWidth = width
        dark.stroke()
        NSColor.white.setStroke()
        let light = NSBezierPath(rect: bounds.insetBy(dx: width / 2, dy: width / 2))
        light.lineWidth = width / 3
        light.stroke()
    }
}
