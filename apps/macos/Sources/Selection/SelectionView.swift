import AppKit

/// Draws the overlay for one screen and forwards input to the controller in
/// global AppKit points.
final class SelectionView: NSView {
    private let screenFrame: CGRect
    private let displayID: CGDirectDisplayID
    private unowned let controller: SelectionOverlayController

    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    /// The size label: a system label on a glass (or HUD material) capsule.
    private let sizeText = NSTextField(labelWithString: "")
    private lazy var sizeBadge: NSView = {
        sizeText.font = Self.labelFont
        sizeText.alignment = .center
        let badge = Glass.container(cornerRadius: 11, content: sizeText)
        badge.isHidden = true
        return badge
    }()

    private let magnifier = MagnifierView()

    @MainActor
    convenience init(screen: NSScreen, controller: SelectionOverlayController) {
        self.init(screenFrame: screen.frame, displayID: screen.displayID ?? CGMainDisplayID(), controller: controller)
    }

    @MainActor
    init(screenFrame: CGRect, displayID: CGDirectDisplayID, controller: SelectionOverlayController) {
        self.screenFrame = screenFrame
        self.displayID = displayID
        self.controller = controller
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
        addSubview(sizeBadge)
        addSubview(magnifier)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isFlipped: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    // MARK: Input

    override func cursorUpdate(with event: NSEvent) { updateCursor() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: SelectionCursor.cursor()) }

    /// The cross, with the pointer's position beside it while choosing where
    /// an area starts. During a drag the size badge takes over.
    func updateCursor() {
        MainActor.assumeIsolated {
            let pointer = NSEvent.mouseLocation
            if controller.isAdjusting, controller.mode == .area {
                // Every screen's view hears of a change; the pointer is on one.
                guard window?.isVisible == true, screenFrame.contains(pointer) else { return }
                Self.cursor(for: controller.currentPlace).set()
                return
            }
            let showsPosition = controller.mode == .area && controller.drag == nil && screenFrame.contains(pointer)
                && magnifier.isHidden                        // it shows the position itself
            let cursor = showsPosition
                ? SelectionCursor.cursor(coordinates: SelectionCursor.coordinates(pointer: pointer, screenFrame: screenFrame))
                : SelectionCursor.cursor()
            cursor.set()
        }
    }

    /// An arrow where the selection moves, the resize pointers on its
    /// handles, the cross where a new one is drawn.
    static func cursor(for place: SelectionOverlayController.Place) -> NSCursor {
        switch place {
        case .inside, .panel: .arrow
        case .outside: SelectionCursor.cursor()
        case .handle(.left), .handle(.right): CanvasView.cursor(for: .resizeEw)
        case .handle(.top), .handle(.bottom): CanvasView.cursor(for: .resizeNs)
        case .handle(.topLeft), .handle(.bottomRight): CanvasView.cursor(for: .resizeNwse)
        case .handle(.topRight), .handle(.bottomLeft): CanvasView.cursor(for: .resizeNesw)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let commandDown = event.modifierFlags.contains(.command)
        MainActor.assumeIsolated { controller.mouseMoved(to: NSEvent.mouseLocation, commandDown: commandDown) }
        updateCursor()
    }

    override func mouseDown(with event: NSEvent) {
        let point = NSEvent.mouseLocation
        let controlDown = event.modifierFlags.contains(.control)
        MainActor.assumeIsolated {
            controller.mouseDown(at: point, screenFrame: screenFrame, displayID: displayID, controlDown: controlDown,
                                 modifiers: event.modifierFlags)
        }
        updateCursor()
    }

    override func mouseDragged(with event: NSEvent) {
        // The panel may not have the keyboard, so Control is also read from
        // the mouse events.
        let controlDown = event.modifierFlags.contains(.control)
        MainActor.assumeIsolated {
            controller.modifiersChanged(controlDown: controlDown)
            controller.mouseDragged(to: NSEvent.mouseLocation)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let controlDown = event.modifierFlags.contains(.control)
        let modifiers = event.modifierFlags
        MainActor.assumeIsolated { controller.mouseUp(controlDown: controlDown, modifiers: modifiers) }
    }

    override func rightMouseDown(with event: NSEvent) {
        MainActor.assumeIsolated { controller.cancel() }
    }

    override func flagsChanged(with event: NSEvent) {
        let controlDown = event.modifierFlags.contains(.control)
        let commandDown = event.modifierFlags.contains(.command)
        MainActor.assumeIsolated { controller.modifiersChanged(controlDown: controlDown, commandDown: commandDown) }
        super.flagsChanged(with: event)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: MainActor.assumeIsolated { controller.cancel() }       // Esc
        case 49:                                                        // Space
            MainActor.assumeIsolated { if controller.onKey?(event) != true { controller.toggleMode() } }
        case 123...126: arrowKey(event)
        default:
            if !MainActor.assumeIsolated({ controller.onKey?(event) ?? false }) { super.keyDown(with: event) }
        }
    }

    private func arrowKey(_ event: NSEvent) {
        MainActor.assumeIsolated {
            guard controller.isAdjusting else { return super.keyDown(with: event) }
            let d: (CGFloat, CGFloat) = switch event.keyCode {
            case 123: (-1, 0)
            case 124: (1, 0)
            case 125: (0, -1)
            default: (0, 1)
            }
            controller.arrowKey(dx: d.0, dy: d.1, shift: event.modifierFlags.contains(.shift), option: event.modifierFlags.contains(.option))
        }
    }

    /// ⌘ keys (⌘C in All-In-One) come this way, not through `keyDown`.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if MainActor.assumeIsolated({ controller.onKey?(event) ?? false }) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        MainActor.assumeIsolated { controller.cancel() }
    }

