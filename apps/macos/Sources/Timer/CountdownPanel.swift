import AppKit

/// The seconds left, on a red pill at the top of the screen. A click cancels.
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
        super.init(content: digits, glass: false)
        hasShadow = true
    }

    func click() { digits.onClick?() }

    override var size: CGSize { digits.naturalSize }

    /// The panel of `size` in the middle of the top of `screen`.
    static func frame(size: CGSize, screen: CGRect) -> CGRect {
        let x = min(max((screen.midX - size.width / 2).rounded(), screen.minX), screen.maxX - size.width)
        let y = max(screen.maxY - ChromeDrawing.countdownTop - size.height, screen.minY)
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
        super.init(frame: CGRect(x: 0, y: 0, width: ChromeDrawing.countdownWidth, height: ChromeDrawing.countdownHeight))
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

    private var string: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Typography.countdown, .foregroundColor: NSColor.white])
    }

    var naturalSize: CGSize {
        let digit = NSAttributedString(string: "0", attributes: [.font: Typography.countdown]).size().width
        let more = max(string.size().width - digit, 0)
        return CGSize(width: (ChromeDrawing.countdownWidth + more).rounded(.up), height: ChromeDrawing.countdownHeight)
    }

    /// A ring that is open at the upper left, a short mark in from its top,
    /// and a hand that points at the opening.
    private func clock(around center: CGPoint) -> NSBezierPath {
        let path = NSBezierPath(), radius = (ChromeDrawing.countdownGlyphSide - ChromeDrawing.countdownGlyphLine) / 2
        path.lineWidth = ChromeDrawing.countdownGlyphLine
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: CGPoint(x: center.x, y: center.y + radius * 0.71))
        path.line(to: CGPoint(x: center.x, y: center.y + radius))
        path.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 142, clockwise: true)
        path.move(to: CGPoint(x: center.x + 0.4, y: center.y - 0.4))
        path.line(to: CGPoint(x: center.x - 5.4, y: center.y + 3.4))
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        func pill(_ inset: CGFloat) -> NSBezierPath {
            let rect = bounds.insetBy(dx: inset, dy: inset)
            return NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        }
        ChromeDrawing.countdownEdge.setFill()
        pill(0).fill()
        ChromeDrawing.countdownRim.setFill()
        pill(0.5).fill()
        ChromeDrawing.countdownFill.setFill()
        pill(2).fill()
        ChromeDrawing.countdownGlyphInk.setStroke()
        clock(around: CGPoint(x: ChromeDrawing.countdownGlyphCenter, y: bounds.midY)).stroke()
        // The digits themselves centred, not their line.
        let font = Typography.countdown
        string.draw(at: CGPoint(x: ChromeDrawing.countdownDigitsX, y: bounds.midY - font.capHeight / 2 + font.descender))
    }
}
