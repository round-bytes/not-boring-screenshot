import AppKit

/// The pointer shown over the selection overlay: a small cross in a thin
/// circle, with the pointer's position written beside it before a drag.
enum SelectionCursor {
    static let size = CGSize(width: 64, height: 48)
    static let hotSpot = CGPoint(x: 16, y: 16)

    /// The pointer's position in whole points from the screen's top-left corner.
    static func coordinates(pointer: CGPoint, screenFrame: CGRect) -> (x: Int, y: Int) {
        (Int((pointer.x - screenFrame.minX).rounded(.down)), Int((screenFrame.maxY - pointer.y).rounded(.down)))
    }

    private static let plain = make(coordinates: nil)

    static func cursor(coordinates: (x: Int, y: Int)? = nil) -> NSCursor {
        guard let coordinates else { return plain }
        return make(coordinates: coordinates)
    }

    private static func make(coordinates: (x: Int, y: Int)?) -> NSCursor {
        let image = NSImage(size: size, flipped: true) { _ in
            draw(coordinates: coordinates)
            return true
        }
        return NSCursor(image: image, hotSpot: hotSpot)
    }

    private static func draw(coordinates: (x: Int, y: Int)?) {
        let c = hotSpot
        let arm: CGFloat = 13, ring: CGFloat = 6.5

        let circle = NSBezierPath(ovalIn: CGRect(x: c.x - ring, y: c.y - ring, width: ring * 2, height: ring * 2))
        circle.lineWidth = 2
        NSColor.black.withAlphaComponent(0.25).setStroke()
        circle.stroke()
        circle.lineWidth = 1
        NSColor.white.withAlphaComponent(0.7).setStroke()
        circle.stroke()

        let cross = NSBezierPath()
        cross.move(to: CGPoint(x: c.x - arm, y: c.y)); cross.line(to: CGPoint(x: c.x + arm, y: c.y))
        cross.move(to: CGPoint(x: c.x, y: c.y - arm)); cross.line(to: CGPoint(x: c.x, y: c.y + arm))
        // A dark line inside a white edge reads on light and dark content alike.
        cross.lineWidth = 3
        NSColor.white.setStroke()
        cross.stroke()
        cross.lineWidth = 1
        NSColor.black.withAlphaComponent(0.8).setStroke()
        cross.stroke()

        guard let coordinates else { return }
        // White digits over a dense dark halo, so they read on any content.
        let halo = NSShadow()
        halo.shadowColor = NSColor.black
        halo.shadowBlurRadius = 1.5
        halo.shadowOffset = .zero
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white,
            .shadow: halo,
        ]
        let origin = CGPoint(x: c.x + 7, y: c.y + 6)
        for (text, y) in [("\(coordinates.x)", origin.y), ("\(coordinates.y)", origin.y + 12)] {
            // Drawn three times: each pass thickens the halo.
            for _ in 0..<3 { (text as NSString).draw(at: CGPoint(x: origin.x, y: y), withAttributes: attributes) }
        }
    }
}
