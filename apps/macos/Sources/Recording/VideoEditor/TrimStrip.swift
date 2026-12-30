import AppKit

/// The recording as a row of pictures, a handle at each end of the part that
/// is kept, and a line where it plays.
@MainActor
final class TrimStrip: NSView {
    var range: TrimRange { didSet { if range != oldValue { needsDisplay = true } } }
    var playhead: TimeInterval = 0 { didSet { if playhead != oldValue { redrawPlayhead(from: oldValue) } } }
    /// Left to right; nil while one is being read.
    private(set) var pictures: [CGImage?] = []
    var isEnabled = true { didSet { alphaValue = isEnabled ? 1 : ChromeDrawing.disabledAlpha } }

    /// An end is moved, or the line.
    var onTrim: ((TrimRange.Edge, TimeInterval) -> Void)?
    var onScrub: ((TimeInterval) -> Void)?
    var onPlayPause: (() -> Void)?
    /// An arrow key: back or on.
    var onStep: ((Int) -> Void)?
    var onCancel: (() -> Void)?
    /// Pictures of these times are wanted now.
    var onPictureTimes: (([TimeInterval]) -> Void)?

    /// Width by height of the recording's picture.
    private let aspect: CGFloat
    private enum Grip { case edge(TrimRange.Edge, offset: CGFloat), playhead }
    private var grip: Grip?
    private var picturedWidth: CGFloat = 0
    private lazy var ends = TrimRange.Edge.allCases.map { TrimEndElement(edge: $0, strip: self) }

    /// How far VoiceOver moves an end at once.
    fileprivate static let accessibilityStep: TimeInterval = 0.1