    // MARK: Drawing

    override func viewWillDraw() {
        super.viewWillDraw()
        MainActor.assumeIsolated {
            if controller.mode == .area, let drag = controller.drag, let label = drag.sizeLabel, let rect = drag.rect, rect.intersects(screenFrame) {
                placeSizeLabel(label, beside: local(rect).integral)
            } else {
                sizeBadge.isHidden = true
            }
            placeMagnifier()
        }
    }

    private func placeMagnifier() {
        guard let pointer = controller.magnifierPoint, screenFrame.contains(pointer), let image = controller.pixels(for: displayID) else {
            return magnifier.hide()
        }
        let place = SelectionCursor.coordinates(pointer: pointer, screenFrame: screenFrame)
        magnifier.show(image, at: CGPoint(x: pointer.x - screenFrame.minX, y: screenFrame.maxY - pointer.y),
                       scale: CGFloat(image.width) / screenFrame.width, label: "\(place.x), \(place.y)")
        magnifier.setFrameOrigin(Magnifier.frame(beside: local(pointer), in: bounds,
                                                 avoiding: sizeBadge.isHidden ? nil : sizeBadge.frame).origin)
    }

    override func draw(_ dirtyRect: NSRect) {
        MainActor.assumeIsolated {
            switch controller.mode {
            case .area: drawArea()
            case .window: drawWindowHighlight()
            }
        }
    }

    private func local(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    private func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
    }

    @MainActor
    private func drawArea() {
        ChromeDrawing.screenDim.setFill()
        bounds.fill()

        if let adjusted = controller.adjusted {
            if let selection = adjusted.rect, selection.intersects(screenFrame) { drawAdjustable(local(selection)) }
        } else if let selection = controller.drag?.rect, selection.intersects(screenFrame) {
            let r = local(selection).integral
            NSColor.clear.setFill()
            r.fill(using: .copy)
            let border = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            NSColor.white.withAlphaComponent(0.9).setStroke()
            border.stroke()
        } else if let pointer = controller.guideLinePoint, screenFrame.contains(pointer) {
            drawCrosshair(at: local(pointer))
        }
    }

    /// The selection clear in the dim, with its handles and no outline.
    private func drawAdjustable(_ r: CGRect) {
        // Not wholly clear: a clear pixel would let the click through to
        // whatever is under the overlay.
        NSColor.black.withAlphaComponent(0.01).setFill()
        r.fill(using: .copy)
        let edge = ChromeDrawing.selectionMarkEdge
        for handle in SelectionHandle.allCases {
            let marks = SelectionMarks.rects(for: handle, on: r, in: bounds)
            // One path each time, so a bracket's two arms do not add up.
            let shadow = CGMutablePath(), mark = CGMutablePath()
            shadow.addRects(marks.map { $0.insetBy(dx: -edge, dy: -edge) })
            mark.addRects(marks)
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            context.addPath(shadow)
            context.fillPath()
            context.setFillColor(.white)
            context.addPath(mark)
            context.fillPath()
        }
    }

    private func drawCrosshair(at p: CGPoint) {
        Brand.accent.setStroke()
        let x = floor(p.x) + 0.5, y = floor(p.y) + 0.5
        let path = NSBezierPath()
        path.lineWidth = 1
        path.move(to: CGPoint(x: x, y: bounds.minY)); path.line(to: CGPoint(x: x, y: bounds.maxY))
        path.move(to: CGPoint(x: bounds.minX, y: y)); path.line(to: CGPoint(x: bounds.maxX, y: y))
        path.stroke()
    }

    /// The glass capsule just below the selection's bottom-right corner,
    /// moved inside the screen when there is no room.
    private func placeSizeLabel(_ text: String, beside r: CGRect) {
        if sizeText.stringValue != text { sizeText.stringValue = text }
        let size = sizeText.intrinsicContentSize
        let padding = CGSize(width: 10, height: 3)
        var box = CGRect(x: r.maxX - size.width - padding.width * 2,
                         y: r.minY - size.height - padding.height * 2 - 6,
                         width: size.width + padding.width * 2,
                         height: size.height + padding.height * 2)
        if box.minY < bounds.minY + 4 { box.origin.y = r.minY + 6 }
        if box.minX < bounds.minX + 4 { box.origin.x = bounds.minX + 4 }
        if box.maxX > bounds.maxX - 4 { box.origin.x = bounds.maxX - 4 - box.width }
        box = box.integral
        if sizeBadge.frame != box { sizeBadge.frame = box }
        sizeText.frame = CGRect(x: padding.width, y: padding.height, width: size.width, height: size.height)
        sizeBadge.isHidden = false
    }

    @MainActor
    private func drawWindowHighlight() {
        guard let window = controller.highlightedWindow, window.frame.intersects(screenFrame) else { return }
        let r = local(window.frame)
        Brand.accent.withAlphaComponent(0.25).setFill()
        r.fill()
        let border = NSBezierPath(rect: r.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        Brand.accent.setStroke()
        border.stroke()
    }
}
