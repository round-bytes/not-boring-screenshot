import CoreGraphics
import Foundation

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
    /// On whole points: a window is put on them anyway, and one asked to
    /// start between two comes out a point larger.
    private(set) var frame: CGRect = .zero
    /// 1 at start; 0.2...1.
    private(set) var opacity: Double = 1
    var isLocked = false

    /// 0.1...4, and what it opened at.
    private(set) var zoom: Double
    private let zoomRange: ClosedRange<Double>
    /// Kept exactly, so that resizing back and forth never drifts.
    private var centre: CGPoint

    private static let opacityRange = 0.2...1.0
    /// One step of a mouse wheel resizes the pin this much.
    static let wheelStep = 1.2
    /// What the right-click menu offers.
    static let menuZooms = [0.5, 1, 2], menuOpacities = [0.2, 0.5, 1]
    /// A new pin is centred this much of the screen's height above its middle.
    private static let rise: CGFloat = 0.08

    init(pointSize: CGSize, origin: CGPoint, zoom: Double = 1) {
        self.pointSize = pointSize
        self.zoom = zoom
        zoomRange = min(zoom, 0.1)...4
        let size = Self.size(pointSize, zoom: zoom)
        centre = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        place()
    }

    private static func size(_ size: CGSize, zoom: Double) -> CGSize {
        CGSize(width: max((size.width * zoom).rounded(), 1), height: max((size.height * zoom).rounded(), 1))
    }

    private mutating func place() {
        let size = Self.size(pointSize, zoom: zoom)
        frame = CGRect(x: (centre.x - size.width / 2).rounded(), y: (centre.y - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    /// Scrolling up makes the pin smaller, down larger. `steps` counts those
    /// of a mouse wheel, up positive.
    mutating func scroll(steps: Double) { setZoom(zoom * pow(Self.wheelStep, -steps)) }

    /// To the next tenth.
    mutating func zoomIn() { setZoom(((zoom * 10 + 1e-6).rounded(.down) + 1) / 10) }
    mutating func zoomOut() { setZoom(((zoom * 10 - 1e-6).rounded(.up) - 1) / 10) }
    /// Back to 100%.
    mutating func actualSize() { setZoom(1) }

    /// Resizes around the centre, keeping the aspect ratio.
    mutating func setZoom(_ zoom: Double) {
        guard !isLocked else { return }
        self.zoom = min(max(zoom, zoomRange.lowerBound), zoomRange.upperBound)
        place()
    }

    mutating func setOpacity(_ opacity: Double) {
        self.opacity = min(max(opacity, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
    }

    mutating func nudge(dx: CGFloat, dy: CGFloat) {
        move(to: CGPoint(x: frame.minX + dx, y: frame.minY + dy))
    }

    /// After the user drags the panel.
    mutating func move(to origin: CGPoint) {
        guard !isLocked else { return }
        centre = CGPoint(x: origin.x + frame.width / 2, y: origin.y + frame.height / 2)
        place()
    }

    /// Area captures go back where they were taken; anything else is centred
    /// across the visible frame of the display, a little above its middle.
    static func initialOrigin(for capture: Capture, screenVisibleFrame: CGRect, zoom: Double = 1) -> CGPoint {
        if capture.kind == .area, let rect = capture.screenRect {
            return rect.origin
        }
        let size = size(capture.pointSize, zoom: zoom), area = screenVisibleFrame
        // Never under the menu bar, where its buttons could not be reached.
        let y = min(max(area.midY - size.height / 2 + rise * area.height, area.minY), area.maxY - size.height)
        return CGPoint(x: (area.midX - size.width / 2).rounded(), y: y.rounded())
    }
}
