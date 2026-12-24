import AppKit

/// The picture so far, small, beside the area. Clicks go through it.
@MainActor
final class ScrollingPreviewPanel: CapturePanel {
    private let view = PreviewView()

    init() {
        super.init(content: view, glass: false)
        ignoresMouseEvents = true
        hasShadow = true
    }

    func show(_ image: CGImage, at frame: CGRect) {
        view.image = image
        place(frame)
    }
}

@MainActor
private final class PreviewView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        let radius = CornerRadius.floating(for: bounds.size)
        context.saveGState()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        context.restoreGState()
        let width = 1 / (window?.backingScaleFactor ?? 2)
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), xRadius: radius, yRadius: radius)
        edge.lineWidth = width
        NSColor.separatorColor.setStroke()
        edge.stroke()
    }
}

enum ScrollingLayout {
    /// Where the preview goes: beside `area`, to the right, else to the left;
    /// for a capture that grows sideways below, else above, clear of
    /// `controls`. Inside the area when there is no room round it. `screen` is
    /// the part of the display that windows may use.
    static func preview(of image: CGSize, along axis: Axis, beside area: CGRect, on screen: CGRect, avoiding controls: CGRect) -> CGRect {
        let gap = ChromeDrawing.capturePanelGap
        // The most it can take, which decides its place: that stays the same
        // while the capture grows.
        let most = axis == .vertical
            ? CGSize(width: min(ChromeDrawing.scrollPreviewWidth, area.width, screen.width), height: min(area.height, screen.height))
            : CGSize(width: min(area.width, screen.width), height: min(ChromeDrawing.scrollPreviewHeight, area.height, screen.height))
        let scale = min(most.width / max(image.width, 1), most.height / max(image.height, 1))
        let size = CGSize(width: max((image.width * scale).rounded(), 1), height: max((image.height * scale).rounded(), 1))
        var place = CGPoint(x: area.minX, y: area.maxY - size.height)
        if axis == .vertical {
            if area.maxX + gap + most.width <= screen.maxX {
                place.x = area.maxX + gap
            } else if area.minX - gap - most.width >= screen.minX {
                place.x = area.minX - gap - size.width
            } else {
                place = CGPoint(x: min(area.maxX, screen.maxX) - gap - size.width, y: min(area.maxY, screen.maxY) - gap - size.height)
            }
        } else {
            /// `top` is the upper edge of the room looked at.
            func isFree(_ top: CGFloat) -> Bool {
                let room = CGRect(x: area.minX, y: top - most.height, width: most.width, height: most.height)
                return room.minY >= screen.minY && room.maxY <= screen.maxY && !room.intersects(controls)
            }
            if isFree(area.minY - gap) {
                place.y = area.minY - gap - size.height
            } else if isFree(area.maxY + gap + most.height) {
                place.y = area.maxY + gap
            } else if controls.maxY <= area.minY, isFree(controls.minY - gap) {
                place.y = controls.minY - gap - size.height
            } else {
                place = CGPoint(x: max(area.minX, screen.minX) + gap, y: min(area.maxY, screen.maxY) - gap - size.height)
            }
        }
        place.x = max(min(place.x, screen.maxX - size.width), screen.minX)
        place.y = max(min(place.y, screen.maxY - size.height), screen.minY)
        return CGRect(origin: place, size: size)
    }
}
