import CoreGraphics

/// The eight places an adjustable selection is resized by, named as seen on
/// screen (top is up).
enum SelectionHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    /// -1 for a handle on the left edge, 1 on the right, 0 between.
    var horizontal: CGFloat {
        switch self {
        case .topLeft, .left, .bottomLeft: -1
        case .topRight, .right, .bottomRight: 1
        case .top, .bottom: 0
        }
    }

    /// -1 for a handle on the bottom edge, 1 on the top, 0 between (AppKit's
    /// y points up).
    var vertical: CGFloat {
        switch self {
        case .bottomLeft, .bottom, .bottomRight: -1
        case .topLeft, .top, .topRight: 1
        case .left, .right: 0
        }
    }

    var isCorner: Bool { horizontal != 0 && vertical != 0 }

    /// Where the handle sits on `r`.
    func point(on r: CGRect) -> CGPoint {
        CGPoint(x: r.midX + horizontal * r.width / 2, y: r.midY + vertical * r.height / 2)
    }
}

/// The shape a selection keeps while it is resized.
enum AspectLock: String, CaseIterable {
    case freeform, r1x1, r5x4, r4x3, r7x5, r3x2, r16x10, r16x9, r9x16

    /// Width over height; nil for any shape.
    var ratio: CGFloat? {
        switch self {
        case .freeform: nil
        case .r1x1: 1
        case .r4x3: 4.0 / 3
        case .r5x4: 5.0 / 4
        case .r3x2: 3.0 / 2
        case .r7x5: 7.0 / 5
        case .r16x10: 16.0 / 10
        case .r16x9: 16.0 / 9
        case .r9x16: 9.0 / 16
        }
    }

    var title: String {
        switch self {
        case .freeform: String(localized: .editorFreeform)
        case .r1x1: "1 : 1"
        case .r5x4: "5 : 4"
        case .r4x3: "4 : 3"
        case .r7x5: "7 : 5"
        case .r3x2: "3 : 2"
        case .r16x10: "16 : 10"
        case .r16x9: "16 : 9"
        case .r9x16: "9 : 16"
        }
    }

    /// In the menu: with what else the shape is known as.
    var menuTitle: String {
        switch self {
        case .r1x1: String(localized: .allInOneSquareRatio(ratio: title))
        case .r5x4: "\(title) (10 : 8)"
        case .r3x2: "\(title) (6 : 4)"
        default: title
        }
    }
}

/// The selected rectangle, in global AppKit points, clamped to one screen.
/// Dragged out in area mode; in All-In-One it can then be moved, resized,
/// given a size and locked to a shape (`isAdjustable`).
struct SelectionModel {
    private(set) var screenFrame: CGRect
    private(set) var rect: CGRect?
    private var start: CGPoint?

    /// Drags smaller than this, in points, count as a click and cancel.
    static let minimumSize: CGFloat = 3
    /// An adjustable selection is never smaller than this on a side.
    static let minimumAdjustableSize: CGFloat = 8

    /// True once `beginAdjusting` was called: the selection stays up and
    /// takes the changes below. False for a plain area capture, which ends
    /// with the drag.
    private(set) var isAdjustable = false
    /// What `toggleFullScreen` goes back to.
    private var beforeFullScreen: (rect: CGRect, aspect: AspectLock)?
    /// The rectangle a lock was fitted into, so trying one shape after
    /// another does not shrink it each time.
    private var fitBase: CGRect?
    private var lock = AspectLock.freeform

    init(screenFrame: CGRect) {
        self.screenFrame = screenFrame
    }

    mutating func begin(at p: CGPoint) {
        start = clamp(p)
        rect = nil
    }

    mutating func drag(to p: CGPoint) {
        guard let start else { return }
        let end = clamp(p)
        if let ratio = lock.ratio {
            let direction = CGPoint(x: end.x < start.x ? -1 : 1, y: end.y < start.y ? -1 : 1)
            rect = Self.fitted(from: start, direction: direction, toward: end, ratio: ratio, minimum: 0, in: screenFrame)
            return
        }
        rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// The final rectangle, or nil when it is smaller than 3×3 points.
    mutating func end() -> CGRect? {
        defer { start = nil }
        guard let rect, rect.width >= Self.minimumSize, rect.height >= Self.minimumSize else { return nil }
        return rect
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, screenFrame.minX), screenFrame.maxX),
                y: min(max(p.y, screenFrame.minY), screenFrame.maxY))
    }
}

