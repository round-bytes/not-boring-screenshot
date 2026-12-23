import AppKit

/// The loupe's geometry: which pixels it shows and where it goes.
enum Magnifier {
    /// Pixels across, odd so one is in the middle.
    static let pixels = 15
    static let diameter: CGFloat = 120
    /// Between the pointer and the loupe.
    static let distance: CGFloat = 20
    static let labelHeight: CGFloat = 20, labelGap: CGFloat = 6
    static let size = CGSize(width: diameter, height: diameter + labelGap + labelHeight)

    /// The square of `pixels` a side whose middle one is under `p`, in the
    /// image's pixels; `p` is in points from the display's top left.
    static func sourceRect(around p: CGPoint, scale: CGFloat, pixels: Int) -> CGRect {
        CGRect(x: (p.x * scale).rounded(.down) - CGFloat(pixels / 2), y: (p.y * scale).rounded(.down) - CGFloat(pixels / 2),
               width: CGFloat(pixels), height: CGFloat(pixels))
    }

    /// Right of and below the pointer (y up), on the other side near an edge
    /// or where it would cover `other`.
    static func frame(beside p: CGPoint, in bounds: CGRect, avoiding other: CGRect? = nil) -> CGRect {
        let right = p.x + distance, left = p.x - distance - size.width
        let below = p.y - distance - size.height, above = p.y + distance
        let places = [(right, below), (left, below), (right, above), (left, above)]
            .map { CGRect(origin: CGPoint(x: $0.0.rounded(), y: $0.1.rounded()), size: size) }
            .filter(bounds.contains)
        return places.first { place in other.map { !place.intersects($0) } ?? true } ?? places.first
            ?? CGRect(origin: CGPoint(x: right, y: below), size: size)
    }
}

/// A round loupe with the pixels round the pointer enlarged, the pointer's
/// own one outlined, and its position underneath.
@MainActor
final class MagnifierView: NSView {
    private var image: CGImage?
    private var source = CGRect.zero
    private var label = ""

    init() {
        super.init(frame: CGRect(origin: .zero, size: Magnifier.size))
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `p` in points from the display's top left; `scale` the image's pixels per point.
    func show(_ image: CGImage, at p: CGPoint, scale: CGFloat, label: String) {
        self.image = image
        self.label = label
        source = Magnifier.sourceRect(around: p, scale: scale, pixels: Magnifier.pixels)
        isHidden = false
        needsDisplay = true
    }

    func hide() {
        isHidden = true
        image = nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        let circle = CGRect(x: 0, y: bounds.maxY - Magnifier.diameter, width: Magnifier.diameter, height: Magnifier.diameter)
        let side = Magnifier.diameter / CGFloat(Magnifier.pixels)
        context.saveGState()
        context.addEllipse(in: circle.insetBy(dx: 1, dy: 1))
        context.clip()
        // Past the display's edge there is nothing to show.
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(circle)
        let there = source.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !there.isEmpty, let piece = image.cropping(to: there) {
            context.interpolationQuality = .none
            context.draw(piece, in: CGRect(x: circle.minX + (there.minX - source.minX) * side,
                                           y: circle.maxY - (there.maxY - source.minY) * side,
                                           width: there.width * side, height: there.height * side))
        }
        context.restoreGState()

        let centre = CGRect(x: circle.midX - side / 2, y: circle.midY - side / 2, width: side, height: side)
        stroke(NSBezierPath(rect: centre.insetBy(dx: -1, dy: -1)))
        stroke(NSBezierPath(ovalIn: circle.insetBy(dx: 1.5, dy: 1.5)))
        drawLabel()
    }

    /// White inside a dark edge, to read on any pixels.
    private func stroke(_ path: NSBezierPath) {
        path.lineWidth = 3
        NSColor.black.withAlphaComponent(0.5).setStroke()
        path.stroke()
        path.lineWidth = 1.5
        NSColor.white.setStroke()
        path.stroke()
    }

    private func drawLabel() {
        let font = Typography.toolbarDigits
        let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: NSColor.white])
        let width = min(text.size().width.rounded(.up) + 16, bounds.width)
        let capsule = CGRect(x: ((bounds.width - width) / 2).rounded(), y: 0, width: width, height: Magnifier.labelHeight)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2).fill()
        text.draw(at: CGPoint(x: capsule.midX - text.size().width / 2, y: capsule.midY - font.capHeight / 2 + font.descender))
    }
}
