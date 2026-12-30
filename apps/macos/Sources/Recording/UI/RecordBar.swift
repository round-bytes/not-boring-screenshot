import AppKit

/// The record bar beside the area to record: a grid of what goes into the
/// recording above a list of the ways to record it. Both panels are placed
/// and shown together.
@MainActor
final class RecordBar {
    let optionsPanel = RecordOptionsPanel()
    let listPanel = RecordListPanel()

    /// The upper one first.
    var panels: [CapturePanel] { [optionsPanel, listPanel] }

    /// One of the two panels: two rows.
    static var panelSize: CGSize { CGSize(width: ChromeDrawing.recordBarWidth, height: 2 * ChromeDrawing.recordRowHeight) }

    /// Both panels, one above the other.
    static var size: CGSize { CGSize(width: panelSize.width, height: 2 * panelSize.height + ChromeDrawing.recordPanelsBetween) }

    /// Puts the panels in `frame`, a frame of `size`: the grid at its top,
    /// the list at its bottom.
    func place(_ frame: CGRect) {
        optionsPanel.place(CGRect(origin: CGPoint(x: frame.minX, y: frame.maxY - Self.panelSize.height), size: Self.panelSize))
        listPanel.place(CGRect(origin: frame.origin, size: Self.panelSize))
    }
}

/// A button that is a whole cell or row of one of the record bar's panels.
/// The fill under the pointer is its shape, rounded where it has the panel's
/// corners.
@MainActor
class RecordCell: ChromeButton {
    var onPress: (() -> Void)?
    /// Which of the panel's corners are its own too.
    var corners: PanelCorners = [] { didSet { needsDisplay = true } }

    init(name: String) {
        super.init(frame: .zero)
        worksWhileInactive = true
        title = name
        isBordered = false
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(pressed)
        toolTip = name
        setAccessibilityLabel(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func pressed() { onPress?() }

    override var isFlipped: Bool { false }

    var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawPointerFill(ChromeDrawing.cellShape(bounds, corners: corners))
    }
}