// MARK: Adjusting

extension SelectionModel {
    /// Puts `rect` up on `screen`, in whole points and inside it, ready to
    /// be adjusted. The lock stays as it is.
    mutating func beginAdjusting(_ rect: CGRect, in screen: CGRect) {
        screenFrame = screen
        isAdjustable = true
        start = nil
        beforeFullScreen = nil
        fitBase = nil
        place(rect)
    }

    /// The handle within `tolerance` of `p`, nearest first; nil elsewhere.
    /// A corner is caught along its bracket's arms and an edge along its
    /// whole length. Inside a small selection the reach shrinks, so its
    /// middle still moves it.
    func handle(at p: CGPoint, tolerance: CGFloat) -> SelectionHandle? {
        guard isAdjustable, let r = rect else { return nil }
        let reachX = min(tolerance, r.width / 4), reachY = min(tolerance, r.height / 4)
        let armX = min(ChromeDrawing.selectionArm, r.width / 3), armY = min(ChromeDrawing.selectionArm, r.height / 3)
        /// The distance from an edge at `edge`, positive into the selection.
        func near(_ depth: CGFloat, _ reach: CGFloat) -> Bool { depth >= -tolerance && depth <= reach }
        func depths(_ h: SelectionHandle) -> (x: CGFloat, y: CGFloat) {
            (h.horizontal < 0 ? p.x - r.minX : r.maxX - p.x, h.vertical < 0 ? p.y - r.minY : r.maxY - p.y)
        }
        let corners = SelectionHandle.allCases.filter { h in
            guard h.isCorner else { return false }
            let d = depths(h)
            return (near(d.x, reachX) && near(d.y, armY)) || (near(d.y, reachY) && near(d.x, armX))
        }
        if let corner = corners.min(by: { distance(p, $0.point(on: r)) < distance(p, $1.point(on: r)) }) { return corner }
        let edges = SelectionHandle.allCases.filter { h in
            guard !h.isCorner else { return false }
            let d = depths(h)
            return h.horizontal != 0 ? near(d.x, reachX) && p.y >= r.minY && p.y <= r.maxY
                                     : near(d.y, reachY) && p.x >= r.minX && p.x <= r.maxX
        }
        return edges.min { a, b in
            func depth(_ h: SelectionHandle) -> CGFloat { abs(h.horizontal != 0 ? depths(h).x : depths(h).y) }
            return depth(a) < depth(b)
        }
    }

    /// Moves the selection, stopping at the screen's edges.
    mutating func move(by d: CGSize) {
        guard isAdjustable, let r = rect else { return }
        fitBase = nil
        place(r.offsetBy(dx: d.width, dy: d.height))
    }

    /// Drags handle `h` to `p`. The opposite edge or corner stays put; with
    /// a locked shape a side handle grows the other sides about the middle.
    mutating func resize(_ h: SelectionHandle, to p: CGPoint) {
        guard isAdjustable, let r = rect else { return }
        fitBase = nil
        let least = Self.minimumAdjustableSize
        let p = clamp(CGPoint(x: p.x.rounded(), y: p.y.rounded()))
        guard let ratio = lock.ratio else {
            var (x0, x1, y0, y1) = (r.minX, r.maxX, r.minY, r.maxY)
            if h.horizontal < 0 { x0 = max(min(p.x, x1 - least), screenFrame.minX) }
            if h.horizontal > 0 { x1 = min(max(p.x, x0 + least), screenFrame.maxX) }
            if h.vertical < 0 { y0 = max(min(p.y, y1 - least), screenFrame.minY) }
            if h.vertical > 0 { y1 = min(max(p.y, y0 + least), screenFrame.maxY) }
            rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            return
        }
        if h.isCorner {
            let anchor = CGPoint(x: h.horizontal < 0 ? r.maxX : r.minX, y: h.vertical < 0 ? r.maxY : r.minY)
            // Past the anchor the selection stops at its smallest.
            let toward = CGPoint(x: h.horizontal < 0 ? min(p.x, anchor.x) : max(p.x, anchor.x),
                                 y: h.vertical < 0 ? min(p.y, anchor.y) : max(p.y, anchor.y))
            rect = Self.fitted(from: anchor, direction: CGPoint(x: h.horizontal, y: h.vertical), toward: toward, ratio: ratio,
                               minimum: least, in: screenFrame)
            return
        }
        // A side: the length it was dragged to decides, the other side
        // follows about the middle and is slid back onto the screen.
        let smallest = max(least, least * ratio)
        var width: CGFloat, origin = CGPoint.zero
        if h.horizontal != 0 {
            let anchor = h.horizontal < 0 ? r.maxX : r.minX
            let room = h.horizontal < 0 ? anchor - screenFrame.minX : screenFrame.maxX - anchor
            width = min(max((p.x - anchor) * h.horizontal, smallest), room, screenFrame.height * ratio)
        } else {
            let anchor = h.vertical < 0 ? r.maxY : r.minY
            let room = h.vertical < 0 ? anchor - screenFrame.minY : screenFrame.maxY - anchor
            width = min(max((p.y - anchor) * h.vertical * ratio, smallest), room * ratio, screenFrame.width)
        }
        let size = Self.wholeSize(width: width, ratio: ratio, in: screenFrame.size)
        width = size.width
        origin.x = h.horizontal < 0 ? r.maxX - width : (h.horizontal > 0 ? r.minX : (r.midX - width / 2).rounded())
        origin.y = h.vertical < 0 ? r.maxY - size.height : (h.vertical > 0 ? r.minY : (r.midY - size.height / 2).rounded())
        place(CGRect(origin: origin, size: size))
    }

