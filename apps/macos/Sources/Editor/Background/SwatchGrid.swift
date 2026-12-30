import AppKit

/// Rounded-square swatches, five to a row with even gaps: pictures drawn to
/// fill the square, and the dashed tile with a plus that adds one. The
/// chosen swatch has an accent ring a little outside it. Drawn in
/// `draw(_:)`; the view is as wide as the panel and keeps room for the
/// ring on every side.
@MainActor
final class SwatchGrid: NSView {
    enum Item {
        case image(NSImage, name: String, removable: Bool)
        case add(name: String)

        var name: String {
            switch self {
            case .image(_, let name, _), .add(let name): name
            }
        }
    }

    static let columns = 5
    /// Room around the swatches for the chosen one's ring.
    static let margin = ChromeDrawing.swatchRingGap + ChromeDrawing.swatchRingWidth

    var items: [Item] = [] {
        didSet { changed() }
    }
    /// The chosen item's index, ringed.
    var chosen: Int? {
        didSet { if chosen != oldValue { needsDisplay = true } }
    }
    /// How many rows show; nil shows them all.
    var visibleRows: Int? {
        didSet { if visibleRows != oldValue { changed() } }
    }
    var onChoose: ((Int) -> Void)?
    var onRemove: ((Int) -> Void)?
    private var pressed: Int?

