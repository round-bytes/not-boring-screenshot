import AppKit

/// Under the strip: where the picture is shown larger. A press on an empty
/// place adds a part; one on a part opens it, drags it, or moves its end.
@MainActor
final class ZoomLane: NSView {
    var parts: [ZoomPart] = [] { didSet { if parts != oldValue { changed() } } }
    var selected: Int? { didSet { if selected != oldValue { needsDisplay = true } } }
    var duration: TimeInterval { didSet { changed() } }
    var isEnabled = true { didSet { alphaValue = isEnabled ? 1 : ChromeDrawing.disabledAlpha } }

    var onAdd: ((TimeInterval) -> Void)?
    var onMove: ((Int, TimeInterval) -> Void)?
    var onTrim: ((Int, TrimRange.Edge, TimeInterval) -> Void)?
    var onOpen: ((Int) -> Void)?
    var onRemove: ((Int) -> Void)?
    /// Keys the lane has no use for go to the strip.
    var onOtherKey: ((NSEvent) -> Void)?

    private enum Grip { case body(offset: TimeInterval), edge(TrimRange.Edge) }
    private var grip: (id: Int, what: Grip, from: CGFloat)?
    private var hasMoved = false
    /// A press that goes no further than this opens the part.
    private static let slack: CGFloat = 3
    private static let edgeReach: CGFloat = 6
    /// How far an arrow key moves a part.
    private static let step: TimeInterval = 0.1

    init(duration: TimeInterval) {
        self.duration = duration
        super.init(frame: .zero)
        toolTip = String(localized: .zoomLaneHint)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: .zoomLane))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var layout: TrimStripLayout { TrimStripLayout(bounds: bounds, duration: duration) }

    func frame(of part: ZoomPart) -> CGRect {
        let left = layout.x(of: part.start), right = layout.x(of: part.end)
        return CGRect(x: left, y: 0, width: max(right - left, 4), height: bounds.height)
    }

    private func changed() {
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        setAccessibilityChildren(parts.map { ZoomPartElement($0, lane: self) })
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let radius = ChromeDrawing.trimCornerRadius - 1
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: layout.track, xRadius: radius, yRadius: radius).fill()
        for part in parts {
            let rect = frame(of: part), isSelected = part.id == selected
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 0), xRadius: radius, yRadius: radius)
            NSColor.controlAccentColor.withAlphaComponent(isSelected ? 1 : 0.65).setFill()
            shape.fill()
            guard let glass = Icon.image(.zoom, "", for: .barChevron), rect.width > 24 else { continue }
            ChromeDrawing.draw(glass, in: ChromeDrawing.frame(of: glass.size, centredOn: CGPoint(x: rect.midX, y: rect.midY), scale: window?.backingScaleFactor ?? 2), tint: .white)
        }
    }

    // MARK: Pointer

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType { get { .none } set {} }

    private func hit(_ x: CGFloat) -> (part: ZoomPart, edge: TrimRange.Edge?)? {
        guard let part = parts.first(where: { frame(of: $0).insetBy(dx: -2, dy: 0).minX <= x && x <= frame(of: $0).maxX + 2 }) else { return nil }
        let rect = frame(of: part), reach = min(Self.edgeReach, rect.width / 4)
        return (part, x < rect.minX + reach ? .start : x > rect.maxX - reach ? .end : nil)
    }

    override func mouseDown(with event: NSEvent) { press(at: convert(event.locationInWindow, from: nil).x) }
    override func mouseDragged(with event: NSEvent) { drag(to: convert(event.locationInWindow, from: nil).x) }
    override func mouseUp(with event: NSEvent) { release() }

    func press(at x: CGFloat) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        hasMoved = false
        guard let (part, edge) = hit(x) else {
            grip = nil
            selected = nil
            onAdd?(layout.time(at: x))
            return
        }
        selected = part.id
        grip = (part.id, edge.map { .edge($0) } ?? .body(offset: layout.time(at: x) - part.start), x)
    }

    func drag(to x: CGFloat) {
        guard isEnabled, let grip, hasMoved || abs(x - grip.from) > Self.slack else { return }
        hasMoved = true
        switch grip.what {
        case .body(let offset): onMove?(grip.id, layout.time(at: x) - offset)
        case .edge(let edge): onTrim?(grip.id, edge, layout.time(at: x))
        }
    }

    func release() {
        if let grip, !hasMoved { onOpen?(grip.id) }
        grip = nil
    }

    override func resetCursorRects() {
        for part in parts {
            let rect = frame(of: part), reach = min(Self.edgeReach, rect.width / 4)
            addCursorRect(rect.insetBy(dx: reach, dy: 0), cursor: .openHand)
            addCursorRect(CGRect(x: rect.minX, y: 0, width: reach, height: rect.height), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: rect.maxX - reach, y: 0, width: reach, height: rect.height), cursor: .resizeLeftRight)
        }
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        guard isEnabled, let selected, let part = parts.first(where: { $0.id == selected }) else { return otherKey(event) }
        switch event.keyCode {
        case 51, 117: onRemove?(selected)                        // Delete, both ways
        case 36, 76: onOpen?(selected)                           // Return
        case 123: onMove?(selected, part.start - Self.step)      // the arrows
        case 124: onMove?(selected, part.start + Self.step)
        default: otherKey(event)
        }
    }

    private func otherKey(_ event: NSEvent) {
        if let onOtherKey { onOtherKey(event) } else { super.keyDown(with: event) }
    }
}

/// One part, for VoiceOver.
private final class ZoomPartElement: NSAccessibilityElement {
    private let part: ZoomPart
    private weak var lane: ZoomLane?

    init(_ part: ZoomPart, lane: ZoomLane) {
        self.part = part
        self.lane = lane
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: .zoomPartSpan(start: RecordingTime.exact(part.start), end: RecordingTime.exact(part.end))))
        setAccessibilityParent(lane)
    }

    override func accessibilityFrame() -> NSRect {
        MainActor.assumeIsolated {
            guard let lane, let window = lane.window else { return .zero }
            return window.convertToScreen(lane.convert(lane.frame(of: part), to: nil))
        }
    }

    override func accessibilityPerformPress() -> Bool {
        MainActor.assumeIsolated { lane?.onOpen?(part.id) }
        return true
    }
}