    /// Makes the selection wider and taller (or less so) from its top left
    /// corner, up to the screen's edges.
    mutating func grow(by d: CGSize) {
        guard isAdjustable, let r = rect else { return }
        if lock.ratio == nil {
            resize(.bottomRight, to: CGPoint(x: r.maxX + d.width, y: r.minY - d.height))
        } else if d.width != 0 {
            setSize(width: Int(r.width + d.width), height: nil)
        } else {
            setSize(width: nil, height: Int(r.height + d.height))
        }
    }

    /// Gives the selection a size in points; a side left nil stays, or
    /// follows the locked shape. The top left corner stays where it is
    /// unless the new size would leave the screen.
    mutating func setSize(width: Int?, height: Int?) {
        guard isAdjustable, let r = rect, width != nil || height != nil else { return }
        fitBase = nil
        let least = Self.minimumAdjustableSize
        var size = CGSize(width: width.map { CGFloat($0) } ?? r.width, height: height.map { CGFloat($0) } ?? r.height)
        if let ratio = lock.ratio {
            let wanted = width != nil ? size.width : size.height * ratio
            size = Self.wholeSize(width: max(wanted, least, least * ratio), ratio: ratio, in: screenFrame.size)
        }
        size.width = min(max(size.width, least), screenFrame.width)
        size.height = min(max(size.height, least), screenFrame.height)
        place(CGRect(x: r.minX, y: r.maxY - size.height, width: size.width, height: size.height))
    }

    /// The whole screen; again, what was selected before. The whole screen
    /// has the screen's shape, so a lock is let go and comes back too.
    mutating func toggleFullScreen() {
        guard isAdjustable, let r = rect else { return }
        fitBase = nil
        if r == screenFrame {
            let before = beforeFullScreen ?? (Self.defaultRect(in: screenFrame), .freeform)
            beforeFullScreen = nil
            lock = before.aspect
            place(before.rect)
        } else {
            beforeFullScreen = (r, lock)
            lock = .freeform
            rect = screenFrame
        }
    }

    /// The shape resizing keeps. Setting one fits the selection to it, about
    /// its centre, inside what it covered.
    var aspect: AspectLock {
        get { lock }
        set {
            lock = newValue
            guard isAdjustable, let r = rect, let ratio = newValue.ratio else { return }
            let base = fitBase ?? r
            let least = Self.minimumAdjustableSize
            let width = max(min(base.width, base.height * ratio), least, least * ratio)
            let size = Self.wholeSize(width: width, ratio: ratio, in: screenFrame.size)
            place(CGRect(x: (base.midX - size.width / 2).rounded(), y: (base.midY - size.height / 2).rounded(),
                         width: size.width, height: size.height))
            fitBase = base
        }
    }

