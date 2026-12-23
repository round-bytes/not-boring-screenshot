import CoreGraphics

/// Geometry and state of one pinned capture, in global AppKit points.
struct PinModel {
    let pointSize: CGSize
    private(set) var frame: CGRect
    /// 1.0 at start; 0.2...1.0.
    private(set) var opacity: Double = 1.0
    var isLocked = false

    /// Zoom in tenths (10 = 100%), so repeated steps never drift and sizes
    /// stay exact.
    private var zoomTenths = 10
    private static let zoomRange = 1...40          // 10% ... 400%
    private static let opacityRange = 0.2...1.0

    /// 1.0 at start; 0.1...4.0 in steps of 0.1.
    var zoom: Double { Double(zoomTenths) / 10 }

    init(pointSize: CGSize, origin: CGPoint) {
        self.pointSize = pointSize
        frame = CGRect(origin: origin, size: pointSize)
    }

    /// Scrolling up makes the pin more opaque, down more transparent.
    mutating func scroll(deltaY: CGFloat) {
        opacity = min(max(opacity + Double(deltaY) * 0.01, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
    }

    mutating func zoomIn() { setZoom(tenths: zoomTenths + 1) }
    mutating func zoomOut() { setZoom(tenths: zoomTenths - 1) }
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
    static func initialOrigin(for capture: Capture, screenVisibleFrame: CGRect) -> CGPoint {
        if capture.kind == .area, let rect = capture.screenRect {
            return rect.origin
        }
        let size = capture.pointSize
        return CGPoint(x: screenVisibleFrame.midX - size.width / 2, y: screenVisibleFrame.midY - size.height / 2)
    }

    /// Resizes around the centre, keeping the aspect ratio.
    private mutating func setZoom(tenths: Int) {
        guard !isLocked else { return }
        let clamped = min(max(tenths, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        guard clamped != zoomTenths else { return }
        zoomTenths = clamped
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        let size = CGSize(width: pointSize.width * CGFloat(clamped) / 10, height: pointSize.height * CGFloat(clamped) / 10)
        frame = CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
    }
}
