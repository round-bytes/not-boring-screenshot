import AppKit

/// A surface the picker is dragged on: the position, as fractions of the
/// width and of the height from the top, is reported while dragging and
/// once more, final, when the button is released.
@MainActor
class ColorTrack: NSView {
    var position = CGPoint.zero {
        didSet { needsDisplay = true }
    }
    var onDrag: ((CGPoint) -> Void)?
    var onRelease: (() -> Void)?

    init(label: String) {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { drag(to: event) }
    override func mouseDragged(with event: NSEvent) { drag(to: event) }
    override func mouseUp(with event: NSEvent) { onRelease?() }

    private func drag(to event: NSEvent) {
        move(to: convert(event.locationInWindow, from: nil))
    }

    /// As a drag to `point`, in the view's coordinates.
    func move(to point: CGPoint) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        position = CGPoint(x: min(max(point.x / bounds.width, 0), 1), y: min(max(point.y / bounds.height, 0), 1))
        onDrag?(position)
    }

    func drawKnob(at centre: CGPoint) {
        let ring = NSBezierPath(ovalIn: NSRect(x: centre.x - 6, y: centre.y - 6, width: 12, height: 12))
        ring.lineWidth = 3
        NSColor.black.withAlphaComponent(0.35).setStroke()
        ring.stroke()
        ring.lineWidth = 1.5
        NSColor.white.setStroke()
        ring.stroke()
    }
}

/// Saturation across and brightness up, of one hue.
final class SaturationSquare: ColorTrack {
    var hue: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).addClip()
        NSGradient(starting: .white, ending: NSColor(colorSpace: .sRGB, hue: hue, saturation: 1, brightness: 1, alpha: 1))?
            .draw(in: bounds, angle: 0)
        NSGradient(starting: .clear, ending: .black)?.draw(in: bounds, angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        // Outside the clip, so the knob is whole in a corner.
        drawKnob(at: CGPoint(x: position.x * bounds.width, y: position.y * bounds.height))
    }
}

/// A bar of hues, or of one colour from clear to solid.
final class ColorBar: ColorTrack {
    enum Content { case hues, opacity(NSColor) }

    var content = Content.hues {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let bar = bounds.insetBy(dx: 0, dy: 2)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).addClip()
        switch content {
        case .hues:
            NSGradient(colors: (0...6).map { NSColor(colorSpace: .sRGB, hue: CGFloat($0) / 6, saturation: 1, brightness: 1, alpha: 1) })?
                .draw(in: bar, angle: 0)
        case .opacity(let color):
            drawCheckerboard(in: bar)
            NSGradient(starting: color.withAlphaComponent(0), ending: color.withAlphaComponent(1))?.draw(in: bar, angle: 0)
        }
        NSGraphicsContext.restoreGraphicsState()
        drawKnob(at: CGPoint(x: 6 + position.x * (bounds.width - 12), y: bounds.midY))
    }

    private func drawCheckerboard(in rect: NSRect) {
        NSColor.white.setFill()
        rect.fill()
        NSColor(white: 0.8, alpha: 1).setFill()
        let side = rect.height / 2
        for column in 0..<Int((rect.width / side).rounded(.up)) {
            NSRect(x: rect.minX + CGFloat(column) * side, y: rect.minY + CGFloat(column % 2) * side, width: side, height: side).fill()
        }
    }
}
