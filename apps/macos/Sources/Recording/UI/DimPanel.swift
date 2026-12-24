import AppKit

/// Dims one display except the area being captured. Clicks go through it.
@MainActor
final class DimPanel: CapturePanel {
    private let view = DimView()
    /// The area left as it is, in global points.
    var hole: CGRect = .zero { didSet { showHole() } }
    /// A line round the area, just outside it.
    var isOutlined = false { didSet { view.isOutlined = isOutlined } }

    init(screenFrame: CGRect) {
        view.frame.size = screenFrame.size
        super.init(content: view, glass: false)
        ignoresMouseEvents = true
        level = Self.recordingLevel
        place(screenFrame)
    }

    private func showHole() { view.hole = hole.offsetBy(dx: -frame.minX, dy: -frame.minY) }
}

@MainActor
private final class DimView: NSView {
    var hole: CGRect = .zero { didSet { if hole != oldValue { needsDisplay = true } } }
    var isOutlined = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        ChromeDrawing.screenDim.setFill()
        bounds.fill()
        NSColor.clear.setFill()
        hole.intersection(bounds).fill(using: .copy)
        guard isOutlined else { return }
        let width = ChromeDrawing.areaOutlineWidth, middle = ChromeDrawing.areaOutlineGap + width / 2
        NSColor.controlAccentColor.setStroke()
        let line = NSBezierPath(rect: hole.insetBy(dx: -middle, dy: -middle))
        line.lineWidth = width
        line.stroke()
    }
}
