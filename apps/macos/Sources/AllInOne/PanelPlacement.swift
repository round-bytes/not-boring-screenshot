import CoreGraphics

/// Where the panels by a selection go: two side by side, or one above the
/// other on a screen too narrow for that, centred on the selection; or the
/// record bar's stack, in the selection or beside it. On the main actor with
/// the panels and the sizes it reads.
@MainActor
enum PanelPlacement {
    /// Below the selection by `gap`; above it when there is no room below;
    /// inside its bottom edge when there is no room either side. Always
    /// wholly on `screen`, a little off its edges.
    static func frames(selection: CGRect, screen: CGRect, mode: CGSize, size: CGSize, gap: CGFloat) -> (mode: CGRect, size: CGRect) {
        let screen = usable(screen)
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

    /// Where a stack of `size` goes for `selection`: in its middle when the
    /// selection is at least `margin` larger on every side; else below it by
    /// `gap`, above it, right of it, left of it, in that order; over it when
    /// none has room. Whole inside `screen` less the usual edge; on a screen
    /// smaller than the stack, from that edge's lower left corner, so the
    /// list with the ways to record stays on it.
    static func stackFrame(selection: CGRect, screen: CGRect, size: CGSize, gap: CGFloat, margin: CGFloat) -> CGRect {
        let screen = usable(screen)
        let x = (selection.midX - size.width / 2).rounded(), y = (selection.midY - size.height / 2).rounded()
        let middle = CGRect(origin: CGPoint(x: x, y: y), size: size)
        /// Wholly on the screen, `rect` is moved along the selection's side
        /// to stay there.
        func onScreen(_ rect: CGRect) -> CGRect {
            CGRect(origin: CGPoint(x: min(max(rect.minX, screen.minX), max(screen.maxX - rect.width, screen.minX)),
                                   y: min(max(rect.minY, screen.minY), max(screen.maxY - rect.height, screen.minY))), size: rect.size)
        }
        guard selection.width < size.width + 2 * margin || selection.height < size.height + 2 * margin else { return onScreen(middle) }
        let below = middle.offsetBy(dx: 0, dy: selection.minY - gap - middle.maxY), above = middle.offsetBy(dx: 0, dy: selection.maxY + gap - middle.minY)
        let right = middle.offsetBy(dx: selection.maxX + gap - middle.minX, dy: 0), left = middle.offsetBy(dx: selection.minX - gap - middle.maxX, dy: 0)
        if let place = [below, above].first(where: { onScreen($0).minY == $0.minY }) ?? [right, left].first(where: { onScreen($0).minX == $0.minX }) {
            return onScreen(place)
        }
        // Nowhere beside it: over it.
        return onScreen(middle)
    }

    /// `screen` less a little room at its edges, when it has the room.
    private static func usable(_ screen: CGRect) -> CGRect {
        let edge = ChromeDrawing.capturePanelSpacing
        return screen.insetBy(dx: min(edge, screen.width / 4), dy: min(edge, screen.height / 4))
    }
}