    /// What All-In-One starts from with nothing remembered: 60% of the
    /// screen, centred.
    static func defaultRect(in screen: CGRect) -> CGRect {
        let size = CGSize(width: (screen.width * 0.6).rounded(), height: (screen.height * 0.6).rounded())
        return CGRect(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    // MARK: Helpers

    /// Stores `r` in whole points, no smaller than the minimum and inside
    /// the screen: made smaller only when it does not fit, else slid.
    private mutating func place(_ r: CGRect) {
        let least = Self.minimumAdjustableSize
        let width = min(max(r.width.rounded(), least), screenFrame.width)
        let height = min(max(r.height.rounded(), least), screenFrame.height)
        rect = CGRect(x: min(max(r.minX.rounded(), screenFrame.minX), screenFrame.maxX - width),
                      y: min(max(r.minY.rounded(), screenFrame.minY), screenFrame.maxY - height),
                      width: width, height: height)
    }

    /// `width` and the height that goes with it, in whole points, scaled
    /// down to fit `limit`.
    private static func wholeSize(width: CGFloat, ratio: CGFloat, in limit: CGSize) -> CGSize {
        var width = min(width, limit.width, limit.height * ratio).rounded()
        // Rounded up, it may ask for a point more height than there is.
        if (width / ratio).rounded() > limit.height { width -= 1 }
        return CGSize(width: width, height: min((width / ratio).rounded(), limit.height))
    }

    /// The largest rectangle of `ratio` from `anchor` toward a pointer,
    /// inside `screen`.
    private static func fitted(from anchor: CGPoint, direction: CGPoint, toward p: CGPoint, ratio: CGFloat, minimum: CGFloat,
                               in screen: CGRect) -> CGRect {
        let room = CGSize(width: direction.x < 0 ? anchor.x - screen.minX : screen.maxX - anchor.x,
                          height: direction.y < 0 ? anchor.y - screen.minY : screen.maxY - anchor.y)
        let wanted = max(abs(p.x - anchor.x), abs(p.y - anchor.y) * ratio, minimum, minimum * ratio)
        let size = wholeSize(width: wanted, ratio: ratio, in: room)
        return CGRect(x: direction.x < 0 ? anchor.x - size.width : anchor.x, y: direction.y < 0 ? anchor.y - size.height : anchor.y,
                      width: size.width, height: size.height)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}

/// The drawn handles: an L bracket at each corner and a short bar in the
/// middle of each edge, just outside the selection.
enum SelectionMarks {
    /// The rectangles that make up `handle`'s mark on `r`, slid inside
    /// `bounds` (with their dark edge) where the selection touches it. The
    /// bars are left out of a selection too small to show them apart.
    static func rects(for handle: SelectionHandle, on r: CGRect, in bounds: CGRect) -> [CGRect] {
        let t = ChromeDrawing.selectionMarkThickness
        let h = handle.horizontal, v = handle.vertical
        /// Where a mark `t` thick starts to be centred on an edge.
        func across(_ side: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { (side < 0 ? low : high) - t / 2 }
        var marks: [CGRect]
        if handle.isCorner {
            let armX = min(ChromeDrawing.selectionArm, (r.width / 3).rounded()), armY = min(ChromeDrawing.selectionArm, (r.height / 3).rounded())
            let x = across(h, r.minX, r.maxX), y = across(v, r.minY, r.maxY)
            marks = [CGRect(x: h < 0 ? x : r.maxX - armX, y: y, width: armX + t / 2, height: t),
                     CGRect(x: x, y: v < 0 ? y : r.maxY - armY, width: t, height: armY + t / 2)]
        } else {
            let side = h == 0 ? r.width : r.height
            let bar = ChromeDrawing.selectionEdgeBar
            guard side >= bar + 2 * ChromeDrawing.selectionArm + 2 * ChromeDrawing.selectionHandleReach else { return [] }
            marks = h == 0
                ? [CGRect(x: (r.midX - bar / 2).rounded(), y: across(v, r.minY, r.maxY), width: bar, height: t)]
                : [CGRect(x: across(h, r.minX, r.maxX), y: (r.midY - bar / 2).rounded(), width: t, height: bar)]
        }
        // The whole mark moves together, so a bracket keeps its shape.
        let edge = ChromeDrawing.selectionMarkEdge
        let room = bounds.insetBy(dx: edge, dy: edge)
        let all = marks.reduce(CGRect.null) { $0.union($1) }
        let dx = max(room.minX - all.minX, 0) - max(all.maxX - room.maxX, 0)
        let dy = max(room.minY - all.minY, 0) - max(all.maxY - room.maxY, 0)
        return marks.map { $0.offsetBy(dx: dx, dy: dy) }
    }
}
