import AppKit

/// The magnifier's geometry: what it shows and where it goes.
enum Magnifier {
    /// Points of the screen across, odd so that one is in the middle, and how
    /// large each is drawn.
    static let points = 19
    static let zoom: CGFloat = 7
    /// Between the pointer and the magnifier.
    static let distance: CGFloat = 20
    static let cornerRadius: CGFloat = 9
    static let borderWidth: CGFloat = 2
    static let border = NSColor.black.withAlphaComponent(0.5)
    static let bars = NSColor.black.withAlphaComponent(0.41)
    static let size = CGSize(width: CGFloat(points) * zoom, height: CGFloat(points) * zoom)

    /// The square of `points` a side whose middle one starts at the pixel
    /// under `p`, in the image's pixels; `p` is in points from the display's
    /// top left.
    static func sourceRect(around p: CGPoint, scale: CGFloat) -> CGRect {
        let before = CGFloat(points / 2) * scale, side = CGFloat(points) * scale
        return CGRect(x: (p.x * scale).rounded(.down) - before, y: (p.y * scale).rounded(.down) - before, width: side, height: side)
    }

    /// Right of and below the pointer (y up), on the other side near an edge.
    static func frame(beside p: CGPoint, in bounds: CGRect) -> CGRect {
        let right = p.x + distance, left = p.x - distance - size.width
        let below = p.y - distance - size.height, above = p.y + distance
        return [(right, below), (left, below), (right, above), (left, above)]
            .map { CGRect(origin: CGPoint(x: $0.0.rounded(), y: $0.1.rounded()), size: size) }
            .first(where: bounds.contains)
            ?? CGRect(origin: CGPoint(x: right, y: below), size: size)
    }
}

/// A rounded square with the pixels round the pointer enlarged, and a bar
/// across and one down that leave the pointer's own point clear.
@MainActor
final class MagnifierView: NSView {
    private var image: CGImage?
    private var source = CGRect.zero

    init() {
        super.init(frame: CGRect(origin: .zero, size: Magnifier.size))
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `p` in points from the display's top left; `scale` the image's pixels per point.
    func show(_ image: CGImage, at p: CGPoint, scale: CGFloat) {
        self.image = image
        source = Magnifier.sourceRect(around: p, scale: scale)
        isHidden = false
        needsDisplay = true
    }

    func hide() {
        isHidden = true
        image = nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, source.width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let side = bounds.width / source.width
        context.saveGState()
        NSBezierPath(roundedRect: bounds, xRadius: Magnifier.cornerRadius, yRadius: Magnifier.cornerRadius).addClip()
        // Past the display's edge there is nothing to show.
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(bounds)
        let there = source.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !there.isEmpty, let piece = image.cropping(to: there) {
            context.interpolationQuality = .none
            context.draw(piece, in: CGRect(x: (there.minX - source.minX) * side, y: bounds.maxY - (there.maxY - source.minY) * side,
                                           width: there.width * side, height: there.height * side))
        }
        let middle = CGRect(origin: .zero, size: Magnifier.size).insetBy(dx: (Magnifier.size.width - Magnifier.zoom) / 2, dy: (Magnifier.size.height - Magnifier.zoom) / 2)
        Magnifier.bars.setFill()
        for bar in [CGRect(x: 0, y: middle.minY, width: middle.minX, height: middle.height),
                    CGRect(x: middle.maxX, y: middle.minY, width: bounds.maxX - middle.maxX, height: middle.height),
                    CGRect(x: middle.minX, y: 0, width: middle.width, height: middle.minY),
                    CGRect(x: middle.minX, y: middle.maxY, width: middle.width, height: bounds.maxY - middle.maxY)] {
            bar.fill(using: .sourceOver)
        }
        context.restoreGState()

        let inset = Magnifier.borderWidth / 2
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: Magnifier.cornerRadius - inset, yRadius: Magnifier.cornerRadius - inset)
        border.lineWidth = Magnifier.borderWidth
        Magnifier.border.setStroke()
        border.stroke()
    }
}
