import CoreGraphics

/// Where the two panels beside a selection go: side by side, or one above the
/// other on a screen too narrow for that; centred on the selection.
enum PanelPlacement {
    /// Below the selection by `gap`; above it when there is no room below;
    /// inside its bottom edge when there is no room either side. Always
    /// wholly on `screen`, a little off its edges.
    static func frames(selection: CGRect, screen: CGRect, mode: CGSize, size: CGSize, gap: CGFloat) -> (mode: CGRect, size: CGRect) {
        // A little off the screen's edges, when the screen has the room.
        let edge = ChromeDrawing.capturePanelSpacing
        let screen = screen.insetBy(dx: min(edge, screen.width / 4), dy: min(edge, screen.height / 4))
        let between = ChromeDrawing.capturePanelSpacing
        let isStacked = mode.width + between + size.width > screen.width
        let group = isStacked ? CGSize(width: max(mode.width, size.width), height: mode.height + between + size.height)
            : CGSize(width: mode.width + between + size.width, height: max(mode.height, size.height))
        var y = selection.minY - gap - group.height
        if y < screen.minY { y = selection.maxY + gap }
        if y + group.height > screen.maxY { y = selection.minY + gap }
        y = min(max(y, screen.minY), max(screen.maxY - group.height, screen.minY))
        let x = min(max((selection.midX - group.width / 2).rounded(), screen.minX), max(screen.maxX - group.width, screen.minX))
        if isStacked {
            let middle = x + group.width / 2
            return (CGRect(origin: CGPoint(x: (middle - mode.width / 2).rounded(), y: y + size.height + between), size: mode),
                    CGRect(origin: CGPoint(x: (middle - size.width / 2).rounded(), y: y), size: size))
        }
        return (CGRect(origin: CGPoint(x: x, y: y), size: mode),
                CGRect(origin: CGPoint(x: x + mode.width + between, y: y), size: size))
    }
}
