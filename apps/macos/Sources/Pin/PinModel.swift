import CoreGraphics

/// The display a pin opens on.
struct PinRoom {
    var screen: CGSize
    /// In global AppKit points.
    var visibleFrame: CGRect

    /// A pin opens at its real size, unless it is larger than the screen:
    /// then as large as fits.
    func zoom(for size: CGSize) -> Double {
        guard size.width > screen.width || size.height > screen.height, size.width > 0, size.height > 0 else { return 1 }
        return Double(min(visibleFrame.width / size.width, visibleFrame.height / size.height, 1))
    }
}

/// Geometry and state of one pinned capture, in global AppKit points.
struct PinModel {
    let pointSize: CGSize
    private(set) var frame: CGRect
    /// 1.0 at start; 0.2...1.0.
    private(set) var opacity: Double = 1.0
    var isLocked = false

    /// Zoom in tenths (10 = 100%), so repeated steps never drift and sizes
    /// stay exact. Whole ones, but for the size a large pin opened at.
    private var zoomTenths: Double
    private let zoomRange: ClosedRange<Double>
    private static let opacityRange = 0.2...1.0

    /// 0.1...4.0 in steps of 0.1, and what it opened at.
    var zoom: Double { zoomTenths / 10 }

    init(pointSize: CGSize, origin: CGPoint, zoom: Double = 1) {
        self.pointSize = pointSize
        zoomTenths = zoom * 10
        zoomRange = min(zoomTenths, 1)...40
        frame = CGRect(origin: origin, size: Self.size(pointSize, tenths: zoomTenths))
    }

    private static func size(_ size: CGSize, tenths: Double) -> CGSize {
        CGSize(width: size.width * CGFloat(tenths) / 10, height: size.height * CGFloat(tenths) / 10)
    }

    /// Scrolling up makes the pin more opaque, down more transparent.
    mutating func scroll(deltaY: CGFloat) {
        opacity = min(max(opacity + Double(deltaY) * 0.01, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
    }

    mutating func zoomIn() { setZoom(tenths: zoomTenths.rounded(.down) + 1) }
    mutating func zoomOut() { setZoom(tenths: zoomTenths.rounded(.up) - 1) }
    /// Back to 100%.
    mutating func actualSize() { setZoom(tenths: 10) }

    mutating func nudge(dx: CGFloat, dy: CGFloat) {
        guard !isLocked else { return }
        frame.origin.x += dx
        frame.origin.y += dy
    }

    /// After the user drags the panel.
    mutating func move(to origin: CGPoint) {
        guard !isLocked else { return }
        frame.origin = origin
    }

    /// Area captures go back where they were taken; anything else is centred
    /// in the visible frame of the display.
    static func initialOrigin(for capture: Capture, screenVisibleFrame: CGRect, zoom: Double = 1) -> CGPoint {
        if capture.kind == .area, let rect = capture.screenRect {
            return rect.origin
        }
        let size = size(capture.pointSize, tenths: zoom * 10)
        return CGPoint(x: screenVisibleFrame.midX - size.width / 2, y: screenVisibleFrame.midY - size.height / 2)
    }

    /// Resizes around the centre, keeping the aspect ratio.
    private mutating func setZoom(tenths: Double) {
        guard !isLocked else { return }
        let clamped = min(max(tenths, zoomRange.lowerBound), zoomRange.upperBound)
        guard clamped != zoomTenths else { return }
        zoomTenths = clamped
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        let size = Self.size(pointSize, tenths: clamped)
        frame = CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
    }
}
