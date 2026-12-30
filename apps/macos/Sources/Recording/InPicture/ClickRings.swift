import AppKit

/// Rings round the clicks in what is being recorded. The window covers the
/// recorded area, unseen but for the rings; clicks go through it.
@MainActor
final class ClickRingsPanel: CapturePanel, MadeForRecordings {
    /// Those on the screen now.
    private(set) var rings: [CALayer] = []
    private let style: ClickStyle
    private let after: Later.Runner
    private let view = NSView()

    init(area: CGRect, style: ClickStyle, after: @escaping Later.Runner = Later.onMain) {
        self.style = style
        self.after = after
        view.frame.size = area.size
        view.wantsLayer = true
        super.init(content: view, glass: false)
        ignoresMouseEvents = true
        level = Self.recordingLevel
        place(area)
    }

    /// A ring at `point` (global), if it is in the recorded area: it widens
    /// and fades away.
    func click(at point: CGPoint) {
        guard frame.contains(point) else { return }
        guard let layer = view.layer else { return }
        let ring = Self.show(style, at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY), in: layer, scale: backingScaleFactor, after: after) {
            [weak self] ring in self?.rings.removeAll { $0 === ring }
        }
        rings.append(ring)
    }

    /// Puts a ring at `point` of `layer` and takes it away again: it widens
    /// and fades. `gone` hears of the end.
    @discardableResult
    static func show(_ style: ClickStyle, at point: CGPoint, in layer: CALayer, scale: CGFloat, after: Later.Runner = Later.onMain,
                     gone: @escaping @MainActor (CALayer) -> Void = { _ in }) -> CALayer {
        let ring = ring(style, scale: scale)
        ring.position = point
        layer.addSublayer(ring)
        // With less motion asked for it stands still for as long.
        if style.isAnimated && Motion.currentDuration > 0 {
            ring.opacity = 0
            Motion.animate(ring, from: ["opacity": 1, "transform.scale": 0.4])
        }
        after(Motion.duration) { [weak ring] in
            guard let ring else { return }
            ring.removeFromSuperlayer()
            gone(ring)
        }
        return ring
    }

    /// A ring as wide as it gets, faintly filled so that it shows on a
    /// background of its own colour too.
    static func ring(_ style: ClickStyle, scale: CGFloat) -> CALayer {
        let ring = CAShapeLayer(), color = style.color.color.cgColor
        ring.bounds.size = CGSize(width: style.size, height: style.size)
        ring.lineWidth = max((style.size / 12).rounded(), 2)
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: ring.lineWidth / 2, dy: ring.lineWidth / 2), transform: nil)
        ring.strokeColor = color
        ring.fillColor = color.copy(alpha: style.isFilled ? 0.65 : 0.3)
        if style.isFilled { ring.lineWidth = 0 }
        ring.contentsScale = scale
        return ring
    }
}