    init(range: TrimRange, aspect: CGFloat) {
        self.range = range
        self.aspect = aspect
        super.init(frame: .zero)
        toolTip = String(localized: .trimHint)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: .cardRecording))
        setAccessibilityChildren(ends)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var geometry: TrimStripLayout { TrimStripLayout(bounds: bounds, duration: range.duration) }

    // MARK: Pictures

    override func layout() {
        super.layout()
        if !inLiveResize { askForPictures() }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        askForPictures()
    }

    private func askForPictures() {
        guard geometry.track.width > 0, bounds.width != picturedWidth else { return }
        picturedWidth = bounds.width
        let times = geometry.pictureTimes(aspect: aspect)
        // The old ones stay until the new ones are there.
        if times.count != pictures.count { pictures = Array(repeating: nil, count: times.count) }
        needsDisplay = true
        onPictureTimes?(times)
    }

    func setPicture(_ picture: CGImage, at index: Int) {
        guard pictures.indices.contains(index) else { return }
        pictures[index] = picture
        needsDisplay = true
    }

    // MARK: Drawing

    private func playheadRect(at time: TimeInterval) -> CGRect {
        let width = ChromeDrawing.trimPlayheadWidth
        return CGRect(x: geometry.x(of: time) - width / 2, y: 0, width: width, height: bounds.height)
    }

    private func redrawPlayhead(from old: TimeInterval) {
        for time in [old, playhead] { setNeedsDisplay(playheadRect(at: time).insetBy(dx: -2, dy: 0)) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let layout = geometry, track = layout.track, radius = ChromeDrawing.trimCornerRadius
        guard let context = NSGraphicsContext.current?.cgContext, track.width > 0 else { return }
        let start = layout.handle(.start, of: range), end = layout.handle(.end, of: range)
        context.saveGState()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        NSColor.black.setFill()
        bounds.fill()
        context.saveGState()
        context.clip(to: track)
        let width = layout.pictureWidth(aspect: aspect), size = CGSize(width: track.height * aspect, height: track.height)
        for (index, picture) in pictures.enumerated() {
            let place = CGRect(x: track.minX + CGFloat(index) * width + (width - size.width) / 2, y: 0, width: size.width, height: size.height)
            if let picture, place.intersects(dirtyRect) { context.draw(picture, in: place) }
        }
        context.restoreGState()
        // What goes is darkened.
        NSColor.black.withAlphaComponent(0.6).setFill()
        for gone in [CGRect(x: 0, y: 0, width: start.minX, height: bounds.height),
                     CGRect(x: end.maxX, y: 0, width: bounds.maxX - end.maxX, height: bounds.height)] where gone.width > 0 {
            gone.fill(using: .sourceOver)
        }
        context.restoreGState()

        // The frame round what stays: the handles are its sides.
        let line = ChromeDrawing.trimFrameWidth, outer = start.union(end)
        let frame = NSBezierPath(roundedRect: outer, xRadius: radius, yRadius: radius)
        frame.append(NSBezierPath(rect: CGRect(x: start.maxX, y: line, width: max(end.minX - start.maxX, 0), height: bounds.height - 2 * line)).reversed)
        NSColor.trimFrame.setFill()
        frame.fill()
        NSColor.black.withAlphaComponent(0.4).setFill()
        for handle in [start, end] {
            let mark = CGRect(x: handle.midX - line / 2, y: handle.midY - handle.height / 6, width: line, height: handle.height / 3)
            NSBezierPath(roundedRect: mark, xRadius: line / 2, yRadius: line / 2).fill()
        }

        let head = playheadRect(at: playhead)
        NSColor.black.withAlphaComponent(0.35).setFill()
        head.insetBy(dx: -1, dy: 0).fill(using: .sourceOver)
        NSColor.white.setFill()
        head.fill()
    }

    // MARK: Pointer

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        let x = convert(event.locationInWindow, from: nil).x
        if let edge = geometry.edge(at: x, of: range) {
            grip = .edge(edge, offset: geometry.x(of: range[edge]) - x)
        } else {
            grip = .playhead
            onScrub?(geometry.time(at: x))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        let x = convert(event.locationInWindow, from: nil).x
        switch grip {
        case .edge(let edge, let offset): onTrim?(edge, geometry.time(at: x + offset))
        case .playhead: onScrub?(geometry.time(at: x))
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) { grip = nil }

    override func resetCursorRects() {
        for edge in TrimRange.Edge.allCases { addCursorRect(geometry.handle(edge, of: range), cursor: .resizeLeftRight) }
    }

    // MARK: Keys

    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType { get { .none } set {} }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onCancel?()                                     // Esc
        case 49 where isEnabled: onPlayPause?()                  // Space
        case 123 where isEnabled: onStep?(-1)                    // the arrows
        case 124 where isEnabled: onStep?(1)
        default: super.keyDown(with: event)
        }
    }

    fileprivate func nudge(_ edge: TrimRange.Edge, _ by: TimeInterval) -> Bool {
        guard isEnabled else { return false }
        onTrim?(edge, range[edge] + by)
        return true
    }
}

private extension NSColor {
    /// The yellow that trimming has everywhere on a Mac, the same on either look.
    static let trimFrame = NSColor(srgbRed: 0.99, green: 0.81, blue: 0.24, alpha: 1)
}

/// One end of the kept part, for VoiceOver.
private final class TrimEndElement: NSAccessibilityElement {
    private let edge: TrimRange.Edge
    private weak var strip: TrimStrip?

    init(edge: TrimRange.Edge, strip: TrimStrip) {
        self.edge = edge
        self.strip = strip
        super.init()
        setAccessibilityRole(.slider)
        setAccessibilityLabel(edge == .start ? String(localized: .trimStart) : String(localized: .trimEnd))
        setAccessibilityParent(strip)
    }

    override func accessibilityValue() -> Any? { MainActor.assumeIsolated { strip.map { RecordingTime.exact($0.range[edge]) } } }

    override func accessibilityFrame() -> NSRect {
        MainActor.assumeIsolated {
            guard let strip, let window = strip.window else { return .zero }
            return window.convertToScreen(strip.convert(strip.geometry.handle(edge, of: strip.range), to: nil))
        }
    }

    override func accessibilityPerformIncrement() -> Bool { MainActor.assumeIsolated { strip?.nudge(edge, TrimStrip.accessibilityStep) ?? false } }
    override func accessibilityPerformDecrement() -> Bool { MainActor.assumeIsolated { strip?.nudge(edge, -TrimStrip.accessibilityStep) ?? false } }
}
