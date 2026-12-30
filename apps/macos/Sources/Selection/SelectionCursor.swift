import AppKit

/// The pointer shown over the selection overlay: a small cross over a pale
/// disc, with two numbers beside it: where the pointer is, or during a drag
/// how large the area is.
enum SelectionCursor {
    /// The two numbers, the first above the second.
    struct Numbers: Equatable {
        let first: Int, second: Int
    }

    static let size = CGSize(width: 64, height: 48)
    static let hotSpot = CGPoint(x: 16, y: 16)

    /// From the hot spot to the numbers' leading edge and to the top of the
    /// first one's digits, and from one number's line to the next.
    private static let numbersOffset = CGPoint(x: 6.5, y: 3), lineHeight: CGFloat = 9
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)
    private static let ink = NSColor.black.withAlphaComponent(0.8)

    /// The pointer's position in whole points from the screen's top-left corner.
    static func position(of pointer: CGPoint, in screenFrame: CGRect) -> Numbers {
        Numbers(first: Int((pointer.x - screenFrame.minX).rounded(.down)), second: Int((screenFrame.maxY - pointer.y).rounded(.down)))
    }

    /// An area's width and height in whole points.
    static func size(of area: CGRect) -> Numbers {
        Numbers(first: Int(area.width.rounded()), second: Int(area.height.rounded()))
    }

    private static let plain = make(numbers: nil)

    static func cursor(numbers: Numbers? = nil) -> NSCursor {
        numbers.map(make) ?? plain
    }

    private static func make(numbers: Numbers?) -> NSCursor {
        let image = NSImage(size: size, flipped: true) { _ in
            draw(numbers)
            return true
        }
        return NSCursor(image: image, hotSpot: hotSpot)
    }

    private static func draw(_ numbers: Numbers?) {
        let c = hotSpot
        let arm: CGFloat = 11.5, radius: CGFloat = 6

        let disc = NSBezierPath(ovalIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
        NSColor.black.withAlphaComponent(0.15).setFill()
        disc.fill()
        disc.lineWidth = 1
        NSColor.black.withAlphaComponent(0.35).setStroke()
        disc.stroke()

        let cross = NSBezierPath()
        cross.move(to: CGPoint(x: c.x - arm, y: c.y)); cross.line(to: CGPoint(x: c.x + arm, y: c.y))
        cross.move(to: CGPoint(x: c.x, y: c.y - arm)); cross.line(to: CGPoint(x: c.x, y: c.y + arm))
        // A dark line inside a white edge reads on light and dark content alike.
        cross.lineWidth = 2
        NSColor.white.setStroke()
        cross.stroke()
        cross.lineWidth = 1
        ink.setStroke()
        cross.stroke()

        guard let numbers else { return }
        // Dark digits in a dense white halo, so they too read on any content.
        let halo = NSShadow()
        halo.shadowColor = .white
        halo.shadowBlurRadius = 1.5
        halo.shadowOffset = .zero
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black, .shadow: halo]
        // A line is drawn from the top of its ascender, above its digits.
        let top = c.y + numbersOffset.y - (font.ascender - font.capHeight)
        for (index, number) in [numbers.first, numbers.second].enumerated() {
            let place = CGPoint(x: c.x + numbersOffset.x, y: top + CGFloat(index) * lineHeight)
            // Drawn three times: each pass thickens the halo.
            for _ in 0..<3 { ("\(number)" as NSString).draw(at: place, withAttributes: attributes) }
        }
    }
}
