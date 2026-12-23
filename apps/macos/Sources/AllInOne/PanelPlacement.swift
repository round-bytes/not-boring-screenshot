import CoreGraphics

/// Where All-In-One's two panels go: side by side, centred on the selection.
enum PanelPlacement {
    /// Below the selection by `gap`; above it when there is no room below;
    /// inside its bottom edge when there is no room either side. Always
    /// wholly on `screen`, a little off its edges.
    static func frames(selection: CGRect, screen: CGRect, mode: CGSize, size: CGSize, gap: CGFloat) -> (mode: CGRect, size: CGRect) {
        // A little off the screen's edges, when the screen has the room.
        let edge = ChromeDrawing.capturePanelSpacing
        let screen = screen.insetBy(dx: min(edge, screen.width / 4), dy: min(edge, screen.height / 4))
        let between = ChromeDrawing.capturePanelSpacing
        let group = CGSize(width: mode.width + between + size.width, height: max(mode.height, size.height))
        var y = selection.minY - gap - group.height
        if y < screen.minY { y = selection.maxY + gap }
        if y + group.height > screen.maxY { y = selection.minY + gap }
        y = min(max(y, screen.minY), max(screen.maxY - group.height, screen.minY))
        let x = min(max((selection.midX - group.width / 2).rounded(), screen.minX), max(screen.maxX - group.width, screen.minX))
        return (CGRect(origin: CGPoint(x: x, y: y), size: mode),
                CGRect(origin: CGPoint(x: x + mode.width + between, y: y), size: size))
    }
}