    init(name: String) {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// The items on show: all of them, or the visible rows' worth.
    var shownCount: Int {
        min(items.count, visibleRows.map { $0 * Self.columns } ?? items.count)
    }

    /// The height its rows need, the ring's room included.
    var fittingHeight: CGFloat {
        let rows = (shownCount + Self.columns - 1) / Self.columns
        guard rows > 0 else { return 0 }
        return CGFloat(rows) * ChromeDrawing.swatchSide + CGFloat(rows - 1) * ChromeDrawing.swatchGap + 2 * Self.margin
    }

    /// Item `index`'s square in the view.
    func swatchFrame(_ index: Int) -> NSRect {
        let side = ChromeDrawing.swatchSide, step = side + ChromeDrawing.swatchGap
        return NSRect(x: ChromeDrawing.panelInset + CGFloat(index % Self.columns) * step,
                      y: Self.margin + CGFloat(index / Self.columns) * step, width: side, height: side)
    }

    func index(at point: NSPoint) -> Int? {
        (0..<shownCount).first { swatchFrame($0).contains(point) }
    }

    /// Chooses item `index` as a click does.
    func click(_ index: Int) {
        guard index >= 0, index < shownCount else { return }
        onChoose?(index)
    }

    private func changed() {
        if let chosen, chosen >= items.count { self.chosen = nil }
        needsDisplay = true
        updateAccessibility()
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let radius = ChromeDrawing.swatchCornerRadius
        for index in 0..<shownCount {
            let frame = swatchFrame(index)
            guard frame.insetBy(dx: -Self.margin, dy: -Self.margin).intersects(dirtyRect) else { continue }
            let path = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
            switch items[index] {
            case .image(let image, _, _):
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                image.draw(in: Self.filling(image.size, in: frame), from: .zero, operation: .sourceOver, fraction: 1)
                NSGraphicsContext.restoreGraphicsState()
                let edge = NSBezierPath(roundedRect: frame.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
                edge.lineWidth = 0.5
                NSColor.labelColor.withAlphaComponent(0.15).setStroke()
                edge.stroke()
            case .add:
                let dashed = NSBezierPath(roundedRect: frame.insetBy(dx: 0.75, dy: 0.75), xRadius: radius, yRadius: radius)
                dashed.lineWidth = 1.5
                dashed.setLineDash([3, 3], count: 2, phase: 0)
                NSColor.labelColor.withAlphaComponent(0.35).setStroke()
                dashed.stroke()
                if let plus = Icon.image(.plus, String(localized: .commonAdd), for: .swatchPlus) {
                    let size = plus.size
                    let rect = NSRect(x: (frame.midX - size.width / 2).rounded(), y: (frame.midY - size.height / 2).rounded(),
                                      width: size.width, height: size.height)
                    ChromeDrawing.draw(plus, in: rect, tint: .labelColor)
                }
            }
            if pressed == index {
                ChromeDrawing.pressedOverlay(path)
            }
            if chosen == index {
                Self.ring(around: frame, radius: radius)
            }
        }
    }

    /// The chosen look: an accent ring `swatchRingGap` outside `frame`.
    static func ring(around frame: NSRect, radius: CGFloat) {
        let out = ChromeDrawing.swatchRingGap + ChromeDrawing.swatchRingWidth / 2
        let ring = NSBezierPath(roundedRect: frame.insetBy(dx: -out, dy: -out), xRadius: radius + out, yRadius: radius + out)
        ring.lineWidth = ChromeDrawing.swatchRingWidth
        NSColor.controlAccentColor.setStroke()
        ring.stroke()
    }

    /// `size` scaled to cover `frame`, centred.
    static func filling(_ size: NSSize, in frame: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return frame }
        let k = max(frame.width / size.width, frame.height / size.height)
        let w = size.width * k, h = size.height * k
        return NSRect(x: frame.midX - w / 2, y: frame.midY - h / 2, width: w, height: h)
    }

    // MARK: Events

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed = index(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let hit = index(at: convert(event.locationInWindow, from: nil))
        let was = pressed
        pressed = nil
        needsDisplay = true
        if let hit, hit == was { onChoose?(hit) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let index = index(at: convert(event.locationInWindow, from: nil)) else { return nil }
        return removeMenu(for: index)
    }

    /// The right-click menu of item `index`: Remove, for an added image.
    func removeMenu(for index: Int) -> NSMenu? {
        guard index < items.count, case .image(_, _, true) = items[index] else { return nil }
        let menu = NSMenu()
        menu.addItem(ActionMenuItem(title: String(localized: .commonRemove)) { [weak self] in self?.onRemove?(index) })
        return menu
    }

    // MARK: Accessibility

    private func updateAccessibility() {
        let elements = (0..<shownCount).map { index in
            PressableElement(label: items[index].name, frame: swatchFrame(index), parent: self) { [weak self] in
                self?.click(index)
            }
        }
        setAccessibilityChildren(elements)
    }
}

/// A part of a drawn view that VoiceOver reads and presses as a button.
final class PressableElement: NSAccessibilityElement {
    private let press: () -> Void

    init(label: String, frame: NSRect, parent: NSView, selected: Bool = false, press: @escaping () -> Void) {
        self.press = press
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        setAccessibilityParent(parent)
        setAccessibilitySelected(selected)
        // In the parent's coordinates, bottom-left origin.
        let flipped = parent.isFlipped ? NSRect(x: frame.minX, y: parent.bounds.height - frame.maxY, width: frame.width,
                                                height: frame.height) : frame
        setAccessibilityFrameInParentSpace(flipped)
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}

/// The Plain color section: two rows of nine dots. A colour, the checker
/// dot (no fill: transparent) and the rainbow dot (the system colour panel).
@MainActor
final class ColorDots: NSView {
    enum Dot: Equatable {
        case color(FfiColor, name: String)
        case transparent
        case picker

        var name: String {
            switch self {
            case .color(_, let name): name
            case .transparent: String(localized: .settingsOptionTransparent)
            case .picker: String(localized: .colorOtherEllipsis)
            }
        }
    }

    static let columns = 9
    let dots: [Dot]
    var chosen: Int? {
        didSet { if chosen != oldValue { needsDisplay = true } }
    }
    var onChoose: ((Int) -> Void)?

    init(dots: [Dot]) {
        self.dots = dots
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: .backgroundPlainColor))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// From one dot to the next across: the row is as wide as the swatches'.
    private var step: CGFloat {
        let full = ChromeDrawing.backgroundPanelWidth - 2 * ChromeDrawing.panelInset
        return (full - ChromeDrawing.panelDotSide) / CGFloat(Self.columns - 1)
    }

    var fittingHeight: CGFloat {
        let rows = (dots.count + Self.columns - 1) / Self.columns
        return ChromeDrawing.panelDotSide + CGFloat(rows - 1) * ChromeDrawing.panelDotStep + 2 * SwatchGrid.margin
    }

    func dotFrame(_ index: Int) -> NSRect {
        let side = ChromeDrawing.panelDotSide
        return NSRect(x: ChromeDrawing.panelInset + CGFloat(index % Self.columns) * step,
                      y: SwatchGrid.margin + CGFloat(index / Self.columns) * ChromeDrawing.panelDotStep, width: side, height: side)
    }

    func click(_ index: Int) {
        guard dots.indices.contains(index) else { return }
        onChoose?(index)
    }

    override func layout() {
        super.layout()
        setAccessibilityChildren(dots.indices.map { index in
            PressableElement(label: dots[index].name, frame: dotFrame(index), parent: self) { [weak self] in self?.click(index) }
        })
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, dot) in dots.enumerated() {
            let frame = dotFrame(index)
            let circle = NSBezierPath(ovalIn: frame)
            switch dot {
            case .color(let color, _):
                EditorPalette.color(color).setFill()
                circle.fill()
            case .transparent:
                Self.drawChecker(in: frame, clip: circle)
            case .picker:
                Self.drawHues(in: frame)
            }
            let edge = NSBezierPath(ovalIn: frame.insetBy(dx: 0.25, dy: 0.25))
            edge.lineWidth = 0.5
            NSColor.labelColor.withAlphaComponent(0.2).setStroke()
            edge.stroke()
            if chosen == index {
                let out = ChromeDrawing.swatchRingGap + ChromeDrawing.swatchRingWidth / 2
                let ring = NSBezierPath(ovalIn: frame.insetBy(dx: -out, dy: -out))
                ring.lineWidth = ChromeDrawing.swatchRingWidth
                NSColor.controlAccentColor.setStroke()
                ring.stroke()
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = dots.indices.first(where: { dotFrame($0).insetBy(dx: -2, dy: -2).contains(point) }) {
            onChoose?(index)
        }
    }

    /// Grey and white checks: no colour.
    static func drawChecker(in frame: NSRect, clip: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSColor.white.setFill()
        frame.fill()
        NSColor(white: 0.75, alpha: 1).setFill()
        let cell = frame.width / 2
        for row in 0..<2 {
            for column in 0..<2 where (row + column) % 2 == 0 {
                NSRect(x: frame.minX + CGFloat(column) * cell, y: frame.minY + CGFloat(row) * cell, width: cell, height: cell).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A wheel of hues: the colour picker.
    static func drawHues(in frame: NSRect) {
        let center = NSPoint(x: frame.midX, y: frame.midY), radius = frame.width / 2
        let steps = 36
        for step in 0..<steps {
            let start = CGFloat(step) / CGFloat(steps) * 360, end = CGFloat(step + 1) / CGFloat(steps) * 360 + 0.5
            let wedge = NSBezierPath()
            wedge.move(to: center)
            wedge.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end)
            wedge.close()
            NSColor(hue: CGFloat(step) / CGFloat(steps), saturation: 0.85, brightness: 1, alpha: 1).setFill()
            wedge.fill()
        }
    }
}

/// The card's place in the frame: three by three small frames, a block in
/// each where the card goes; the chosen one is bright.
@MainActor
final class AlignmentGrid: NSView {
    static let places: [StagePlace] = [.start, .center, .end]
    static let names = [String(localized: .alignmentTopLeft), String(localized: .alignmentTop), String(localized: .alignmentTopRight), String(localized: .alignmentLeft), String(localized: .alignmentCentre), String(localized: .alignmentRight), String(localized: .alignmentBottomLeft), String(localized: .alignmentBottom), String(localized: .alignmentBottomRight)]
    static let cardSize = CGSize(width: 9, height: 7)
    static var size: CGSize {
        CGSize(width: 2 * ChromeDrawing.alignmentStep.width + ChromeDrawing.alignmentButtonSize.width,
               height: 2 * ChromeDrawing.alignmentStep.height + ChromeDrawing.alignmentButtonSize.height)
    }

    var chosen: FfiAlignment? {
        didSet { if chosen != oldValue { needsDisplay = true } }
    }
    var onChoose: ((FfiAlignment) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: .backgroundAlignment))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    static func alignment(_ index: Int) -> FfiAlignment {
        FfiAlignment(h: places[index % 3], v: places[index / 3])
    }

    func buttonFrame(_ index: Int) -> NSRect {
        NSRect(origin: NSPoint(x: CGFloat(index % 3) * ChromeDrawing.alignmentStep.width, y: CGFloat(index / 3) * ChromeDrawing.alignmentStep.height),
               size: ChromeDrawing.alignmentButtonSize)
    }

    /// The card's block in button `index`.
    func cardFrame(_ index: Int) -> NSRect {
        let frame = buttonFrame(index), card = Self.cardSize
        return NSRect(x: frame.minX + CGFloat(index % 3) * (frame.width - card.width) / 2,
                      y: frame.minY + CGFloat(index / 3) * (frame.height - card.height) / 2, width: card.width, height: card.height)
    }

    func click(_ index: Int) {
        guard (0..<9).contains(index) else { return }
        onChoose?(Self.alignment(index))
    }

    override func layout() {
        super.layout()
        setAccessibilityChildren((0..<9).map { index in
            PressableElement(label: Self.names[index], frame: buttonFrame(index), parent: self,
                             selected: chosen == Self.alignment(index)) { [weak self] in self?.click(index) }
        })
    }

    override func draw(_ dirtyRect: NSRect) {
        for index in 0..<9 {
            let ink = chosen == Self.alignment(index) ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.25)
            let edge = NSBezierPath(roundedRect: buttonFrame(index).insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
            ink.setStroke()
            edge.lineWidth = 1
            edge.stroke()
            ink.setFill()
            NSBezierPath(roundedRect: cardFrame(index), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let step = ChromeDrawing.alignmentStep, size = ChromeDrawing.alignmentButtonSize
        // The space between two takes the click too.
        let reach = (dx: -(step.width - size.width) / 2, dy: -(step.height - size.height) / 2)
        if let index = (0..<9).first(where: { buttonFrame($0).insetBy(dx: reach.dx, dy: reach.dy).contains(point) }) { click(index) }
    }
}

/// A slider that says when a drag begins and ends, so the drag is one undo
/// step; a step from the keyboard begins and ends at once.
@MainActor
final class BackgroundSlider: NSSlider {
    var onBegin: (() -> Void)?
    var onChange: ((Float) -> Void)?
    var onEnd: (() -> Void)?
    private var tracking = false

    init(name: String, range: ClosedRange<Double>) {
        super.init(frame: .zero)
        cell = BackgroundSliderCell()
        minValue = range.lowerBound
        maxValue = range.upperBound
        controlSize = .small
        isContinuous = true
        target = self
        action = #selector(changed)
        toolTip = name
        setAccessibilityLabel(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return super.mouseDown(with: event) }
        tracking = true
        onBegin?()
        // Tracks the pointer until the knob is let go.
        super.mouseDown(with: event)
        tracking = false
        onEnd?()
    }

    @objc private func changed() {
        if tracking {
            onChange?(floatValue)
        } else {
            onBegin?()
            onChange?(floatValue)
            onEnd?()
        }
    }

    /// A drag through `values`, as the pointer makes one (tests).
    func drag(through values: [Double]) {
        tracking = true
        onBegin?()
        for value in values {
            doubleValue = value
            changed()
        }
        tracking = false
        onEnd?()
    }
}

/// A thin track, the accent colour up to a small white knob.
private final class BackgroundSliderCell: NSSliderCell {
    static let knob = CGSize(width: 16, height: 12)
    static let track: CGFloat = 4

    override var knobThickness: CGFloat { Self.knob.width }

    override func barRect(flipped: Bool) -> NSRect {
        let bounds = controlView?.bounds ?? .zero
        return NSRect(x: 0, y: (bounds.height - Self.track) / 2, width: bounds.width, height: Self.track)
    }

    override func knobRect(flipped: Bool) -> NSRect {
        let bounds = controlView?.bounds ?? .zero, span = maxValue - minValue
        let share = span > 0 ? (doubleValue - minValue) / span : 0
        return NSRect(x: (bounds.width - Self.knob.width) * share, y: (bounds.height - Self.knob.height) / 2,
                      width: Self.knob.width, height: Self.knob.height)
    }

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let bar = barRect(flipped: flipped), radius = Self.track / 2
        NSColor.labelColor.withAlphaComponent(0.2).setFill()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
        let knob = knobRect(flipped: flipped)
        guard knob.minX > 0 else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: knob.midX, height: bar.height), xRadius: radius, yRadius: radius).fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 1.5
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: knobRect, xRadius: knobRect.height / 2, yRadius: knobRect.height / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}
