import AppKit

/// Dims one display except the area being recorded. Clicks go through it.
@MainActor
final class DimPanel: CapturePanel {
    private let view = DimView()
    /// The area left as it is, in global points.
    var hole: CGRect = .zero { didSet { showHole() } }

    init(screenFrame: CGRect) {
        view.frame.size = screenFrame.size
        super.init(content: view, glass: false)
        ignoresMouseEvents = true
        // Under the selection overlay and every panel that goes with it.
        level = NSWindow.Level(rawValue: SelectionPanel.usualLevel.rawValue - 1)
        place(screenFrame)
    }

    private func showHole() { view.hole = hole.offsetBy(dx: -frame.minX, dy: -frame.minY) }
}

@MainActor
private final class DimView: NSView {
    var hole: CGRect = .zero { didSet { if hole != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        ChromeDrawing.screenDim.setFill()
        bounds.fill()
        NSColor.clear.setFill()
        hole.intersection(bounds).fill(using: .copy)
    }
}
